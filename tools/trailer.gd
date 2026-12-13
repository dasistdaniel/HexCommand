extends SceneTree
## Nimmt den Trailer auf: Gefechte KI gegen KI mit geführter Kamera, ein Abschnitt Basisbau mit HUD,
## Texteinblendungen. Aufruf über tools/make_trailer.sh (Godot schreibt Bild für Bild ein Video).
## Zum Ansehen ohne Aufnahme: godot --path . --script res://tools/trailer.gd

const FPS := 30.0
# Szenenbeginn in Sekunden
const T_CONQUER := 4.5
const T_BASE := 12.5
const T_BATTLE := 21.5
const T_HELI := 30.0
const T_WIDE := 37.5
const T_END := 42.0
const T_STOP := 47.0
const CUTS := [T_CONQUER, T_BASE, T_BATTLE, T_HELI, T_WIDE, T_END]
const CAPTIONS := [
	[T_CONQUER + 0.5, T_BASE - 0.4, "Erobere die Karte – Feld für Feld", 0.7],
	[T_BASE + 0.5, T_BATTLE - 0.4, "Bau deine Basis", 0.2],
	[T_BATTLE + 0.5, T_HELI - 0.4, "Panzer, Artillerie, Infanterie", 0.7],
	[T_HELI + 0.5, T_WIDE - 0.4, "Hubschrauber und Luftabwehr", 0.7],
	[T_WIDE + 0.4, T_END - 0.4, "Gegen die KI oder mit bis zu 4 Spielern", 0.7],
]

var main: Node
var frame := 0
var f0 := -1                 # erstes Bild des eigentlichen Trailers
var phase := ""
var ga: GameState            # Welt A: vier KIs
var va: WorldView
var ra: CameraRig
var gb: GameState            # Welt B: Einzelspiel mit HUD
var layer: CanvasLayer
var black: ColorRect
var title: Control
var caption: Label
var shots: Array = []        # [Zeit, Position] der letzten Schüsse in Welt A
var arena: Array = []
var helis: Array = []
var acc := 0.0
var base_b := -1
var turm_hex := -1
var _did: Dictionary = {}


func _initialize() -> void:
	change_scene_to_file("res://scenes/main.tscn")


func once(key: String) -> bool:
	if _did.has(key):
		return false
	_did[key] = true
	return true


func _process(_delta: float) -> bool:
	frame += 1
	if frame == 10:
		_setup()
	if frame <= 10:
		return false
	if f0 < 0:
		# erst loslegen, wenn die Musik fertig berechnet ist
		var m: AudioStreamPlayer = main.audio._music
		if m.stream != null:
			main.audio.set_music_level(2)
			m.play(0.0)
			f0 = frame
			print("START_FRAME ", f0)
		return false
	var t := (frame - f0) / FPS
	if frame % 2 == 0:
		main.audio._cool.clear()   # Ton-Sperren hängen an der echten Uhr, die Aufnahme nicht
	_timeline(t)
	_overlay(t)
	if t >= T_STOP:
		print("END_FRAME ", frame)
		quit()
	return false


# ---------------------------------------------------------------- Aufbau

func _setup() -> void:
	main = current_scene
	main.hud.close_menu()
	main.stop_demo()
	main.audio.voice_on = false
	var players: Array = []
	for k in 4:
		players.append({"name": "KI %d" % (k + 1), "color": Defs.COLORS[[0, 1, 2, 4][k]], "faction": k % 2, "ai": true, "difficulty": 2})
	ga = GameState.new()
	main.add_child(ga)
	ga.setup({"w": 44, "h": 32, "seed": 4711, "win": 99.0, "players": players})
	ga.running = true
	for s in int(430.0 / Defs.TICK):   # Vorlauf: Basen und Fronten sollen schon stehen
		ga.step(Defs.TICK)
		ga.events.clear()
	va = WorldView.new()
	va.spectator = true
	main.add_child(va)
	va.setup(ga, 0)
	va.fx_event.connect(_on_fx)
	va.fx_event.connect(main.audio.on_fx_event)
	ra = CameraRig.new()
	ra.demo = true
	main.add_child(ra)
	ra.grid = ga.grid
	_listen_a()
	arena = _arena(ga)
	_build_overlay()


func _listen_a() -> void:
	main.audio.game = ga
	main.audio.rig = ra
	main.audio.pid = 0


func _on_fx(ev: Dictionary) -> void:
	if ev["t"] == "shot" and arena.size() == 2:
		# nur das gestellte Gefecht zählt, nicht die Kämpfe der KIs anderswo auf der Karte
		var mid: Vector3 = (ga.grid.center(arena[0]) + ga.grid.center(arena[1])) * 0.5
		var b: Vector3 = ev["b"]
		if Vector2(b.x - mid.x, b.z - mid.z).length() > 11.0:
			return
		shots.append([ga.time, ev["b"]])
		if shots.size() > 200:
			shots = shots.slice(100)


func _map_center(g: GameState) -> Vector3:
	return Vector3(g.grid.w * Defs.HEX_W * 0.5, 0, g.grid.h * Defs.ROW_H * 0.5)


func _cam(target: Vector3, dist: float, pitch: float, yaw: float, smooth := 1.0) -> void:
	ra.target = ra.target.lerp(Vector3(target.x, 0, target.z), smooth)
	ra.dist = dist
	ra.pitch = pitch
	ra.yaw = yaw


func _fast(g: GameState, factor: float) -> void:
	acc += (factor - 1.0) / FPS
	while acc >= Defs.TICK:
		acc -= Defs.TICK
		g.step(Defs.TICK)


func _spawn(g: GameState, pid: int, type: String, n: int, center: int) -> Array:
	var out: Array = []
	for k in n:
		var hx := g._free_hex_near(center, int(Defs.UNITS[type]["slots"]))
		if hx < 0:
			hx = center
		var u := g.spawn_unit(pid, type, hx, g.grid.center(hx))
		u.pos.y = g.grid.top_y(hx)
		u.auto_mode = 0
		out.append(u)
	return out


func _ids(units: Array) -> Array:
	var out: Array = []
	for u in units:
		out.append(u.id)
	return out


## Zwei Punkte auf offener Ebene, sechs Felder auseinander, möglichst mitten auf der Karte
func _arena(g: GameState) -> Array:
	var grid: HexGrid = g.grid
	var mid := grid.pick(_map_center(g).x, _map_center(g).z)
	var best: Array = []
	var best_s := INF
	for a in grid.n:
		if not _open(grid, a):
			continue
		for b in grid.in_radius(a, 6):
			if b <= a or grid.dist(a, b) != 6 or not _open(grid, b):
				continue
			if grid.find_path(a, b).size() > 7:
				continue
			var s := float(grid.dist(a, mid) + grid.dist(b, mid))
			if s < best_s:
				best_s = s
				best = [a, b]
	return best


func _open(grid: HexGrid, i: int) -> bool:
	if grid.terrain[i] != Defs.T_PLAIN or grid.building[i] != 0:
		return false
	var ok := 0
	for j in grid.in_radius(i, 2):
		if grid.terrain[j] == Defs.T_PLAIN and grid.building[j] == 0:
			ok += 1
	return ok >= 16


# ---------------------------------------------------------------- Ablauf

func _timeline(t: float) -> void:
	var c := _map_center(ga)
	if t < T_CONQUER:
		# Titel: weiter Blick, langsam kreisend
		_cam(c, lerpf(40.0, 34.0, t / T_CONQUER), -0.8, 0.4 + t * 0.05)
		_fast(ga, 2.0)
	elif t < T_BASE:
		# Eroberung: im Zeitraffer über die Karte
		var k := (t - T_CONQUER) / (T_BASE - T_CONQUER)
		var from := c + Vector3(-12, 0, 6)
		var to := c + Vector3(10, 0, -5)
		_cam(from.lerp(to, k), lerpf(25.0, 20.0, k), -0.74, 0.9 + k * 0.5)
		_fast(ga, 6.0)
	elif t < T_BATTLE:
		_scene_base(t - T_BASE)
	elif t < T_HELI:
		_scene_battle(t - T_BATTLE)
	elif t < T_WIDE:
		_scene_heli(t - T_HELI)
	else:
		# Weite Sicht: vier Spieler, dann der Schlusstitel
		if once("wide"):
			ra.target = c
		_cam(c, lerpf(30.0, 38.0, (t - T_WIDE) / (T_STOP - T_WIDE)), -0.85, 2.2 + (t - T_WIDE) * 0.06)
		_fast(ga, 3.0)


func _scene_base(t: float) -> void:
	if once("base"):
		va.visible = false
		ga.paused = true
		main.threaded = false   # die Aufnahme rechnet die Schritte selbst
		main.start_game({"w": 32, "h": 24, "seed": 2024, "win": 60.0, "players": [
			{"name": "Du", "color": Defs.COLORS[0], "faction": 0, "ai": false},
			{"name": "KI", "color": Defs.COLORS[1], "faction": 1, "ai": true, "difficulty": 1}]})
		gb = main.game
		main.audio.voice_on = false
		main.input.set_process_unhandled_input(false)
		main.rig.locked = true
		main.hud.msg_box.visible = false
		var p: PlayerState = gb.players[0]
		for e in gb.ents.values():
			if e.owner_id == 0 and e.type == "bauhof":
				base_b = e.hex
		for b in ["kaserne", "fabrik"]:
			var hx := -1
			for i in gb.grid.in_radius(base_b, 2):
				if gb.grid.dist(i, base_b) == 2 and gb.can_place(p, b, i) == "":
					var free := true
					for nb in gb.grid.nbs[i]:
						if gb.grid.building[nb] != 0:
							free = false
					if free:
						hx = i
						break
			if hx >= 0:
				gb.spawn_building(0, b, hx)
		_spawn(gb, 0, "panzer", 2, base_b)
		_spawn(gb, 0, "schuetze", 4, base_b)
		p.credits = 6200.0
		gb.submit_command({"type": "queue", "player": 0, "item": "turm"})
		for s in 400:
			gb.step(Defs.TICK)
			if p.queues["bld"]["ready"]:
				break
		gb.events.clear()
		var mid := gb.grid.pick(_map_center(gb).x, _map_center(gb).z)
		var best := INF
		for i in gb.grid.in_radius(base_b, 4):
			if gb.can_place(p, "turm", i) == "" and gb.grid.dist(i, base_b) >= 2:
				var free := true
				for nb in gb.grid.nbs[i]:
					if gb.grid.building[nb] != 0:
						free = false
				var s := float(gb.grid.dist(i, mid))
				if free and s < best:
					best = s
					turm_hex = i
		for item in ["schuetze", "schuetze", "raketen"]:
			gb.submit_command({"type": "queue", "player": 0, "item": item})
		for item in ["panzer", "flak"]:
			gb.submit_command({"type": "queue", "player": 0, "item": item})
		main.hud._set_cat("veh")
		main.rig.focus(gb.grid.center(base_b))
		main.rig.pitch = -0.78
	var p2: PlayerState = gb.players[0]
	main.rig.dist = lerpf(9.5, 8.0, t / (T_BATTLE - T_BASE))
	main.rig.yaw = 0.5 + t * 0.03
	_fast(gb, 2.2)
	if t > 0.7 and t < 2.0 and turm_hex >= 0:
		main.view.show_ghost(turm_hex, true)
	if t >= 2.0 and once("place") and turm_hex >= 0:
		main.view.hide_ghost()
		gb.submit_command({"type": "place", "player": 0, "item": "turm", "hex": turm_hex})
		main.audio.ui("place")
	if t >= 3.4 and once("select"):
		for e in gb.ents.values():
			if e.owner_id == 0 and e.kind == "unit" and float(e.def["dmg"]) > 0.0:
				main.view.selected[e.id] = true
		main.audio.ui("select")
	if t >= 4.6 and once("move"):
		var mid2 := gb.grid.pick(_map_center(gb).x, _map_center(gb).z)
		var dest := base_b
		for i in gb.grid.in_radius(base_b, 4):
			if gb.grid.walkable(i) and gb.grid.dist(i, mid2) < gb.grid.dist(dest, mid2):
				dest = i
		gb.submit_command({"type": "move", "player": 0, "units": main.view.selected.keys(), "hex": dest})
		main.view.marker(dest, Color(0.3, 1, 0.3))
		main.audio.ui("move")
	if t >= 6.2 and once("tab"):
		main.hud._set_cat("inf")
	if p2.credits < 400.0:
		p2.credits = 900.0


func _back_to_a() -> void:
	main._teardown_world()
	gb = null
	va.visible = true
	ga.paused = false
	ra.cam.make_current()
	_listen_a()


func _scene_battle(t: float) -> void:
	if once("battle"):
		_back_to_a()
		# Zwei Armeen auf offener Fläche gegeneinander
		var a: int = arena[0]
		var b: int = arena[1]
		var mine: Array = _spawn(ga, 0, "panzer", 6, a) + _spawn(ga, 0, "artillerie", 2, a) \
			+ _spawn(ga, 0, "schuetze", 12, a) + _spawn(ga, 0, "raketen", 5, a)
		var theirs: Array = _spawn(ga, 1, "panzer", 6, b) + _spawn(ga, 1, "schuetze", 14, b) \
			+ _spawn(ga, 1, "raketen", 5, b) + _spawn(ga, 1, "scharf", 3, b) + _spawn(ga, 1, "buggy", 2, b)
		ga._rebuild_hex_units()
		ga.submit_command({"type": "move", "player": 0, "units": _ids(mine), "hex": b, "amove": true})
		ga.submit_command({"type": "move", "player": 1, "units": _ids(theirs), "hex": a, "amove": true})
		ra.target = (ga.grid.center(a) + ga.grid.center(b)) * 0.5
		shots.clear()
	_cam(_action(), lerpf(10.0, 8.0, t / (T_HELI - T_BATTLE)), -0.66, 1.2 + t * 0.07, 0.05)
	# Verstärkung aus der Luft macht sich auf den Weg, kurz bevor die Kamera wechselt
	if t >= T_HELI - T_BATTLE - 2.2 and once("helis"):
		var mid := ga.grid.pick(_action().x, _action().z)
		var start := mid
		for i in ga.grid.in_radius(mid, 9):
			if ga.grid.dist(i, mid) == 9 and ga.grid.dist(i, arena[0]) < ga.grid.dist(start, arena[0]) + 6 \
					and ga.grid.dist(i, arena[1]) > ga.grid.dist(start, arena[1]):
				start = i
		helis = _spawn(ga, 0, "heli", 5, start)
		for h in helis:
			h.pos.y += Defs.FLY_HEIGHT
		_spawn(ga, 1, "flak", 2, arena[1])
		ga._rebuild_hex_units()
		ga.submit_command({"type": "move", "player": 0, "units": _ids(helis), "hex": mid, "amove": true})


## Mittelpunkt der Schüsse der letzten anderthalb Sekunden
func _action() -> Vector3:
	var sum := Vector3.ZERO
	var n := 0
	for s in shots:
		if ga.time - float(s[0]) < 1.5:
			sum += s[1]
			n += 1
	if n == 0:
		return (ga.grid.center(arena[0]) + ga.grid.center(arena[1])) * 0.5
	return sum / n


func _scene_heli(t: float) -> void:
	var sum := Vector3.ZERO
	var n := 0
	for h in helis:
		if ga.ents.has(h.id):
			sum += h.pos
			n += 1
	var tgt := _action() if n == 0 else sum / n
	if once("heli_cut"):
		ra.target = Vector3(tgt.x, 0, tgt.z)
	_cam(tgt, lerpf(7.0, 9.0, t / (T_WIDE - T_HELI)), -0.5, 2.6 - t * 0.09, 0.12)
	# Nachschub, damit das Gefecht bis zum Schnitt anhält
	if t >= 3.0 and once("more"):
		var foes: Array = _spawn(ga, 1, "panzer", 4, arena[1]) + _spawn(ga, 1, "raketen", 4, arena[1])
		ga._rebuild_hex_units()
		ga.submit_command({"type": "move", "player": 1, "units": _ids(foes), "hex": arena[0], "amove": true})


# ---------------------------------------------------------------- Einblendungen

func _build_overlay() -> void:
	layer = CanvasLayer.new()
	layer.layer = 60
	root.add_child(layer)
	title = Control.new()
	title.set_anchors_preset(Control.PRESET_FULL_RECT)
	title.mouse_filter = Control.MOUSE_FILTER_IGNORE
	layer.add_child(title)
	var shade := ColorRect.new()
	shade.color = Color(0.03, 0.05, 0.07, 0.45)
	shade.set_anchors_preset(Control.PRESET_FULL_RECT)
	title.add_child(shade)
	var box := VBoxContainer.new()
	box.set_anchors_preset(Control.PRESET_CENTER)
	box.grow_horizontal = Control.GROW_DIRECTION_BOTH
	box.grow_vertical = Control.GROW_DIRECTION_BOTH
	box.alignment = BoxContainer.ALIGNMENT_CENTER
	box.add_theme_constant_override("separation", 6)
	title.add_child(box)
	var name_l := RichTextLabel.new()
	name_l.bbcode_enabled = true
	name_l.fit_content = true
	name_l.scroll_active = false
	name_l.autowrap_mode = TextServer.AUTOWRAP_OFF
	name_l.add_theme_font_size_override("normal_font_size", 124)
	name_l.add_theme_constant_override("outline_size", 14)
	name_l.add_theme_color_override("font_outline_color", Color(0, 0, 0, 0.8))
	name_l.text = "[center]HEX[color=#%s]COMMAND[/color][/center]" % UiStyle.GOLD.to_html(false)
	name_l.custom_minimum_size = Vector2(1100, 0)
	box.add_child(name_l)
	var sub := UiStyle.label("Erobere die Karte, Feld für Feld", 34, Color(0.86, 0.9, 0.94))
	sub.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	sub.add_theme_constant_override("outline_size", 8)
	sub.add_theme_color_override("font_outline_color", Color(0, 0, 0, 0.8))
	box.add_child(sub)

	caption = Label.new()
	caption.anchor_left = 0.0
	caption.anchor_right = 1.0
	caption.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	caption.add_theme_font_size_override("font_size", 50)
	caption.add_theme_constant_override("outline_size", 12)
	caption.add_theme_color_override("font_outline_color", Color(0, 0, 0, 0.85))
	caption.mouse_filter = Control.MOUSE_FILTER_IGNORE
	layer.add_child(caption)

	black = ColorRect.new()
	black.color = Color.BLACK
	black.set_anchors_preset(Control.PRESET_FULL_RECT)
	black.mouse_filter = Control.MOUSE_FILTER_IGNORE
	layer.add_child(black)


func _overlay(t: float) -> void:
	# Blenden: zu Beginn, an jedem Schnitt kurz, am Ende lang
	var a := clampf(1.0 - t / 0.8, 0.0, 1.0)
	for c in CUTS:
		a = maxf(a, clampf(1.0 - absf(t - (float(c) - 0.02)) / 0.22, 0.0, 1.0))
	a = maxf(a, clampf((t - (T_STOP - 1.0)) / 0.9, 0.0, 1.0))
	black.color.a = a
	# Titel am Anfang und am Schluss
	var ta := clampf((t - 0.4) / 0.6, 0.0, 1.0) * clampf((T_CONQUER - 0.3 - t) / 0.5, 0.0, 1.0)
	ta = maxf(ta, clampf((t - T_END - 0.3) / 0.6, 0.0, 1.0))
	title.modulate.a = ta
	title.visible = ta > 0.0
	var ca := 0.0
	for c in CAPTIONS:
		if t >= float(c[0]) and t <= float(c[1]):
			ca = clampf((t - float(c[0])) / 0.35, 0.0, 1.0) * clampf((float(c[1]) - t) / 0.35, 0.0, 1.0)
			caption.text = c[2]
			caption.anchor_top = float(c[3])
			caption.anchor_bottom = float(c[3])
			caption.offset_top = 0
			caption.offset_bottom = 70
	caption.modulate.a = ca
