extends SceneTree
## Netzwerk-Test in einem Prozess: Server + zwei Clients über Loopback.
## Räume (Passwort, zweiter Raum spielt parallel), Lobby (KI dazu, Teams, Bereit, Chat),
## Start, Snapshots, Befehl, Spieler verlässt das Spiel, Statistik am Ende.
## Aufruf: godot --headless --path . --script res://tools/net_test.gd

var server: NetServer
var a: NetClient
var b: NetClient
var c3: NetClient
var room: NetRoom
var log_chat: Array = []


func _initialize() -> void:
	_run()


func _wait(sec: float) -> void:
	var t := Time.get_ticks_msec() + int(sec * 1000.0)
	while Time.get_ticks_msec() < t:
		await process_frame


func _wait_until(cond: Callable, sec: float) -> bool:
	var t := Time.get_ticks_msec() + int(sec * 1000.0)
	while Time.get_ticks_msec() < t:
		if cond.call():
			return true
		await process_frame
	return false


func _client(nm: String) -> NetClient:
	var c := NetClient.new()
	root.add_child(c)
	c.chat_received.connect(func(n, t, _c): log_chat.append("%s→%s: %s" % [nm, n, t]))
	c.game_started.connect(func(cfg: Dictionary, pid: int):
		var g := GameState.new()
		g.remote = true
		g.cmd_sink = c.send_cmd
		root.add_child(g)
		g.setup(cfg)
		c.game = g)
	c.connect_to("127.0.0.1", 7790, nm)
	return c


func _run() -> void:
	server = NetServer.new()
	server.rejoin_secs = 1.0   # Ben kommt nicht zurück: nach 1 s scheidet er aus
	root.add_child(server)
	print("Server: ", error_string(server.start(7790, "Testserver")))
	a = _client("Anna")
	b = _client("Ben")
	var ok := await _wait_until(func(): return a.my_id != 0 and b.my_id != 0, 5.0)
	print("Beide verbunden, in keinem Raum: ", ok, " ", not a.in_room(), " Raumliste: ", a.rooms.size())
	# Anna eröffnet einen Raum mit Passwort, Ben braucht zwei Versuche
	a.create_room("Testraum", "geheim")
	await _wait_until(func(): return a.in_room() and b.rooms.size() == 1, 3.0)
	print("  Ben sieht Raum: ", b.rooms.map(func(r): return "%s gesperrt=%s" % [r["name"], r["locked"]]))
	var notes: Array = []
	b.notice.connect(func(t): notes.append(t))
	b.join_room(int(b.rooms[0]["id"]), "falsch")
	await _wait(0.3)
	b.join_room(int(b.rooms[0]["id"]), "geheim")
	ok = await _wait_until(func(): return a.lobby.get("slots", []).size() == 2 and b.in_room(), 3.0)
	print("  Falsches Passwort: ", notes, "  danach drin: ", ok)
	room = server.rooms[int(a.lobby["room"])]
	# Carl eröffnet parallel einen zweiten Raum und spielt gegen die KI
	c3 = _client("Carl")
	await _wait_until(func(): return c3.my_id != 0, 3.0)
	c3.create_room("", "")
	await _wait_until(func(): return c3.in_room(), 3.0)
	c3.send("add_ai")
	c3.send("start")
	print("Beide verbunden: ", ok, "  Admin ist Anna: ", a.is_admin(), "  Ben Admin: ", b.is_admin())

	# Lobby: Anna fügt KI hinzu, Teams: Anna+KI = Team 1, Ben = Team 2
	a.send("add_ai")
	await _wait(0.2)
	a.send("set", {"slot": a.my_slot(), "team": 1, "color": 3})
	a.send("set", {"slot": 2, "team": 1, "diff": 0})
	b.send("set", {"slot": b.my_slot(), "team": 2, "color": 3})   # Farbe belegt -> bleibt
	b.send("chat", "Hallo zusammen")
	a.send("start")   # Ben nicht bereit -> Hinweis
	await _wait(0.3)
	b.send("ready", {"v": true})
	await _wait(0.2)
	var slots: Array = a.lobby["slots"]
	for s in slots:
		print("  Platz: %s  Farbe=%d  Team=%d  KI=%s  bereit=%s" % [s["name"], s["color"], s["team"], s["ai"], s["ready"]])
	a.send("settings", {"size": 0, "win": 2})
	await _wait(0.2)
	b.send("ready", {"v": true})   # Einstellungen geändert -> erneut bereit
	await _wait(0.2)
	a.send("start")
	ok = await _wait_until(func(): return a.game != null and b.game != null and a.game.ents.size() > 0 and b.game.ents.size() > 0, 5.0)
	print("Spiel läuft bei beiden: ", ok)
	if not ok:
		quit(1)
		return
	print("  Server-Einheiten: %d, Anna sieht: %d, Ben sieht: %d" % [room.game.ents.size(), a.game.ents.size(), b.game.ents.size()])
	print("  Teams: ", room.game.players.map(func(p): return "%s=%d" % [p.pname, p.team]))

	# Befehl über das Netz: Anna schickt ihre Einheiten 4 Felder weiter
	var mine: Array = []
	for e in a.game.ents.values():
		if e.owner_id == a.pid and e.kind == "unit":
			mine.append(e.id)
	var start_hex: int = a.game.ents[mine[0]].hex
	var tgt := start_hex
	for k in 4:
		for nb in a.game.grid.nbs[tgt]:
			if a.game.grid.walkable(nb) and a.game.grid.dist(nb, start_hex) > a.game.grid.dist(tgt, start_hex):
				tgt = nb
				break
	a.game.submit_command({"type": "move", "player": a.pid, "units": mine, "hex": tgt})
	a.game.submit_command({"type": "queue", "player": a.pid, "item": "kaserne"})
	await _wait(6.0)
	var srv_u: Entity = room.game.ents.get(mine[0])
	var cli_u: Entity = a.game.ents.get(mine[0])
	print("  Einheit auf Server bei Feld %d (Ziel %d, Start %d), Client sieht Feld %d, Abstand Pos %.2f" % [srv_u.hex, tgt, start_hex, cli_u.hex, srv_u.pos.distance_to(cli_u.pos)])
	print("  Bauauftrag beim Client sichtbar: ", a.game.players[a.pid].queues["bld"]["item"], " ", int(a.game.players[a.pid].queues["bld"]["progress"]))
	print("  Geld Server %d / Client %d, Felder Server %d / Client %d" % [int(room.game.players[a.pid].credits), int(a.game.players[a.pid].credits), room.game.players[a.pid].tiles, a.game.players[a.pid].tiles])
	var vis_ok := true
	for e in b.game.ents.values():
		if not room.game.is_visible_to(room.game.ents[e.id], b.pid):
			vis_ok = false
	print("  Ben sieht nur, was sein Team sieht: ", vis_ok)

	# Bens Verbindung bricht ab -> nach der Rückkehrzeit scheidet er aus; Team 1 gewinnt
	var msgs: Array = []
	a.game.message.connect(func(_p, t): msgs.append(t))
	var won := [-2]
	a.game_ended.connect(func(t): won[0] = t)
	b.close()
	ok = await _wait_until(func(): return won[0] != -2, 6.0)
	print("  Nach Bens Abgang: Spielende=%s, Siegerteam=%d, Annas Team=%d, Meldungen=%s" % [ok, won[0], a.game.players[a.pid].team, msgs])
	ok = await _wait_until(func(): return room.state == "lobby", 4.0)
	print("  Server zurück in Lobby: ", ok, "  Plätze: ", a.lobby["slots"].map(func(s): return s["name"]))
	var st: Array = a.game.players.map(func(p): return "%s: %s" % [p.pname, p.stats])
	print("  Statistik bei Anna: ", st, "  Verlaufspunkte: ", a.game.history.size())
	var r2: NetRoom = server.room_of.get(c3.my_id)
	print("  Zweiter Raum „%s“ spielt weiter: %s, Zeit %.1f s" % [r2.room_name, r2.state == "game" and r2.game.running, r2.game.time if r2.game else -1.0])
	print("  Räume: ", server.rooms.values().map(func(r): return "%s (%s, %d Spieler)" % [r.room_name, r.state, r.members.size()]))
	a.leave_room()
	ok = await _wait_until(func(): return not a.in_room(), 3.0)
	print("  Anna verlässt Raum -> Raum geschlossen: ", ok and server.rooms.size() == 1)
	print("Chat: ", log_chat)
	server.stop()
	a.close()
	quit()
