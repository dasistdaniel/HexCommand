class_name NetProto
extends RefCounted
## Gemeinsame Teile von Server und Client: Ports, Versionsnummer, Nachrichten
## und das Packen/Entpacken der Spielzustände (Snapshots).
##
## Nachrichten sind Arrays [typ, daten], verschickt mit var_to_bytes (ohne Objekte).
## Client -> Server: hello, rooms, create, join, leave_room, set, ready, add_ai, remove,
##                   settings, start, chat, cmd, leave_game
## Server -> Client: welcome, error, notice, rooms, left_room, lobby, chat, start, snap, msg, ann, over

const PORT := 7777
const DISCOVERY_PORT := 7779
const DEFAULT_SERVER := "hexcommand.ids-gaming.de:2612"   # vorbelegte Adresse im Mehrspieler-Menü
const VERSION := 5
const DOWNLOAD_URL := "https://github.com/dasistdaniel/HexCommand/releases/latest"
const MAX_PLAYERS := 6
const MAX_ROOMS := 8         # Räume (gleichzeitige Spiele) pro Server
const REJOIN_SECS := 60.0    # so lange darf ein Spieler nach Verbindungsabbruch zurückkommen
const DISCOVERY_ASK := "HEXCOMMAND?"
const SNAP_INTERVAL := 0.1     # Einheiten 10× pro Sekunde
const GRID_INTERVAL := 0.3     # Feldbesitz und Sicht etwa 3× pro Sekunde
const SIZES := [Vector2i(32, 24), Vector2i(44, 32), Vector2i(60, 44)]
const HEX_RADII := [16, 21, 29]   # Sechseck-Karten mit etwa gleich vielen Feldern wie SIZES
const SIZE_NAMES := ["Klein", "Mittel", "Groß"]
const SHAPE_NAMES := ["Rechteck", "Sechseck"]
const RECT_PLAYERS := 4           # mehr Spieler passen nur auf Sechseck-Karten
const WINS := [40.0, 50.0, 60.0, 70.0, 80.0]
const TEAM_NAMES := ["–  allein", "Team 1", "Team 2", "Team 3", "Team 4"]
const DIFF_NAMES := ["Leicht", "Normal", "Schwer"]


static var _build := ""


## Kartenmaße für die Startdaten eines Spiels: size und shape sind Nummern aus SIZES und SHAPE_NAMES
static func map_cfg(size: int, shape: int, count: int) -> Dictionary:
	if shape == 1 or count > RECT_PLAYERS:
		var side: int = HEX_RADII[size] * 2 + 1
		return {"w": side, "h": side, "hex": true}
	return {"w": SIZES[size].x, "h": SIZES[size].y, "hex": false}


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


# ---------------------------------------------------------------- Server: Snapshot bauen

## Zustand aus Sicht von Spieler pid: nur, was sein Team sieht.
static func make_snapshot(g: GameState, pid: int, with_grid: bool, events: Array) -> Dictionary:
	var p: PlayerState = g.players[pid]
	var pl: Array = []
	for q in g.players:
		pl.append([q.income, q.tiles, q.res_tiles, q.percent, q.alive, q.left, q.away_t])
	var tlist := types()
	var ids := PackedInt32Array()
	var ints := PackedInt32Array()      # Typ, Besitzer, Feld, Auto-Modus, Verband
	var flt := PackedFloat32Array()     # hp, x, y, z, Blickrichtung, Zielrichtung
	for e in g.ents.values():
		if e.dead or not g.is_visible_to(e, pid):
			continue
		ids.append(e.id)
		ints.append_array([tlist.find(e.type), e.owner_id, e.hex, e.auto_mode if e.owner_id == pid else 0, e.squad if e.owner_id == pid else 0])
		flt.append_array([e.hp, e.pos.x, e.pos.y, e.pos.z, e.facing, e.aim])
	var evs: Array = []
	for ev in events:
		var h: int = ev["h"]
		if ev["t"] == "shot":
			if p.visible[h] > 0 or p.visible[int(ev["h0"])] > 0:
				evs.append([0, ev["a"], ev["b"], ev["w"], h, ev["h0"]])
		elif p.visible[h] > 0:
			evs.append([1, ev["p"], ev["s"], h])
	var d := {
		"t": g.time, "pa": g.paused, "pl": pl,
		"cr": p.credits,
		"me": [p.queues, p.rally, p.new_auto, p.prod_squad],
		"id": ids, "i": ints, "f": flt, "ev": evs,
	}
	if with_grid:
		var gr := g.grid
		var own := PackedByteArray()
		var ctl := PackedByteArray()
		var cap := PackedByteArray()
		var occ := PackedByteArray()
		own.resize(gr.n)
		ctl.resize(gr.n)
		cap.resize(gr.n)
		occ.resize(gr.n)
		for i in gr.n:
			own[i] = gr.tile_owner[i] + 1
			ctl[i] = int(gr.control[i])
			cap[i] = gr.capturer[i] + 1
			occ[i] = clampi(gr.occ[i], 0, 255)
		d["g"] = [own, ctl, cap, occ, p.visible, p.explored]
	return d


# ---------------------------------------------------------------- Client: Snapshot anwenden

static func apply_snapshot(g: GameState, pid: int, d: Dictionary) -> void:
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

	var tlist := types()
	var ids: PackedInt32Array = d["id"]
	var ints: PackedInt32Array = d["i"]
	var flt: PackedFloat32Array = d["f"]
	var seen := {}
	for k in ids.size():
		var id := ids[k]
		seen[id] = true
		var e: Entity = g.ents.get(id)
		var type: String = tlist[ints[k * 5]]
		var pos := Vector3(flt[k * 6 + 1], flt[k * 6 + 2], flt[k * 6 + 3])
		if e == null or e.type != type:
			e = Entity.new()
			e.id = id
			e.type = type
			e.kind = "unit" if Defs.UNITS.has(type) else "building"
			e.def = Defs.get_def(type)
			e.max_hp = float(e.def["hp"])
			e.pos = pos
			g.ents[id] = e
		e.owner_id = ints[k * 5 + 1]
		e.hex = ints[k * 5 + 2]
		e.auto_mode = ints[k * 5 + 3]
		e.squad = ints[k * 5 + 4]
		e.hp = flt[k * 6]
		e.pos = pos
		e.facing = flt[k * 6 + 4]
		e.aim = flt[k * 6 + 5]
	for id in g.ents.keys():
		if not seen.has(id):
			g.ents.erase(id)

	for ev in d["ev"]:
		if ev[0] == 0:
			g.events.append({"t": "shot", "a": ev[1], "b": ev[2], "w": ev[3], "h": ev[4], "h0": ev[5]})
		else:
			g.events.append({"t": "boom", "p": ev[1], "s": ev[2], "h": ev[3]})

	if d.has("g"):
		var gl: Array = d["g"]
		var gr := g.grid
		var own: PackedByteArray = gl[0]
		var ctl: PackedByteArray = gl[1]
		var cap: PackedByteArray = gl[2]
		var occ: PackedByteArray = gl[3]
		if own.size() == gr.n:
			for i in gr.n:
				gr.tile_owner[i] = own[i] - 1
				gr.control[i] = ctl[i]
				gr.capturer[i] = cap[i] - 1
				gr.occ[i] = occ[i]
				gr.building[i] = 0
			me.visible = gl[4]
			me.explored = gl[5]
	for e in g.ents.values():
		if e.kind == "building":
			g.grid.building[e.hex] = e.id
	g._rebuild_hex_units()
	g._update_counts()
