extends SceneTree
## Nimmt den Trailer auf: Gefechte KI gegen KI mit geführter Kamera, Basisbau und Zuschauen mit HUD, eine
## Massenschlacht mit Zähler (Einheiten im Bild, wirklich gezählt), Texteinblendungen. Aufruf über tools/make_trailer.sh (Godot schreibt Bild für Bild ein Video).
## Zum Ansehen ohne Aufnahme: godot --path . --script res://tools/trailer.gd

const FPS := 30.0
# Szenenbeginn in Sekunden
const T_CONQUER := 4.5
const T_BASE := 11.5
const T_BATTLE := 19.0
const T_HELI := 26.0
const T_WATCH := 32.5
const T_MASS := 40.5
const T_END := 57.0
const T_STOP := 63.0
const CUTS := [T_CONQUER, T_BASE, T_BATTLE, T_HELI, T_WATCH, T_MASS]
const MASS_UNITS := 8000     # so viele kämpfen in der Massenszene gleichzeitig
const FAR := 95.0            # Kameraabstand, bei dem die ganze große Karte im Bild ist
const CAPTIONS := [
	[T_CONQUER + 0.5, T_BASE - 0.4, "Sechseckige Karten für bis zu 6 Spieler", 0.78],
	[T_BASE + 0.5, T_BATTLE - 0.4, "Bau deine Basis", 0.2],
	[T_BATTLE + 0.5, T_HELI - 0.4, "Panzer, Artillerie, Infanterie", 0.78],
	[T_HELI + 0.5, T_WATCH - 0.4, "Hubschrauber und Luftabwehr", 0.78],
	[T_WATCH + 0.5, T_MASS - 0.4, "KI gegen KI mit bis zu 4× Tempo", 0.78],
	[T_MASS + 0.6, T_MASS + 3.8, "Und jetzt: richtig große Schlachten", 0.78],
	[T_MASS + 9.0, T_MASS + 12.6, "Tausende Einheiten gleichzeitig", 0.78],
	[T_MASS + 13.0, T_END - 0.1, "Allein, im LAN oder online", 0.78],
]

var main: Node
var frame := 0
var f0 := -1                 # erstes Bild des eigentlichen Trailers
var phase := ""
var ga: GameState            # Welt A: sechs KIs
var va: WorldView
var ra: CameraRig
var gb: GameState            # Welt B: Einzelspiel bzw. Zuschauen mit HUD
var gc: GameState            # Welt C: Massenschlacht
var vc: WorldView
var rc: CameraRig
var front := Vector3.ZERO    # Welt C: hier beginnt die Kamerafahrt
var own_c: Array = []
var types_c: Array = []
var rng := RandomNumberGenerator.new()
var counter: Control
var counter_n: Label
var start_sub: Label
var end_sub: Label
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
	ga = GameState.new()
	main.add_child(ga)
	ga.setup(_cfg(0, 4711, 2))
	ga.running = true
	_rich(ga)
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
	_setup_mass()
	ra.cam.make_current()
	_build_overlay()


func _cfg(size: int, map_seed: int, diff: int) -> Dictionary:
	var players: Array = []
	for k in 6:
		players.append({"name": "KI %d" % (k + 1), "color": Defs.COLORS[k], "faction": k % 2, "ai": true, "difficulty": diff})
	var cfg := NetProto.map_cfg(size, 1, 6)
	cfg.merge({"seed": map_seed, "win": 1000.0, "players": players})
	return cfg


## Welt C wie im Benchmark: große Karte, Felder aufgeteilt, Verstärkung hält die Einheitenzahl
func _setup_mass() -> void:
	rng.seed = 4711
	for ty in Benchmark.MIX.keys():
		for k in Benchmark.MIX[ty]:
			types_c.append(ty)
	gc = GameState.new()
	main.add_child(gc)
	gc.setup(_cfg(2, 4711, 1))
	var bases: Array = gc.ents.values().filter(func(e): return e.type == "bauhof")
	for i in gc.grid.n:
		if gc.grid.terrain_ok(i):
			var best: Entity = bases[0]
			for b in bases:
				if gc.grid.dist(i, b.hex) < gc.grid.dist(i, best.hex):
					best = b
			gc.grid.tile_owner[i] = best.owner_id
			gc.grid.control[i] = 100.0
	for s in int(25.0 / Defs.TICK):
		_reinforce(400)
		gc.step(Defs.TICK)
		gc.events.clear()
	front = _front(gc)
	vc = WorldView.new()
	vc.spectator = true
	main.add_child(vc)
	vc.setup(gc, 0)
	vc.fx_event.connect(main.audio.on_fx_event)
	rc = CameraRig.new()
	rc.demo = true
	rc.spin = 0.0
	main.add_child(rc)
	rc.grid = gc.grid
	gc.paused = true
	vc.visible = false
	print("Massenschlacht: ", _units(gc), " Einheiten")


## Volle Kassen für alle KIs: so ist auf der Karte genug los
func _rich(g: GameState) -> void:
	for p in g.players:
		p.credits = 60000.0


func _units(g: GameState) -> int:
	return g.ents.values().filter(func(e): return e.kind == "unit").size()


## Fehlende Einheiten auf eigenen Feldern ergänzen, aber nie dort, wo die Kamera gerade nah dran ist
func _reinforce(most: int, hide_r := 0.0) -> void:
	for p in 6:
		for b: Entity in gc.core.buildings(p, "bauhof"):
			b.hp = b.max_hp
	var missing := mini(MASS_UNITS - _units(gc), most)
	if missing <= 0:
		return
	if own_c.is_empty() or frame % 30 == 0:
		own_c = range(6).map(func(_p): return [])
		for i in gc.grid.n:
			var o := gc.grid.tile_owner[i]
			if o >= 0 and gc.grid.walkable(i):
				own_c[o].append(i)
	for k in missing:
		var pid := rng.randi() % 6
		if own_c[pid].is_empty():
			continue
		var type: String = types_c[rng.randi() % types_c.size()]
		var at: Vector3 = gc.grid.center(own_c[pid][rng.randi() % own_c[pid].size()])
		if hide_r > 0.0 and Vector2(at.x - front.x, at.z - front.z).length() < hide_r:
			continue
		var hx := gc._free_hex_near(gc.grid.pick(at.x, at.z), int(Defs.UNITS[type]["slots"]))
		if hx >= 0:
			gc.spawn_unit(pid, type, hx, gc.grid.center(hx))


## Feld nahe der Mitte, um das herum möglichst viele Spieler und Einheiten stehen
func _front(g: GameState) -> Vector3:
	var c := g.grid.map_center()
	var us: Array = g.ents.values().filter(func(e): return e.kind == "unit")
	var best := c
	var best_s := -1.0
	for i in g.grid.in_radius(g.grid.pick(c.x, c.z), 12):
		if not g.grid.walkable(i):
			continue
		var p := g.grid.center(i)
		var n := {}
		for u in us:
			if Vector2(u.pos.x - p.x, u.pos.z - p.z).length() < 5.0:
				n[u.owner_id] = int(n.get(u.owner_id, 0)) + 1
		var v: Array = n.values()
		v.sort()
		var s := float(v[-2]) if v.size() > 1 else 0.0
		if s > best_s:
			best_s = s
			best = p
	return best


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
	return g.grid.map_center()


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
	elif t < T_WATCH:
		_scene_heli(t - T_HELI)
	elif t < T_MASS:
		_scene_watch(t - T_WATCH)
	else:
		_scene_mass(t - T_MASS)


## Zuschauen: echte Oberfläche, Tempo wird von 1× auf 2× und 4× gestellt
func _scene_watch(t: float) -> void:
	if once("watch"):
		va.visible = false
		ga.paused = true
		var cfg := _cfg(0, 77, 2)
		cfg["watch"] = true
		cfg["win"] = 60.0
		main.start_game(cfg)
		gb = main.game
		main.audio.voice_on = false
		main.input.set_process_unhandled_input(false)
		main.rig.locked = true
		main.hud.msg_box.visible = false
		_rich(gb)
		for s in int(300.0 / Defs.TICK):
			gb.step(Defs.TICK)
			gb.events.clear()
	if t >= 1.6 and once("2x"):
		main.hud.set_speed(2)
	if t >= 3.2 and once("4x"):
		main.hud.set_speed(4)
	main.rig.target = gb.grid.map_center()
	main.rig.dist = lerpf(36.0, 30.0, t / (T_MASS - T_WATCH))
	main.rig.pitch = -0.85
	main.rig.yaw = 0.3 + t * 0.04


## Massenschlacht: dicht an der Front beginnen und herausziehen, bis die ganze Karte im Bild ist
func _scene_mass(t: float) -> void:
	if once("mass"):
		main._teardown_world()
		gb = null
		vc.visible = true
		gc.paused = false
		rc.cam.make_current()
		main.audio.game = gc
		main.audio.rig = rc
		main.audio.pid = 0
	var k := smoothstep(1.5, 10.5, t)
	rc.dist = 8.0 * pow(FAR / 8.0, k)
	rc.pitch = lerpf(-0.6, -1.12, k)
	rc.yaw = 0.7 + t * 0.045
	var m := gc.grid.map_center()
	var tgt := front.lerp(m, smoothstep(0.35, 1.0, k))
	if t > T_END - T_MASS - 3.5:
		# zum Schluss wieder langsam hinein
		rc.dist = lerpf(FAR, 48.0, smoothstep(T_END - T_MASS - 3.5, T_STOP - T_MASS + 2.0, t))
	# weit draußen etwas tiefer zielen, sonst ragt die Karte unten aus dem Bild
	tgt += Vector3(0, 0, 5.5).rotated(Vector3.UP, rc.yaw) * smoothstep(50.0, FAR, rc.dist)
	rc.target = Vector3(tgt.x, 0, tgt.z)
	_reinforce(120, rc.dist * 1.1 if rc.dist < 30.0 else 0.0)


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
		var mid := ga.grid.pick(_mid_a().x, _mid_a().z)
		var start: int = arena[0]
		# hinter den eigenen Linien, nicht über fremden Basen
		for i in ga.grid.in_radius(mid, 6):
			if ga.grid.dist(i, mid) >= 5 and not ga.grid.tile_owner[i] in [2, 3, 4, 5] \
					and ga.grid.dist(i, arena[1]) > ga.grid.dist(start, arena[1]):
				start = i
		helis = _spawn(ga, 0, "heli", 12, start)
		for h in helis:
			h.pos.y += Defs.FLY_HEIGHT
		_spawn(ga, 1, "flak", 2, arena[1])
		_ground_wave()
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
	# auf das Gefecht schauen und ein Stück mit den Hubschraubern mitgehen
	var sum := _mid_a() * 3.0
	var n := 3
	for h in helis:
		if ga.ents.has(h.id) and h.pos.distance_to(_mid_a()) < 9.0:
			sum += h.pos
			n += 1
	var tgt := sum / n
	if once("heli_cut"):
		ra.target = Vector3(tgt.x, 0, tgt.z)
	_cam(tgt, lerpf(9.0, 11.0, t / (T_WATCH - T_HELI)), -0.55, 2.6 - t * 0.09, 0.12)
	# Nachschub, damit das Gefecht bis zum Schnitt anhält
	for k in 3:
		if t >= 0.8 + k * 1.6 and once("wave%d" % k):
			_ground_wave()
			var more := _spawn(ga, 0, "heli", 4, arena[0])
			for h in more:
				h.pos.y += Defs.FLY_HEIGHT
			helis += more
			ga._rebuild_hex_units()
			ga.submit_command({"type": "move", "player": 0, "units": _ids(more), "hex": arena[1], "amove": true})


func _mid_a() -> Vector3:
	return (ga.grid.center(arena[0]) + ga.grid.center(arena[1])) * 0.5


func _ground_wave() -> void:
	var foes: Array = _spawn(ga, 1, "panzer", 5, arena[1]) + _spawn(ga, 1, "raketen", 3, arena[1]) + _spawn(ga, 1, "schuetze", 6, arena[1])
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
	name_l.add_theme_font_size_override("normal_font_size", 148)
	name_l.add_theme_constant_override("outline_size", 14)
	name_l.add_theme_color_override("font_outline_color", Color(0, 0, 0, 0.8))
	name_l.text = "[center]HEX[color=#%s]COMMAND[/color][/center]" % UiStyle.GOLD.to_html(false)
	name_l.custom_minimum_size = Vector2(1300, 0)
	box.add_child(name_l)
	start_sub = UiStyle.label("Jetzt mit Tausenden Einheiten", 40, Color(0.86, 0.9, 0.94))
	end_sub = UiStyle.label("Kostenlos für Windows, macOS und Linux\ngithub.com/dasistdaniel/HexCommand", 38, Color(0.86, 0.9, 0.94))
	for l: Label in [start_sub, end_sub]:
		l.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
		l.add_theme_constant_override("outline_size", 8)
		l.add_theme_color_override("font_outline_color", Color(0, 0, 0, 0.8))
		box.add_child(l)

	caption = Label.new()
	caption.anchor_left = 0.0
	caption.anchor_right = 1.0
	caption.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	caption.add_theme_font_size_override("font_size", 60)
	caption.add_theme_constant_override("outline_size", 12)
	caption.add_theme_color_override("font_outline_color", Color(0, 0, 0, 0.85))
	caption.mouse_filter = Control.MOUSE_FILTER_IGNORE
	layer.add_child(caption)

	counter = VBoxContainer.new()
	counter.set_anchors_preset(Control.PRESET_CENTER_TOP)
	counter.grow_horizontal = Control.GROW_DIRECTION_BOTH
	counter.offset_top = 48
	counter.add_theme_constant_override("separation", -8)
	counter_n = UiStyle.label("0", 118, UiStyle.GOLD)
	var unit_l := UiStyle.label("Einheiten im Bild", 32, Color(0.9, 0.93, 0.96))
	for l: Label in [counter_n, unit_l]:
		l.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
		l.add_theme_constant_override("outline_size", 14)
		l.add_theme_color_override("font_outline_color", Color(0, 0, 0, 0.85))
		counter.add_child(l)
	layer.add_child(counter)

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
	end_sub.visible = t > T_MASS
	start_sub.visible = not end_sub.visible
	# Zähler: alle Einheiten, die die Kamera gerade sieht
	counter.modulate.a = clampf((t - T_MASS - 0.4) / 0.4, 0.0, 1.0) * clampf((T_END - t) / 0.4, 0.0, 1.0)
	if t >= T_MASS and t < T_END and frame % 3 == 0:
		var fr := rc.cam.get_frustum()
		var n := 0
		for e in gc.ents.values():
			if e.kind == "unit" and not fr.any(func(pl: Plane): return pl.is_point_over(e.pos)):
				n += 1
		counter_n.text = ("%d.%03d" % [n / 1000, n % 1000]) if n >= 1000 else str(n)
		if frame % 30 == 0:
			print("COUNT %.1f s: %d im Bild, %d gesamt" % [t, n, _units(gc)])
	var ca := 0.0
	for c in CAPTIONS:
		if t >= float(c[0]) and t <= float(c[1]):
			ca = clampf((t - float(c[0])) / 0.35, 0.0, 1.0) * clampf((float(c[1]) - t) / 0.35, 0.0, 1.0)
			caption.text = c[2]
			caption.anchor_top = float(c[3])
			caption.anchor_bottom = float(c[3])
			caption.offset_top = 0
			caption.offset_bottom = 84
	caption.modulate.a = ca
