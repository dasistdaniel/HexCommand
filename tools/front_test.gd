extends SceneTree
## Test für die Befehle Front-Offensive, Front halten und Basis schützen.
## Aufruf: godot --headless --path . --script res://tools/front_test.gd

var fails := 0
var g: GameState
var base := -1
var foe_base := -1


func check(ok: bool, text: String) -> void:
	print("  %s  %s" % ["OK    " if ok else "FEHLER", text])
	if not ok:
		fails += 1


func run(secs: float) -> void:
	for s in int(secs / Defs.TICK):
		g.step(Defs.TICK)
		g.events.clear()


## Karte ohne Einheiten; mit halves gehört jedem Spieler die Hälfte, die seinem Bauhof näher ist
func start(halves: bool) -> void:
	if g != null:
		g.free()
	g = GameState.new()
	root.add_child(g)
	g.setup({
		"w": 44, "h": 32, "seed": 777, "win": 1000.0,
		"players": [
			{"name": "A", "color": Color.BLUE, "faction": 0, "ai": false},
			{"name": "B", "color": Color.RED, "faction": 1, "ai": false},
		],
	})
	for e in g.ents.values():
		if e.kind == "unit":
			g._remove(e)
		elif e.type == "bauhof":
			if e.owner_id == 0:
				base = e.hex
			else:
				foe_base = e.hex
	if halves:
		for i in g.grid.n:
			if g.grid.terrain_ok(i):
				g.grid.tile_owner[i] = 0 if g.grid.dist(i, base) <= g.grid.dist(i, foe_base) else 1
				g.grid.control[i] = 100.0
				g.grid.capturer[i] = -1


func spawn(pid: int, type: String, count: int, at: int) -> Array:
	var out: Array = []
	for k in count:
		var hx := g._free_hex_near(at, int(Defs.UNITS[type]["slots"]))
		out.append(g.spawn_unit(pid, type, hx, g.grid.center(hx)))
	return out


func order(units: Array, level: int) -> void:
	g.submit_command({"type": "auto", "player": 0, "units": units.map(func(u): return u.id), "level": level})


func alive(units: Array) -> Array:
	return units.filter(func(u): return not u.dead)


## Entfernung zum nächsten Feld, das nicht zum eigenen Gebiet gehört
func to_border(hx: int) -> int:
	var best := 999
	for i in g.grid.n:
		if g.grid.terrain_ok(i) and g.grid.tile_owner[i] != 0:
			best = mini(best, g.grid.dist(hx, i))
	return best


func moving(units: Array) -> int:
	return units.filter(func(u): return u.next_hex >= 0 or not u.path.is_empty()).size()


func own_tiles() -> int:
	var c := 0
	for i in g.grid.n:
		if g.grid.tile_owner[i] == 0:
			c += 1
	return c


## Hängt das Gebiet von Spieler 0 zusammen?
func connected() -> bool:
	var seen := {base: true}
	var queue := [base]
	while not queue.is_empty():
		for j in g.grid.nbs[queue.pop_back()]:
			if not seen.has(j) and g.grid.tile_owner[j] == 0:
				seen[j] = true
				queue.append(j)
	return seen.size() == own_tiles()


## Eroberte Felder, die nur an einem eigenen Feld hängen, obwohl daneben Platz wäre
func spikes(old: PackedInt32Array) -> int:
	var c := 0
	for i in g.grid.n:
		if g.grid.tile_owner[i] != 0 or old[i] == 0:
			continue
		var own := 0
		var open := 0
		for j in g.grid.nbs[i]:
			if g.grid.terrain_ok(j):
				open += 1
				own += 1 if g.grid.tile_owner[j] == 0 else 0
		if own < mini(2, open - 1):
			c += 1
	return c


## Wie weit das weiteste eroberte Feld vor der alten Grenze liegt
func depth(old: PackedInt32Array) -> int:
	var most := 0
	for i in g.grid.n:
		if g.grid.tile_owner[i] != 0 or old[i] == 0:
			continue
		var d := 999
		for j in g.grid.n:
			if old[j] == 0:
				d = mini(d, g.grid.dist(i, j))
		most = maxi(most, d)
	return most


func _init() -> void:
	print("Front-Offensive")
	start(false)
	var u := spawn(0, "schuetze", 15, base)
	order(u, 4)
	var before := own_tiles()
	run(90.0)
	check(own_tiles() > before + 10, "Gebiet wächst: %d -> %d Felder" % [before, own_tiles()])
	check(connected(), "Gebiet hängt zusammen")

	start(true)
	u = spawn(0, "panzer", 12, base)
	order(u, 4)
	before = own_tiles()
	var old := g.grid.tile_owner.duplicate()
	run(150.0)
	check(own_tiles() > before, "schiebt die Grenze zum Gegner vor: %d -> %d Felder" % [before, own_tiles()])
	check(spikes(old) == 0, "keine einzelnen Spitzen (%d)" % spikes(old))
	# ein Halbkreis mit gleich vielen Feldern wäre so tief
	var round_depth := sqrt(2.0 * (own_tiles() - before) / PI)
	check(depth(old) <= round_depth, "breite Front statt langer Linie (%d Felder tief, Halbkreis: %.1f)" % [depth(old), round_depth])

	print("Front halten")
	start(true)
	u = spawn(0, "schuetze", 40, base)
	order(u, 5)
	before = own_tiles()
	run(120.0)
	var far := 0
	var hexes := {}
	for x in alive(u):
		far = maxi(far, to_border(x.hex))
		hexes[x.hex] = true
	check(far <= 3, "alle stehen an der Grenze (höchstens %d Felder entfernt)" % far)
	check(hexes.size() >= 6, "verteilt auf %d Felder" % hexes.size())
	check(own_tiles() == before, "erobert nichts")
	var restless := 0
	for k in 20:
		run(1.0)
		restless += moving(u)
	check(restless == 0, "bleiben ruhig stehen (%d Bewegungen in 20 s)" % restless)
	# Einbruch wenige Felder hinter der Grenze
	var spot := -1
	for i in g.grid.n:
		if spot < 0 and g.grid.walkable(i) and g.grid.tile_owner[i] == 0 and g.grid.dist(i, u[0].hex) == 4:
			spot = i
	var foe := spawn(1, "schuetze", 3, spot)
	run(40.0)
	check(alive(foe).is_empty(), "Einbruch wird abgewehrt")

	print("Basis schützen")
	start(true)
	var away := -1
	for i in g.grid.n:
		if g.grid.walkable(i) and g.grid.tile_owner[i] == 0 and (away < 0 or g.grid.dist(i, base) > g.grid.dist(away, base)):
			away = i
	u = spawn(0, "schuetze", 20, base) + spawn(0, "panzer", 4, away)
	order(u.slice(0, 20), 6)
	order(u.slice(20), 6)
	run(120.0)
	far = 0
	var block := 0
	for x in alive(u):
		far = maxi(far, g.grid.dist(x.hex, base))
		if g.grid.dist(x.hex, base) <= 3:
			block += 1
	check(far <= 8, "alle nahe der Basis (höchstens %d Felder), auch die aus %d Feldern Entfernung" % [far, g.grid.dist(away, base)])
	check(block == 0, "Bauplätze direkt am Bauhof bleiben frei")
	restless = 0
	for k in 20:
		run(1.0)
		restless += moving(u)
	check(restless == 0, "bleiben ruhig stehen (%d Bewegungen in 20 s)" % restless)
	foe = spawn(1, "schuetze", 4, g._free_hex_near(base, 1))
	run(40.0)
	check(alive(foe).is_empty(), "Angreifer an der Basis werden bekämpft")
	run(30.0)
	far = 0
	for x in alive(u):
		far = maxi(far, g.grid.dist(x.hex, base))
	check(far <= 8, "danach wieder auf Posten (höchstens %d Felder)" % far)

	print("Stufen")
	g.submit_command({"type": "stop", "player": 0, "units": u.map(func(x): return x.id)})
	run(0.1)
	check(alive(u).all(func(x): return x.auto_mode == 0), "Stopp schaltet ab")
	order(u, 99)
	run(0.1)
	check(alive(u).all(func(x): return x.auto_mode == Defs.AUTO_MAX), "zu hohe Stufe wird begrenzt")
	print("Fehler: %d" % fails)
	quit(1 if fails > 0 else 0)
