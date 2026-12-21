class_name NetProto
extends RefCounted
## Gemeinsame Teile von Server und Client: Ports, Versionsnummer, Nachrichten
## und das Packen/Entpacken der Spielzustände (Snapshots).
##
## Nachrichten sind Arrays [typ, daten], verschickt mit var_to_bytes (ohne Objekte).
## Client -> Server: hello, rooms, create, join, leave_room, set, ready, add_ai, remove,
##                   settings, start, chat, cmd, leave_game, ack, resync
## Server -> Client: welcome, error, notice, rooms, left_room, lobby, chat, start, snap, msg, ann, over

const PORT := 7777
const DISCOVERY_PORT := 7779
const DEFAULT_SERVER := "hexcommand.ids-gaming.de:2612"   # vorbelegte Adresse im Mehrspieler-Menü
const VERSION := 8
const DOWNLOAD_URL := "https://github.com/dasistdaniel/HexCommand/releases/latest"
const MAX_PLAYERS := 6
const MAX_ROOMS := 8         # Räume (gleichzeitige Spiele) pro Server
const REJOIN_SECS := 60.0    # so lange darf ein Spieler nach Verbindungsabbruch zurückkommen
const DISCOVERY_ASK := "HEXCOMMAND?"
const SNAP_INTERVAL := 0.1     # Einheiten 10× pro Sekunde
const MAX_OPEN_SNAPS := 6      # so viele dürfen unterwegs sein, dann wartet der Server auf den Spieler
const MAX_SNAP := 4000000      # größer darf ein ausgepackter Stand nicht sein
const GRID_INTERVAL := 0.3     # Feldbesitz und Sicht etwa 3× pro Sekunde
# größer geht nur, solange die Orte in native/src/net_snap.cpp (POS_STEP) und Feldnummern in 16 Bit passen
const SIZES := [Vector2i(32, 24), Vector2i(44, 32), Vector2i(60, 44), Vector2i(86, 64), Vector2i(122, 90)]
const HEX_RADII := [16, 21, 29, 42, 60]   # Sechseck-Karten mit etwa gleich vielen Feldern wie SIZES
const SIZE_NAMES := ["Klein", "Mittel", "Groß", "Riesig", "Gigantisch"]
const SHAPE_NAMES := ["Rechteck", "Sechseck"]
const RECT_PLAYERS := 4           # mehr Spieler passen nur auf Sechseck-Karten
const WIN_BASE := 0.0             # statt eines Kartenanteils: die Bauhöfe aller Gegner zerstören
const WINS := [40.0, 50.0, 60.0, 70.0, 80.0, WIN_BASE]
const TEAM_NAMES := ["–  allein", "Team 1", "Team 2", "Team 3", "Team 4"]
const DIFF_NAMES := ["Leicht", "Normal", "Schwer"]


static var _build := ""


## Kartenmaße für die Startdaten eines Spiels: size und shape sind Nummern aus SIZES und SHAPE_NAMES
static func map_cfg(size: int, shape: int, count: int) -> Dictionary:
	if shape == 1 or count > RECT_PLAYERS:
		var side: int = HEX_RADII[size] * 2 + 1
		return {"w": side, "h": side, "hex": true}
	return {"w": SIZES[size].x, "h": SIZES[size].y, "hex": false}


## Siegziel für Knöpfe und Anzeigen
static func win_name(win: float) -> String:
	return "Basis zerstören" if win == WIN_BASE else "%d %%" % int(win)


## Teamnummer im Spiel für Platz k: 0 = „allein“ (eigenes Team), sonst Team 1–4
static func game_team(team: int, k: int) -> int:
	return team - 1 if team > 0 else 10 + k


## Stand des Spielcodes: schreibt tools/release.sh nach build.txt (git-Commit).
## Ohne die Datei (Entwicklung ohne Release) "dev". Server und Spieler müssen gleich sein.
static func build_id() -> String:
	if _build == "":
		var s := FileAccess.get_file_as_string("res://build.txt").strip_edges()
		_build = s if s != "" else "dev"
	return _build


static func encode(msg: Array) -> PackedByteArray:
	return var_to_bytes(msg)


static func decode(data: PackedByteArray) -> Array:
	var v = bytes_to_var(data)   # ohne Objekte: sicher für Daten aus dem Netz
	return v if v is Array and v.size() == 2 and v[0] is String else []


## Alle Einheiten- und Gebäudetypen in fester Reihenfolge (auf Server und Client gleich)
static func types() -> Array:
	return Defs.UNITS.keys() + Defs.BUILDINGS.keys()


# ---------------------------------------------------------------- Spielstände (Snapshots)

## Packt Spielstände für einen Empfänger bzw. spielt sie ein (C++, native/src/net_snap.h)
static func new_snap() -> NetSnap:
	var defs: Array = []
	var weapons := {}
	for t in types():
		var d := Defs.get_def(t)
		defs.append(d)
		weapons[d.get("weapon", "")] = true
	var out := NetSnap.new()
	out.setup(PackedStringArray(types()), defs, PackedStringArray(weapons.keys()))
	return out


## Zustand aus Sicht von Spieler pid: nur, was sein Team sieht und was sich geändert hat, seit mit
## demselben 'snap' zuletzt etwas gepackt wurde.
static func make_snapshot(snap: NetSnap, g: GameState, pid: int, with_grid: bool, events: Array) -> Dictionary:
	var p: PlayerState = g.players[pid]
	var pl: Array = []
	for q in g.players:
		pl.append([q.income, q.tiles, q.res_tiles, q.percent, q.alive, q.left, q.away_t])
	var full := snap.is_full()
	var data := snap.write(g.core, pid, with_grid, events)
	return {
		"t": g.time, "pa": g.paused, "pl": pl,
		"cr": p.credits,
		"me": [p.queues, p.rally, p.new_auto, p.prod_squad],
		"full": full, "n": data.size(), "b": data.compress(FileAccess.COMPRESSION_ZSTD),
	}


## false = Daten passen nicht, der Client braucht einen vollen Stand
static func apply_snapshot(snap: NetSnap, g: GameState, pid: int, d: Dictionary) -> bool:
	var size: int = d["n"]
	if size <= 0 or size > MAX_SNAP:
		return false
	g.time = d["t"]
	g.paused = d["pa"]
	var pl: Array = d["pl"]
	for k in mini(pl.size(), g.players.size()):
		var q: PlayerState = g.players[k]
		var a: Array = pl[k]
		q.income = a[0]
		q.tiles = a[1]
		q.res_tiles = a[2]
		q.percent = a[3]
		q.alive = a[4]
		q.left = a[5]
		q.away_t = a[6] if a.size() > 6 else 0.0
	var me: PlayerState = g.players[pid]
	me.credits = d["cr"]
	var m: Array = d["me"]
	me.queues = m[0]
	me.rally = m[1]
	me.new_auto = m[2]
	me.prod_squad = m[3]

	var ok := snap.apply(g.core, pid, (d["b"] as PackedByteArray).decompress(size, FileAccess.COMPRESSION_ZSTD))
	g.core.rebuild(g.ents, false)
	g._update_counts()
	return ok
