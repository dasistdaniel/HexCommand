class_name NetRoom
extends Node
## Ein Raum auf dem Server: eigene Lobby (Plätze, Teams, Bereit, Chat) und eigenes Spiel.
## Der NetServer verwaltet Verbindungen und Raumliste und reicht Nachrichten hierher weiter.

var server: NetServer
var id := 0
var room_name := ""
var password := ""
var state := "lobby"            # "lobby" oder "game"
var members := {}               # Peer -> true (alle Menschen im Raum)
## Plätze: {peer, name, color, faction, team, ready, ai, diff}; peer 0 = KI
var slots: Array = []
var settings := {"size": 1, "shape": 0, "win": 2}
var admin := 0                  # Peer, der Einstellungen ändern und starten darf
var game: GameState
var pid_of := {}                # Peer -> Spieler-ID im laufenden Spiel
var cfg: Dictionary = {}        # Startdaten des laufenden Spiels (für den Wiedereinstieg)
var tokens := {}                # Wiedereinstiegs-Schlüssel -> Spieler-ID
var away := {}                  # Spieler-ID -> Sekunden bis zum Ausscheiden (Verbindung weg)
var _snaps := {}                # Peer -> NetSnap: was dieser Spieler schon weiß
var _open := {}                 # Peer -> verschickte Spielstände, die er noch nicht bestätigt hat
var _snap_t := 0.0
var _grid_due := {}             # Peers, die bei den Feldern ausgelassen wurden
var _grid_t := 0.0
var _events: Array = []
var _over_t := -1.0


func _init(srv: NetServer, room_id: int, nm: String, pw: String) -> void:
	server = srv
	id = room_id
	room_name = nm
	password = pw


## Eintrag für die Raumliste
func info() -> Dictionary:
	return {"id": id, "name": room_name, "players": slots.size(), "humans": members.size(),
		"max": NetProto.MAX_PLAYERS, "state": state, "locked": password != ""}


## Warum ein Spieler nicht beitreten kann ("" = kann)
func join_problem(pw: String) -> String:
	if state != "lobby":
		return "In diesem Raum läuft gerade ein Spiel"
	if slots.size() >= NetProto.MAX_PLAYERS:
		return "Der Raum ist voll"
	if password != "" and pw != password:
		return "Falsches Passwort" if pw != "" else "Dieser Raum hat ein Passwort"
	return ""


func add_peer(pr: int, nm: String) -> void:
	members[pr] = true
	slots.append({"peer": pr, "name": nm, "color": _free_color(), "faction": 0, "team": 0,
		"ready": false, "ai": false, "diff": 1})
	if admin == 0 or not members.has(admin):
		admin = pr
	_broadcast(["chat", {"name": "", "text": "%s ist beigetreten" % nm, "color": Color.GRAY}])
	_broadcast_lobby()


## Spieler verlässt den Raum (getrennt oder zurück zur Raumliste)
func remove_peer(pr: int) -> void:
	if not members.has(pr):
		return
	members.erase(pr)
	var nm: String = server.names.get(pr, "?")
	if state == "game" and pid_of.has(pr):
		var pid: int = pid_of[pr]
		pid_of.erase(pr)
		if game.running and not game.players[pid].left:
			# Verbindung weg: REJOIN_SECS Zeit zurückzukommen, sonst scheidet er aus
			away[pid] = server.rejoin_secs
			game.player_away(pid, server.rejoin_secs)
			game.message.emit(-1, "%s hat die Verbindung verloren – %d s bis zum Ausscheiden" % [nm, int(server.rejoin_secs)])
		if pid_of.is_empty() and away.is_empty():
			_back_to_lobby()   # niemand mehr im Spiel
	if state == "lobby":
		for k in range(slots.size() - 1, -1, -1):
			if slots[k]["peer"] == pr:
				slots.remove_at(k)
		_broadcast(["chat", {"name": "", "text": "%s hat den Raum verlassen" % nm, "color": Color.GRAY}])
	if admin == pr:
		admin = members.keys()[0] if not members.is_empty() else 0
	_broadcast_lobby()


func is_empty() -> bool:
	return members.is_empty() and away.is_empty()


## Spieler kommt nach Verbindungsabbruch mit seinem Schlüssel zurück ins laufende Spiel
func rejoin(pr: int, token: String) -> bool:
	if state != "game" or game == null or not game.running or not tokens.has(token):
		return false
	var pid: int = tokens[token]
	if game.players[pid].left:
		return false
	# alte Verbindung desselben Spielers, die der Server noch nicht als getrennt erkannt hat
	for old in pid_of.keys():
		if pid_of[old] == pid:
			pid_of.erase(old)
			members.erase(old)
			server.drop_peer(old)
	members[pr] = true
	_snaps.erase(pr)
	_open.erase(pr)
	pid_of[pr] = pid
	away.erase(pid)
	game.player_away(pid, 0.0)
	if pid < slots.size():
		slots[pid]["peer"] = pr
	if not members.has(admin):
		admin = pr
	_broadcast_lobby()
	server._send(pr, ["start", {"cfg": cfg, "pid": pid, "token": token, "rejoin": true}])
	_grid_t = NetProto.GRID_INTERVAL   # nächster Snapshot mit ganzem Spielfeld
	game.message.emit(-1, "%s ist wieder da" % server.names.get(pr, "?"))
	print("[Server] Raum „%s“: %s wieder im Spiel" % [room_name, server.names.get(pr, "?")])
	return true


func _update_away(delta: float) -> void:
	for pid in away.keys():
		away[pid] -= delta
		game.players[pid].away_t = maxf(away[pid], 0.01)
		if away[pid] <= 0.0:
			away.erase(pid)
			for tk in tokens.keys():
				if tokens[tk] == pid:
					tokens.erase(tk)
			game.player_left(pid, "ist nicht zurückgekommen und scheidet aus")
	if pid_of.is_empty() and away.is_empty() and state == "game":
		_back_to_lobby()
		if is_empty():
			server.close_room(self)


func close() -> void:
	if game != null:
		game.queue_free()
		game = null


func _process(delta: float) -> void:
	if state != "game" or game == null:
		return
	if not away.is_empty():
		_update_away(delta)
		if state != "game":
			return
	_events.append_array(game.events)
	game.events.clear()
	_snap_t += delta
	_grid_t += delta
	if _snap_t >= NetProto.SNAP_INTERVAL:
		_snap_t = 0.0
		var with_grid := _grid_t >= NetProto.GRID_INTERVAL
		if with_grid:
			_grid_t = 0.0
		for pr in pid_of.keys():
			if _open.get(pr, 0) < NetProto.MAX_OPEN_SNAPS:   # sonst kommt er nicht nach: später wieder
				_send_snap(pr, with_grid or _grid_due.has(pr), _events)
				_grid_due.erase(pr)
			elif with_grid:
				_grid_due[pr] = true
		_events.clear()
	if _over_t >= 0.0:
		_over_t -= delta
		if _over_t < 0.0:
			_back_to_lobby()


# ---------------------------------------------------------------- Senden

func _send_snap(pr: int, with_grid: bool, events: Array) -> void:
	if not _snaps.has(pr):
		_snaps[pr] = NetProto.new_snap()
	_open[pr] = _open.get(pr, 0) + 1
	# zuverlässig auf eigenem Kanal: ein Stand baut auf dem vorigen auf
	server._send(pr, ["snap", NetProto.make_snapshot(_snaps[pr], game, pid_of[pr], with_grid, events)],
		MultiplayerPeer.TRANSFER_MODE_RELIABLE, 1)


func _forget_snaps() -> void:
	_snaps.clear()
	_open.clear()
	_grid_due.clear()


func _broadcast(msg: Array) -> void:
	for pr in members.keys():
		server._send(pr, msg)


func _broadcast_lobby() -> void:
	_broadcast(["lobby", {"slots": slots, "settings": settings, "admin": admin, "name": room_name,
		"state": state, "room": id, "locked": password != ""}])
	server.rooms_dirty = true


# ---------------------------------------------------------------- Nachrichten

func handle(from: int, type: String, d) -> void:
	match type:
		"chat":
			var text := String(d).strip_edges().left(200)
			if text != "":
				var col := Color.WHITE
				var s := _slot_of(from)
				if not s.is_empty():
					col = Defs.COLORS[s["color"]]
				_broadcast(["chat", {"name": server.names[from], "text": text, "color": col}])
		"leave_game":
			# Spieler geht zurück in die Lobby, bleibt aber verbunden: scheidet aus
			if state == "game" and pid_of.has(from):
				var pid: int = pid_of[from]
				pid_of.erase(from)
				for tk in tokens.keys():
					if tokens[tk] == pid:
						tokens.erase(tk)
				game.player_left(pid)
				if pid_of.is_empty() and away.is_empty():
					_back_to_lobby()
		"ack":
			_open[from] = maxi(_open.get(from, 0) - 1, 0)
		"resync":
			if _snaps.has(from):
				_snaps[from].reset()
		"cmd":
			if state == "game" and pid_of.has(from) and d is Dictionary:
				var c: Dictionary = d
				c["player"] = pid_of[from]   # nie dem Client glauben, wer er ist
				game.submit_command(c)
		_:
			if state == "lobby" and d is Dictionary:
				_lobby_cmd(from, type, d)


func _lobby_cmd(from: int, type: String, d: Dictionary) -> void:
	var is_admin := from == admin
	match type:
		"set":
			# eigener Platz oder (nur Spielleiter) ein KI-Platz
			var k := int(d.get("slot", -1))
			if k < 0 or k >= slots.size():
				return
			var s: Dictionary = slots[k]
			if not (s["peer"] == from or (s["ai"] and is_admin)):
				return
			if d.has("color"):
				var c := clampi(int(d["color"]), 0, Defs.COLORS.size() - 1)
				if not _color_used(c, k):
					s["color"] = c
			if d.has("faction"):
				s["faction"] = clampi(int(d["faction"]), 0, Defs.FACTIONS.size() - 1)
			if d.has("team"):
				s["team"] = clampi(int(d["team"]), 0, 4)
			if d.has("diff"):
				s["diff"] = clampi(int(d["diff"]), 0, 2)
			if s["peer"] == from:
				s["ready"] = false   # Änderung: erneut bestätigen
		"ready":
			var s := _slot_of(from)
			if not s.is_empty():
				s["ready"] = bool(d.get("v", true))
		"add_ai":
			if is_admin and slots.size() < NetProto.MAX_PLAYERS:
				slots.append({"peer": 0, "name": "KI %d" % (slots.size() + 1), "color": _free_color(),
					"faction": 1, "team": 0, "ready": true, "ai": true, "diff": 1})
		"remove":
			var k := int(d.get("slot", -1))
			if is_admin and k >= 0 and k < slots.size() and slots[k]["ai"]:
				slots.remove_at(k)
		"settings":
			if is_admin:
				settings["size"] = clampi(int(d.get("size", settings["size"])), 0, NetProto.SIZES.size() - 1)
				settings["shape"] = clampi(int(d.get("shape", settings["shape"])), 0, NetProto.SHAPE_NAMES.size() - 1)
				settings["win"] = clampi(int(d.get("win", settings["win"])), 0, NetProto.WINS.size() - 1)
				for s in slots:
					if not s["ai"]:
						s["ready"] = false
		"start":
			if is_admin:
				var why := _start_problem(from)
				if why != "":
					server._send(from, ["chat", {"name": "", "text": why, "color": Color(1, 0.5, 0.4)}])
					return
				_start_game()
				return
	_broadcast_lobby()


func _slot_of(pr: int) -> Dictionary:
	for s in slots:
		if s["peer"] == pr:
			return s
	return {}


func _color_used(c: int, except: int) -> bool:
	for k in slots.size():
		if k != except and slots[k]["color"] == c:
			return true
	return false


func _free_color() -> int:
	for c in Defs.COLORS.size():
		if not _color_used(c, -1):
			return c
	return 0


func _game_team(k: int) -> int:
	return NetProto.game_team(slots[k]["team"], k)


func _start_problem(from: int) -> String:
	if slots.size() < 2:
		return "Mindestens 2 Spieler (oder KI) nötig"
	var teams := {}
	for k in slots.size():
		teams[_game_team(k)] = true
		var s: Dictionary = slots[k]
		if not s["ai"] and not s["ready"] and s["peer"] != from:
			return "%s ist noch nicht bereit" % s["name"]
	if teams.size() < 2:
		return "Alle im selben Team – es braucht mindestens zwei Teams"
	return ""


# ---------------------------------------------------------------- Spiel

func _start_game() -> void:
	var players: Array = []
	pid_of.clear()
	for k in slots.size():
		var s: Dictionary = slots[k]
		players.append({"name": s["name"], "color": Defs.COLORS[s["color"]], "faction": s["faction"],
			"ai": s["ai"], "difficulty": s["diff"], "team": _game_team(k)})
		if not s["ai"]:
			pid_of[s["peer"]] = k
	cfg = NetProto.map_cfg(settings["size"], settings["shape"], slots.size())
	cfg.merge({"seed": randi(), "win": NetProto.WINS[settings["win"]], "players": players})
	game = GameState.new()
	add_child(game)
	game.setup(cfg)
	game.message.connect(_on_game_message)
	game.announce.connect(_on_game_announce)
	game.game_over.connect(_on_game_over)
	state = "game"
	_over_t = -1.0
	_events.clear()
	_forget_snaps()
	_snap_t = NetProto.SNAP_INTERVAL
	_grid_t = NetProto.GRID_INTERVAL
	tokens.clear()
	away.clear()
	var crypto := Crypto.new()
	for pr in pid_of.keys():
		var tk := crypto.generate_random_bytes(12).hex_encode()
		tokens[tk] = pid_of[pr]
		server._send(pr, ["start", {"cfg": cfg, "pid": pid_of[pr], "token": tk}])
	server.rooms_dirty = true
	print("[Server] Raum „%s“: Spiel gestartet, %d Spieler, Karte %dx%d" % [room_name, players.size(), cfg["w"], cfg["h"]])


func _peers_for(player_id: int) -> Array:
	if player_id == -1:
		return pid_of.keys()
	var out: Array = []
	for pr in pid_of.keys():
		if pid_of[pr] == player_id:
			out.append(pr)
	return out


func _on_game_message(player_id: int, text: String) -> void:
	for pr in _peers_for(player_id):
		server._send(pr, ["msg", {"p": player_id, "text": text}])


func _on_game_announce(player_id: int, key: String, hx: int) -> void:
	for pr in _peers_for(player_id):
		server._send(pr, ["ann", {"p": player_id, "key": key, "h": hx}])


func _on_game_over(team: int) -> void:
	# letzten Stand und Statistik schicken, dann Ergebnis; nach kurzer Zeit zurück in die Lobby
	tokens.clear()
	away.clear()
	var stats := game.stats_data()
	for pr in pid_of.keys():
		_send_snap(pr, true, [])
		# derselbe Kanal, damit es nach dem letzten Stand ankommt
		server._send(pr, ["over", {"team": team, "stats": stats}], MultiplayerPeer.TRANSFER_MODE_RELIABLE, 1)
	print("[Server] Raum „%s“: Spielende, Siegerteam %d" % [room_name, team])
	_over_t = 1.0


func _back_to_lobby() -> void:
	state = "lobby"
	_over_t = -1.0
	if game != null:
		game.queue_free()
		game = null
	pid_of.clear()
	_forget_snaps()
	tokens.clear()
	away.clear()
	for k in range(slots.size() - 1, -1, -1):
		var s: Dictionary = slots[k]
		if not s["ai"] and not members.has(s["peer"]):
			slots.remove_at(k)
		elif not s["ai"]:
			s["ready"] = false
	if not members.has(admin):
		admin = members.keys()[0] if not members.is_empty() else 0
	_broadcast_lobby()
