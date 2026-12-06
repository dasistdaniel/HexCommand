extends SceneTree
## Test: Spieler 0 baut nur eine Kaserne und produziert Schützen, die durch
## "Neue Einheiten = Offensiv" automatisch erobern. Vergleich mit der KI (Normal).
## Aufruf: godot --headless --path . --script res://tools/newunit_test.gd


func _init() -> void:
	var g := GameState.new()
	root.add_child(g)
	g.setup({
		"w": 44, "h": 32, "seed": 4711, "win": 60.0,
		"players": [
			{"name": "Mensch", "color": Color.BLUE, "faction": 0, "ai": false},
			{"name": "KI", "color": Color.RED, "faction": 1, "ai": true, "difficulty": 1},
		],
	})
	var p: PlayerState = g.players[0]
	var ids: Array = []
	var bauhof := -1
	for e in g.ents.values():
		if e.owner_id == 0 and e.kind == "unit":
			ids.append(e.id)
		if e.owner_id == 0 and e.type == "bauhof":
			bauhof = e.hex
	g.submit_command({"type": "auto", "player": 0, "units": ids, "level": 2})
	g.submit_command({"type": "queue", "player": 0, "item": "kaserne"})
	var auto_units := 0
	for s in int(240.0 / Defs.TICK):
		var q: Dictionary = p.queues["bld"]
		if q["item"] == "kaserne" and q["ready"]:
			for i in g.grid.in_radius(bauhof, 3):
				if g.can_place(p, "kaserne", i) == "":
					g.submit_command({"type": "place", "player": 0, "item": "kaserne", "hex": i})
					break
		var qi: Dictionary = p.queues["inf"]
		if p.counts.get("kaserne", 0) > 0 and qi["list"].size() < 2:
			g.submit_command({"type": "queue", "player": 0, "item": "schuetze"})
		g.step(Defs.TICK)
		g.events.clear()
		if s % int(60.0 / Defs.TICK) == int(60.0 / Defs.TICK) - 1:
			auto_units = 0
			var units := 0
			for e in g.ents.values():
				if e.owner_id == 0 and e.kind == "unit":
					units += 1
					if e.auto_mode > 0:
						auto_units += 1
			print("t=%ds  Mensch: Felder=%d Einh=%d (davon auto %d)  |  KI: Felder=%d" % [
				int(g.time), p.tiles, units, auto_units, g.players[1].tiles])
	quit()
