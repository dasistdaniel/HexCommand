extends SceneTree
## Test für Verbände: bilden, zusammenlegen, Verstärkung aus der Produktion.
## Aufruf: godot --headless --path . --script res://tools/squad_test.gd


func _init() -> void:
	var g := GameState.new()
	root.add_child(g)
	g.setup({
		"w": 32, "h": 24, "seed": 99, "win": 60.0,
		"players": [
			{"name": "Mensch", "color": Color.BLUE, "faction": 0, "ai": false},
			{"name": "KI", "color": Color.RED, "faction": 1, "ai": true, "difficulty": 0},
		],
	})
	var said: Array = []
	g.announce.connect(func(pid: int, key: String, _h: int):
		if pid == 0 and not key in said:
			said.append(key))
	var units: Array = []
	for e in g.ents.values():
		if e.owner_id == 0 and e.kind == "unit":
			units.append(e)
	# Verband 1 = zwei Einheiten, Verband 2 = zwei Einheiten, dann 2 in 1 zusammenlegen
	g.submit_command({"type": "squad", "player": 0, "units": [units[0].id, units[1].id], "squad": 1})
	g.submit_command({"type": "squad", "player": 0, "units": [units[2].id, units[3].id], "squad": 2})
	g.step(Defs.TICK)
	print("Vorher: V1=", _count(g, 1), " V2=", _count(g, 2))
	g.submit_command({"type": "squad", "player": 0, "units": [units[2].id, units[3].id], "squad": 1, "add": true})
	g.step(Defs.TICK)
	print("Nach Zusammenlegen: V1=", _count(g, 1), " V2=", _count(g, 2))
	# Verband 1 auf Offensiv, Verstärkung in Verband 1, Kaserne bauen, Schützen produzieren
	g.submit_command({"type": "auto", "player": 0, "units": _ids(g, 1), "level": 2})
	g.submit_command({"type": "prod_squad", "player": 0, "squad": 1})
	g.submit_command({"type": "queue", "player": 0, "item": "kaserne"})
	var p: PlayerState = g.players[0]
	var bauhof := -1
	for e in g.ents.values():
		if e.owner_id == 0 and e.type == "bauhof":
			bauhof = e.hex
	for s in int(60.0 / Defs.TICK):
		var q: Dictionary = p.queues["bld"]
		if q["item"] == "kaserne" and q["ready"]:
			for i in g.grid.in_radius(bauhof, 3):
				if g.can_place(p, "kaserne", i) == "":
					g.submit_command({"type": "place", "player": 0, "item": "kaserne", "hex": i})
					break
		if p.counts.get("kaserne", 0) > 0 and p.queues["inf"]["list"].size() < 1:
			g.submit_command({"type": "queue", "player": 0, "item": "schuetze"})
		g.step(Defs.TICK)
		g.events.clear()
	var auto_ok := 0
	for e in g.ents.values():
		if e.kind == "unit" and e.owner_id == 0 and e.squad == 1 and e.auto_mode == 2:
			auto_ok += 1
	print("Nach 60s: V1=", _count(g, 1), " (davon offensiv: ", auto_ok, ")  Felder=", p.tiles)
	print("Ansagen: ", said)
	# Ton-Synthese prüfen
	var t0 := Time.get_ticks_msec()
	var snd := SfxSynth.make_all()
	var t1 := Time.get_ticks_msec()
	var mus := SfxSynth.make_music()
	var t2 := Time.get_ticks_msec()
	print("Töne: %d in %d ms, Musik: %.1f s Länge in %d ms" % [snd.size(), t1 - t0, mus.get_length(), t2 - t1])
	quit()


func _count(g: GameState, n: int) -> int:
	return _ids(g, n).size()


func _ids(g: GameState, n: int) -> Array:
	var out: Array = []
	for e in g.ents.values():
		if e.kind == "unit" and e.owner_id == 0 and e.squad == n:
			out.append(e.id)
	return out
