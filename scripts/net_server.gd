class_name NetServer
extends Node
## Spielserver: Lobby (Plätze, Teams, Bereit, Chat) und autoritative Simulation.
## Läuft als eigener Prozess ohne Grafik (godot --headless -- --server) oder,
## beim LAN-Spiel, im Spiel des Gastgebers. Spieler sind immer Clients.

var server_name := "HexCommand"
var port := NetProto.PORT
var peer: ENetMultiplayerPeer
var udp: PacketPeerUDP
var state := "lobby"            # "lobby" oder "game"
## Plätze: {peer, name, color, faction, team, ready, ai, diff}; peer 0 = KI
var slots: Array = []
var settings := {"size": 1, "win": 2}
var admin := 0                  # Peer, der Einstellungen ändern und starten darf
var game: GameState
var pid_of := {}                # Peer -> Spieler-ID im laufenden Spiel
var names := {}                 # Peer -> Name (nach "hello")
var _snap_t := 0.0
var _grid_t := 0.0
var _events: Array = []
var _over_t := -1.0


func start(p: int = NetProto.PORT, name_: String = "HexCommand") -> Error:
	port = p
	server_name = name_
	peer = ENetMultiplayerPeer.new()
	var err := peer.create_server(port, 16)
	if err != OK:
		return err
	peer.host.compress(ENetConnection.COMPRESS_ZSTD)
	peer.peer_connected.connect(_on_connected)
	peer.peer_disconnected.connect(_on_disconnected)
	udp = PacketPeerUDP.new()
	if udp.bind(NetProto.DISCOVERY_PORT) != OK:
		udp = null   # zweiter Server auf demselben Rechner: dann ohne LAN-Suche
	print("[Server] %s läuft auf Port %d, Version %s" % [server_name, port, NetProto.build_id()])
	return OK


func stop() -> void:
	if peer != null:
		peer.close()
		peer = null
	if udp != null:
		udp.close()
		udp = null
	if game != null:
		game.queue_free()
		game = null


func _process(delta: float) -> void:
	if peer == null:
		return
	peer.poll()
	while peer.get_available_packet_count() > 0:
		var from := peer.get_packet_peer()
		var msg := NetProto.decode(peer.get_packet())
		if not msg.is_empty():
			_handle(from, msg[0], msg[1])
	_discovery()
	if state == "game" and game != null:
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
				var snap := NetProto.make_snapshot(game, pid_of[pr], with_grid, _events)
				# zuverlässig auf eigenem Kanal: Snapshots sind größer als ein UDP-Paket
				_send(pr, ["snap", snap], MultiplayerPeer.TRANSFER_MODE_RELIABLE, 1)
			_events.clear()
		if _over_t >= 0.0:
			_over_t -= delta
			if _over_t < 0.0:
				_back_to_lobby()


# ---------------------------------------------------------------- Senden

func _send(to: int, msg: Array, mode := MultiplayerPeer.TRANSFER_MODE_RELIABLE, channel := 0) -> void:
	peer.set_target_peer(to)
	peer.set_transfer_mode(mode)
	peer.set_transfer_channel(channel)
	peer.put_packet(NetProto.encode(msg))


func _broadcast(msg: Array) -> void:
	for pr in names.keys():
		_send(pr, msg)


func _lobby_msg() -> Array:
	return ["lobby", {"slots": slots, "settings": settings, "admin": admin, "name": server_name, "state": state}]


func _broadcast_lobby() -> void:
	_broadcast(_lobby_msg())


# ---------------------------------------------------------------- Verbindungen

func _on_connected(id: int) -> void:
	print("[Server] Verbindung von Peer %d" % id)


func _on_disconnected(id: int) -> void:
	var nm: String = names.get(id, "?")
	names.erase(id)
	print("[Server] %s (Peer %d) getrennt" % [nm, id])
	if state == "game" and pid_of.has(id):
		var pid: int = pid_of[id]
		pid_of.erase(id)
		game.player_left(pid)
		if pid_of.is_empty():
			_back_to_lobby()   # niemand mehr da
			return
	for k in range(slots.size() - 1, -1, -1):
		if slots[k]["peer"] == id and state == "lobby":
			slots.remove_at(k)
	if admin == id:
		admin = names.keys()[0] if not names.is_empty() else 0
	if state == "lobby":
		_broadcast(["chat", {"name": "", "text": "%s hat die Lobby verlassen" % nm, "color": Color.GRAY}])
	_broadcast_lobby()


func _kick(id: int, reason: String) -> void:
	_send(id, ["error", reason])
	peer.get_peer(id).peer_disconnect_later()


# ---------------------------------------------------------------- Nachrichten

func _handle(from: int, type: String, d) -> void:
	if type == "hello":
		_on_hello(from, d)
		return
	if not names.has(from):
		return
	match type:
		"chat":
			var text := String(d).strip_edges().left(200)
			if text != "":
				var col := Color.WHITE
				var s := _slot_of(from)
				if not s.is_empty():
					col = Defs.COLORS[s["color"]]
				_broadcast(["chat", {"name": names[from], "text": text, "color": col}])
		"leave_game":
			# Spieler geht zurück in die Lobby, bleibt aber verbunden: scheidet aus
			if state == "game" and pid_of.has(from):
				var pid: int = pid_of[from]
				pid_of.erase(from)
				game.player_left(pid)
				if pid_of.is_empty():
					_back_to_lobby()
		"cmd":
			if state == "game" and pid_of.has(from) and d is Dictionary:
				var c: Dictionary = d
				c["player"] = pid_of[from]   # nie dem Client glauben, wer er ist
				game.submit_command(c)
		_:
			if state == "lobby" and d is Dictionary:
				_lobby_cmd(from, type, d)


func _on_hello(from: int, d) -> void:
	var theirs := "alt"
	if d is Dictionary:
		theirs = String(d.get("build", "alt"))
	if not (d is Dictionary) or int(d.get("version", 0)) != NetProto.VERSION or theirs != NetProto.build_id():
		_kick(from, "Andere Spielversion: du hast „%s“, der Server „%s“.\nNeue Version laden: %s" % [theirs, NetProto.build_id(), NetProto.DOWNLOAD_URL])
		return
	if state != "lobby":
		_kick(from, "Das Spiel läuft bereits")
		return
	if slots.size() >= NetProto.MAX_PLAYERS:
		_kick(from, "Die Lobby ist voll")
		return
	var nm := String(d.get("name", "Spieler")).strip_edges().left(16)
	if nm == "":
		nm = "Spieler"
	names[from] = nm
	slots.append({"peer": from, "name": nm, "color": _free_color(), "faction": 0, "team": 0,
		"ready": false, "ai": false, "diff": 1})
	if admin == 0 or not names.has(admin):
		admin = from
	_send(from, ["welcome", {"id": from}])
	_broadcast(["chat", {"name": "", "text": "%s ist beigetreten" % nm, "color": Color.GRAY}])
	_broadcast_lobby()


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
				settings["win"] = clampi(int(d.get("win", settings["win"])), 0, NetProto.WINS.size() - 1)
				for s in slots:
					if not s["ai"]:
						s["ready"] = false
		"start":
			if is_admin:
				var why := _start_problem(from)
				if why != "":
					_send(from, ["chat", {"name": "", "text": why, "color": Color(1, 0.5, 0.4)}])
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
	var t: int = slots[k]["team"]
	return t - 1 if t > 0 else 10 + k   # „allein“: eigenes Team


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
	var sz: Vector2i = NetProto.SIZES[settings["size"]]
	var players: Array = []
	pid_of.clear()
	for k in slots.size():
		var s: Dictionary = slots[k]
		players.append({"name": s["name"], "color": Defs.COLORS[s["color"]], "faction": s["faction"],
			"ai": s["ai"], "difficulty": s["diff"], "team": _game_team(k)})
		if not s["ai"]:
			pid_of[s["peer"]] = k
	var cfg := {"w": sz.x, "h": sz.y, "seed": randi(), "win": NetProto.WINS[settings["win"]], "players": players}
	game = GameState.new()
	add_child(game)
	game.setup(cfg)
	game.message.connect(_on_game_message)
	game.announce.connect(_on_game_announce)
	game.game_over.connect(_on_game_over)
	state = "game"
	_over_t = -1.0
	_events.clear()
	_snap_t = NetProto.SNAP_INTERVAL
	_grid_t = NetProto.GRID_INTERVAL
	for pr in pid_of.keys():
		_send(pr, ["start", {"cfg": cfg, "pid": pid_of[pr]}])
	print("[Server] Spiel gestartet: %d Spieler, Karte %dx%d" % [players.size(), sz.x, sz.y])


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
		_send(pr, ["msg", {"p": player_id, "text": text}])


func _on_game_announce(player_id: int, key: String, hx: int) -> void:
	for pr in _peers_for(player_id):
		_send(pr, ["ann", {"p": player_id, "key": key, "h": hx}])


func _on_game_over(team: int) -> void:
	# letzten Stand schicken, dann Ergebnis; nach kurzer Zeit zurück in die Lobby
	for pr in pid_of.keys():
		_send(pr, ["snap", NetProto.make_snapshot(game, pid_of[pr], true, [])])
		_send(pr, ["over", {"team": team}])
	print("[Server] Spielende, Siegerteam %d" % team)
	_over_t = 1.0


func _back_to_lobby() -> void:
	state = "lobby"
	_over_t = -1.0
	if game != null:
		game.queue_free()
		game = null
	pid_of.clear()
	for k in range(slots.size() - 1, -1, -1):
		var s: Dictionary = slots[k]
		if not s["ai"] and not names.has(s["peer"]):
			slots.remove_at(k)
		elif not s["ai"]:
			s["ready"] = false
	if not names.has(admin):
		admin = names.keys()[0] if not names.is_empty() else 0
	_broadcast_lobby()


# ---------------------------------------------------------------- LAN-Suche

func _discovery() -> void:
	if udp == null:
		return
	while udp.get_available_packet_count() > 0:
		var pkt := udp.get_packet()
		var ip := udp.get_packet_ip()
		var pport := udp.get_packet_port()
		if pkt.get_string_from_utf8() != NetProto.DISCOVERY_ASK:
			continue
		udp.set_dest_address(ip, pport)
		udp.put_packet(var_to_bytes({"name": server_name, "port": port, "players": slots.size(),
			"max": NetProto.MAX_PLAYERS, "state": state, "version": NetProto.VERSION, "build": NetProto.build_id()}))
