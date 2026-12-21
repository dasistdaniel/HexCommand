extends SceneTree
## Test für das Siegziel "Basis zerstören", auch ob KIs damit zu einem Ende kommen.
## Aufruf: godot --headless --path . --script res://tools/base_test.gd

var fails := 0
var g: GameState


func check(ok: bool, text: String) -> void:
	print("  %s  %s" % ["OK    " if ok else "FEHLER", text])
	if not ok:
		fails += 1


func run(secs: float) -> void:
	for s in int(secs / Defs.TICK):
		if not g.running:
			return
		g.step(Defs.TICK)
		g.events.clear()


func start(teams: Array, ai: bool, size := 0, map_seed := 777) -> void:
	if g != null:
		g.free()
	g = GameState.new()
	root.add_child(g)
	var pl: Array = []
	for k in teams.size():
		pl.append({"name": "P%d" % k, "color": Defs.COLORS[k], "faction": k % 2, "ai": ai, "difficulty": 1, "team": teams[k]})
	var cfg := NetProto.map_cfg(size, 1, teams.size())
	cfg.merge({"seed": map_seed, "win": NetProto.WIN_BASE, "players": pl})
	g.setup(cfg)


func bases(pid: int) -> Array:
	return g.core.buildings(pid, "bauhof")


func raze(pid: int) -> void:
	for b in bases(pid):
		g._remove(b)


func things(pid: int) -> int:
	return g.ents.values().filter(func(e): return e.owner_id == pid).size()


func _init() -> void:
	print("Regeln")
	start([10, 11, 12], false)
	for i in g.grid.n:
		if g.grid.terrain_ok(i):
			g.grid.tile_owner[i] = 0
			g.grid.control[i] = 100.0
	run(3.0)
	check(g.running, "ganze Karte erobert: noch kein Sieg")
	var spot := g._free_hex_near(bases(1)[0].hex, 5)
	g.spawn_unit(1, "baufahrzeug", spot, g.grid.center(spot))
	raze(1)
	run(3.0)
	check(not g.players[1].alive and things(1) == 0, "ohne Bauhof ausgeschieden, trotz Baufahrzeug")
	check(g.running, "zwei übrig: Spiel läuft weiter")
	var second := -1
	for i in g.grid.n:
		if second < 0 and g.grid.walkable(i) and g.grid.resource[i] == 0 and g.grid.occ[i] == 0:
			second = i
	g.spawn_building(2, "bauhof", second)
	g._remove(bases(2)[0])
	run(3.0)
	check(g.players[2].alive, "zweiter Bauhof hält im Spiel")
	raze(2)
	run(3.0)
	check(not g.running and g.winner == 10, "letzter mit Bauhof gewinnt")
	var used := 0
	for i in g.grid.n:
		used += g.grid.occ[i]
	var slots := 0
	for e in g.ents.values():
		if e.kind == "unit":
			slots += int(e.def["slots"])
	check(used == slots, "Platz der verschwundenen Einheiten ist frei")

	start([0, 0, 1, 1], false)
	raze(0)
	run(3.0)
	check(g.running and not g.players[0].alive, "Team spielt ohne einen Partner weiter")
	raze(2)
	raze(3)
	run(3.0)
	check(not g.running and g.winner == 0, "Team mit dem letzten Bauhof gewinnt")

	print("KI gegen KI")
	for c in [[2, 0, 1], [2, 1, 2], [4, 1, 3]]:
		var tm: Array = range(c[0]).map(func(k): return 10 + k)
		start(tm, true, c[1], c[2])
		run(2400.0)
		check(not g.running, "%d KIs, Karte %s: Ende nach %d s" % [c[0], NetProto.SIZE_NAMES[c[1]], int(g.time)])
	print("Fehler: %d" % fails)
	quit(1 if fails > 0 else 0)
