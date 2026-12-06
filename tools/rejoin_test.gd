extends SceneTree
## Wiedereinstieg: Ben verliert die Verbindung, kommt mit seinem Schlüssel zurück, verliert sie
## erneut und kommt nicht rechtzeitig wieder (scheidet aus: Einheiten/Gebäude weg, Felder bleiben).
## Anna verlässt danach freiwillig (sofort weg). Aufruf: godot --headless --path . --script res://tools/rejoin_test.gd

var server: NetServer
var fails := 0


func _initialize() -> void:
	_run()


func _wait_until(cond: Callable, sec: float) -> bool:
	var t := Time.get_ticks_msec() + int(sec * 1000.0)
	while Time.get_ticks_msec() < t:
		if cond.call():
			return true
		await process_frame
	return false


func _check(what: String, ok: bool) -> void:
	print("  %s %s" % ["OK    " if ok else "FEHLER", what])
	if not ok:
		fails += 1


func _client(nm: String, tk := "") -> NetClient:
	var c := NetClient.new()
	root.add_child(c)
	c.game_started.connect(func(cfg: Dictionary, _pid: int):
		if c.game != null:
			c.game.queue_free()
		var g := GameState.new()
		g.remote = true
		g.cmd_sink = c.send_cmd
		root.add_child(g)
		g.setup(cfg)
		c.game = g)
	c.token = tk
	c.connect_to("127.0.0.1", 7794, nm)
	return c


func _owned(g: GameState, pid: int) -> int:
	var n := 0
	for e in g.ents.values():
		if e.owner_id == pid:
			n += 1
	return n


func _run() -> void:
	server = NetServer.new()
	server.rejoin_secs = 3.0
	root.add_child(server)
	server.start(7794, "Rejoin-Test")
	var a := _client("Anna")
	var b := _client("Ben")
	await _wait_until(func(): return a.my_id != 0 and b.my_id != 0, 5.0)
	a.create_room("Raum", "")
	await _wait_until(func(): return a.in_room() and b.rooms.size() == 1, 3.0)
	b.join_room(int(b.rooms[0]["id"]), "")
	await _wait_until(func(): return a.lobby.get("slots", []).size() == 2, 3.0)
	a.send("add_ai")
	a.send("set", {"slot": 0, "team": 1})
	a.send("set", {"slot": 2, "team": 3})
	b.send("set", {"slot": 1, "team": 2})
	b.send("ready", {"v": true})
	await _wait_until(func(): return a.lobby["slots"].size() == 3 and a.lobby["slots"][1]["ready"], 3.0)
	a.send("start")
	await _wait_until(func(): return b.game != null and b.game.ents.size() > 0, 5.0)
	var room: NetRoom = server.room_of[a.my_id]
	var g := room.game
	var bpid := b.pid
	_check("Spiel läuft, Ben hat einen Schlüssel", g != null and b.token != "")
	await _wait_until(func(): return g.time > 2.0, 5.0)

	print("1) Ben verliert die Verbindung")
	var msgs: Array = []
	a.game.message.connect(func(_p, t): msgs.append(t))
	var tk := b.token
	var b_ents := _owned(g, bpid)
	b.close()
	await _wait_until(func(): return room.away.has(bpid), 3.0)
	_check("Ben ist abwesend, Einheiten bleiben (%d)" % _owned(g, bpid), room.away.has(bpid) and _owned(g, bpid) == b_ents)
	await _wait_until(func(): return a.game.players[bpid].away_t > 0.0, 2.0)
	_check("Anna sieht den Countdown (%.1f s)" % a.game.players[bpid].away_t, a.game.players[bpid].away_t > 0.0)

	print("2) Ben kommt mit seinem Schlüssel zurück")
	var b2 := _client("Ben", tk)
	var back := await _wait_until(func(): return b2.game != null and b2.game.ents.size() > 0 and b2.pid == bpid, 5.0)
	_check("Ben ist wieder im Spiel als Spieler %d" % b2.pid, back)
	_check("nicht mehr abwesend", not room.away.has(bpid) and g.players[bpid].away_t == 0.0)
	await _wait_until(func(): return b2.game.players[bpid].tiles > 0, 3.0)
	_check("Ben sieht seine Felder (%d)" % b2.game.players[bpid].tiles, b2.game.players[bpid].tiles > 0)

	print("3) Ben verliert die Verbindung und kommt nicht wieder")
	await _wait_until(func(): return false, 0.5)
	var tiles_before: int = g.players[bpid].tiles
	b2.close()
	var gone := await _wait_until(func(): return g.players[bpid].left, 6.0)
	await _wait_until(func(): return false, 0.6)
	_check("Ben scheidet nach Ablauf aus", gone)
	_check("Einheiten und Gebäude weg", _owned(g, bpid) == 0)
	_check("Felder bleiben (%d vorher, %d jetzt)" % [tiles_before, g.players[bpid].tiles], g.players[bpid].tiles > 0)
	_check("Spiel läuft weiter (3 Teams)", g.running and room.state == "game")

	print("4) Ben versucht es zu spät")
	var notes: Array = []
	var b3 := _client("Ben", tk)
	b3.notice.connect(func(t): notes.append(t))
	await _wait_until(func(): return not notes.is_empty(), 3.0)
	_check("Hinweis: %s" % str(notes), not notes.is_empty() and not b3.in_room())
	_check("Schlüssel gelöscht", b3.token == "")

	print("5) Anna verlässt freiwillig")
	var apid := a.pid
	a.send("leave_game")
	await _wait_until(func(): return room.game == null or room.game.players[apid].left, 3.0)
	_check("Anna sofort ausgeschieden, nichts mehr von ihr da", room.game == null or _owned(room.game, apid) == 0)

	print("6) Schlüssel überlebt Neustart des Spiels (Einstellungsdatei)")
	NetClient.save_rejoin("1.2.3.4:2612", "abc")
	_check("gespeichert und geladen", NetClient.load_rejoin("1.2.3.4:2612") == "abc" and NetClient.load_rejoin("5.6.7.8:1") == "")
	NetClient.save_rejoin("", "")

	print("ERGEBNIS: ", "OK" if fails == 0 else "%d FEHLER" % fails)
	server.stop()
	quit(1 if fails > 0 else 0)
