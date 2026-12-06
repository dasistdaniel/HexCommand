class_name Minimap
extends Control
## Minikarte: Gelände, Gebiet, Einheiten und Kamerausschnitt.
## Linksklick/Ziehen = Kamera dorthin, Rechtsklick = ausgewählte Einheiten dorthin schicken.

var game: GameState
var view: WorldView
var rig: CameraRig
var input: InputController
var pid := 0

var _img: Image
var _tex: ImageTexture
var _t := 0.0
var _world := Vector2.ONE
var _dragging := false


func setup(g: GameState, v: WorldView, r: CameraRig, inp: InputController, player_id: int, max_w: float) -> void:
	game = g
	view = v
	rig = r
	input = inp
	pid = player_id
	var grid := game.grid
	_world = Vector2(grid.w * Defs.HEX_W + Defs.HEX_W * 0.5, grid.h * Defs.ROW_H)
	var h := max_w * _world.y / _world.x
	if h > 220.0:
		h = 220.0
		max_w = h * _world.x / _world.y
	custom_minimum_size = Vector2(max_w, h)
	size = custom_minimum_size
	_img = Image.create(grid.w * 2 + 1, grid.h * 2, false, Image.FORMAT_RGBA8)
	_tex = ImageTexture.create_from_image(_img)
	mouse_filter = Control.MOUSE_FILTER_STOP
	_rebuild_image()


func _process(delta: float) -> void:
	if game == null:
		return
	_t += delta
	if _t >= 0.3:
		_t = 0.0
		_rebuild_image()
	queue_redraw()


func _rebuild_image() -> void:
	var grid := game.grid
	_img.fill(Color(0, 0, 0))
	for i in grid.n:
		var col := i % grid.w
		var row := grid.cr[i]
		var f: float = view.fog[i]
		var c: Color = view.base_cols[i]
		if grid.terrain_ok(i) and f > 0.2:
			var o := grid.tile_owner[i]
			if o >= 0:
				c = c.lerp(game.players[o].color, 0.55 * grid.control[i] / 100.0)
		c = Color(c.r * f, c.g * f, c.b * f)
		var x := col * 2 + (row & 1)
		var y := row * 2
		_img.set_pixel(x, y, c)
		_img.set_pixel(x + 1, y, c)
		_img.set_pixel(x, y + 1, c)
		_img.set_pixel(x + 1, y + 1, c)
	_tex.update(_img)


func _to_map(wp: Vector3) -> Vector2:
	return Vector2((wp.x + Defs.HEX_W * 0.5) / _world.x * size.x, (wp.z + Defs.ROW_H * 0.5) / _world.y * size.y)


func _to_world(mp: Vector2) -> Vector3:
	return Vector3(mp.x / size.x * _world.x - Defs.HEX_W * 0.5, 0.0, mp.y / size.y * _world.y - Defs.ROW_H * 0.5)


func _draw() -> void:
	if game == null:
		return
	draw_rect(Rect2(Vector2.ZERO, size), Color(0, 0, 0))
	draw_texture_rect(_tex, Rect2(Vector2.ZERO, size), false)
	for e in game.ents.values():
		if not game.is_visible_to(e, pid):
			continue
		var p := _to_map(e.pos)
		var c: Color = game.players[e.owner_id].color
		if e.kind == "building":
			draw_rect(Rect2(p - Vector2(3, 3), Vector2(6, 6)), c.lightened(0.3))
			draw_rect(Rect2(p - Vector2(3, 3), Vector2(6, 6)), Color.BLACK, false, 1.0)
		else:
			var s := 1.5 if e.is_infantry() else 2.2
			if view.selected.has(e.id):
				c = Color(0.4, 1, 0.4)
			draw_rect(Rect2(p - Vector2(s, s), Vector2(s * 2, s * 2)), c.lightened(0.2))
	# Kamerausschnitt: Bildschirmecken auf den Boden projizieren
	var vs := get_viewport().get_visible_rect().size
	var pts := PackedVector2Array()
	for sp in [Vector2(0, 0), Vector2(vs.x, 0), Vector2(vs.x, vs.y), Vector2(0, vs.y)]:
		var o := rig.cam.project_ray_origin(sp)
		var d := rig.cam.project_ray_normal(sp)
		if d.y > -0.01:
			d.y = -0.01
		var t := (0.2 - o.y) / d.y
		var mp := _to_map(o + d * t)
		pts.append(Vector2(clampf(mp.x, 0.0, size.x), clampf(mp.y, 0.0, size.y)))
	pts.append(pts[0])
	draw_polyline(pts, Color(1, 1, 1, 0.9), 1.0)
	draw_rect(Rect2(Vector2.ZERO, size), Color(0.4, 0.45, 0.5), false, 1.0)


func _gui_input(event: InputEvent) -> void:
	if game == null:
		return
	if event is InputEventMouseButton:
		var mb := event as InputEventMouseButton
		if mb.button_index == MOUSE_BUTTON_LEFT:
			_dragging = mb.pressed
			if mb.pressed:
				rig.focus(_to_world(mb.position))
			accept_event()
		elif mb.button_index == MOUSE_BUTTON_RIGHT and mb.pressed:
			var w := _to_world(mb.position)
			var hx := game.grid.pick(w.x, w.z)
			if hx >= 0:
				input.issue_move(hx, false)
			accept_event()
	elif event is InputEventMouseMotion and _dragging:
		rig.focus(_to_world((event as InputEventMouseMotion).position))
		accept_event()
