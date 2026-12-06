class_name SettingsPanel
extends VBoxContainer
## Einstellungen mit Reitern (Grafik, Ton, Steuerung, Spiel). Wird im Hauptmenü und im
## Pausenmenü benutzt. Alles wird sofort übernommen und gespeichert.

signal keys_changed
signal tab_changed(key: String)

const TABS := [["video", "Grafik"], ["audio", "Ton"], ["keys", "Steuerung"], ["game", "Spiel"]]
## Belegungen, die sich nicht ändern lassen
const FIXED := [
	["Linksklick / Ziehen", "Einheiten auswählen"],
	["Doppelklick", "alle gleichen Typs im Bild"],
	["Rechtsklick", "bewegen / angreifen"],
	["1–9 (doppelt: hinspringen)", "Verband auswählen"],
	["Strg + 1–9", "Verband festlegen"],
	["Mittlere Maustaste ziehen", "Karte schieben"],
	["Shift + mittlere Maustaste", "drehen und neigen"],
	["Mausrad", "Zoom"],
	["Pfeiltasten", "Kamera schwenken"],
	["Minikarte Linksklick", "Kamera dorthin"],
	["Minikarte Rechtsklick", "Einheiten schicken"],
	["Esc", "abbrechen / Menü"],
]

var audio: AudioManager
var tab := "video"
var _tab_btns: Dictionary = {}
var _pages: Dictionary = {}
var _key_btns: Dictionary = {}   # Aktion -> Button
var _capture := ""               # Aktion, für die gerade eine Taste erwartet wird
var _key_status: Label


func _ready() -> void:
	add_theme_constant_override("separation", 14)
	var row := HBoxContainer.new()
	row.add_theme_constant_override("separation", 6)
	add_child(row)
	var group := ButtonGroup.new()
	for t in TABS:
		var b := Button.new()
		b.text = t[1]
		b.toggle_mode = true
		b.button_group = group
		b.focus_mode = Control.FOCUS_NONE
		b.custom_minimum_size = Vector2(120, 36)
		b.add_theme_color_override("font_pressed_color", UiStyle.GOLD)
		b.add_theme_color_override("font_hover_pressed_color", UiStyle.GOLD)
		b.pressed.connect(show_tab.bind(t[0]))
		row.add_child(b)
		_tab_btns[t[0]] = b
	_pages["video"] = _build_video()
	_pages["audio"] = _build_audio()
	_pages["keys"] = _build_keys()
	_pages["game"] = _build_game()
	for k in _pages.keys():
		_pages[k].size_flags_vertical = Control.SIZE_EXPAND_FILL
		add_child(_pages[k])
	var hint := UiStyle.label("Alles wird sofort übernommen und gespeichert.", 13, UiStyle.DIM)
	add_child(hint)
	show_tab(tab)


func show_tab(key: String) -> void:
	_cancel_capture()
	var changed := key != tab
	tab = key
	for k in _pages.keys():
		_pages[k].visible = k == key
		_tab_btns[k].set_pressed_no_signal(k == key)
	if changed:
		tab_changed.emit(key)


# ---------------------------------------------------------------- Bausteine

func _grid(parent: Control, columns: int) -> GridContainer:
	var g := GridContainer.new()
	g.columns = columns
	g.add_theme_constant_override("h_separation", 16)
	g.add_theme_constant_override("v_separation", 12)
	parent.add_child(g)
	return g


func _row_label(parent: Control, text: String, width := 190) -> void:
	var l := UiStyle.label(text, 0, UiStyle.DIM)
	l.custom_minimum_size = Vector2(width, 0)
	parent.add_child(l)


func _page() -> VBoxContainer:
	var vb := VBoxContainer.new()
	vb.add_theme_constant_override("separation", 14)
	return vb


func _toggle(parent: Control, label: String, key: String, on_change: Callable) -> void:
	var c := CheckButton.new()
	c.text = label
	c.focus_mode = Control.FOCUS_NONE
	c.size_flags_horizontal = Control.SIZE_SHRINK_BEGIN
	c.button_pressed = bool(GameSettings.get_v(key))
	c.toggled.connect(func(on: bool):
		GameSettings.set_v(key, on)
		if on_change.is_valid():
			on_change.call())
	parent.add_child(c)


## Reihe von Umschaltknöpfen; gespeichert wird die Nummer der Auswahl
func _choice(parent: Control, label: String, key: String, items: Array, on_change: Callable) -> void:
	_row_label(parent, label)
	var hb := HBoxContainer.new()
	hb.add_theme_constant_override("separation", 8)
	parent.add_child(hb)
	var group := ButtonGroup.new()
	var sel: int = clampi(int(GameSettings.get_v(key)), 0, items.size() - 1)
	for i in items.size():
		var b := Button.new()
		b.text = items[i]
		b.toggle_mode = true
		b.button_group = group
		b.focus_mode = Control.FOCUS_NONE
		b.custom_minimum_size = Vector2(104, 34)
		b.add_theme_color_override("font_pressed_color", UiStyle.GOLD)
		b.add_theme_color_override("font_hover_pressed_color", UiStyle.GOLD)
		b.button_pressed = i == sel
		b.pressed.connect(func():
			GameSettings.set_v(key, i)
			if on_change.is_valid():
				on_change.call())
		hb.add_child(b)
	parent.add_child(Control.new())   # dritte Spalte bleibt leer


func _slider(parent: Control, label: String, key: String, lo: int, hi: int, suffix: String, on_change: Callable) -> void:
	_row_label(parent, label)
	var s := HSlider.new()
	s.min_value = lo
	s.max_value = hi
	s.step = 5
	s.value = float(GameSettings.get_v(key))
	s.custom_minimum_size = Vector2(320, 24)
	s.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	s.focus_mode = Control.FOCUS_NONE
	parent.add_child(s)
	var val := UiStyle.label("%d%s" % [int(s.value), suffix])
	val.custom_minimum_size = Vector2(60, 0)
	parent.add_child(val)
	s.value_changed.connect(func(v: float):
		val.text = "%d%s" % [int(v), suffix]
		GameSettings.set_v(key, int(v))
		if on_change.is_valid():
			on_change.call())


# ---------------------------------------------------------------- Seiten

func _build_video() -> Control:
	var vb := _page()
	var apply := Callable(GameSettings, "apply_video")
	_toggle(vb, "Vollbild", "video/fullscreen", apply)
	_toggle(vb, "Bildrate an den Monitor anpassen (VSync)", "video/vsync", apply)
	_toggle(vb, "Schatten", "video/shadows", apply)
	var g := _grid(vb, 3)
	_choice(g, "Kantenglättung", "video/msaa", ["Aus", "2×", "4×"], apply)
	_choice(g, "Bildraten-Grenze", "video/fps", ["30", "60", "120", "Unbegrenzt"], apply)
	_slider(g, "Auflösung der 3D-Ansicht", "video/scale", 50, 100, " %", apply)
	vb.add_child(UiStyle.label("Auf schwächeren Rechnern helfen: Schatten aus, Kantenglättung aus, Auflösung senken.\n"
		+ "Mit VSync begrenzt zusätzlich der Monitor die Bildrate.", 13, UiStyle.DIM))
	return vb


func _build_audio() -> Control:
	var vb := _page()
	var g := _grid(vb, 3)
	_slider(g, "Gesamt", "audio/master", 0, 100, "", _audio_changed.bind(""))
	_slider(g, "Musik", "audio/music", 0, 100, "", _audio_changed.bind(""))
	_slider(g, "Effekte", "audio/sfx", 0, 100, "", _audio_changed.bind("select"))
	_slider(g, "Ansagen", "audio/voice", 0, 100, "", _audio_changed.bind("chime"))
	return vb


func _audio_changed(test_sound: String) -> void:
	if audio == null:
		return
	audio.apply_settings()
	if test_sound != "":
		audio.play(test_sound, -3.0, 0.0)


func _build_game() -> Control:
	var vb := _page()
	_toggle(vb, "Kamera schwenkt am Bildschirmrand", "game/edge_scroll", Callable())
	var g := _grid(vb, 3)
	_slider(g, "Kamera-Tempo", "game/cam_speed", 50, 200, " %", Callable())
	return vb


func _build_keys() -> Control:
	var scroll := ScrollContainer.new()
	scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	var vb := _page()
	vb.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	scroll.add_child(vb)
	var cols := HBoxContainer.new()
	cols.add_theme_constant_override("separation", 40)
	vb.add_child(cols)
	var left := VBoxContainer.new()
	left.add_theme_constant_override("separation", 6)
	cols.add_child(left)
	var right := VBoxContainer.new()
	right.add_theme_constant_override("separation", 6)
	cols.add_child(right)
	var boxes: Dictionary = {}
	for a in Keys.ACTIONS:
		var grp: String = a[3]
		if not boxes.has(grp):
			var col := right if grp == "Kamera" else left
			if col.get_child_count() > 0:
				var gap := Control.new()
				gap.custom_minimum_size = Vector2(0, 8)
				col.add_child(gap)
			col.add_child(UiStyle.label(grp, 0, UiStyle.GOLD))
			var g := GridContainer.new()
			g.columns = 2
			g.add_theme_constant_override("h_separation", 12)
			g.add_theme_constant_override("v_separation", 4)
			col.add_child(g)
			boxes[grp] = g
		var l := UiStyle.label(a[1])
		l.custom_minimum_size = Vector2(200, 0)
		boxes[grp].add_child(l)
		var b := Button.new()
		b.focus_mode = Control.FOCUS_NONE
		b.custom_minimum_size = Vector2(110, 28)
		b.tooltip_text = "Klicken, dann die neue Taste drücken"
		b.pressed.connect(_start_capture.bind(a[0]))
		boxes[grp].add_child(b)
		_key_btns[a[0]] = b
	var foot := HBoxContainer.new()
	foot.add_theme_constant_override("separation", 14)
	vb.add_child(foot)
	var reset := Button.new()
	reset.text = "Standardbelegung"
	reset.focus_mode = Control.FOCUS_NONE
	reset.pressed.connect(func():
		_cancel_capture()
		Keys.reset_all()
		_refresh_keys()
		_key_status.text = "Standardbelegung wiederhergestellt."
		keys_changed.emit())
	foot.add_child(reset)
	_key_status = UiStyle.label("Taste anklicken, dann die neue Taste drücken.", 13, UiStyle.DIM)
	foot.add_child(_key_status)
	vb.add_child(UiStyle.label("Fest belegt", 0, UiStyle.GOLD))
	var fg := GridContainer.new()
	fg.columns = 4
	fg.add_theme_constant_override("h_separation", 14)
	fg.add_theme_constant_override("v_separation", 4)
	vb.add_child(fg)
	for f in FIXED:
		var k := UiStyle.label(f[0], 13)
		k.custom_minimum_size = Vector2(160, 0)
		fg.add_child(k)
		var d := UiStyle.label(f[1], 13, UiStyle.DIM)
		d.custom_minimum_size = Vector2(170, 0)
		fg.add_child(d)
	_refresh_keys()
	return scroll


# ---------------------------------------------------------------- Tasten umbelegen

func _refresh_keys() -> void:
	for a in _key_btns.keys():
		var b: Button = _key_btns[a]
		b.text = "Taste drücken …" if a == _capture else Keys.label(a)
		b.modulate = Color(1, 0.6, 0.5) if Keys.code(a) == KEY_NONE and a != _capture else Color.WHITE


func _start_capture(action: String) -> void:
	_capture = action
	_key_status.text = "Neue Taste für „%s“ drücken (Esc: abbrechen)." % _action_name(action)
	_refresh_keys()


func _cancel_capture() -> void:
	if _capture == "":
		return
	_capture = ""
	_refresh_keys()


func capturing() -> bool:
	return _capture != ""


func _action_name(action: String) -> String:
	for a in Keys.ACTIONS:
		if a[0] == action:
			return a[1]
	return action


func _input(event: InputEvent) -> void:
	if _capture == "" or not (event is InputEventKey) or not is_visible_in_tree():
		return
	get_viewport().set_input_as_handled()
	if not event.pressed or event.echo:
		return
	var code: int = event.keycode
	if code == KEY_ESCAPE:
		_key_status.text = "Abgebrochen."
		_cancel_capture()
		return
	if code == KEY_KP_ENTER:
		code = KEY_ENTER
	var action := _capture
	var res := Keys.rebind(action, code)
	if res == "!":
		_key_status.text = "%s ist fest vergeben – bitte eine andere Taste drücken." % Keys.key_name(code)
		return
	_capture = ""
	_refresh_keys()
	if res != "":
		_key_status.text = "%s gehört jetzt zu „%s“. „%s“ hat keine Taste mehr." % [Keys.key_name(code), _action_name(action), res]
	else:
		_key_status.text = "„%s“ liegt jetzt auf %s." % [_action_name(action), Keys.key_name(code)]
	keys_changed.emit()
