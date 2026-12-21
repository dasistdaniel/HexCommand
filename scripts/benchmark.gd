class_name Benchmark
extends CanvasLayer
## Leistungstest: KIs kämpfen gegeneinander, die Zahl der Einheiten steigt in Stufen. Karte, Zahl der KIs
## und Kamera sind wählbar (Einstellungen "bench/..."), Standard: sechs KIs auf der großen Sechseck-Karte.
## Gemessen wird, bis wie viele Einheiten das Spiel 60 bzw. 30 Bilder pro Sekunde hält.
## Danach läuft das Gefecht ohne weitere Verstärkung hinter dem (ausblendbaren) Ergebnis weiter.
##
## Eine Stufe hält eine Bildrate, wenn höchstens ein Bild pro Sekunde länger braucht als erlaubt.
## Außerdem muss das Spiel in voller Geschwindigkeit laufen: Die Spiellogik rechnet in einem eigenen
## Thread (SimRunner) und würde bei zu vielen Einheiten zur Zeitlupe, ohne dass die Bildrate sinkt.
## "low" ist die Bildrate dieses Grenzbilds, also des langsamsten nach Abzug von einem Bild je Sekunde.

signal closed
signal restart

const PLAYER_COUNTS := [2, 4, 6]
const OPTIONS := ["size", "shape", "players", "cam"]
const MAP_SEED := 4711
const START_UNITS := 50
const MAX_UNITS := 20000
const WARM_SECS := 2.0          # nach Erreichen der Stufe: einschwingen lassen
const FILL_MAX_SECS := 12.0     # so lange höchstens auf die volle Einheitenzahl warten
const MEASURE_SECS := 5.0
const SPAWN_PER_STEP := 6       # Verstärkung häppchenweise, je Simulationsschritt (bei vielen Einheiten mehr)
const MIN_GROWTH := 1.02        # wächst die Armee von Stufe zu Stufe weniger, ist Schluss
const GOOD := 60.0
const PLAYABLE := 30.0
const MIN_SPEED := 0.95         # langsameres Spieltempo gilt als nicht geschafft
## Mischung der Verstärkung (Gewichte), angelehnt an das, was die KI selbst baut
const MIX := {"schuetze": 36, "raketen": 18, "scharf": 8, "buggy": 12, "panzer": 14,
	"artillerie": 6, "flak": 3, "heli": 3}

var game: GameState             # Spiegel für die Anzeige
var sim: GameState              # das gerechnete Spiel, gehört dem Thread von game.runner
var view: WorldView
var rig: CameraRig
var size := 2                   # siehe NetProto.SIZES
var shape := 1                  # siehe NetProto.SHAPE_NAMES
var players_n := 6
var _opts: Array = []
var whole_map := false          # Kamera zeigt die ganze Karte
var stages: Array = []          # {"units", "avg", "low", "speed": Spieltempo, "slow": mittlere Zeiten der langsamsten Bilder in ms}
var done := false
var aborted := false
var unfocused := false

var _rng := RandomNumberGenerator.new()
var _types: Array = []
var _target := START_UNITS
var _phase := "fill"            # fill -> warm -> measure
var _phase_t := 0.0
var _time0 := 0.0               # Spielzeit zu Beginn der Messung
var _own: Array = []            # je Spieler seine begehbaren Felder, für die Verstärkung
var _own_t := 0.0
var _last_us := 0
var _frames := PackedFloat32Array()
var _unit_sum := 0.0
var _parts: Array = []          # je Bild: [Spielstand übernehmen, Darstellung, GPU] in ms
var _last_parts := [0.0, 0.0, 0.0]
var _first_try: Dictionary = {} # Messung, die gerade wiederholt wird
var _live_t := 0.0
var _live_n := 0
var _run_t := 0.0               # Zeit seit dem Start, für das Live-Diagramm
var _live_chart: LiveChart
var _root: Control
var _live: Label
var _info: Label
var _result: Control            # Ergebnisfenster, ausblendbar
var _after: Control             # kleine Leiste, solange das Ergebnis ausgeblendet ist


## Gewählte Einstellungen [size, shape, players, cam]; mehr als 4 KIs gehen nur auf dem Sechseck
static func options() -> Array:
	var o: Array = OPTIONS.map(func(k): return int(GameSettings.get_v("bench/" + k)))
	o[0] = clampi(o[0], 0, NetProto.SIZES.size() - 1)
	o[2] = clampi(o[2], 0, PLAYER_COUNTS.size() - 1)
	if PLAYER_COUNTS[o[2]] > NetProto.RECT_PLAYERS:
		o[1] = 1
	return o


## Hier steht das letzte Ergebnis dieser Auswahl
static func result_key(o: Array) -> String:
	return "bench/result_%d_%d_%d_%d" % o


static func last_result(o: Array) -> String:
	var r := String(GameSettings.get_or(result_key(o), ""))
	if r == "" and o == OPTIONS.map(func(k): return GameSettings.DEFAULTS["bench/" + k]):
		r = String(GameSettings.get_or("bench/last", ""))   # von früher, als es nur diese Auswahl gab
	return r


func _ready() -> void:
	_opts = options()
	size = _opts[0]
	shape = _opts[1]
	players_n = PLAYER_COUNTS[_opts[2]]
	whole_map = _opts[3] == 1
	DisplayServer.window_set_vsync_mode(DisplayServer.VSYNC_DISABLED)
	Engine.max_fps = 0
	RenderingServer.viewport_set_measure_render_time(get_viewport().get_viewport_rid(), true)
	_rng.seed = MAP_SEED
	for t in MIX.keys():
		for k in MIX[t]:
			_types.append(t)
	_build_world()
	_build_overlay()
	_last_us = Time.get_ticks_usec()


func _exit_tree() -> void:
	RenderingServer.viewport_set_measure_render_time(get_viewport().get_viewport_rid(), false)
	GameSettings.apply_video()   # VSync und Bildraten-Grenze wie eingestellt


func _notification(what: int) -> void:
	if what == NOTIFICATION_APPLICATION_FOCUS_OUT and not done:
		unfocused = true


func _build_world() -> void:
	var players: Array = []
	for k in players_n:
		players.append({"name": "KI %d" % (k + 1), "color": Defs.COLORS[k],
			"faction": k % Defs.FACTIONS.size(), "ai": true, "difficulty": 1})
	# Siegziel unerreichbar: das Gefecht soll bis zum Ende der Messung laufen
	var cfg := NetProto.map_cfg(size, shape, players_n)
	cfg.merge({"seed": MAP_SEED, "win": 1000.0, "players": players})
	game = SimRunner.launch(cfg)
	add_child(game)
	sim = game.runner.sim
	for ai in sim.ais:
		ai.rng.seed = MAP_SEED + ai.pid
	_share_map()
	game.runner.sync()
	game.runner.before_step = _reinforce
	view = WorldView.new()
	view.spectator = true
	add_child(view)
	view.setup(game, 0)
	# Beide werden von hier aus aufgerufen, so lässt sich ihre Rechenzeit messen
	game.runner.set_process(false)
	view.set_process(false)
	rig = CameraRig.new()
	rig.demo = true
	rig.spin = 0.0
	add_child(rig)
	rig.grid = game.grid
	rig.dist = rig.max_dist() if whole_map else 60.0
	rig.pitch = -1.12 if whole_map else -1.0
	# von weit weg etwas tiefer zielen, sonst ragt die Karte unten aus dem Bild
	rig.focus(game.grid.map_center() + Vector3(0, 0, rig.dist * 0.06 if whole_map else 0.0))


## Karte von Anfang an aufteilen (jedes Feld an die nächste Basis): so treffen die Fronten
## sofort aufeinander und es wird im Gefecht gemessen, nicht beim Besetzen leerer Felder
func _share_map() -> void:
	var grid := sim.grid
	var bases: Array = sim.ents.values().filter(func(e): return e.type == "bauhof")
	for i in grid.n:
		if not grid.terrain_ok(i):
			continue
		var best: Entity = bases[0]
		for b in bases:
			if grid.dist(i, b.hex) < grid.dist(i, best.hex):
				best = b
		grid.tile_owner[i] = best.owner_id
		grid.control[i] = 100.0


# ---------------------------------------------------------------- Ablauf

func _process(delta: float) -> void:
	if done:
		game.runner.pump(delta)
		view._process(delta)
		_update_live(delta)
		return
	var now := Time.get_ticks_usec()
	var frame := (now - _last_us) / 1000000.0
	_last_us = now
	if _phase == "measure":
		_frames.append(frame)
		_unit_sum += unit_count()
		_parts.append(_last_parts)   # die Bildzeit umfasst die Arbeit des vorigen Durchlaufs

	var t0 := Time.get_ticks_usec()
	game.runner.pump(delta)
	var t1 := Time.get_ticks_usec()
	view._process(delta)
	var t2 := Time.get_ticks_usec()
	_last_parts = [(t1 - t0) / 1000.0, (t2 - t1) / 1000.0,
		RenderingServer.viewport_get_measured_render_time_gpu(get_viewport().get_viewport_rid())]

	_phase_t += frame
	match _phase:
		"fill":
			if unit_count() >= int(_target * 0.98) or _phase_t >= FILL_MAX_SECS:
				_set_phase("warm")
		"warm":
			if _phase_t >= WARM_SECS:
				_set_phase("measure")
		"measure":
			if _phase_t >= MEASURE_SECS:
				_finish_stage()
	if not done:
		_update_live(frame)


func _set_phase(p: String) -> void:
	_phase = p
	_phase_t = 0.0
	if p == "measure":
		_frames.clear()
		_unit_sum = 0.0
		_parts = []
		_time0 = game.time


## Bildrate, die bis auf ein Bild pro Sekunde alle Bilder erreichen
static func low_fps(frames: PackedFloat32Array) -> float:
	if frames.is_empty():
		return 0.0
	var total := 0.0
	for f in frames:
		total += f
	var sorted := frames.duplicate()
	sorted.sort()
	var k := clampi(sorted.size() - 1 - int(total), 0, sorted.size() - 1)
	return 1.0 / maxf(sorted[k], 0.000001)


## Woraus die count langsamsten Bilder der Messung im Mittel bestanden (siehe _parts)
func _slow_parts(count: int) -> Array:
	var idx: Array = range(_frames.size())
	idx.sort_custom(func(a, b): return _frames[a] > _frames[b])
	idx = idx.slice(0, maxi(count, 1))
	var out := [0.0, 0.0, 0.0]
	for i in idx:
		for k in 3:
			out[k] += _parts[i][k] / idx.size()
	return out


func _finish_stage() -> void:
	var n := float(_frames.size())
	var total := 0.0
	for f in _frames:
		total += f
	var st := {"units": roundi(_unit_sum / n), "avg": n / total, "low": low_fps(_frames),
		"speed": minf(1.0, (game.time - _time0) / total), "slow": _slow_parts(int(total) * 2)}
	var missed := _missed(st)
	if _first_try.is_empty():
		if missed:
			# einmal wiederholen: ein einzelner Hänger von außen soll nicht zählen
			_first_try = st
			_set_phase("fill")
			return
	else:
		if _score(_first_try) > _score(st):
			st = _first_try
		_first_try = {}
	# Einheiten fallen so schnell, wie Verstärkung kommt: mehr passen nicht in dieses Gefecht
	var full: bool = not stages.is_empty() and st["units"] < stages[-1]["units"] * MIN_GROWTH
	stages.append(st)
	print("Benchmark: %d Einheiten, %d FPS, langsamste Bilder %d FPS (davon Spielstand %.1f ms, Darstellung %.1f ms, GPU %.1f ms), Spieltempo %d %%" % (
		[st["units"], st["avg"], st["low"]] + st["slow"] + [roundi(st["speed"] * 100.0)]))
	if full or _score(st) < PLAYABLE or st["units"] >= MAX_UNITS:
		_finish()
		return
	var cur := maxi(_target, unit_count())
	_target = cur + (50 if cur < 500 else (100 if cur < 1500 else (250 if cur < 5000 else 500)))
	_set_phase("fill")


## Unterschreitet die Messung eine Grenze, die bisher gehalten wurde?
func _missed(st: Dictionary) -> bool:
	var low := _score(st)
	if low < PLAYABLE:
		return true
	return low < GOOD and limit(stages, GOOD) == (stages[-1]["units"] if not stages.is_empty() else 0)


## Maßgebliche Bildrate einer Stufe; 0, wenn das Spiel dabei in Zeitlupe lief
static func _score(st: Dictionary) -> float:
	return st["low"] if st.get("speed", 1.0) >= MIN_SPEED else 0.0


## Einheitenzahl der letzten Stufe, bevor die Bildrate fps zum ersten Mal unterschritten wurde (0 = nie gehalten)
static func limit(list: Array, fps: float) -> int:
	var best := 0
	for st in list:
		if _score(st) < fps:
			break
		best = st["units"]
	return best


## Alles außer Gebäuden. Läuft bei der Messung in jedem Bild, darf also nicht alle Einheiten durchgehen:
## das kostete bei 3000 Einheiten 1,6 ms je Bild und verfälschte das Ergebnis.
func unit_count() -> int:
	var bld := game.grid.building
	return game.ents.size() - (bld.size() - bld.count(0))


## Läuft im Thread der Simulation, vor jedem Schritt (SimRunner.before_step): nur sim anfassen.
## Fehlende Einheiten ergänzen: auf eigenen Feldern, zuerst beim Spieler mit den wenigsten
func _reinforce() -> void:
	if done:
		return
	var have := PackedInt32Array()
	have.resize(players_n)
	var total := 0
	for p in players_n:
		have[p] = sim.core.count_units(p, "")
		total += have[p]
	for b: Entity in sim.core.buildings(-1, "bauhof"):
		b.hp = b.max_hp   # niemand scheidet aus, sonst bricht die Last weg
	var missing: int = _target - total
	if missing <= 0:
		return
	if _own.is_empty() or sim.time - _own_t > 2.0:
		_own_t = sim.time
		_own = range(players_n).map(func(_p): return [])
		for i in sim.grid.n:
			var o := sim.grid.tile_owner[i]
			if o >= 0 and sim.grid.walkable(i):
				_own[o].append(i)
	for k in mini(missing, maxi(SPAWN_PER_STEP, _target / 120)):
		var pid := 0
		for p in range(1, players_n):
			if have[p] < have[pid]:
				pid = p
		have[pid] += 1
		if _own[pid].is_empty():
			continue
		var type: String = _types[_rng.randi() % _types.size()]
		var from: int = _own[pid][_rng.randi() % _own[pid].size()]
		var hx := sim._free_hex_near(from, int(Defs.UNITS[type]["slots"]))
		if hx >= 0:
			sim.spawn_unit(pid, type, hx, sim.grid.center(hx))


# ---------------------------------------------------------------- Anzeige während der Messung

func _build_overlay() -> void:
	_root = Control.new()
	_root.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	_root.theme = UiStyle.theme()
	add_child(_root)
	var panel := PanelContainer.new()
	panel.add_theme_stylebox_override("panel", UiStyle.panel())
	panel.position = Vector2(16, 16)
	panel.custom_minimum_size = Vector2(380, 0)
	_root.add_child(panel)
	var vb := VBoxContainer.new()
	vb.add_theme_constant_override("separation", 6)
	panel.add_child(vb)
	vb.add_child(UiStyle.label("Benchmark läuft", 18, UiStyle.GOLD))
	_live = UiStyle.label("", 24)
	vb.add_child(_live)
	_info = UiStyle.label("", 14, UiStyle.DIM)
	vb.add_child(_info)
	_live_chart = LiveChart.new()
	_live_chart.custom_minimum_size = Vector2(364, 236)
	vb.add_child(_live_chart)
	var b := _button("Abbrechen (Esc)")
	b.pressed.connect(cancel)
	vb.add_child(b)


func _button(text: String) -> Button:
	var b := Button.new()
	b.text = text
	b.focus_mode = Control.FOCUS_NONE
	b.custom_minimum_size = Vector2(150, 38)
	return b


func _update_live(frame: float) -> void:
	_live_t += frame
	_live_n += 1
	if _live_t < 0.5:
		return
	var units := unit_count()
	var fps := _live_n / _live_t
	_live.text = "%d Einheiten · %d FPS" % [units, roundi(fps)]
	_run_t += _live_t
	_live_t = 0.0
	_live_n = 0
	if done:
		return
	_live_chart.add(_run_t, fps, units)
	var what: String = {"fill": "Verstärkung rückt an", "warm": "gleich wird gemessen", "measure": "Messung läuft"}[_phase]
	var txt := "Stufe %d: %s%s" % [_target, what, "" if _first_try.is_empty() else " (Wiederholung)"]
	if not stages.is_empty():
		var st: Dictionary = stages[-1]
		txt += "\nZuletzt: %d Einheiten, im Schnitt %d FPS,\nlangsamste Bilder %d FPS" % [st["units"], st["avg"], st["low"]]
	_info.text = txt


func _unhandled_key_input(event: InputEvent) -> void:
	if event is InputEventKey and event.pressed and event.keycode == KEY_ESCAPE:
		get_viewport().set_input_as_handled()
		if done:
			show_result(not _result.visible)
		else:
			cancel()


## Abbruch: zeigt an, was bis dahin gemessen wurde
func cancel() -> void:
	if done:
		return
	if stages.is_empty():
		done = true
		closed.emit()
		return
	aborted = true
	_finish()


# ---------------------------------------------------------------- Ergebnis

func _finish() -> void:
	done = true
	GameSettings.apply_video()   # ab jetzt wieder VSync und Bildraten-Grenze wie eingestellt
	if not aborted:
		GameSettings.set_v(result_key(_opts), "%s · %s\n%s" % [
			Time.get_datetime_string_from_system(false, true).substr(0, 16), summary(), settings_text()])
	print("Benchmark-Ergebnis: ", summary(), " | ", settings_text())
	_root.queue_free()
	_build_result()
	_build_after()
	show_result(true)


## Text zu einer Grenze, z. B. "450", "unter 50" oder "über 700" (Grenze nicht erreicht)
func limit_text(fps: float) -> String:
	var n := limit(stages, fps)
	if n == 0:
		return "unter %d" % stages[0]["units"]
	if _score(stages[-1]) >= fps and n == stages[-1]["units"]:
		return "über %d" % n
	return str(n)


func summary() -> String:
	return "60 FPS: %s Einheiten, 30 FPS: %s Einheiten" % [limit_text(GOOD), limit_text(PLAYABLE)]


func settings_text() -> String:
	var sz := DisplayServer.window_get_size()
	var aa: String = ["aus", "2×", "4×"][clampi(int(GameSettings.get_v("video/msaa")), 0, 2)]
	return "%d KIs, Karte %s (%s)%s, %d×%d, 3D-Auflösung %d %%, Schatten %s, Kantenglättung %s\n%s, %s" % [
		players_n, NetProto.SIZE_NAMES[size], NetProto.SHAPE_NAMES[shape], ", ganze Karte im Bild" if whole_map else "", sz.x, sz.y,
		int(GameSettings.get_v("video/scale")), "an" if GameSettings.get_v("video/shadows") else "aus", aa,
		RenderingServer.get_video_adapter_name(), OS.get_processor_name()]


## Was die langsamsten Bilder der letzten Stufe am meisten aufgehalten hat
func bottleneck() -> String:
	if stages[-1]["speed"] < MIN_SPEED:
		return "Zuletzt kam die Spiellogik (Prozessor) nicht mehr mit: Das Spiel lief nur noch mit %d %% Tempo" % roundi(stages[-1]["speed"] * 100.0)
	var slow: Array = stages[-1]["slow"]
	var parts := [["das Übernehmen des Spielstands (Prozessor)", slow[0]], ["das Aktualisieren der Figuren (Prozessor)", slow[1]],
		["die Grafikkarte", slow[2]]]
	parts.sort_custom(func(a, b): return a[1] > b[1])
	return "Die langsamsten Bilder bremst zuletzt vor allem %s: etwa %.0f ms (60 FPS erlauben 17, 30 FPS 33)" % parts[0]


func _build_result() -> void:
	_root = Control.new()
	_root.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	_root.theme = UiStyle.theme()
	add_child(_root)
	var shade := ColorRect.new()
	shade.color = Color(UiStyle.BG, 0.35)
	shade.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	_result = Control.new()
	_result.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	_root.add_child(_result)
	_result.add_child(shade)
	var center := CenterContainer.new()
	center.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	_result.add_child(center)
	var panel := PanelContainer.new()
	panel.add_theme_stylebox_override("panel", UiStyle.box(UiStyle.PANEL, UiStyle.LINE, 8, 1, 28))
	center.add_child(panel)
	var vb := VBoxContainer.new()
	vb.add_theme_constant_override("separation", 12)
	panel.add_child(vb)
	vb.add_child(UiStyle.label("Benchmark abgebrochen" if aborted else "Benchmark-Ergebnis", 26))
	var hb := HBoxContainer.new()
	hb.add_theme_constant_override("separation", 56)
	vb.add_child(hb)
	for row in [[GOOD, "Einheiten bei flüssigen 60 FPS", UiStyle.GREEN], [PLAYABLE, "Einheiten bei spielbaren 30 FPS", UiStyle.GOLD]]:
		var col := VBoxContainer.new()
		hb.add_child(col)
		col.add_child(UiStyle.label(limit_text(row[0]), 46, row[2]))
		col.add_child(UiStyle.label(row[1], 15, UiStyle.DIM))
	var chart := Chart.new()
	chart.stages = stages
	chart.custom_minimum_size = Vector2(760, 260)
	vb.add_child(chart)
	vb.add_child(UiStyle.label(bottleneck(), 15))
	vb.add_child(UiStyle.label(settings_text(), 14, UiStyle.DIM))
	if unfocused:
		vb.add_child(UiStyle.label("Das Fenster war zeitweise nicht im Vordergrund, das kann das Ergebnis verfälschen.", 14, UiStyle.RED))
	var foot := HBoxContainer.new()
	foot.add_theme_constant_override("separation", 10)
	vb.add_child(foot)
	var copy := _button("Ergebnis kopieren")
	copy.pressed.connect(func():
		DisplayServer.clipboard_set("HexCommand-Benchmark (%s)\n%s\n%s" % [NetProto.build_id(), summary(), settings_text()])
		copy.text = "Kopiert")
	foot.add_child(copy)
	var again := _button("Nochmal messen")
	again.pressed.connect(func(): restart.emit())
	foot.add_child(again)
	var hide_btn := _button("Ausblenden (Esc)")
	hide_btn.pressed.connect(show_result.bind(false))
	foot.add_child(hide_btn)
	foot.add_child(_menu_button())


func _menu_button() -> Button:
	var b := _button("Zum Hauptmenü")
	b.pressed.connect(func(): closed.emit())
	return b


## Leiste oben links bei ausgeblendetem Ergebnis
func _build_after() -> void:
	_after = PanelContainer.new()
	_after.add_theme_stylebox_override("panel", UiStyle.panel())
	_after.position = Vector2(16, 16)
	_root.add_child(_after)
	var vb := VBoxContainer.new()
	vb.add_theme_constant_override("separation", 6)
	_after.add_child(vb)
	_live = UiStyle.label("", 24)
	vb.add_child(_live)
	var hb := HBoxContainer.new()
	hb.add_theme_constant_override("separation", 10)
	vb.add_child(hb)
	var b := _button("Ergebnis anzeigen (Esc)")
	b.pressed.connect(show_result.bind(true))
	hb.add_child(b)
	hb.add_child(_menu_button())


func show_result(on: bool) -> void:
	_result.visible = on
	_after.visible = not on


## Verlauf während der Messung: oben Bildrate, unten Einheiten, gemeinsame Zeitachse.
## Wird nur bei neuen Werten (zweimal je Sekunde) neu gezeichnet, damit es die Messung nicht stört.
class LiveChart extends Control:
	const PAD_L := 40.0
	const PAD_R := 8.0
	const HEAD := 20.0
	const FOOT := 18.0
	const LINE_COL := Color(0.45, 0.65, 0.95)
	var _fps := PackedVector2Array()     # (Sekunde, Wert)
	var _units := PackedVector2Array()
	var _fps_max := 60.0
	var _units_max := 50.0

	func add(t: float, fps: float, units: int) -> void:
		_fps.append(Vector2(t, fps))
		_units.append(Vector2(t, units))
		_fps_max = maxf(_fps_max, fps)
		_units_max = maxf(_units_max, units)
		queue_redraw()

	func _draw() -> void:
		var ph := (size.y - FOOT) / 2.0
		_panel(0.0, ph, "Bilder pro Sekunde", _fps, _nice(_fps_max), true)
		_panel(ph, ph, "Einheiten", _units, _nice(_units_max), false)
		if _fps.is_empty():
			return
		var font := get_theme_default_font()
		var secs := int(_fps[-1].x)
		draw_string(font, Vector2(PAD_L, size.y - 3), "0:00", HORIZONTAL_ALIGNMENT_LEFT, -1, 12, UiStyle.DIM)
		draw_string(font, Vector2(size.x - PAD_R - 60, size.y - 3), "%d:%02d" % [secs / 60, secs % 60], HORIZONTAL_ALIGNMENT_RIGHT, 60, 12, UiStyle.DIM)

	func _panel(y0: float, h: float, title: String, pts: PackedVector2Array, top: float, limits: bool) -> void:
		var font := get_theme_default_font()
		var x1 := size.x - PAD_R
		var base := y0 + h - 4.0
		var ph := h - HEAD - 4.0
		draw_string(font, Vector2(PAD_L, y0 + 13), title, HORIZONTAL_ALIGNMENT_LEFT, -1, 13, UiStyle.DIM)
		var last_y := INF   # Beschriftungen auslassen, die sich überdecken würden
		for v: float in ([0.0, PLAYABLE, GOOD, top] if limits else [0.0, top / 2.0, top]):
			var y := base - ph * v / top
			if limits and (v == GOOD or v == PLAYABLE):
				draw_dashed_line(Vector2(PAD_L, y), Vector2(x1, y), UiStyle.GREEN if v == GOOD else UiStyle.GOLD, 1.0, 5.0)
			else:
				draw_line(Vector2(PAD_L, y), Vector2(x1, y), Color(1, 1, 1, 0.1))
			if last_y - y >= 11.0:
				draw_string(font, Vector2(0, y + 4), str(int(v)), HORIZONTAL_ALIGNMENT_RIGHT, PAD_L - 6, 12, UiStyle.DIM)
				last_y = y
		if pts.size() < 2:
			return
		var line := PackedVector2Array()
		for p in pts:
			line.append(Vector2(PAD_L + (x1 - PAD_L) * p.x / pts[-1].x, base - ph * p.y / top))
		draw_polyline(line, LINE_COL, 2.0)
		draw_circle(line[-1], 4.0, LINE_COL)

	## Nächster runder Wert für das obere Ende der Achse
	static func _nice(v: float) -> float:
		var step := pow(10.0, floorf(log(v) / log(10.0)))
		for m in [1.0, 2.0, 3.0, 4.0, 6.0, 8.0, 10.0]:
			if step * m >= v - 0.001:
				return step * m
		return step * 10.0


## Bildrate über der Einheitenzahl: Durchschnitt und langsamste Bilder
class Chart extends Control:
	const TOP := 150.0
	const PAD := Vector2(44, 24)
	var stages: Array = []

	func _draw() -> void:
		var font := get_theme_default_font()
		var w := size.x - PAD.x - 12.0
		var h := size.y - PAD.y - 26.0
		var x_max := 100.0
		for st in stages:
			x_max = maxf(x_max, st["units"])
		var to_px := func(u: float, fps: float) -> Vector2:
			return Vector2(PAD.x + w * u / x_max, 26.0 + h * (1.0 - minf(fps, TOP) / TOP))
		for fps in [0, 30, 60, 90, 120, 150]:
			var y: float = to_px.call(0.0, fps).y
			if fps == 60 or fps == 30:
				draw_dashed_line(Vector2(PAD.x, y), Vector2(PAD.x + w, y), UiStyle.GREEN if fps == 60 else UiStyle.GOLD, 1.5, 6.0)
			else:
				draw_line(Vector2(PAD.x, y), Vector2(PAD.x + w, y), Color(1, 1, 1, 0.08))
			draw_string(font, Vector2(4, y + 5), ("%d+" if fps == 150 else "%d") % fps, HORIZONTAL_ALIGNMENT_LEFT, -1, 12, UiStyle.DIM)
		var step := 50.0
		while x_max / step > 10.0:
			step *= 2.0
		var u := 0.0
		while u <= x_max + 0.01:
			draw_string(font, Vector2(to_px.call(u, 0.0).x - 10, size.y - 6), str(int(u)), HORIZONTAL_ALIGNMENT_LEFT, -1, 12, UiStyle.DIM)
			u += step
		var lx := PAD.x
		for line in [["avg", "FPS im Schnitt", Color(0.45, 0.65, 0.95)], ["low", "langsamste Bilder (entscheidend)", Color(1.0, 1.0, 1.0)]]:
			var pts := PackedVector2Array()
			for st in stages:
				pts.append(to_px.call(st["units"], st[line[0]]))
			if pts.size() >= 2:
				draw_polyline(pts, line[2], 2.5, true)
			for p in pts:
				draw_circle(p, 3.5, line[2])
			draw_circle(Vector2(lx + 5, 9), 5.0, line[2])
			draw_string(font, Vector2(lx + 16, 14), line[1], HORIZONTAL_ALIGNMENT_LEFT, -1, 13, UiStyle.DIM)
			lx += 150.0
