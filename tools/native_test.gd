extends SceneTree
## Prüft den C++-Teil (native/): Lädt die Bibliothek, und rechnet UnitRenderer dasselbe wie die
## nachvollziehbare GDScript-Fassung hier? Mit Fenster werden auch die Zeichenpuffer verglichen:
##   godot --path . --script res://tools/native_test.gd            (mit --headless nur die Werte)

const SCALE := 1.3

var bad := 0
var rng := RandomNumberGenerator.new()


func _initialize() -> void:
	await process_frame
	if not ClassDB.class_exists("UnitRenderer"):
		print("ERGEBNIS: FEHLER, C++-Bibliothek nicht geladen (native/build.sh ausführen)")
		quit(1)
		return
	_compare()
	print("ERGEBNIS: ", "OK" if bad == 0 else "%d FEHLER" % bad)
	quit(0 if bad == 0 else 1)


func check(ok: bool, what: String, step: int) -> void:
	if not ok:
		bad += 1
		if bad <= 20:
			print("  FEHLER ", what, " in Schritt ", step)


func _mm() -> MultiMesh:
	var m := MultiMesh.new()
	m.transform_format = MultiMesh.TRANSFORM_3D
	m.mesh = BoxMesh.new()
	m.visible_instance_count = 0
	return m


func _turned(angle: float, at: Vector3) -> Transform3D:
	return Transform3D(Basis(Vector3.UP, angle).scaled(Vector3.ONE * SCALE), at)


## Zufällige Einheiten kommen, gehen und bewegen sich; nach jedem Bild alles vergleichen
func _compare() -> void:
	rng.seed = 5
	var forest := PackedByteArray()
	var sight := PackedByteArray()
	for i in 100:
		forest.append(rng.randi() % 2)
		sight.append(rng.randi() % 3)
	var mms := [_mm(), _mm(), _mm(), _mm(), _mm(), _mm()]   # 2 Rümpfe, Turm, Rotor, 2 Ringe
	var part_pos := [Vector3(0.1, 0.3, -0.05), Vector3(0, 0.5, 0.2)]
	var r: RefCounted = ClassDB.instantiate("UnitRenderer")
	r.setup(forest, SCALE, mms[4].get_rid(), mms[5].get_rid())
	for g in 2:
		r.add_group(mms[g].get_rid(), mms[2 + g].get_rid(), part_pos[g], g == 1)
	var edges := [Plane(Vector3(1, 0, 0), 8.0), Plane(Vector3(0, 0, -1), 8.0)]
	var units := {}
	var next_id := 1
	for step in 400:
		if step % 3 == 0:
			for id in units.keys():
				if rng.randf() < 0.05:
					units.erase(id)
			for k in rng.randi() % 12:
				units[next_id] = {"group": rng.randi() % 2, "owner": rng.randi() % 2, "ring": rng.randi() % 2,
					"air": rng.randf() < 0.3, "new": true, "tur": 0.0, "spin": 0.0}
				next_id += 1
			_stand(r, units, step)
		check(r.count() == units.size(), "Anzahl der Einheiten", step)

		var selected := PackedInt32Array()
		for id in units:
			if rng.randf() < 0.3:
				selected.append(id)
		var delta := rng.randf_range(0.005, 0.03)
		r.update(delta, edges, PackedByteArray([1, 0]), sight, selected)

		var want := [[], [], [], [], [], []]
		var k := clampf(delta * 12.0, 0.0, 1.0)
		for id in units:
			var u: Dictionary = units[id]
			var lvl := sight[u.hex]
			var seen: bool = u.owner == 0 or (lvl > 0 and (lvl > 1 or u.air or forest[u.hex] == 0))
			var off := not seen
			for pl: Plane in edges:
				off = off or pl.distance_to(u.target) > 2.0
			check(r.is_seen(id) == seen and r.is_shown(id) != off, "Sichtbarkeit", step)
			if off:
				u.pos = u.target
				u.rot = u.facing
				continue
			u.pos = u.pos.lerp(u.target, k)
			u.rot = lerp_angle(u.rot, u.facing, k)
			check(u.pos.distance_to(r.get_pos(id)) < 0.001, "Position", step)
			var tf := _turned(u.rot, u.pos)
			want[u.group].append(tf)
			var angle: float = u.rot
			if u.group == 1:
				u.spin = fmod(u.spin + delta * 28.0, TAU)
				angle += u.spin
			else:
				u.tur = lerp_angle(u.tur, u.aim - u.rot, k)
				angle += u.tur
			want[2 + u.group].append(_turned(angle, tf * part_pos[u.group]))
			if selected.has(id):
				want[4 + u.ring].append(tf.translated_local(Vector3(0, 0.03, 0)))
		if DisplayServer.get_name() != "headless":
			for j in 6:
				_compare_buffer(mms[j].get_rid(), want[j], step)


## Neuen Spielstand übergeben, wie WorldView._take_stand()
func _stand(r: RefCounted, units: Dictionary, step: int) -> void:
	var ids := PackedInt32Array()
	var hexes := PackedInt32Array()
	var pos := PackedVector3Array()
	var vals := PackedFloat32Array()
	for id in units:
		var u: Dictionary = units[id]
		u.hex = rng.randi() % 100
		u.target = Vector3(rng.randf_range(-12, 12), rng.randf(), rng.randf_range(-12, 12))
		u.facing = rng.randf_range(-PI, PI)
		u.aim = rng.randf_range(-PI, PI)
		ids.append(id)
		hexes.append(u.hex)
		pos.append(u.target)
		vals.append_array([1.0, u.facing, u.aim])
	for id in r.sync(ids, hexes, pos, vals):
		var u: Dictionary = units[id]
		check(u.new, "Einheit war schon bekannt", step)
		u.new = false
		u.pos = u.target
		u.rot = u.facing
		r.add_unit(id, u.group, u.owner, u.ring, u.air, u.hex, u.target, u.facing, u.aim)


func _compare_buffer(rid: RID, want: Array, step: int) -> void:
	var n := RenderingServer.multimesh_get_visible_instances(rid)
	check(n == want.size(), "Zahl der gezeichneten Teile", step)
	if n != want.size():
		return
	var have: Array = []
	for i in n:
		have.append(RenderingServer.multimesh_instance_get_transform(rid, i))
	for w: Transform3D in want:
		var hit := -1
		for i in have.size():
			var h: Transform3D = have[i]
			if h.origin.distance_to(w.origin) < 0.002 and h.basis.x.distance_to(w.basis.x) < 0.005 \
					and h.basis.y.distance_to(w.basis.y) < 0.005 and h.basis.z.distance_to(w.basis.z) < 0.005:
				hit = i
				break
		check(hit >= 0, "Lage eines gezeichneten Teils", step)
		if hit >= 0:
			have.remove_at(hit)
