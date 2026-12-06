extends SceneTree
## Test für Auto-Erobern: Spieler 0 (kein KI) schickt seine Starteinheiten
## mit einer Auto-Stufe los und tut sonst nichts.
## Aufruf: godot --headless --path . --script res://tools/auto_test.gd


func _init() -> void:
	for level in [1, 2, 3]:
		var g := GameState.new()
		root.add_child(g)
		g.setup({
			"w": 44, "h": 32, "seed": 777, "win": 60.0,
			"players": [
				{"name": "Mensch", "color": Color.BLUE, "faction": 0, "ai": false},
				{"name": "KI", "color": Color.RED, "faction": 1, "ai": true, "difficulty": 0},
			],
		})
		var ids: Array = []
		for e in g.ents.values():
			if e.owner_id == 0 and e.kind == "unit":
				ids.append(e.id)
		g.submit_command({"type": "auto", "player": 0, "units": ids, "level": level})
		var bauhof := -1
		for e in g.ents.values():
			if e.owner_id == 0 and e.type == "bauhof":
				bauhof = e.hex
		var line := "Stufe %d:" % level
		for s in int(120.0 / Defs.TICK):
			g.step(Defs.TICK)
			g.events.clear()
			if s % int(30.0 / Defs.TICK) == int(30.0 / Defs.TICK) - 1:
				var far := 0
				for e in g.ents.values():
					if e.owner_id == 0 and e.kind == "unit":
						far = maxi(far, g.grid.dist(e.hex, bauhof))
				var alive := 0
				for e in g.ents.values():
					if e.owner_id == 0 and e.kind == "unit":
						alive += 1
				line += "  t=%ds Felder=%d Einh=%d maxDist=%d" % [int(g.time), g.players[0].tiles, alive, far]
		print(line)
		g.queue_free()
	quit()
