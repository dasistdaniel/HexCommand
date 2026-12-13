extends SceneTree
## Prüft SimRunner: Das Spiel im eigenen Thread muss genauso verlaufen wie Schritt für Schritt
## im Hauptthread, dazu Befehle, Pause, Spielende und Abbruch mitten im Spiel.
##   godot --headless --path . --script res://tools/thread_test.gd

var bad := 0


func _initialize() -> void:
	await _same_course()   # noch vor dem ersten Bild: das Spiel ist hier nicht wirklich im Szenenbaum
	await process_frame
	await _pause_and_commands()
	await _game_over()
	await _abort()
	print("ERGEBNIS: ", "OK" if bad == 0 else "%d FEHLER" % bad)
	quit(0 if bad == 0 else 1)


func check(ok: bool, what: String) -> void:
	print("  ", "ok     " if ok else "FEHLER ", what)
	if not ok:
		bad += 1


func _cfg(win := 1000.0) -> Dictionary:
	var pl: Array = []
	for k in 4:
		pl.append({"name": "S%d" % k, "color": Defs.COLORS[k], "faction": 0, "ai": k > 0, "difficulty": 1})
	return {"w": 44, "h": 32, "seed": 77, "win": win, "players": pl}


func _seed(g: GameState) -> void:
	for ai in g.ais:
		ai.rng.seed = 5 + ai.pid


## Jeder Spieler bekommt 60 Einheiten, die des Menschen laufen im Auto-Modus
func _fill(g: GameState) -> void:
	var rng := RandomNumberGenerator.new()
	rng.seed = 9
	var types: Array = ["schuetze", "raketen", "panzer", "artillerie", "buggy", "heli", "flak", "scharf"]
	var bases: Array = g.ents.values().filter(func(e): return e.type == "bauhof")
	for b in bases:
		for k in 60:
			var t: String = types[rng.randi() % types.size()]
			var hx := g._free_hex_near(b.hex, int(Defs.UNITS[t]["slots"]))
			if hx >= 0:
				g.spawn_unit(b.owner_id, t, hx, g.grid.center(hx))


func _units(g: GameState, pid: int) -> Array:
	var out: Array = []
	for e in g.ents.values():
		if e.kind == "unit" and e.owner_id == pid:
			out.append(e.id)
	return out


## Schritte anstoßen und warten, bis sie gerechnet und übernommen sind
func _run(m: GameState, steps: int) -> void:
	var goal := m.time + steps * Defs.TICK - 0.001
	var t0 := Time.get_ticks_msec()
	for k in steps:
		m.runner.pump(Defs.TICK + 0.00001)
		# nicht mehr anstauen als erlaubt, sonst verfallen Schritte
		while m.running and m.time < goal - (steps - k - 1) * Defs.TICK and Time.get_ticks_msec() - t0 < 60000:
			OS.delay_usec(200)
			m.runner.pump(0.0)
	m.runner._apply(1 << 20)


func _launch(cfg: Dictionary) -> GameState:
	var m := SimRunner.launch(cfg)
	root.add_child(m)
	m.runner.set_process(false)
	return m


func _same_course() -> void:
	print("Gleicher Verlauf mit und ohne Thread")
	var g := GameState.new()
	g.setup(_cfg())
	_seed(g)
	_fill(g)
	var m := _launch(_cfg())
	_seed(m.runner.sim)
	_fill(m.runner.sim)
	m.runner.sync()
	var msgs := [0, 0]
	g.message.connect(func(_p, _t): msgs[0] += 1)
	m.message.connect(func(_p, _t): msgs[1] += 1)
	var auto := {"type": "auto", "player": 0, "units": _units(g, 0), "level": 3}
	for round_i in 8:
		for x in [g, m]:
			x.submit_command(auto.duplicate(true))
			x.submit_command({"type": "queue", "player": 0, "item": "kaserne"})
		for k in 100:
			g.step(Defs.TICK)
			g.events.clear()
		_run(m, 100)
		m.events.clear()
		var diff := _diff(g, m)
		check(diff == "", "nach %d s: %d Objekte %s" % [int(g.time), g.ents.size(), diff])
	check(msgs[0] == msgs[1] and msgs[0] > 0, "gleich viele Meldungen (%d / %d)" % msgs)
	g.free()
	m.free()


func _diff(a: GameState, b: GameState) -> String:
	if a.ents.keys() != b.ents.keys():
		return "andere Objekte"
	for id in a.ents:
		var x: Entity = a.ents[id]
		var y: Entity = b.ents[id]
		if x.hex != y.hex or x.pos != y.pos or x.type != y.type or x.owner_id != y.owner_id \
				or absf(x.hp - y.hp) > 0.001 or x.auto_mode != y.auto_mode or x.squad != y.squad:
			return "Objekt %d weicht ab" % id
	var ga := a.grid
	var gb := b.grid
	if ga.tile_owner != gb.tile_owner or ga.control != gb.control or ga.occ != gb.occ or ga.building != gb.building:
		return "Felder weichen ab"
	var p := a.players[0] as PlayerState
	var q := b.players[0] as PlayerState
	if p.visible != q.visible or p.explored != q.explored or absf(p.credits - q.credits) > 0.001 \
			or p.queues != q.queues or p.counts != q.counts or p.income != q.income:
		return "Spieler 0 weicht ab"
	return ""


func _pause_and_commands() -> void:
	print("Pause und Befehle")
	var m := _launch(_cfg())
	_run(m, 10)
	m.paused = true
	m.runner.pump(0.05)
	OS.delay_msec(60)
	m.runner.pump(0.0)
	var t := m.time
	for k in 20:
		m.runner.pump(0.05)
		OS.delay_msec(5)
	check(m.time == t, "in der Pause steht die Zeit")
	m.submit_command({"type": "new_auto", "player": 0, "level": 3})
	m.submit_command({"type": "squad", "player": 0, "units": _units(m, 0), "squad": 7, "add": false})
	m.paused = false
	_run(m, 5)
	check(m.time > t and m.time < t + 0.5, "danach geht es ohne Sprung weiter")
	check(m.players[0].new_auto == 3, "Befehl aus der Pause kommt an")
	check(m.ents[_units(m, 0)[0]].squad == 7, "Verband kommt im Spiegel an")
	m.submit_command({"type": "queue", "player": 0, "item": "kaserne"})
	_run(m, 600)
	check(m.players[0].queues["bld"]["ready"], "Kaserne ist fertig gebaut")
	var spot := -1
	for i in m.grid.n:
		if m.can_place(m.players[0], "kaserne", i) == "":
			spot = i
			break
	m.submit_command({"type": "place", "player": 0, "item": "kaserne", "hex": spot})
	_run(m, 2)
	check(m.building_at(spot) != null and m.building_at(spot).type == "kaserne", "Kaserne steht")
	check(m.can_build(m.players[0], "schuetze") == "", "Schützen sind jetzt baubar")
	m.free()


func _game_over() -> void:
	print("Spielende")
	var m := _launch(_cfg(3.0))
	var over := []
	m.game_over.connect(func(team): over.append(team))
	for k in 4000:
		_run(m, 1)
		if not m.running:
			break
	check(over.size() == 1 and over[0] == m.winner and m.winner >= 0, "genau einmal gemeldet, Sieger Team %d nach %d s" % [m.winner, int(m.time)])
	check(m.history.size() > 0 and m.players[1].stats["units"] > 0, "Endstatistik ist da")
	for k in 20:
		m.runner.pump(0.05)
	check(over.size() == 1, "danach passiert nichts mehr")
	m.free()


func _abort() -> void:
	print("Abbruch mitten im Spiel")
	var t0 := Time.get_ticks_msec()
	for k in 15:
		var m := _launch(_cfg())
		m.runner.set_process(true)
		for j in k:
			m.runner.pump(0.05)
		if k % 2 == 0:
			m.queue_free()
			await process_frame
		else:
			m.free()
	check(Time.get_ticks_msec() - t0 < 10000, "15-mal gestartet und beendet")
