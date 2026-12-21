class_name CameraRig
extends Node3D
## Draufsicht-Kamera: Tasten (siehe Keys)/Pfeile/Bildschirmrand schwenken, Tasten oder
## mittlere Maustaste drehen und neigen, Mausrad zoomen.

var cam: Camera3D
var grid: HexGrid
var target := Vector3.ZERO
var yaw := 0.0
var pitch := -0.95
var dist := 14.0
var demo := false          # Hauptmenü: Kamera kreist von selbst, keine Eingaben
var spin := 0.035          # Drehung pro Sekunde in der Demo
var locked := false        # Pausenmenü offen: keine Eingaben
var _rot_drag := false
var _rotate_mode := false
var _mouse_seen := false  # Randscrollen erst nach echter Mausbewegung


func _ready() -> void:
	cam = Camera3D.new()
	cam.fov = 45.0
	cam.far = 500.0
	add_child(cam)
	cam.current = true


## So weit lässt sich herauszoomen: bis die ganze Karte im Bild ist, mindestens aber 60
func max_dist() -> float:
	return 60.0 if grid == null else maxf(60.0, grid.h * Defs.ROW_H * 1.1)


func focus(p: Vector3) -> void:
	target = Vector3(p.x, 0.0, p.z)


func _process(delta: float) -> void:
	if demo:
		yaw += spin * delta
		var o := Vector3(0, 0, dist).rotated(Vector3.RIGHT, pitch).rotated(Vector3.UP, yaw)
		cam.position = target + o
		cam.look_at(target, Vector3.UP)
		return
	var mv := Vector2.ZERO
	var vp := get_viewport()
	# beim Chatten und im Pausenmenü nicht scrollen
	var keys := not locked and not (vp.gui_get_focus_owner() is LineEdit)
	if keys and (Keys.held("cam_up") or Input.is_key_pressed(KEY_UP)):
		mv.y -= 1.0
	if keys and (Keys.held("cam_down") or Input.is_key_pressed(KEY_DOWN)):
		mv.y += 1.0
	if keys and (Keys.held("cam_left") or Input.is_key_pressed(KEY_LEFT)):
		mv.x -= 1.0
	if keys and (Keys.held("cam_right") or Input.is_key_pressed(KEY_RIGHT)):
		mv.x += 1.0
	var mp := vp.get_mouse_position()
	var sz := vp.get_visible_rect().size
	var edge_on: bool = not locked and bool(GameSettings.get_v("game/edge_scroll"))
	if edge_on and _mouse_seen and DisplayServer.window_is_focused() and Rect2(Vector2.ZERO, sz).has_point(mp):
		var edge := 6.0
		if mp.x < edge:
			mv.x -= 1.0
		elif mp.x > sz.x - edge:
			mv.x += 1.0
		if mp.y < edge:
			mv.y -= 1.0
		elif mp.y > sz.y - edge:
			mv.y += 1.0
	if keys and Keys.held("rot_left"):
		yaw += 1.8 * delta
	if keys and Keys.held("rot_right"):
		yaw -= 1.8 * delta
	var fwd := Vector3(0, 0, -1).rotated(Vector3.UP, yaw)
	var right := Vector3(1, 0, 0).rotated(Vector3.UP, yaw)
	if mv != Vector2.ZERO:
		var speed: float = 0.9 * float(GameSettings.get_v("game/cam_speed")) / 100.0
		target += (right * mv.x - fwd * mv.y).normalized() * dist * speed * delta
	if grid != null:
		target.x = clampf(target.x, 0.0, grid.w * Defs.HEX_W)
		target.z = clampf(target.z, 0.0, grid.h * Defs.ROW_H)
	var off := Vector3(0, 0, dist).rotated(Vector3.RIGHT, pitch).rotated(Vector3.UP, yaw)
	cam.position = target + off
	cam.look_at(target, Vector3.UP)


func _unhandled_input(event: InputEvent) -> void:
	if demo:
		return
	if event is InputEventMouseButton:
		var mb := event as InputEventMouseButton
		if mb.button_index == MOUSE_BUTTON_WHEEL_UP and mb.pressed:
			dist = clampf(dist * 0.9, 5.0, max_dist())
		elif mb.button_index == MOUSE_BUTTON_WHEEL_DOWN and mb.pressed:
			dist = clampf(dist * 1.1, 5.0, max_dist())
		elif mb.button_index == MOUSE_BUTTON_MIDDLE:
			_rot_drag = mb.pressed
			_rotate_mode = mb.shift_pressed
	if event is InputEventMouseMotion:
		_mouse_seen = true
	if event is InputEventMouseMotion and _rot_drag:
		var mm := event as InputEventMouseMotion
		if _rotate_mode:
			# Shift + mittlere Maustaste: drehen und neigen
			yaw -= mm.relative.x * 0.006
			pitch = clampf(pitch - mm.relative.y * 0.004, -1.45, -0.35)
		else:
			# Mittlere Maustaste: Karte greifen und verschieben
			var k := dist * 0.0012
			var fwd := Vector3(0, 0, -1).rotated(Vector3.UP, yaw)
			var right := Vector3(1, 0, 0).rotated(Vector3.UP, yaw)
			target += -right * mm.relative.x * k + fwd * mm.relative.y * k


## Liefert das Hexfeld unter einer Bildschirmposition (-1 wenn keins).
func pick_hex(sp: Vector2) -> int:
	if grid == null:
		return -1
	var o := cam.project_ray_origin(sp)
	var d := cam.project_ray_normal(sp)
	if absf(d.y) < 0.0001:
		return -1
	var y := 0.2
	var hx := -1
	for k in 3:
		var t := (y - o.y) / d.y
		var p := o + d * t
		hx = grid.pick(p.x, p.z)
		if hx < 0:
			return -1
		y = grid.top_y(hx)
	return hx
