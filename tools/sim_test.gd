extends SceneTree
## Simulationstest ohne Grafik: zwei KIs spielen gegeneinander.
## Aufruf: godot --headless --path . --script res://tools/sim_test.gd


func _init() -> void:
	var g := GameState.new()
	root.add_child(g)
	g.setup({
		"w": 44, "h": 32, "seed": 12345, "win": 60.0,
		"players": [
			{"name": "KI-A", "color": Color.BLUE, "faction": 0, "ai": true, "difficulty": 1},
			{"name": "KI-B", "color": Color.RED, "faction": 1, "ai": true, "difficulty": 1},
		],
	})
	g.running = true
	var steps := int(900.0 / Defs.TICK)
	for s in steps:
		g.step(Defs.TICK)
		g.events.clear()
		if s % int(60.0 / Defs.TICK) == 0 or not g.running:
			var line := "t=%4ds " % int(g.time)
			for p in g.players:
				var units := 0
				for e in g.ents.values():
					if e.owner_id == p.id and e.kind == "unit":
						units += 1
				line += "| %s: %5.1f%% Felder=%3d $=%5d Einh=%2d Geb=%s " % [p.pname, p.percent, p.tiles, int(p.credits), units, str(p.counts)]
			print(line)
		if not g.running:
			print("Spielende, Sieger: ", g.winner)
			break
	quit()
