class_name MapGen
extends RefCounted
## Erzeugt Karten in zwei Formen:
## - Rechteck: punktsymmetrisch (fair für 2 Spieler; bei 3–4 Spielern Startpunkte in den Ecken)
## - Sechseck: sechsfach drehsymmetrisch, jede Ecke ist genau gleich aufgebaut (bis 6 Spieler)

## Belegte Ecken der Sechseck-Karte je Spielerzahl, der Reihe nach im Kreis
const CORNERS := {1: [0], 2: [0, 3], 3: [0, 2, 4], 4: [0, 1, 3, 4], 5: [0, 1, 2, 3, 4], 6: [0, 1, 2, 3, 4, 5]}
const CORNER_GAP := 4           # Abstand der Startfelder von der Ecke


## Gibt die Startfelder zurück. Bei mehr als 2 Spielern: [oben links, oben rechts, unten rechts, unten links],
## je zwei gegenüberliegende sind punktsymmetrisch.
static func generate(g: HexGrid, seed_value: int, count: int = 2) -> Array:
	var rng := RandomNumberGenerator.new()
	rng.seed = seed_value
	var hn := FastNoiseLite.new()
	hn.seed = seed_value
	hn.frequency = 0.07
	var fn := FastNoiseLite.new()
	fn.seed = seed_value + 77
	fn.frequency = 0.11

	for row in g.h:
		for col in g.w:
			var i := row * g.w + col
			var m := g.n - 1 - i
			if i > m:
				continue
			var e := hn.get_noise_2d(col * 1.0, row * 0.866)
			var f := fn.get_noise_2d(col * 1.0, row * 0.866)
			var t := Defs.T_PLAIN
			var ht := 0
			if e < -0.42:
				t = Defs.T_WATER
			elif e > 0.5:
				t = Defs.T_MOUNTAIN
				ht = 2
			else:
				if e > 0.32:
					ht = 2
				elif e > 0.14:
					ht = 1
				if f > 0.22:
					t = Defs.T_FOREST
			_put(g, i, t, ht)

	var s0 := g.idx(4, g.h >> 1)
	var s2 := -1
	if count > 2:
		s0 = g.idx(5, 4)
		s2 = g.idx(g.w - 6, 4)
	var s1 := g.n - 1 - s0
	var s3 := g.n - 1 - s2 if s2 >= 0 else -1
	var starts: Array = [s0, s1] if s2 < 0 else [s0, s2, s1, s3]
	for s in starts:
		for j in g.in_radius(s, 3):
			_put(g, j, Defs.T_PLAIN, 0)

	# Rohstofffelder: zwei nahe jedem Start (gespiegelt), der Rest verteilt
	for s in ([s0] if s2 < 0 else [s0, s2]):
		var placed := 0
		var tries := 0
		while placed < 2 and tries < 500:
			tries += 1
			var cands := g.in_radius(s, 5)
			var j: int = cands[rng.randi_range(0, cands.size() - 1)]
			if g.dist(j, s) < 4 or not g.terrain_ok(j) or g.resource[j] == 1:
				continue
			_res(g, j)
			placed += 1
	var want := int(g.n / 70.0)
	var placed := 0
	var tries := 0
	while placed < want and tries < 5000:
		tries += 1
		var j := rng.randi_range(0, g.n - 1)
		if not g.terrain_ok(j) or g.resource[j] == 1:
			continue
		var close := false
		for s in starts:
			if g.dist(j, s) < 6:
				close = true
		if close:
			continue
		var near := false
		for k in g.nbs[j]:
			if g.resource[k] == 1:
				near = true
		if near:
			continue
		_res(g, j)
		placed += 2

	_ensure_path(g, s0, s1, rng)
	if s2 >= 0:
		_ensure_path(g, s0, s2, rng)
		_ensure_path(g, s2, s3, rng)
	var reach := _flood(g, s0)
	for i in g.n:
		if g.terrain_ok(i) and reach[i] == 0:
			g.terrain[i] = Defs.T_MOUNTAIN
			g.resource[i] = 0
	return starts


## Sechseck-Karte mit Kantenlänge radius + 1 in einem quadratischen Raster mit 2 * radius + 1 Feldern
## je Seite. Gibt die Startfelder zurück, im Kreis geordnet (Nachbarn im Array sind Nachbarn auf der Karte).
static func generate_hex(g: HexGrid, seed_value: int, count: int) -> Array:
	var radius := g.w >> 1
	var mid := g.idx(radius, radius)
	var rng := RandomNumberGenerator.new()
	rng.seed = seed_value
	var hn := FastNoiseLite.new()
	hn.seed = seed_value
	hn.frequency = 0.07
	var fn := FastNoiseLite.new()
	fn.seed = seed_value + 77
	fn.frequency = 0.11

	for i in g.n:
		if g.dist(i, mid) > radius:
			g.terrain[i] = Defs.T_VOID
			continue
		var turns := _turns(g, i)
		if i != Array(turns).min():
			continue   # ist schon mit einem anderen Feld gesetzt
		# Mittel über die sechs gedrehten Felder: gleich in allen Ecken und ohne Nähte. Das Mittel
		# schwankt weniger als ein einzelner Wert, außer nahe der Mitte, wo alle sechs dicht beieinander liegen.
		var e := 0.0
		var f := 0.0
		for j in turns:
			e += hn.get_noise_2d(g.px[j] / Defs.HEX_W, g.pz[j] / Defs.HEX_W)
			f += fn.get_noise_2d(g.px[j] / Defs.HEX_W, g.pz[j] / Defs.HEX_W)
		var gain := lerpf(1.2, 2.75, clampf(g.dist(i, mid) / 8.0, 0.0, 1.0)) / 6.0
		for j in turns:
			_set_noise(g, j, e * gain, f * gain)

	var corners := Array(_turns(g, g.from_cube(g.cq[mid] + radius - CORNER_GAP, g.cr[mid])))
	for s in corners:
		for j in g.in_radius(s, 3):
			g.terrain[j] = Defs.T_PLAIN
			g.height[j] = 0

	# Rohstofffelder: zwei nahe jeder Ecke, der Rest verteilt, immer sechs auf einmal
	var cands := g.in_radius(corners[0], 5)
	var placed := 0
	var tries := 0
	while placed < 2 and tries < 500:
		tries += 1
		var j: int = cands[rng.randi_range(0, cands.size() - 1)]
		if g.dist(j, corners[0]) < 4 or not g.terrain_ok(j) or g.resource[j] == 1:
			continue
		for k in _turns(g, j):
			g.resource[k] = 1
		placed += 1
	var want := int((3 * radius * (radius + 1) + 1) / 70.0)
	placed = 0
	tries = 0
	while placed < want and tries < 5000:
		tries += 1
		var j := rng.randi_range(0, g.n - 1)
		if not g.terrain_ok(j) or g.resource[j] == 1 or g.dist(j, mid) < 2:
			continue
		if corners.any(func(s): return g.dist(j, s) < 6):
			continue
		if Array(g.nbs[j]).any(func(k): return g.resource[k] == 1):
			continue
		for k in _turns(g, j):
			g.resource[k] = 1
		placed += 6

	# Weg zur nächsten Ecke: sechsmal gedreht verbindet er alle
	for j in _line(g, corners[0], corners[1], rng):
		for k in _turns(g, j):
			g.terrain[k] = Defs.T_PLAIN
			g.height[k] = mini(g.height[k], 1)
	var reach := _flood(g, corners[0])
	for i in g.n:
		if g.terrain_ok(i) and reach[i] == 0:
			g.terrain[i] = Defs.T_MOUNTAIN
			g.resource[i] = 0
	return CORNERS[count].map(func(k): return corners[k])


## Das Feld und seine fünf Drehungen um die Kartenmitte (in der Mitte selbst sechsmal dasselbe)
static func _turns(g: HexGrid, i: int) -> PackedInt32Array:
	var radius := g.w >> 1
	var mid := g.idx(radius, radius)
	var q := g.cq[i] - g.cq[mid]
	var r := g.cr[i] - g.cr[mid]
	var out := PackedInt32Array()
	for k in 6:
		out.append(g.from_cube(g.cq[mid] + q, g.cr[mid] + r))
		var old := q
		q = -r
		r = old + r
	return out


static func _set_noise(g: HexGrid, i: int, e: float, f: float) -> void:
	g.height[i] = 0
	if e < -0.42:
		g.terrain[i] = Defs.T_WATER
	elif e > 0.5:
		g.terrain[i] = Defs.T_MOUNTAIN
		g.height[i] = 2
	else:
		g.terrain[i] = Defs.T_FOREST if f > 0.22 else Defs.T_PLAIN
		g.height[i] = 2 if e > 0.32 else (1 if e > 0.14 else 0)


## Unbegehbare Felder, die für einen Weg von a nach b frei werden müssen (leer = es gibt schon einen)
static func _line(g: HexGrid, a: int, b: int, rng: RandomNumberGenerator) -> Array:
	var out: Array = []
	if _flood(g, a)[b] == 1:
		return out
	var cur := a
	while cur != b:
		var best := -1
		var best_d := 1 << 30
		for nb in g.nbs[cur]:
			var d := g.dist(nb, b) * 10 + rng.randi_range(0, 3)
			if g.terrain[nb] != Defs.T_VOID and d < best_d:
				best_d = d
				best = nb
		cur = best
		if not g.terrain_ok(cur):
			out.append(cur)
	return out


static func _put(g: HexGrid, i: int, t: int, ht: int) -> void:
	var m := g.n - 1 - i
	g.terrain[i] = t
	g.height[i] = ht
	g.terrain[m] = t
	g.height[m] = ht


static func _res(g: HexGrid, i: int) -> void:
	g.resource[i] = 1
	g.resource[g.n - 1 - i] = 1


static func _flood(g: HexGrid, start: int) -> PackedByteArray:
	var seen := PackedByteArray()
	seen.resize(g.n)
	seen.fill(0)
	var queue: Array[int] = [start]
	seen[start] = 1
	var head := 0
	while head < queue.size():
		var c := queue[head]
		head += 1
		for nb in g.nbs[c]:
			if seen[nb] == 0 and g.terrain_ok(nb):
				seen[nb] = 1
				queue.append(nb)
	return seen


static func _ensure_path(g: HexGrid, a: int, b: int, rng: RandomNumberGenerator) -> void:
	var reach := _flood(g, a)
	if reach[b] == 1:
		return
	var cur := a
	var guard := 0
	while cur != b and guard < 1000:
		guard += 1
		var best := -1
		var best_d := 1 << 30
		for nb in g.nbs[cur]:
			var d := g.dist(nb, b) * 10 + rng.randi_range(0, 3)
			if d < best_d:
				best_d = d
				best = nb
		cur = best
		if not g.terrain_ok(cur):
			_put(g, cur, Defs.T_PLAIN, g.height[cur] if g.height[cur] < 2 else 1)
