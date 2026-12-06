extends SceneTree
## Netzwerk-Test in einem Prozess: Server + zwei Clients über Loopback.
## Lobby (KI dazu, Teams, Bereit, Chat), Start, Snapshots, Befehl, Spieler verlässt das Spiel.
## Aufruf: godot --headless --path . --script res://tools/net_test.gd

var server: NetServer
var a: NetClient
var b: NetClient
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
	root.add_child(server)
	print("Server: ", error_string(server.start(7790, "Testserver")))
	a = _client("Anna")
	b = _client("Ben")
	var ok := await _wait_until(func(): return a.my_id != 0 and b.my_id != 0 and a.lobby.get("slots", []).size() == 2, 5.0)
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
	print("  Server-Einheiten: %d, Anna sieht: %d, Ben sieht: %d" % [server.game.ents.size(), a.game.ents.size(), b.game.ents.size()])
	print("  Teams: ", server.game.players.map(func(p): return "%s=%d" % [p.pname, p.team]))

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
	var srv_u: Entity = server.game.ents.get(mine[0])
	var cli_u: Entity = a.game.ents.get(mine[0])
	print("  Einheit auf Server bei Feld %d (Ziel %d, Start %d), Client sieht Feld %d, Abstand Pos %.2f" % [srv_u.hex, tgt, start_hex, cli_u.hex, srv_u.pos.distance_to(cli_u.pos)])
	print("  Bauauftrag beim Client sichtbar: ", a.game.players[a.pid].queues["bld"]["item"], " ", int(a.game.players[a.pid].queues["bld"]["progress"]))
	print("  Geld Server %d / Client %d, Felder Server %d / Client %d" % [int(server.game.players[a.pid].credits), int(a.game.players[a.pid].credits), server.game.players[a.pid].tiles, a.game.players[a.pid].tiles])
	var vis_ok := true
	for e in b.game.ents.values():
		if not server.game.is_visible_to(server.game.ents[e.id], b.pid):
			vis_ok = false
	print("  Ben sieht nur, was sein Team sieht: ", vis_ok)

	# Ben verlässt das Spiel -> scheidet aus; Team 1 gewinnt (nur noch ein Team übrig)
	var msgs: Array = []
	a.game.message.connect(func(_p, t): msgs.append(t))
	var won := [-2]
	a.game_ended.connect(func(t): won[0] = t)
	b.close()
	ok = await _wait_until(func(): return won[0] != -2, 6.0)
	print("  Nach Bens Abgang: Spielende=%s, Siegerteam=%d, Annas Team=%d, Meldungen=%s" % [ok, won[0], a.game.players[a.pid].team, msgs])
	ok = await _wait_until(func(): return server.state == "lobby", 4.0)
	print("  Server zurück in Lobby: ", ok, "  Plätze: ", a.lobby["slots"].map(func(s): return s["name"]))
	print("Chat: ", log_chat)
	server.stop()
	a.close()
	quit()
