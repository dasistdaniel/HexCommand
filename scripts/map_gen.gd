class_name MapGen
extends RefCounted
## Erzeugt eine punktsymmetrische Karte (fair für 2 Spieler; bei 3–4 Spielern Startpunkte in den Ecken).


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
