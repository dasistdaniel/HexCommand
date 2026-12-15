class_name WorldView
extends Node3D
## Stellt die Simulation in 3D dar. Platzhalter-Modelle aus Grundformen,
## später durch Blender-Modelle ersetzbar (siehe _make_unit / _make_building,
## _bake verschmilzt sie).

## Sichtbare Schüsse/Explosionen (für Töne)
signal fx_event(ev: Dictionary)

var game: GameState
var grid: HexGrid
var local_pid := 0
var spectator := false   # Zuschauer (Demo im Hauptmenü): alles sichtbar, kein Nebel
var selected: Dictionary = {}
var nodes: Dictionary = {}      # Gebäude: ID -> Node3D
var units: Dictionary = {}      # Einheiten: ID -> UnitVis (gezeichnet in Gruppen, siehe Batch)

var terrain_mm: MultiMesh
var fill_mm: MultiMesh
var ring_mm: MultiMesh
var tree_mm: MultiMesh
var peak_mm: MultiMesh
var crystal_mm: MultiMesh
var base_cols := PackedColorArray()
var tree_tiles := PackedInt32Array()
var deco_at: Dictionary = {}    # Feld -> [[MultiMesh, Index, Farbe], ...] (Bäume, Gipfel, Kristalle)
var tree_cols := PackedColorArray()
var crystal_tiles := PackedInt32Array()
var peak_tiles := PackedInt32Array()
var fog := PackedFloat32Array()

var shot_mesh := ImmediateMesh.new()
var shots: Array = []
var fx: Array = []
var ghost: MeshInstance3D
var ghost_mat: StandardMaterial3D
var _mats: Dictionary = {}
var _batches: Dictionary = {}   # "typ|spieler" -> Batch
var _baked: Dictionary = {}     # verschmolzene Modelle: "typ|spieler" -> {"body", "Turret", "Rotor"}
var _ring_batches: Array = []   # Auswahlringe: [Infanterie, Fahrzeuge]
var _bake_mat: StandardMaterial3D
var _fx_mm: MultiMesh
var tile_key := PackedInt64Array()   # zuletzt gezeichneter Zustand je Feld (auch für die Minikarte)
var _tile_i := 0

const UNIT_SCALE := 1.3
const TILE_SECS := 0.2          # in dieser Zeit werden alle Felder einmal geprüft
const FX_SECS := 0.6
const FX_MAX := 600             # höchstens so viele Explosionen gleichzeitig


## Eine dargestellte Einheit: geglättete Position und Drehung
class UnitVis:
	var pos := Vector3.ZERO
	var rot := 0.0
	var tur := 0.0      # Turm, relativ zum Rumpf
	var spin := 0.0     # Rotor
	var ring := 0       # 0 = Infanterie, 1 = Fahrzeug (Größe des Auswahlrings)
	var batch: Batch
	var seen := false   # nicht im Nebel
	var shown := false  # nicht im Nebel und im Bild


## Alle Einheiten eines Typs und Spielers: je Teil ein MultiMesh, das jedes Bild neu gefüllt wird
class Batch:
	var body: MultiMesh
	var part: MultiMesh         # Turm oder Rotor (oder null)
	var part_pos := Vector3.ZERO
	var rotor := false
	var total := 0              # vorhandene Einheiten
	var used := 0               # in diesem Bild gezeichnete

	func reserve(n: int) -> void:
		if n > body.instance_count:
			var cap := maxi(16, n * 2)
			body.instance_count = cap
			if part != null:
				part.instance_count = cap


func setup(g: GameState, pid: int) -> void:
	game = g
	grid = g.grid
	local_pid = pid
	fog.resize(grid.n)
	fog.fill(1.0)
	tile_key.resize(grid.n)
	tile_key.fill(-1)
	_bake_mat = StandardMaterial3D.new()
	_bake_mat.vertex_color_use_as_albedo = true
	_bake_mat.vertex_color_is_srgb = true
	_bake_mat.roughness = 0.65
	_build_terrain()
	_build_overlays()
	_build_deco()
	var smi := MeshInstance3D.new()
	smi.mesh = shot_mesh
	var sm := StandardMaterial3D.new()
	sm.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	sm.vertex_color_use_as_albedo = true
	smi.material_override = sm
	smi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	add_child(smi)
	var ball := SphereMesh.new()
	ball.radius = 0.5
	ball.height = 1.0
	ball.radial_segments = 12
	ball.rings = 6
	var fm := _vc_mat(true, true)
	fm.cull_mode = BaseMaterial3D.CULL_BACK
	_fx_mm = _mm_instance(ball, FX_MAX, fm, false)
	_fx_mm.visible_instance_count = 0
	_fx_mm.custom_aabb = _map_aabb()
	for r in [0.2, 0.38]:
		var ring := TorusMesh.new()
		ring.inner_radius = r * 0.85
		ring.outer_radius = r
		var b := Batch.new()
		b.body = _unit_mm(ring, _mat(Color(0.3, 1.0, 0.3), true), false)
		_ring_batches.append(b)
	ghost = MeshInstance3D.new()
	ghost.mesh = prism_mesh(0.9)
	ghost.scale = Vector3(1, 0.5, 1)
	ghost_mat = StandardMaterial3D.new()
	ghost_mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	ghost_mat.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	ghost.material_override = ghost_mat
	ghost.visible = false
	add_child(ghost)
	_refresh_tiles(grid.n)


# ---------------------------------------------------------------- Meshes

## Sechseckiges Prisma (Höhe 1, Boden bei y=0), "pointy-top".
static func prism_mesh(r: float) -> ArrayMesh:
	var st := SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)
	var pts: Array[Vector3] = []
	for k in 6:
		var a := deg_to_rad(60.0 * k - 30.0)
		pts.append(Vector3(r * cos(a), 0.0, r * sin(a)))
	var up := Vector3.UP
	for k in 6:
		var a := pts[k]
		var b := pts[(k + 1) % 6]
		st.set_normal(up)
		st.add_vertex(up)
		st.set_normal(up)
		st.add_vertex(a + up)
		st.set_normal(up)
		st.add_vertex(b + up)
		var nrm := ((a + b) * 0.5).normalized()
		for v in [a + up, b, b + up, a + up, a, b]:
			st.set_normal(nrm)
			st.add_vertex(v)
	return st.commit()


## Flacher Ring (Innenradius r0, Außenradius r1).
static func ring_mesh(r0: float, r1: float) -> ArrayMesh:
	var st := SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)
	for k in 6:
		var a0 := deg_to_rad(60.0 * k - 30.0)
		var a1 := deg_to_rad(60.0 * (k + 1) - 30.0)
		var i0 := Vector3(r0 * cos(a0), 0, r0 * sin(a0))
		var i1 := Vector3(r0 * cos(a1), 0, r0 * sin(a1))
		var o0 := Vector3(r1 * cos(a0), 0, r1 * sin(a0))
		var o1 := Vector3(r1 * cos(a1), 0, r1 * sin(a1))
		for v in [i0, o0, o1, i0, o1, i1]:
			st.set_normal(Vector3.UP)
			st.add_vertex(v)
	return st.commit()


func _mm_instance(mesh: Mesh, count: int, mat: Material, shadows: bool) -> MultiMesh:
	var mm := MultiMesh.new()
	mm.transform_format = MultiMesh.TRANSFORM_3D
	mm.use_colors = true
	mm.mesh = mesh
	mm.instance_count = count
	var mi := MultiMeshInstance3D.new()
	mi.multimesh = mm
	mi.material_override = mat
	if not shadows:
		mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	add_child(mi)
	return mm


func _vc_mat(unshaded: bool, transparent: bool) -> StandardMaterial3D:
	var m := StandardMaterial3D.new()
	m.vertex_color_use_as_albedo = true
	m.roughness = 0.9
	if unshaded:
		m.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	if transparent:
		m.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
		m.cull_mode = BaseMaterial3D.CULL_DISABLED
	return m


func _build_terrain() -> void:
	terrain_mm = _mm_instance(prism_mesh(1.0), grid.n, _vc_mat(false, false), true)
	base_cols.resize(grid.n)
	var rng := RandomNumberGenerator.new()
	rng.seed = 4242
	for i in grid.n:
		var top := grid.top_y(i)
		var wide := 1.0 if grid.terrain[i] != Defs.T_VOID else 0.001   # nicht Teil der Karte: unsichtbar klein
		terrain_mm.set_instance_transform(i, Transform3D(Basis.from_scale(Vector3(wide, maxf(top, 0.001), wide)), Vector3(grid.px[i], 0, grid.pz[i])))
		var v := rng.randf_range(-0.03, 0.03)
		var c: Color
		match grid.terrain[i]:
			Defs.T_VOID:
				c = Color.BLACK
			Defs.T_WATER:
				c = Color(0.13, 0.27 + v, 0.36)
			Defs.T_MOUNTAIN:
				c = Color(0.42 + v, 0.4 + v, 0.38 + v)
			Defs.T_FOREST:
				c = Color(0.2 + v, 0.36 + v, 0.16)
			_:
				c = Color(0.38 + v, 0.52 + v, 0.26)
		if grid.terrain_ok(i) and grid.height[i] > 0:
			c = c.lerp(Color(0.62, 0.58, 0.38), 0.18 * grid.height[i])
		if grid.resource[i] == 1:
			c = c.lerp(Color(0.25, 0.55, 0.55), 0.35)
		base_cols[i] = c


func _build_overlays() -> void:
	fill_mm = _mm_instance(prism_mesh(0.97), grid.n, _vc_mat(true, true), false)
	ring_mm = _mm_instance(ring_mesh(0.84, 0.99), grid.n, _vc_mat(true, true), false)
	for i in grid.n:
		var top := grid.top_y(i)
		fill_mm.set_instance_transform(i, Transform3D(Basis.from_scale(Vector3(1, 0.01, 1)), Vector3(grid.px[i], top, grid.pz[i])))
		ring_mm.set_instance_transform(i, Transform3D(Basis(), Vector3(grid.px[i], top + 0.015, grid.pz[i])))


func _build_deco() -> void:
	var rng := RandomNumberGenerator.new()
	rng.seed = 99
	var tree_t: Array[Transform3D] = []
	var crys_t: Array[Transform3D] = []
	var peak_t: Array[Transform3D] = []
	for i in grid.n:
		var top := grid.top_y(i)
		var c := Vector3(grid.px[i], top, grid.pz[i])
		if grid.terrain[i] == Defs.T_FOREST:
			for k in 4:
				var ang := PI / 2.0 * k + rng.randf_range(-0.4, 0.4)
				var off := Vector3(cos(ang), 0, sin(ang)) * rng.randf_range(0.55, 0.72)
				var s := rng.randf_range(0.8, 1.2)
				tree_t.append(Transform3D(Basis.from_scale(Vector3(s, s, s)), c + off + Vector3(0, 0.22 * s, 0)))
				tree_tiles.append(i)
				tree_cols.append(Color(0.12, rng.randf_range(0.3, 0.42), 0.12))
		elif grid.terrain[i] == Defs.T_MOUNTAIN:
			var s := rng.randf_range(0.8, 1.15)
			peak_t.append(Transform3D(Basis(Vector3.UP, rng.randf() * TAU).scaled(Vector3(1, s, 1)), c + Vector3(0, 0.45 * s, 0)))
			peak_tiles.append(i)
		if grid.resource[i] == 1:
			for k in 5:
				var ang := TAU / 5.0 * k + rng.randf()
				var off := Vector3(cos(ang), 0, sin(ang)) * rng.randf_range(0.1, 0.5)
				var b := Basis(Vector3.UP, rng.randf() * TAU) * Basis(Vector3.RIGHT, rng.randf_range(-0.4, 0.4))
				var s := rng.randf_range(0.7, 1.3)
				crys_t.append(Transform3D(b.scaled(Vector3(s, s, s)), c + off + Vector3(0, 0.12 * s, 0)))
				crystal_tiles.append(i)
	var cone := CylinderMesh.new()
	cone.top_radius = 0.0
	cone.bottom_radius = 0.17
	cone.height = 0.45
	cone.radial_segments = 7
	cone.rings = 1
	tree_mm = _mm_instance(cone, tree_t.size(), _vc_mat(false, false), true)
	for k in tree_t.size():
		tree_mm.set_instance_transform(k, tree_t[k])
	var peak := CylinderMesh.new()
	peak.top_radius = 0.06
	peak.bottom_radius = 0.95
	peak.height = 0.9
	peak.radial_segments = 6
	peak.rings = 1
	peak_mm = _mm_instance(peak, peak_t.size(), _vc_mat(false, false), true)
	for k in peak_t.size():
		peak_mm.set_instance_transform(k, peak_t[k])
	var crystal := BoxMesh.new()
	crystal.size = Vector3(0.09, 0.26, 0.09)
	var cm := _vc_mat(false, false)
	cm.emission_enabled = true
	cm.emission = Color(0.1, 0.5, 0.45)
	cm.emission_energy_multiplier = 0.6
	crystal_mm = _mm_instance(crystal, crys_t.size(), cm, false)
	for k in crys_t.size():
		crystal_mm.set_instance_transform(k, crys_t[k])
	for k in tree_tiles.size():
		_add_deco(tree_tiles[k], tree_mm, k, tree_cols[k])
	for k in peak_tiles.size():
		_add_deco(peak_tiles[k], peak_mm, k, Color(0.5, 0.48, 0.46))
	for k in crystal_tiles.size():
		_add_deco(crystal_tiles[k], crystal_mm, k, Color(0.3, 0.95, 0.85))


func _add_deco(tile: int, mm: MultiMesh, k: int, col: Color) -> void:
	if not deco_at.has(tile):
		deco_at[tile] = []
	deco_at[tile].append([mm, k, col])


## Die nächsten count Felder prüfen und neu färben, wenn sich etwas geändert hat
func _refresh_tiles(count: int) -> void:
	var p: PlayerState = game.players[local_pid]
	for step in mini(count, grid.n):
		var i := _tile_i
		_tile_i = (_tile_i + 1) % grid.n
		var f := 1.0
		var fk := 2
		if spectator:
			pass
		elif p.explored[i] == 0:
			f = 0.12
			fk = 0
		elif p.visible[i] == 0:
			f = 0.5
			fk = 1
		var o := grid.tile_owner[i]
		var key := fk + (o + 1) * 4 + (grid.capturer[i] + 1) * 256 + int(grid.control[i] * 4.0) * 65536
		var old := tile_key[i]
		if key == old:
			continue
		tile_key[i] = key
		if old < 0 or (old & 3) != fk:
			fog[i] = f
			var bc := base_cols[i]
			terrain_mm.set_instance_color(i, Color(bc.r * f, bc.g * f, bc.b * f).srgb_to_linear())
			for d in deco_at.get(i, []):
				var c: Color = d[2]
				d[0].set_instance_color(d[1], Color(c.r * f, c.g * f, c.b * f).srgb_to_linear())
		var fc := Color(0, 0, 0, 0)
		var rc := Color(0, 0, 0, 0.22)
		if not grid.terrain_ok(i) or f < 0.2:
			rc = Color(0, 0, 0, 0)
		else:
			var k := grid.control[i] / 100.0
			if o >= 0:
				var pc: Color = game.players[o].color
				fc = Color(pc.r, pc.g, pc.b, 0.12 + 0.2 * k)
				rc = Color(pc.r, pc.g, pc.b, 0.3 + 0.6 * k)
			elif grid.capturer[i] >= 0:
				var cc: Color = game.players[grid.capturer[i]].color
				fc = Color(cc.r, cc.g, cc.b, 0.25 * k)
				rc = Color(cc.r, cc.g, cc.b, 0.15 + 0.4 * k)
		fill_mm.set_instance_color(i, fc.srgb_to_linear())
		ring_mm.set_instance_color(i, rc.srgb_to_linear())


# ---------------------------------------------------------------- Laufzeit

func _process(delta: float) -> void:
	if game == null:
		return
	_consume_events()
	_sync_entities(delta)
	_update_fx(delta)
	_refresh_tiles(ceili(grid.n * delta / TILE_SECS))


func _consume_events() -> void:
	var p: PlayerState = game.players[local_pid]
	for ev in game.events:
		var hx: int = ev["h"]
		var seen: bool = spectator or p.visible[hx] > 0
		if ev["t"] == "shot":
			var h0: int = ev["h0"]
			if not seen and p.visible[h0] == 0:
				continue
			var col := Color(1, 0.9, 0.5)
			match String(ev["w"]):
				"rocket":
					col = Color(1, 0.5, 0.2)
				"cannon", "shell":
					col = Color(1, 0.75, 0.3)
				"sniper":
					col = Color(0.9, 0.95, 1.0)
			shots.append({"a": ev["a"], "b": ev["b"], "life": 0.16 if ev["w"] == "sniper" else 0.09, "c": col})
			if not (ev["w"] in ["mg", "sniper"]) and seen:
				_spawn_fx(ev["b"], 0.5 if ev["w"] == "shell" else 0.25, Color(1, 0.6, 0.2))
			fx_event.emit(ev)
		elif ev["t"] == "boom" and seen:
			_spawn_fx(ev["p"], ev["s"], Color(1, 0.55, 0.15))
			fx_event.emit(ev)
	game.events.clear()


func _spawn_fx(p: Vector3, s: float, col: Color) -> void:
	if fx.size() < FX_MAX:
		fx.append({"p": p + Vector3(0, 0.2, 0), "t": 0.0, "s": s, "c": col})


## Zielmarkierung: Ring, der sich auf dem Feld zusammenzieht
func marker(hx: int, col: Color) -> void:
	if hx < 0:
		return
	var tm := TorusMesh.new()
	tm.inner_radius = 0.55
	tm.outer_radius = 0.7
	var m := StandardMaterial3D.new()
	m.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	m.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	m.albedo_color = Color(col, 0.9)
	var mi := _add(self, tm, m, grid.center(hx) + Vector3(0, 0.05, 0))
	mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	var tw := mi.create_tween().set_parallel()
	tw.tween_property(mi, "scale", Vector3.ONE * 0.4, FX_SECS)
	tw.tween_property(m, "albedo_color:a", 0.0, FX_SECS)
	tw.chain().tween_callback(mi.queue_free)


func _update_fx(delta: float) -> void:
	var n := 0
	for k in range(fx.size() - 1, -1, -1):
		var f: Dictionary = fx[k]
		f["t"] += delta
		var a: float = f["t"] / FX_SECS
		if a >= 1.0:
			fx[k] = fx[-1]
			fx.pop_back()
			continue
		_fx_mm.set_instance_transform(n, Transform3D(Basis.from_scale(Vector3.ONE * float(f["s"]) * (0.3 + a)), f["p"]))
		_fx_mm.set_instance_color(n, Color(f["c"], 0.9 * (1.0 - a)).srgb_to_linear())
		n += 1
	_fx_mm.visible_instance_count = n
	shot_mesh.clear_surfaces()
	for k in range(shots.size() - 1, -1, -1):
		shots[k]["life"] -= delta
		if shots[k]["life"] <= 0.0:
			shots.remove_at(k)
	if shots.is_empty():
		return
	shot_mesh.surface_begin(Mesh.PRIMITIVE_LINES)
	for s in shots:
		shot_mesh.surface_set_color(s["c"])
		shot_mesh.surface_add_vertex(s["a"])
		shot_mesh.surface_set_color(s["c"])
		shot_mesh.surface_add_vertex(s["b"])
	shot_mesh.surface_end()


func _sync_entities(delta: float) -> void:
	var k := clampf(delta * 12.0, 0.0, 1.0)
	var cam := get_viewport().get_camera_3d()
	# Bildränder als Ebenen (links, oben, rechts, unten): was weiter als 2 außerhalb liegt, wird nicht gezeichnet
	var edges: Array[Plane] = []
	if cam != null:
		edges.assign(cam.get_frustum().slice(2, 6))
	for b in _batches.values():
		b.used = 0
	for b in _ring_batches:
		b.used = 0
		b.reserve(selected.size())
	var any_sel := not selected.is_empty()
	# Sicht wie GameState.is_visible_to, hier für alle Einheiten auf einmal
	var me: PlayerState = game.players[local_pid]
	var sight := me.visible
	var open: Array[bool] = []     # Spieler, deren Einheiten immer zu sehen sind
	for p in game.players:
		open.append(spectator or me.is_ai or p.team == me.team)
	for e in game.ents.values():
		if e.kind != "unit":
			_sync_building(e, k)
			continue
		var v: UnitVis = units.get(e.id)
		if v == null:
			v = _add_unit(e)
		var target: Vector3 = e.pos
		var seen := open[e.owner_id]
		if not seen:
			var lvl := sight[e.hex]
			seen = lvl > 0 and (lvl > 1 or e.air or grid.terrain[e.hex] != Defs.T_FOREST)
		var off := not seen
		for pl in edges:
			if pl.distance_to(target) > 2.0:
				off = true
				break
		v.seen = seen
		v.shown = not off
		if off:
			v.pos = target
			v.rot = e.facing
			continue
		var p := v.pos.lerp(target, k)
		var rot := lerp_angle(v.rot, e.facing, k)
		v.pos = p
		v.rot = rot
		var c := cos(rot) * UNIT_SCALE
		var s := sin(rot) * UNIT_SCALE
		var tf := Transform3D(Vector3(c, 0, -s), Vector3(0, UNIT_SCALE, 0), Vector3(s, 0, c), p)
		var b := v.batch
		var i := b.used
		b.used = i + 1
		b.body.set_instance_transform(i, tf)
		if b.part != null:
			var a := rot
			if b.rotor:
				v.spin = fmod(v.spin + delta * 28.0, TAU)
				a += v.spin
			else:
				v.tur = lerp_angle(v.tur, e.aim - rot, k)
				a += v.tur
			var c2 := cos(a) * UNIT_SCALE
			var s2 := sin(a) * UNIT_SCALE
			b.part.set_instance_transform(i, Transform3D(Vector3(c2, 0, -s2), Vector3(0, UNIT_SCALE, 0), Vector3(s2, 0, c2), tf * b.part_pos))
		if any_sel and selected.has(e.id):
			var rb: Batch = _ring_batches[v.ring]
			rb.body.set_instance_transform(rb.used, tf.translated_local(Vector3(0, 0.03, 0)))
			rb.used += 1
	for b in _batches.values():
		b.body.visible_instance_count = b.used
		if b.part != null:
			b.part.visible_instance_count = b.used
	for b in _ring_batches:
		b.body.visible_instance_count = b.used
	# Verschwundene entfernen (nur nachsehen, wenn es mehr sind als im Spiel)
	if nodes.size() + units.size() > game.ents.size():
		for id in nodes.keys():
			if not game.ents.has(id):
				nodes[id].queue_free()
				nodes.erase(id)
		for id in units.keys():
			if not game.ents.has(id):
				units[id].batch.total -= 1
				units.erase(id)


func _sync_building(e: Entity, k: float) -> void:
	var nd: Node3D = nodes.get(e.id)
	if nd == null:
		nd = _make_building_node(e)
		add_child(nd)
		nodes[e.id] = nd
		nd.position = e.pos
		nd.rotation.y = e.facing
	nd.visible = game.is_visible_to(e, local_pid)
	var tur := nd.get_node_or_null("Turret") as Node3D
	if tur != null:
		tur.rotation.y = lerp_angle(tur.rotation.y, e.aim - nd.rotation.y, k)
	(nd.get_node("Sel") as Node3D).visible = selected.has(e.id)


func _add_unit(e: Entity) -> UnitVis:
	var v := UnitVis.new()
	v.pos = e.pos
	v.rot = e.facing
	v.ring = 0 if e.is_infantry() else 1
	var key := "%s|%d" % [e.type, e.owner_id]
	var b: Batch = _batches.get(key)
	if b == null:
		var parts := _bake(e)
		b = Batch.new()
		b.body = _unit_mm(parts["body"], _bake_mat, true)
		b.rotor = parts.has("Rotor")
		var pn := "Rotor" if b.rotor else "Turret"
		if parts.has(pn):
			b.part = _unit_mm(parts[pn], _bake_mat, true)
			b.part_pos = parts[pn + "_pos"]
		_batches[key] = b
	b.total += 1
	if b.total > b.body.instance_count:
		# Vergrößern leert den Puffer: die in diesem Bild schon gesetzten Plätze übernehmen
		var keep: Array = []
		for i in b.used:
			keep.append([b.body.get_instance_transform(i), b.part.get_instance_transform(i) if b.part != null else null])
		b.reserve(b.total)
		for i in b.used:
			b.body.set_instance_transform(i, keep[i][0])
			if b.part != null:
				b.part.set_instance_transform(i, keep[i][1])
	v.batch = b
	units[e.id] = v
	return v


## Wo ein Objekt gerade zu sehen ist (geglättet), für Lebensbalken und Auswahl
func world_pos(e: Entity) -> Vector3:
	var v: UnitVis = units.get(e.id)
	return e.pos if v == null else v.pos


func _map_aabb() -> AABB:
	return AABB(Vector3(-4, -2, -4), Vector3(grid.w * Defs.HEX_W + 8, 8, grid.h * Defs.ROW_H + 8))


func _unit_mm(mesh: Mesh, mat: Material, shadows: bool) -> MultiMesh:
	var mm := MultiMesh.new()
	mm.transform_format = MultiMesh.TRANSFORM_3D
	mm.mesh = mesh
	mm.custom_aabb = _map_aabb()   # sonst rechnet Godot sie bei jeder Bewegung neu aus
	mm.visible_instance_count = 0
	var mi := MultiMeshInstance3D.new()
	mi.multimesh = mm
	mi.material_override = mat
	if not shadows:
		mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	add_child(mi)
	return mm


func show_ghost(hx: int, valid: bool) -> void:
	if hx < 0:
		ghost.visible = false
		return
	ghost.visible = true
	ghost.position = grid.center(hx)
	ghost_mat.albedo_color = Color(0.3, 1, 0.3, 0.45) if valid else Color(1, 0.25, 0.2, 0.45)


func hide_ghost() -> void:
	ghost.visible = false


# ---------------------------------------------------------------- Platzhalter-Modelle

func _mat(c: Color, unshaded := false) -> StandardMaterial3D:
	var key := c.to_html() + ("u" if unshaded else "")
	if _mats.has(key):
		return _mats[key]
	var m := StandardMaterial3D.new()
	m.albedo_color = c
	m.roughness = 0.65
	if unshaded:
		m.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	_mats[key] = m
	return m


func _add(parent: Node3D, mesh: Mesh, mat: Material, pos: Vector3, rot := Vector3.ZERO) -> MeshInstance3D:
	var mi := MeshInstance3D.new()
	mi.mesh = mesh
	mi.material_override = mat
	mi.position = pos
	mi.rotation = rot
	parent.add_child(mi)
	return mi


func _box(x: float, y: float, z: float) -> BoxMesh:
	var b := BoxMesh.new()
	b.size = Vector3(x, y, z)
	return b


func _cyl(rt: float, rb: float, hgt: float, seg := 12) -> CylinderMesh:
	var c := CylinderMesh.new()
	c.top_radius = rt
	c.bottom_radius = rb
	c.height = hgt
	c.radial_segments = seg
	c.rings = 1
	return c


func _sphere(r: float, hgt := -1.0, hemi := false) -> SphereMesh:
	var s := SphereMesh.new()
	s.radius = r
	s.height = r * 2.0 if hgt < 0.0 else hgt
	s.is_hemisphere = hemi
	s.radial_segments = 16
	s.rings = 8
	return s


## Modell eines Objekts aus den Einzelteilen von _make_unit/_make_building zu wenigen Meshes
## verschmelzen: "body" und, falls vorhanden, "Turret" bzw. "Rotor" (mit "…_pos")
func _bake(e: Entity) -> Dictionary:
	var key := "%s|%d" % [e.type, e.owner_id]
	if _baked.has(key):
		return _baked[key]
	var p: PlayerState = game.players[e.owner_id]
	var root := Node3D.new()
	if e.kind == "unit":
		_make_unit(root, e.type, p.color, p.faction)
	else:
		_make_building(root, e.type, p.color, p.faction)
	var out := {}
	for pn in ["Turret", "Rotor"]:
		var nd := root.get_node_or_null(pn) as Node3D
		if nd != null:
			out[pn] = _merge(nd)
			out[pn + "_pos"] = nd.position
			root.remove_child(nd)
			nd.free()
	out["body"] = _merge(root)
	root.free()
	_baked[key] = out
	return out


## Alle Kinder eines Knotens zu einem Mesh verschmelzen, Materialfarben werden Eckpunktfarben
func _merge(parent: Node3D) -> ArrayMesh:
	var verts := PackedVector3Array()
	var norms := PackedVector3Array()
	var cols := PackedColorArray()
	var idx := PackedInt32Array()
	for mi: MeshInstance3D in parent.get_children():
		var tf := mi.transform
		var nb := tf.basis.inverse().transposed()
		var col: Color = (mi.material_override as StandardMaterial3D).albedo_color
		for s in mi.mesh.get_surface_count():
			var arr: Array
			if mi.mesh is ArrayMesh:
				arr = (mi.mesh as ArrayMesh).surface_get_arrays(s)
			else:
				arr = (mi.mesh as PrimitiveMesh).get_mesh_arrays()
			var base := verts.size()
			var av: PackedVector3Array = arr[Mesh.ARRAY_VERTEX]
			var an: PackedVector3Array = arr[Mesh.ARRAY_NORMAL]
			for k in av.size():
				verts.append(tf * av[k])
				norms.append((nb * an[k]).normalized())
				cols.append(col)
			if arr[Mesh.ARRAY_INDEX] == null:
				for k in av.size():
					idx.append(base + k)
			else:
				for k in arr[Mesh.ARRAY_INDEX]:
					idx.append(base + k)
	var out: Array = []
	out.resize(Mesh.ARRAY_MAX)
	out[Mesh.ARRAY_VERTEX] = verts
	out[Mesh.ARRAY_NORMAL] = norms
	out[Mesh.ARRAY_COLOR] = cols
	out[Mesh.ARRAY_INDEX] = idx
	var m := ArrayMesh.new()
	m.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, out)
	return m


func _make_building_node(e: Entity) -> Node3D:
	var parts := _bake(e)
	var root := Node3D.new()
	_add(root, parts["body"], _bake_mat, Vector3.ZERO)
	if parts.has("Turret"):
		var tur := _add(root, parts["Turret"], _bake_mat, parts["Turret_pos"])
		tur.name = "Turret"
	var ring := TorusMesh.new()
	ring.inner_radius = 0.85 * 0.85
	ring.outer_radius = 0.85
	var sel := _add(root, ring, _mat(Color(0.3, 1.0, 0.3), true), Vector3(0, 0.03, 0))
	sel.name = "Sel"
	sel.visible = false
	sel.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	return root


func _make_unit(root: Node3D, type: String, col: Color, fac: int) -> void:
	var body := _mat(col)
	var dark := _mat(col.darkened(0.45))
	var metal := _mat(Color(0.22, 0.23, 0.25))
	var skin := _mat(Color(0.85, 0.7, 0.55))
	match type:
		"scharf":
			# liegt nicht, kniet: gedrungener Körper, Tarnumhang, langes Gewehr
			var camo := _mat(Color(0.3, 0.36, 0.22))
			_add(root, _box(0.08, 0.05, 0.07), dark, Vector3(0, 0.025, 0))
			_add(root, _cyl(0.04, 0.075, 0.13, 8), body, Vector3(0, 0.115, 0))
			_add(root, _box(0.11, 0.05, 0.05), camo, Vector3(0, 0.16, -0.03))
			_add(root, _sphere(0.033), skin, Vector3(0, 0.205, 0))
			_add(root, _cyl(0.02, 0.05, 0.05, 8), camo, Vector3(0, 0.235, 0))
			_add(root, _box(0.016, 0.016, 0.3), metal, Vector3(0.04, 0.16, 0.12))
			_add(root, _cyl(0.014, 0.014, 0.07, 6), metal, Vector3(0.04, 0.18, 0.06), Vector3(PI / 2, 0, 0))
		"schuetze", "raketen":
			_add(root, _box(0.07, 0.07, 0.05), dark, Vector3(0, 0.035, 0))
			if fac == 0:
				_add(root, _box(0.09, 0.13, 0.07), body, Vector3(0, 0.135, 0))
			else:
				_add(root, _cyl(0.045, 0.055, 0.13, 8), body, Vector3(0, 0.135, 0))
			_add(root, _sphere(0.035), skin, Vector3(0, 0.235, 0))
			if fac == 0:
				_add(root, _box(0.08, 0.03, 0.08), dark, Vector3(0, 0.265, 0))
			else:
				_add(root, _sphere(0.042, 0.042, true), dark, Vector3(0, 0.25, 0))
			_add(root, _box(0.02, 0.02, 0.15), metal, Vector3(0.05, 0.15, 0.06))
			if type == "raketen":
				_add(root, _cyl(0.025, 0.025, 0.2, 8), metal, Vector3(-0.05, 0.22, 0), Vector3(PI / 2, 0, 0))
		"buggy":
			for x in [-0.14, 0.14]:
				for z in [-0.14, 0.14]:
					_add(root, _cyl(0.06, 0.06, 0.05, 10), metal, Vector3(x, 0.06, z), Vector3(0, 0, PI / 2))
			if fac == 0:
				_add(root, _box(0.24, 0.09, 0.42), body, Vector3(0, 0.12, 0))
			else:
				var mi := _add(root, _sphere(0.2), body, Vector3(0, 0.13, 0))
				mi.scale = Vector3(0.65, 0.4, 1.1)
			var tur := Node3D.new()
			tur.name = "Turret"
			tur.position = Vector3(0, 0.2, -0.04)
			root.add_child(tur)
			_add(tur, _box(0.06, 0.06, 0.08), dark, Vector3.ZERO)
			_add(tur, _box(0.025, 0.025, 0.16), metal, Vector3(0, 0, 0.1))
		"panzer":
			for x in [-0.19, 0.19]:
				_add(root, _box(0.1, 0.12, 0.58), metal, Vector3(x, 0.06, 0))
			if fac == 0:
				_add(root, _box(0.34, 0.12, 0.54), body, Vector3(0, 0.15, 0))
			else:
				var hull := _add(root, _sphere(0.3), body, Vector3(0, 0.14, 0))
				hull.scale = Vector3(0.6, 0.3, 0.95)
			var tur := Node3D.new()
			tur.name = "Turret"
			tur.position = Vector3(0, 0.25, -0.03)
			root.add_child(tur)
			if fac == 0:
				_add(tur, _box(0.22, 0.09, 0.24), dark, Vector3.ZERO)
			else:
				_add(tur, _sphere(0.13, 0.13, true), dark, Vector3(0, -0.04, 0))
			_add(tur, _box(0.04, 0.04, 0.36), metal, Vector3(0, 0.0, 0.25))
		"artillerie":
			for x in [-0.17, 0.17]:
				_add(root, _box(0.09, 0.1, 0.56), metal, Vector3(x, 0.05, 0))
			if fac == 0:
				_add(root, _box(0.3, 0.09, 0.56), body, Vector3(0, 0.13, 0))
			else:
				_add(root, _cyl(0.17, 0.2, 0.09, 6), body, Vector3(0, 0.13, 0))
			_add(root, _box(0.26, 0.04, 0.1), dark, Vector3(0, 0.12, -0.3))   # Stützsporn hinten
			var gun := Node3D.new()
			gun.name = "Turret"
			gun.position = Vector3(0, 0.2, -0.1)
			root.add_child(gun)
			_add(gun, _box(0.2, 0.12, 0.2), dark, Vector3.ZERO)
			# langes, steil angestelltes Rohr
			_add(gun, _cyl(0.028, 0.034, 0.62, 8), metal, Vector3(0, 0.17, 0.26), Vector3(PI / 2 - 0.5, 0, 0))
			_add(gun, _cyl(0.04, 0.04, 0.06, 8), metal, Vector3(0, 0.31, 0.52), Vector3(PI / 2 - 0.5, 0, 0))
		"flak":
			for x in [-0.16, 0.16]:
				for z in [-0.16, 0.0, 0.16]:
					_add(root, _cyl(0.06, 0.06, 0.06, 10), metal, Vector3(x, 0.06, z), Vector3(0, 0, PI / 2))
			if fac == 0:
				_add(root, _box(0.28, 0.1, 0.48), body, Vector3(0, 0.14, 0))
			else:
				var fh := _add(root, _sphere(0.24), body, Vector3(0, 0.14, 0))
				fh.scale = Vector3(0.62, 0.36, 1.0)
			var ft := Node3D.new()
			ft.name = "Turret"
			ft.position = Vector3(0, 0.24, -0.02)
			root.add_child(ft)
			_add(ft, _cyl(0.1, 0.12, 0.08, 8), dark, Vector3.ZERO)
			# Zwillingsrohre, nach oben gerichtet
			for x in [-0.05, 0.05]:
				_add(ft, _cyl(0.014, 0.014, 0.34, 6), metal, Vector3(x, 0.1, 0.13), Vector3(PI / 2 - 0.7, 0, 0))
			_add(ft, _box(0.16, 0.05, 0.05), dark, Vector3(0, 0.03, 0.02))
		"heli":
			var glass := _mat(Color(0.15, 0.2, 0.26))
			if fac == 0:
				_add(root, _box(0.2, 0.17, 0.36), body, Vector3(0, 0.02, 0.02))
				_add(root, _box(0.16, 0.12, 0.14), glass, Vector3(0, 0.03, 0.24))
			else:
				var hb := _add(root, _sphere(0.2), body, Vector3(0, 0.02, 0.04))
				hb.scale = Vector3(0.6, 0.5, 1.05)
				var hg := _add(root, _sphere(0.1), glass, Vector3(0, 0.04, 0.2))
				hg.scale = Vector3(0.85, 0.7, 1.0)
			_add(root, _box(0.05, 0.05, 0.42), dark, Vector3(0, 0.05, -0.34))        # Heckausleger
			_add(root, _box(0.02, 0.14, 0.07), dark, Vector3(0, 0.12, -0.53))        # Seitenleitwerk
			_add(root, _box(0.012, 0.16, 0.03), metal, Vector3(0.035, 0.1, -0.5))    # Heckrotor
			_add(root, _box(0.36, 0.02, 0.07), dark, Vector3(0, -0.02, 0.0))         # Stummelflügel
			for x in [-0.17, 0.17]:
				_add(root, _cyl(0.025, 0.025, 0.16, 6), metal, Vector3(x, -0.05, 0.02), Vector3(PI / 2, 0, 0))
			for x in [-0.09, 0.09]:
				_add(root, _box(0.015, 0.015, 0.34), metal, Vector3(x, -0.12, 0.02))   # Kufen
			_add(root, _box(0.02, 0.02, 0.1), metal, Vector3(0, -0.07, 0.28))        # Bugkanone
			_add(root, _cyl(0.018, 0.018, 0.08, 6), metal, Vector3(0, 0.13, 0.02))
			var rotor := Node3D.new()
			rotor.name = "Rotor"
			rotor.position = Vector3(0, 0.17, 0.02)
			root.add_child(rotor)
			_add(rotor, _box(0.86, 0.008, 0.045), metal, Vector3.ZERO)
			_add(rotor, _box(0.045, 0.008, 0.86), metal, Vector3.ZERO)
		"baufahrzeug":
			for x in [-0.22, 0.22]:
				_add(root, _box(0.1, 0.12, 0.7), metal, Vector3(x, 0.06, 0))
			if fac == 0:
				_add(root, _box(0.42, 0.24, 0.66), body, Vector3(0, 0.22, 0))
			else:
				_add(root, _cyl(0.2, 0.2, 0.6, 14), body, Vector3(0, 0.25, 0), Vector3(PI / 2, 0, 0))
			_add(root, _box(0.3, 0.14, 0.16), dark, Vector3(0, 0.4, 0.22))
			_add(root, _cyl(0.03, 0.03, 0.4, 6), metal, Vector3(0.12, 0.52, -0.2))
			_add(root, _box(0.04, 0.04, 0.4), metal, Vector3(0.12, 0.72, -0.05))


func _make_building(root: Node3D, type: String, col: Color, fac: int) -> void:
	var body := _mat(col)
	var dark := _mat(col.darkened(0.5))
	var light := _mat(col.lightened(0.25))
	var metal := _mat(Color(0.3, 0.31, 0.33))
	var concrete := _mat(Color(0.55, 0.55, 0.52))
	var plate := _add(root, prism_mesh(0.9), concrete, Vector3.ZERO)
	plate.scale = Vector3(1, 0.06, 1)
	match type:
		"bauhof":
			if fac == 0:
				_add(root, _box(1.0, 0.4, 0.8), body, Vector3(0, 0.26, 0))
				_add(root, _box(0.45, 0.28, 0.4), dark, Vector3(-0.2, 0.6, 0))
			else:
				_add(root, _sphere(0.62, 0.62, true), body, Vector3(0, 0.06, 0))
				_add(root, _cyl(0.2, 0.25, 0.25, 14), dark, Vector3(0, 0.75, 0))
			_add(root, _cyl(0.04, 0.05, 1.0, 6), metal, Vector3(0.38, 0.56, 0.3))
			_add(root, _box(0.8, 0.05, 0.05), metal, Vector3(0.1, 1.05, 0.3))
			_add(root, _box(0.03, 0.3, 0.03), metal, Vector3(-0.25, 0.88, 0.3))
		"kaserne":
			if fac == 0:
				_add(root, _box(0.9, 0.32, 0.56), body, Vector3(0, 0.22, 0))
				var roof := PrismMesh.new()
				roof.size = Vector3(0.96, 0.24, 0.62)
				_add(root, roof, dark, Vector3(0, 0.5, 0))
			else:
				_add(root, _sphere(0.36, 0.36, true), body, Vector3(-0.28, 0.06, 0))
				_add(root, _sphere(0.36, 0.36, true), body, Vector3(0.28, 0.06, 0))
				_add(root, _cyl(0.06, 0.06, 0.2, 8), dark, Vector3(0, 0.3, 0))
			_add(root, _box(0.18, 0.2, 0.02), _mat(Color(0.1, 0.1, 0.1)), Vector3(0, 0.16, 0.3))
		"fabrik":
			if fac == 0:
				_add(root, _box(1.15, 0.5, 0.85), body, Vector3(0, 0.3, 0))
				_add(root, _box(0.6, 0.12, 0.88), light, Vector3(0, 0.6, 0))
			else:
				_add(root, _cyl(0.45, 0.45, 1.1, 18), body, Vector3(0, 0.45, 0), Vector3(0, 0, PI / 2))
			_add(root, _box(0.5, 0.32, 0.02), _mat(Color(0.12, 0.12, 0.12)), Vector3(0, 0.22, 0.44))
			for x in [-0.35, -0.15]:
				_add(root, _cyl(0.06, 0.07, 0.5, 8), metal, Vector3(x, 0.8, -0.25))
		"flugplatz":
			var pad := _mat(Color(0.2, 0.21, 0.23))
			var mark := _mat(Color(0.92, 0.9, 0.75))
			_add(root, _cyl(0.5, 0.5, 0.03, 6 if fac == 0 else 24), pad, Vector3(0.12, 0.075, 0.1))
			# Landemarkierung H
			for x in [-0.1, 0.1]:
				_add(root, _box(0.045, 0.01, 0.28), mark, Vector3(0.12 + x, 0.095, 0.1))
			_add(root, _box(0.2, 0.01, 0.045), mark, Vector3(0.12, 0.095, 0.1))
			# Kontrollturm
			if fac == 0:
				_add(root, _box(0.2, 0.5, 0.2), body, Vector3(-0.52, 0.3, -0.4))
				_add(root, _box(0.28, 0.12, 0.28), light, Vector3(-0.52, 0.61, -0.4))
				_add(root, _box(0.3, 0.03, 0.3), dark, Vector3(-0.52, 0.685, -0.4))
			else:
				_add(root, _cyl(0.09, 0.12, 0.5, 12), body, Vector3(-0.52, 0.3, -0.4))
				_add(root, _sphere(0.17, 0.2, true), light, Vector3(-0.52, 0.55, -0.4))
			_add(root, _cyl(0.012, 0.012, 0.3, 6), metal, Vector3(-0.52, 0.85, -0.4))
			_add(root, _box(0.34, 0.14, 0.22), dark, Vector3(-0.2, 0.12, -0.52))   # Hangar
		"turm":
			_add(root, _cyl(0.28, 0.34, 0.36, 8 if fac == 0 else 16), concrete, Vector3(0, 0.24, 0))
			var tur := Node3D.new()
			tur.name = "Turret"
			tur.position = Vector3(0, 0.5, 0)
			root.add_child(tur)
			if fac == 0:
				_add(tur, _box(0.3, 0.16, 0.32), body, Vector3.ZERO)
			else:
				_add(tur, _sphere(0.2), body, Vector3.ZERO)
			_add(tur, _box(0.06, 0.06, 0.5), metal, Vector3(0, 0.02, 0.3))
