extends SceneTree
## 2 gegen 2 (KI): Teams, gemeinsame Eroberung, Teamsieg. Prüft, dass Verbündete sich nicht beschießen.
## Aufruf: godot --headless --path . --script res://tools/team_test.gd


func _init() -> void:
	var g := GameState.new()
	root.add_child(g)
	var pl: Array = []
	for k in 4:
		pl.append({"name": "KI-%d" % k, "color": Defs.COLORS[k], "faction": k % 2, "ai": true, "difficulty": 1, "team": [0, 1, 0, 1][k]})
	g.setup({"w": 44, "h": 32, "seed": 4242, "win": 60.0, "players": pl})
	var starts: Array = []
	for e in g.ents.values():
		if e.type == "bauhof":
			starts.append("%s@%d" % [g.players[e.owner_id].pname, e.hex])
	print("Startplätze: ", starts)
	var friendly_fire := 0
	var t := 0.0
	while g.running and t < 1800.0:
		g.step(Defs.TICK)
		t += Defs.TICK
		for ev in g.events:
			if ev["t"] == "shot":
				var a := g.grid.pick(ev["a"].x, ev["a"].z)
				var b := g.grid.pick(ev["b"].x, ev["b"].z)
				var sa := _owner_near(g, a, ev["a"])
				var sb := _owner_near(g, b, ev["b"])
				if sa >= 0 and sb >= 0 and sa != sb and g.allied(sa, sb):
					friendly_fire += 1
		g.events.clear()
		if int(t / Defs.TICK) % int(120.0 / Defs.TICK) == 0:
			print("t=%4ds  Team 0: %5.1f %%  Team 1: %5.1f %%" % [int(t), g.team_percent(0), g.team_percent(1)])
	print("Ende nach %ds, Siegerteam: %d, Beschuss unter Verbündeten: %d" % [int(t), g.winner, friendly_fire])
	for p in g.players:
		print("  %s (Team %d): %s" % [p.pname, p.team, p.stats])
	print("  Verlaufspunkte: %d, letzter: %s" % [g.history.size(), g.history[-1]])
	quit()


## Besitzer der Einheit/des Gebäudes, das genau an Position p steht (-1 = unbekannt)
func _owner_near(g: GameState, hx: int, p: Vector3) -> int:
	var best := -1
	var bd := 0.3
	for e in g.ents.values():
		var d: float = Vector2(e.pos.x - p.x, e.pos.z - p.z).length()
		if d < bd:
			bd = d
			best = e.owner_id
	return best
