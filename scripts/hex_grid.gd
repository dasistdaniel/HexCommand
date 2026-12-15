class_name HexGrid
extends RefCounted
## Hexfeld-Karte: "pointy-top" Hexfelder, gespeichert im "odd-r"-Raster.
## Enthält Gelände, Besitz/Eroberung, Belegung und die Wegfindung.

const NB_EVEN := [[1, 0], [0, -1], [-1, -1], [-1, 0], [-1, 1], [0, 1]]
const NB_ODD := [[1, 0], [1, -1], [0, -1], [-1, 0], [0, 1], [1, 1]]

var w: int
var h: int
var n: int
var terrain := PackedByteArray()
var height := PackedByteArray()      # Hügelstufe 0..2
var resource := PackedByteArray()    # 1 = Rohstofffeld
var tile_owner := PackedInt32Array() # -1 = neutral
var control := PackedFloat32Array()  # 0..100
var capturer := PackedInt32Array()   # wer ein neutrales Feld gerade einnimmt
var building := PackedInt32Array()   # Gebäude-ID oder 0
var occ := PackedInt32Array()        # belegte Kapazität (inkl. Reservierungen)
var cq := PackedInt32Array()
var cr := PackedInt32Array()
var px := PackedFloat32Array()
var pz := PackedFloat32Array()
var nbs: Array = []
var astar := AStar2D.new()
var _tops := PackedFloat32Array()     # Höhen und Tempo je Feld, fest sobald die Karte steht
var _speeds := PackedFloat32Array()
const CACHE_RADIUS := 12
const RING_CACHE := 20
const BLOCK := 4                      # Kantenlänge der groben Blöcke, siehe near_blocks()
var _radius_cache: Array = []         # Radius -> Feld -> Felder im Umkreis
var _ring_cache: Array = []           # Abstand -> Feld -> Felder mit genau diesem Abstand
var _near_cache: Array = []           # wie _radius_cache, aber von innen nach außen sortiert
var _block_cache: Array = []          # Radius -> Feld -> Blöcke, die der Umkreis berührt
var _wide_cache: Dictionary = {}       # große Umkreise: nur die zuletzt gebrauchten
var block := PackedInt32Array()       # Feld -> Block
var block_n := 0


func _init(width: int, hgt: int) -> void:
	w = width
	h = hgt
	n = w * h
	terrain.resize(n)
	height.resize(n)
	resource.resize(n)
	tile_owner.resize(n)
	control.resize(n)
	capturer.resize(n)
	building.resize(n)
	occ.resize(n)
	cq.resize(n)
	cr.resize(n)
	px.resize(n)
	pz.resize(n)
	terrain.fill(0)
	height.fill(0)
	resource.fill(0)
	tile_owner.fill(-1)
	control.fill(0.0)
	capturer.fill(-1)
	building.fill(0)
	occ.fill(0)
	nbs.resize(n)
	var empty: Array = []
	empty.resize(n)
	for k in CACHE_RADIUS + 1:
		_radius_cache.append(empty.duplicate())
		_near_cache.append(empty.duplicate())
		_block_cache.append(empty.duplicate())
	for k in RING_CACHE + 1:
		_ring_cache.append(empty.duplicate())
	var block_w := (w + BLOCK - 1) / BLOCK
	block_n = block_w * ((h + BLOCK - 1) / BLOCK)
	for i in n:
		block.append((i / w) / BLOCK * block_w + (i % w) / BLOCK)
	for row in h:
		for col in w:
			var i := row * w + col
			cq[i] = col - ((row - (row & 1)) >> 1)
			cr[i] = row
			px[i] = Defs.HEX_W * (col + 0.5 * (row & 1))
			pz[i] = Defs.ROW_H * row
			var list := PackedInt32Array()
			var dirs: Array = NB_ODD if (row & 1) == 1 else NB_EVEN
			for d in dirs:
				var c: int = col + d[0]
				var r: int = row + d[1]
				if c >= 0 and c < w and r >= 0 and r < h:
					list.append(r * w + c)
			nbs[i] = list


func idx(col: int, row: int) -> int:
	if col < 0 or row < 0 or col >= w or row >= h:
		return -1
	return row * w + col


func from_cube(q: int, r: int) -> int:
	return idx(q + ((r - (r & 1)) >> 1), r)


func dist(a: int, b: int) -> int:
	var dq := cq[a] - cq[b]
	var dr := cr[a] - cr[b]
	return (absi(dq) + absi(dr) + absi(dq + dr)) / 2


func top_y(i: int) -> float:
	return _tops[i] if not _tops.is_empty() else _calc_top_y(i)


func _calc_top_y(i: int) -> float:
	match terrain[i]:
		Defs.T_VOID:
			return 0.0
		Defs.T_WATER:
			return 0.06
		Defs.T_MOUNTAIN:
			return 0.35 + height[i] * Defs.HEIGHT_STEP
	return 0.2 + height[i] * Defs.HEIGHT_STEP


func map_center() -> Vector3:
	return Vector3(w * Defs.HEX_W * 0.5, 0.0, h * Defs.ROW_H * 0.5)


## Nachbarfelder von i, die zur Kartenmitte hin zuerst. Von gleich nahen kommt das im Uhrzeigersinn
## zuerst: so ist die Reihenfolge an allen gedrehten Startplätzen dieselbe.
func nbs_inward(i: int) -> Array:
	var mid := Vector2(px[0] + px[n - 1], pz[0] + pz[n - 1]) * 0.5
	if terrain[0] == Defs.T_VOID:   # Sechseck-Karte
		var m := idx(w >> 1, h >> 1)
		mid = Vector2(px[m], pz[m])
	var here := Vector2(px[i], pz[i])
	var to_mid := mid - here
	var keyed: Array = []
	for j in nbs[i]:
		var at := Vector2(px[j], pz[j])
		keyed.append([snappedf(at.distance_to(mid), 0.01) - signf(snappedf(to_mid.cross(at - here), 0.01)) * 0.001, j])
	keyed.sort()
	return keyed.map(func(k): return k[1])


func center(i: int) -> Vector3:
	return Vector3(px[i], top_y(i), pz[i])


## Feld an einer Weltposition, -1 = außerhalb der Karte
func pick(x: float, z: float) -> int:
	var q := sqrt(3.0) / 3.0 * x - z / 3.0
	var r := 2.0 / 3.0 * z
	var s := -q - r
	var rq := roundf(q)
	var rr := roundf(r)
	var rs := roundf(s)
	var dq := absf(rq - q)
	var dr := absf(rr - r)
	var ds := absf(rs - s)
	if dq > dr and dq > ds:
		rq = -rr - rs
	elif dr > ds:
		rr = -rq - rs
	var i := from_cube(int(rq), int(rr))
	return -1 if i >= 0 and terrain[i] == Defs.T_VOID else i


func terrain_ok(i: int) -> bool:
	var t := terrain[i]
	return t == Defs.T_PLAIN or t == Defs.T_FOREST


func walkable(i: int) -> bool:
	return terrain_ok(i) and building[i] == 0


func speed_factor(i: int) -> float:
	return _speeds[i] if not _speeds.is_empty() else _calc_speed_factor(i)


func _calc_speed_factor(i: int) -> float:
	var f := 0.6 if terrain[i] == Defs.T_FOREST else 1.0
	if height[i] > 0:
		f *= 0.85
	return f


## Felder mit genau diesem Abstand (leer, sobald der Ring ganz außerhalb der Karte liegt)
func ring(i: int, radius: int) -> PackedInt32Array:
	if radius > RING_CACHE:
		return _calc_ring(i, radius)
	var c: Array = _ring_cache[radius]
	if c[i] == null:
		c[i] = _calc_ring(i, radius)
	return c[i]


func _calc_ring(i: int, radius: int) -> PackedInt32Array:
	var out := PackedInt32Array()
	if radius == 0:
		out.append(i)
		return out
	var q := cq[i] - radius
	var r := cr[i] + radius
	for dir in [[1, 0], [1, -1], [0, -1], [-1, 0], [-1, 1], [0, 1]]:
		for k in radius:
			var j := from_cube(q, r)
			if j >= 0:
				out.append(j)
			q += dir[0]
			r += dir[1]
	return out


func in_radius(i: int, radius: int) -> PackedInt32Array:
	if radius > CACHE_RADIUS or radius < 0:
		var key := radius * n + i
		if not _wide_cache.has(key):
			if _wide_cache.size() >= 200:
				_wide_cache.clear()
			_wide_cache[key] = _calc_in_radius(i, radius)
		return _wide_cache[key]
	var c: Array = _radius_cache[radius]
	if c[i] == null:
		c[i] = _calc_in_radius(i, radius)
	return c[i]


func _calc_in_radius(i: int, radius: int) -> PackedInt32Array:
	var out := PackedInt32Array()
	var q0 := cq[i]
	var r0 := cr[i]
	for dq in range(-radius, radius + 1):
		var lo := maxi(-radius, -dq - radius)
		var hi := mini(radius, -dq + radius)
		for dr in range(lo, hi + 1):
			var j := from_cube(q0 + dq, r0 + dr)
			if j >= 0:
				out.append(j)
	return out


## Felder im Umkreis, nach Abstand sortiert (bei gleichem Abstand wie in_radius)
func near(i: int, radius: int) -> PackedInt32Array:
	if radius > CACHE_RADIUS:
		return _calc_near(i, radius)
	var c: Array = _near_cache[radius]
	if c[i] == null:
		c[i] = _calc_near(i, radius)
	return c[i]


func _calc_near(i: int, radius: int) -> PackedInt32Array:
	var by_dist: Array = []
	for k in radius + 1:
		by_dist.append(PackedInt32Array())
	for j in in_radius(i, radius):
		by_dist[dist(i, j)].append(j)
	var out := PackedInt32Array()
	for l in by_dist:
		out.append_array(l)
	return out


## Grobe Blöcke, die der Umkreis berührt: damit lässt sich schnell ausschließen, dass dort
## jemand steht
func near_blocks(i: int, radius: int) -> PackedInt32Array:
	if radius > CACHE_RADIUS:
		return _calc_near_blocks(i, radius)
	var c: Array = _block_cache[radius]
	if c[i] == null:
		c[i] = _calc_near_blocks(i, radius)
	return c[i]


func _calc_near_blocks(i: int, radius: int) -> PackedInt32Array:
	var seen := {}
	for j in in_radius(i, radius):
		seen[block[j]] = true
	return PackedInt32Array(seen.keys())


func setup_astar() -> void:
	astar.clear()
	_tops.clear()
	_speeds.clear()
	var tops := PackedFloat32Array()
	var speeds := PackedFloat32Array()
	for i in n:
		tops.append(_calc_top_y(i))
		speeds.append(_calc_speed_factor(i))
	_tops = tops
	_speeds = speeds
	for i in n:
		if terrain_ok(i):
			astar.add_point(i, Vector2(px[i], pz[i]), 1.0 / speed_factor(i))
	for i in n:
		if not astar.has_point(i):
			continue
		for j in nbs[i]:
			if j > i and astar.has_point(j):
				astar.connect_points(i, j)


func set_blocked(i: int, blocked: bool) -> void:
	if astar.has_point(i):
		astar.set_point_disabled(i, blocked)


## Nächstes begehbares Feld um 'target', möglichst nahe an 'from'.
func nearest_walkable(target: int, from: int) -> int:
	for radius in range(1, 5):
		var best := -1
		var best_d := 1 << 30
		for j in in_radius(target, radius):
			if dist(j, target) != radius or not walkable(j):
				continue
			var d := dist(j, from)
			if d < best_d:
				best_d = d
				best = j
		if best >= 0:
			return best
	return -1


## Weg von 'from' nach 'to' (ohne Startfeld). 'avoid' wird dabei gemieden.
func find_path(from: int, to: int, avoid: int = -1) -> Array[int]:
	var out: Array[int] = []
	if from < 0 or to < 0 or not astar.has_point(from):
		return out
	var goal := to
	if not astar.has_point(goal) or astar.is_point_disabled(goal):
		goal = nearest_walkable(to, from)
		if goal < 0:
			return out
	var toggled := false
	if avoid >= 0 and avoid != goal and avoid != from and astar.has_point(avoid) and not astar.is_point_disabled(avoid):
		astar.set_point_disabled(avoid, true)
		toggled = true
	var p := astar.get_id_path(from, goal, true)
	if toggled:
		astar.set_point_disabled(avoid, false)
	for k in range(1, p.size()):
		out.append(int(p[k]))
	return out
