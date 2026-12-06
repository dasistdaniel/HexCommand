extends SceneTree
## Test für Artillerie und Scharfschütze: Reichweite, Mindestabstand, Sicht als Voraussetzung.
## Aufruf: godot --headless --path . --script res://tools/range_test.gd

var fails := 0


func check(ok: bool, text: String) -> void:
	print("  %s  %s" % ["OK    " if ok else "FEHLER", text])
	if not ok:
		fails += 1


func _init() -> void:
	var g := GameState.new()
	root.add_child(g)
	g.setup({
		"w": 44, "h": 32, "seed": 7, "win": 90.0,
		"players": [
			{"name": "A", "color": Color.BLUE, "faction": 0, "ai": false},
			{"name": "B", "color": Color.RED, "faction": 1, "ai": false},
		],
	})
	var grid: HexGrid = g.grid
	# Startfeld und Ziele auf gleicher Höhe in Abstand 1, 3, 4 und 5 suchen, weit weg von beiden Basen
	var bases: Array = []
	for e in g.ents.values():
		if e.type == "bauhof":
			bases.append(e.hex)
	var a := -1
	var at: Dictionary = {}
	for i in grid.w * grid.h:
		if not grid.terrain_ok(i) or grid.dist(i, bases[0]) < 9 or grid.dist(i, bases[1]) < 9:
			continue
		at = {}
		for j in grid.in_radius(i, 5):
			var d := grid.dist(i, j)
			if d in [1, 3, 4, 5] and not at.has(d) and grid.terrain_ok(j) and grid.height[j] == grid.height[i] \
					and grid.terrain[j] != Defs.T_FOREST:
				at[d] = j
		if at.size() == 4:
			a = i
			break
	check(a >= 0, "Testfelder gefunden")
	if a < 0:
		quit(1)
		return

	var art := g.spawn_unit(0, "artillerie", a, grid.center(a))
	art.auto_mode = 0   # bleibt stehen
	var dummy := func(d: int) -> Entity:
		var e := g.spawn_unit(1, "panzer", at[d], grid.center(at[d]))
		return e
	var near: Entity = dummy.call(1)
	var far4: Entity = dummy.call(4)
	var far5: Entity = dummy.call(5)
	check(not g._in_range(art, near), "Artillerie trifft das Nachbarfeld nicht (Mindestabstand 2)")
	check(g._in_range(art, far4), "Artillerie reicht 4 Felder weit")
	check(not g._in_range(art, far5), "Artillerie reicht nicht 5 Felder weit")
	for e in [near, far4, far5]:
		g._remove(e)

	# Einheit in Abstand 4: ohne Sicht kein Schuss (Sicht 3), mit Scharfschütze als Späher schon
	var prey := g.spawn_unit(1, "baufahrzeug", at[4], grid.center(at[4]))
	g._rebuild_hex_units()
	for s in int(8.0 / Defs.TICK):
		g.step(Defs.TICK)
	check(prey.hp == prey.max_hp, "ohne Sicht schießt die Artillerie nicht auf Einheiten (Sicht 3, Ziel in 4)")
	var spotter := g.spawn_unit(0, "scharf", at[1], grid.center(at[1]))
	spotter.auto_mode = 0   # bleibt stehen
	g._rebuild_hex_units()
	for s in int(6.0 / Defs.TICK):
		g.step(Defs.TICK)
	check(prey.hp < prey.max_hp, "mit Scharfschütze als Späher trifft sie (Ziel %d / %d)" % [prey.hp, prey.max_hp])
	g._remove(prey)

	# Turm in Abstand 4: die Artillerie zerlegt ihn, der Turm (Reichweite 3) kann nicht zurückschießen
	var turm := g.spawn_building(1, "turm", at[4])
	g._rebuild_hex_units()
	for s in int(10.0 / Defs.TICK):
		g.step(Defs.TICK)
	check(turm.max_hp - turm.hp >= 200.0, "Turm in 4 Feldern verliert in 10 s deutlich (%d / %d)" % [turm.hp, turm.max_hp])
	check(art.hp == art.max_hp, "der Turm kommt nicht an die Artillerie heran")
	g._remove(turm)

	# Scharfschütze: Infanterie in 3 Feldern stirbt schnell, ein Panzer merkt fast nichts
	# (der Späher von eben stand in Reichweite des Turms: ein frischer auf dem Startfeld)
	g._remove(art)
	if g.ents.has(spotter.id):
		g._remove(spotter)
	var sn := g.spawn_unit(0, "scharf", a, grid.center(a))
	sn.auto_mode = 0
	var inf := g.spawn_unit(1, "schuetze", at[3], grid.center(at[3]))
	inf.auto_mode = 0
	g._rebuild_hex_units()
	check(g._in_range(sn, inf), "Scharfschütze reicht 3 Felder weit")
	for s in int(7.0 / Defs.TICK):
		g.step(Defs.TICK)
	check(g.ents.has(sn.id), "und überlebt den Gegenangriff (%d / %d)" % [sn.hp, sn.max_hp])
	check(inf.dead or inf.hp <= 0.0 or not g.ents.has(inf.id), "Schützen in 3 Feldern nach 7 s ausgeschaltet")
	var pz := g.spawn_unit(1, "baufahrzeug", at[3], grid.center(at[3]))
	pz.auto_mode = 0
	g._rebuild_hex_units()
	var hp0 := pz.hp
	for s in int(7.0 / Defs.TICK):
		g.step(Defs.TICK)
	var lost := hp0 - pz.hp
	check(lost > 0.0 and lost < 15.0, "gegen ein Fahrzeug fast wirkungslos (Schaden %.1f in 7 s)" % lost)

	print("ERGEBNIS: ", "OK" if fails == 0 else "%d FEHLER" % fails)
	quit(0 if fails == 0 else 1)
