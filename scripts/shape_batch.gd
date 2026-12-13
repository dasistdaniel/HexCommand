class_name ShapeBatch
extends RefCounted
## Viele gleiche 2D-Formen (Rechtecke oder Punkte) mit eigener Farbe auf einmal zeichnen.
## Einzelne draw_rect/draw_circle-Aufrufe kosten bei hunderten Einheiten zu viel Zeit.

var _mm := MultiMesh.new()
var _n := 0


## corners = 4: Rechteck, sonst Vieleck (ab etwa 12 ein Punkt)
func _init(corners: int) -> void:
	var verts := PackedVector3Array()
	var idx := PackedInt32Array()
	for k in corners:
		var v := Vector2.from_angle(TAU * k / corners) * 0.5
		if corners == 4:
			v = [Vector2(-0.5, -0.5), Vector2(0.5, -0.5), Vector2(0.5, 0.5), Vector2(-0.5, 0.5)][k]
		verts.append(Vector3(v.x, v.y, 0))
		if k >= 2:
			idx.append_array([0, k - 1, k])
	var arr: Array = []
	arr.resize(Mesh.ARRAY_MAX)
	arr[Mesh.ARRAY_VERTEX] = verts
	arr[Mesh.ARRAY_INDEX] = idx
	var mesh := ArrayMesh.new()
	mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arr)
	_mm.transform_format = MultiMesh.TRANSFORM_2D
	_mm.use_colors = true
	_mm.mesh = mesh
	_mm.custom_aabb = AABB(Vector3(-10000, -10000, -1), Vector3(20000, 20000, 2))


## Neu beginnen; höchstens capacity Formen bis zum nächsten draw()
func begin(capacity: int) -> void:
	_n = 0
	if capacity > _mm.instance_count:
		_mm.instance_count = maxi(64, capacity * 2)


func add(center: Vector2, size: Vector2, color: Color) -> void:
	_mm.set_instance_transform_2d(_n, Transform2D(Vector2(size.x, 0), Vector2(0, size.y), center))
	_mm.set_instance_color(_n, color)
	_n += 1


func draw(canvas: CanvasItem) -> void:
	_mm.visible_instance_count = _n
	if _n > 0:
		canvas.draw_multimesh(_mm, null)
