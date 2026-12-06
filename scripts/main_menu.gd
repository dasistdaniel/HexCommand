class_name MainMenu
extends Control
## Hauptmenü: links die Navigation, rechts der Inhalt des gewählten Punkts
## (Einzelspieler, Mehrspieler, Einstellungen, Steuerung).

const GOLD := Color(0.94, 0.72, 0.25)
const BG := Color(0.07, 0.094, 0.118)
const PANEL := Color(0.105, 0.137, 0.17)
const LINE := Color(0.2, 0.25, 0.3)
const DIM := Color(0.6, 0.66, 0.72)
const NAV := [["single", "Einzelspieler"], ["multi", "Mehrspieler"], ["settings", "Einstellungen"],
	["controls", "Steuerung"], ["quit", "Beenden"]]
const SIZE_NAMES := ["Klein", "Mittel", "Groß"]
const SIZE_INFO := ["32×24 Felder, kurze Partie", "44×32 Felder, etwa 15 Minuten", "60×44 Felder, lange Partie"]
const CONTROLS := [
	["Auswahl", [
		["Linksklick / Ziehen", "Einheiten auswählen"],
		["Doppelklick", "alle gleichen Typs im Bild"],
		["Strg + 1–9", "Verband festlegen"],
		["1–9", "Verband auswählen"]]],
	["Befehle", [
		["Rechtsklick", "bewegen / angreifen"],
		["F", "Angriffsbewegung"],
		["X", "Stopp"],
		["G", "Auto-Erobern umschalten"],
		["B", "Baufahrzeug aufbauen"]]],
	["Kamera", [
		["WASD / Bildschirmrand", "schwenken"],
		["Mittlere Maustaste ziehen", "Karte schieben"],
		["Q / E, Shift + Mitte", "drehen und neigen"],
		["Mausrad", "Zoom"],
		["H", "zur Basis springen"]]],
	["Sonstiges", [
		["Minikarte Linksklick", "Kamera dorthin"],
		["Minikarte Rechtsklick", "Einheiten schicken"],
		["Enter", "Chat (Mehrspieler)"],
		["P", "Pause (Einzelspiel)"],
		["M", "Musik an / aus"]]],
]

var main: Node
var hud: Hud
var audio: AudioManager
var lobby: LobbyUI
var page := ""
var _nav: Dictionary = {}       # Schlüssel -> Button
var _pages: Dictionary = {}     # Schlüssel -> Control
var _content: MarginContainer
var _map_info: Label


func _ready() -> void:
	set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	theme = _make_theme()
	var bg := ColorRect.new()
	bg.color = BG
	bg.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	add_child(bg)
	var deco := Control.new()
	deco.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	deco.mouse_filter = Control.MOUSE_FILTER_IGNORE
	deco.draw.connect(_draw_deco.bind(deco))
	add_child(deco)

	var margin := MarginContainer.new()
	margin.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	for side in ["left", "right"]:
		margin.add_theme_constant_override("margin_" + side, 56)
	margin.add_theme_constant_override("margin_top", 44)
	margin.add_theme_constant_override("margin_bottom", 28)
	add_child(margin)
	var hb := HBoxContainer.new()
	hb.add_theme_constant_override("separation", 48)
	margin.add_child(hb)

	# Links: Titel und Navigation
	var left := VBoxContainer.new()
	left.custom_minimum_size = Vector2(270, 0)
	left.add_theme_constant_override("separation", 4)
	hb.add_child(left)
	var title := RichTextLabel.new()
	title.bbcode_enabled = true
	title.fit_content = true
	title.scroll_active = false
	title.autowrap_mode = TextServer.AUTOWRAP_OFF
	title.mouse_filter = Control.MOUSE_FILTER_IGNORE
	title.add_theme_font_size_override("normal_font_size", 44)
	title.text = "HEX[color=#%s]COMMAND[/color]" % GOLD.to_html(false)
	left.add_child(title)
	var sub := Label.new()
	sub.text = "Erobere die Karte, Feld für Feld"
	sub.add_theme_color_override("font_color", DIM)
	left.add_child(sub)
	left.add_child(_gap(36))
	var group := ButtonGroup.new()
	for item in NAV:
		var b := _nav_button(item[1])
		if item[0] == "quit":
			b.pressed.connect(func(): get_tree().quit())
		else:
			b.toggle_mode = true
			b.button_group = group
			b.pressed.connect(show_page.bind(item[0]))
		_nav[item[0]] = b
		left.add_child(b)
	var grow := Control.new()
	grow.size_flags_vertical = Control.SIZE_EXPAND_FILL
	left.add_child(grow)
	var ver := Label.new()
	ver.text = "Version %s" % NetProto.build_id()
	ver.add_theme_color_override("font_color", DIM)
	ver.add_theme_font_size_override("font_size", 13)
	left.add_child(ver)

	# Rechts: Inhalt
	var panel := PanelContainer.new()
	panel.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	panel.add_theme_stylebox_override("panel", _box(PANEL, LINE, 8))
	hb.add_child(panel)
	_content = MarginContainer.new()
	for side in ["left", "right", "top", "bottom"]:
		_content.add_theme_constant_override("margin_" + side, 28)
	panel.add_child(_content)
	show_page("single")


func _draw_deco(c: Control) -> void:
	# ein paar Hexfelder als Hintergrundschmuck unten links
	var r := 54.0
	var origin := Vector2(40, c.size.y - 150)
	for cell in [[0, 0, 0], [1, 0, 1], [0, 1, 0], [2, 0, 0], [1, 1, 2], [3, 0, 0], [2, 1, 0]]:
		var center: Vector2 = origin + Vector2(cell[0] * r * 1.732 + (cell[1] % 2) * r * 0.866, cell[1] * r * 1.5)
		var pts := PackedVector2Array()
		for k in 7:
			pts.append(center + Vector2.from_angle(PI / 6.0 + PI / 3.0 * k) * (r - 3.0))
		if cell[2] == 1:
			c.draw_colored_polygon(pts.slice(0, 6), Color(0.11, 0.23, 0.36, 0.55))
		elif cell[2] == 2:
			c.draw_colored_polygon(pts.slice(0, 6), Color(0.29, 0.14, 0.14, 0.55))
		c.draw_polyline(pts, Color(0.14, 0.18, 0.22), 2.0, true)


# ---------------------------------------------------------------- Bausteine

## Einheitliches Aussehen für alle Knöpfe, Eingabefelder und Listen im Menü
func _make_theme() -> Theme:
	var t := Theme.new()
	var normal := _box(Color(0.15, 0.19, 0.235), Color(0.24, 0.3, 0.35))
	var hover := _box(Color(0.18, 0.23, 0.28), Color(0.34, 0.4, 0.46))
	var pressed := _box(Color(0.2, 0.19, 0.13), GOLD)
	var disabled := _box(Color(0.12, 0.15, 0.18), Color(0.18, 0.22, 0.26))
	for cls in ["Button", "OptionButton"]:
		t.set_stylebox("normal", cls, normal)
		t.set_stylebox("hover", cls, hover)
		t.set_stylebox("pressed", cls, pressed)
		t.set_stylebox("hover_pressed", cls, pressed)
		t.set_stylebox("disabled", cls, disabled)
		t.set_stylebox("focus", cls, StyleBoxEmpty.new())
	var field := _box(Color(0.07, 0.094, 0.118), Color(0.24, 0.3, 0.35))
	t.set_stylebox("normal", "LineEdit", field)
	t.set_stylebox("focus", "LineEdit", _box(Color(0.07, 0.094, 0.118), GOLD))
	t.set_stylebox("panel", "ItemList", field)
	t.set_stylebox("focus", "ItemList", StyleBoxEmpty.new())
	return t


func _gap(h: float) -> Control:
	var c := Control.new()
	c.custom_minimum_size = Vector2(0, h)
	return c


func _box(bg: Color, border: Color, radius := 4, border_w := 1) -> StyleBoxFlat:
	var sb := StyleBoxFlat.new()
	sb.bg_color = bg
	sb.border_color = border
	sb.set_border_width_all(border_w)
	sb.set_corner_radius_all(radius)
	sb.set_content_margin_all(8)
	return sb


func _nav_button(text: String) -> Button:
	var b := Button.new()
	b.text = text
	b.alignment = HORIZONTAL_ALIGNMENT_LEFT
	b.focus_mode = Control.FOCUS_NONE
	b.custom_minimum_size = Vector2(0, 46)
	b.add_theme_font_size_override("font_size", 20)
	b.add_theme_color_override("font_color", Color(0.72, 0.77, 0.82))
	b.add_theme_color_override("font_hover_color", Color.WHITE)
	b.add_theme_color_override("font_pressed_color", Color.WHITE)
	b.add_theme_color_override("font_hover_pressed_color", Color.WHITE)
	var normal := StyleBoxFlat.new()
	normal.bg_color = Color(0, 0, 0, 0)
	normal.content_margin_left = 18
	var hover := normal.duplicate()
	hover.bg_color = Color(0.13, 0.17, 0.21)
	var sel := hover.duplicate()
	sel.border_color = GOLD
	sel.border_width_left = 3
	b.add_theme_stylebox_override("normal", normal)
	b.add_theme_stylebox_override("hover", hover)
	b.add_theme_stylebox_override("pressed", sel)
	b.add_theme_stylebox_override("hover_pressed", sel)
	return b


func _heading(parent: Control, text: String) -> void:
	var l := Label.new()
	l.text = text
	l.add_theme_font_size_override("font_size", 26)
	parent.add_child(l)


func _section(parent: Control, text: String) -> void:
	var l := Label.new()
	l.text = text
	l.add_theme_color_override("font_color", GOLD)
	parent.add_child(l)


func _row_label(parent: Control, text: String) -> void:
	var l := Label.new()
	l.text = text
	l.add_theme_color_override("font_color", DIM)
	l.custom_minimum_size = Vector2(150, 0)
	parent.add_child(l)


func _choice_button(text: String) -> Button:
	var b := Button.new()
	b.text = text
	b.toggle_mode = true
	b.focus_mode = Control.FOCUS_NONE
	b.custom_minimum_size = Vector2(104, 36)
	b.add_theme_stylebox_override("normal", _box(Color(0.15, 0.19, 0.235), Color(0.24, 0.3, 0.35)))
	b.add_theme_stylebox_override("hover", _box(Color(0.18, 0.23, 0.28), Color(0.34, 0.4, 0.46)))
	b.add_theme_stylebox_override("pressed", _box(Color(0.2, 0.19, 0.13), GOLD))
	b.add_theme_stylebox_override("hover_pressed", _box(Color(0.2, 0.19, 0.13), GOLD))
	b.add_theme_color_override("font_pressed_color", GOLD)
	b.add_theme_color_override("font_hover_pressed_color", GOLD)
	return b


## Reihe von Umschaltknöpfen, Auswahl wird unter key gespeichert
func _choice(parent: Control, label: String, key: String, items: Array, on_change := Callable()) -> void:
	_row_label(parent, label)
	var hb := HBoxContainer.new()
	hb.add_theme_constant_override("separation", 8)
	parent.add_child(hb)
	var group := ButtonGroup.new()
	var sel: int = clampi(int(GameSettings.get_v(key)), 0, items.size() - 1)
	for i in items.size():
		var b := _choice_button(items[i])
		b.button_group = group
		b.button_pressed = i == sel
		b.pressed.connect(func():
			GameSettings.set_v(key, i)
			_snd()
			if on_change.is_valid():
				on_change.call())
		hb.add_child(b)


func _primary_button(text: String) -> Button:
	var b := Button.new()
	b.text = text
	b.focus_mode = Control.FOCUS_NONE
	b.custom_minimum_size = Vector2(200, 50)
	b.add_theme_font_size_override("font_size", 20)
	for st in ["font_color", "font_hover_color", "font_pressed_color"]:
		b.add_theme_color_override(st, Color(0.2, 0.14, 0.0))
	b.add_theme_stylebox_override("normal", _box(GOLD, GOLD))
	b.add_theme_stylebox_override("hover", _box(GOLD.lightened(0.15), GOLD.lightened(0.15)))
	b.add_theme_stylebox_override("pressed", _box(GOLD.darkened(0.12), GOLD.darkened(0.12)))
	return b


func _snd() -> void:
	if audio != null:
		audio.ui("select")


# ---------------------------------------------------------------- Seiten

func show_page(key: String) -> void:
	if not _pages.has(key):
		var p: Control
		match key:
			"single": p = _build_single()
			"multi": p = _build_multi()
			"settings": p = _build_settings()
			_: p = _build_controls()
		_pages[key] = p
		_content.add_child(p)
	page = key
	for k in _pages.keys():
		_pages[k].visible = k == key
	for k in _nav.keys():
		if _nav[k].toggle_mode:
			_nav[k].set_pressed_no_signal(k == key)


## Mehrspieler-Seite öffnen (auch nach einem Netzspiel: zurück in Raum oder Raumliste)
func open_multiplayer() -> LobbyUI:
	show_page("multi")
	return lobby


func _build_multi() -> Control:
	lobby = LobbyUI.new()
	lobby.main = main
	lobby.hud = hud
	hud.lobby = lobby
	if main.client != null:
		lobby.bind_client(main.client)
	lobby.ready.connect(func():
		if lobby.page == "":
			lobby.show_connect())
	return lobby


func _build_single() -> Control:
	var vb := VBoxContainer.new()
	vb.add_theme_constant_override("separation", 18)
	_heading(vb, "Neues Gefecht")
	var g := GridContainer.new()
	g.columns = 2
	g.add_theme_constant_override("h_separation", 16)
	g.add_theme_constant_override("v_separation", 12)
	vb.add_child(g)
	_choice(g, "Deine Fraktion", "single/fac", Defs.FACTIONS)
	_row_label(g, "Deine Farbe")
	g.add_child(_color_row())
	_choice(g, "Karte", "single/size", SIZE_NAMES, _update_map_info)
	_choice(g, "Siegziel", "single/win", ["40 %", "50 %", "60 %", "70 %", "80 %"], _update_map_info)
	_choice(g, "Gegner", "single/ai_n", ["1 KI", "2 KI", "3 KI"], _update_map_info)
	_choice(g, "KI-Stärke", "single/diff", NetProto.DIFF_NAMES)
	_choice(g, "KI-Fraktion", "single/ai_fac", ["Zufall"] + Defs.FACTIONS)
	var grow := Control.new()
	grow.size_flags_vertical = Control.SIZE_EXPAND_FILL
	vb.add_child(grow)
	var foot := HBoxContainer.new()
	vb.add_child(foot)
	_map_info = Label.new()
	_map_info.add_theme_color_override("font_color", DIM)
	_map_info.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_map_info.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	foot.add_child(_map_info)
	var start := _primary_button("Gefecht starten")
	start.pressed.connect(start_single)
	foot.add_child(start)
	_update_map_info()
	return vb


func _update_map_info() -> void:
	if _map_info == null:
		return
	var n: int = int(GameSettings.get_v("single/ai_n")) + 1
	_map_info.text = "%s · jeder gegen jeden, %d Gegner · Sieg bei %d %% der Karte" % [
		SIZE_INFO[int(GameSettings.get_v("single/size"))], n, int(NetProto.WINS[int(GameSettings.get_v("single/win"))])]


func _color_row() -> HBoxContainer:
	var hb := HBoxContainer.new()
	hb.add_theme_constant_override("separation", 8)
	var group := ButtonGroup.new()
	var sel: int = clampi(int(GameSettings.get_v("single/color")), 0, Defs.COLORS.size() - 1)
	for i in Defs.COLORS.size():
		var b := Button.new()
		b.toggle_mode = true
		b.button_group = group
		b.focus_mode = Control.FOCUS_NONE
		b.tooltip_text = Defs.COLOR_NAMES[i]
		b.custom_minimum_size = Vector2(36, 36)
		var col: Color = Defs.COLORS[i]
		b.add_theme_stylebox_override("normal", _box(col.darkened(0.15), col.darkened(0.15)))
		b.add_theme_stylebox_override("hover", _box(col, col))
		b.add_theme_stylebox_override("pressed", _box(col, Color.WHITE, 4, 3))
		b.add_theme_stylebox_override("hover_pressed", _box(col, Color.WHITE, 4, 3))
		b.button_pressed = i == sel
		b.pressed.connect(func():
			GameSettings.set_v("single/color", i)
			_snd())
		hb.add_child(b)
	return hb


func start_single() -> void:
	var sz: Vector2i = NetProto.SIZES[int(GameSettings.get_v("single/size"))]
	var pc: int = int(GameSettings.get_v("single/color"))
	var players: Array = [{"name": "Du", "color": Defs.COLORS[pc], "faction": int(GameSettings.get_v("single/fac")), "ai": false}]
	var ai_n: int = int(GameSettings.get_v("single/ai_n")) + 1
	var ai_fac: int = int(GameSettings.get_v("single/ai_fac"))
	var col := pc
	for k in ai_n:
		col = (col + 1) % Defs.COLORS.size()
		players.append({"name": "KI" if ai_n == 1 else "KI %d" % (k + 1), "color": Defs.COLORS[col],
			"faction": ai_fac - 1 if ai_fac > 0 else randi() % Defs.FACTIONS.size(), "ai": true,
			"difficulty": int(GameSettings.get_v("single/diff"))})
	var cfg := {"w": sz.x, "h": sz.y, "seed": randi(),
		"win": NetProto.WINS[int(GameSettings.get_v("single/win"))], "players": players}
	hud.close_menu()
	main.start_game(cfg)


func _build_settings() -> Control:
	var vb := VBoxContainer.new()
	vb.add_theme_constant_override("separation", 14)
	_heading(vb, "Einstellungen")
	_section(vb, "Ton")
	var g := GridContainer.new()
	g.columns = 3
	g.add_theme_constant_override("h_separation", 16)
	g.add_theme_constant_override("v_separation", 10)
	vb.add_child(g)
	_slider(g, "Gesamt", "audio/master", "")
	_slider(g, "Musik", "audio/music", "")
	_slider(g, "Effekte", "audio/sfx", "select")
	_slider(g, "Ansagen", "audio/voice", "chime")
	vb.add_child(_gap(8))
	_section(vb, "Anzeige")
	_toggle(vb, "Vollbild", "video/fullscreen")
	_toggle(vb, "Bildrate an den Monitor anpassen (VSync)", "video/vsync")
	var hint := Label.new()
	hint.text = "Alles wird sofort übernommen und gespeichert. Tastenbelegung ändern folgt später."
	hint.add_theme_color_override("font_color", DIM)
	hint.add_theme_font_size_override("font_size", 13)
	vb.add_child(_gap(8))
	vb.add_child(hint)
	return vb


func _slider(parent: Control, label: String, key: String, test_sound: String) -> void:
	_row_label(parent, label)
	var s := HSlider.new()
	s.min_value = 0
	s.max_value = 100
	s.step = 5
	s.value = float(GameSettings.get_v(key))
	s.custom_minimum_size = Vector2(320, 24)
	s.focus_mode = Control.FOCUS_NONE
	parent.add_child(s)
	var val := Label.new()
	val.text = "%d" % int(s.value)
	val.custom_minimum_size = Vector2(40, 0)
	parent.add_child(val)
	s.value_changed.connect(func(v: float):
		val.text = "%d" % int(v)
		GameSettings.set_v(key, int(v))
		if audio != null:
			audio.apply_settings()
			if test_sound != "":
				audio.play(test_sound, -3.0, 0.0))


func _toggle(parent: Control, label: String, key: String) -> void:
	var c := CheckButton.new()
	c.text = label
	c.focus_mode = Control.FOCUS_NONE
	c.size_flags_horizontal = Control.SIZE_SHRINK_BEGIN
	c.button_pressed = bool(GameSettings.get_v(key))
	c.toggled.connect(func(on: bool):
		GameSettings.set_v(key, on)
		GameSettings.apply_video())
	parent.add_child(c)


func _build_controls() -> Control:
	var vb := VBoxContainer.new()
	vb.add_theme_constant_override("separation", 14)
	_heading(vb, "Steuerung")
	var cols := GridContainer.new()
	cols.columns = 2
	cols.add_theme_constant_override("h_separation", 48)
	cols.add_theme_constant_override("v_separation", 22)
	vb.add_child(cols)
	for sec in CONTROLS:
		var box := VBoxContainer.new()
		box.add_theme_constant_override("separation", 6)
		cols.add_child(box)
		_section(box, sec[0])
		var g := GridContainer.new()
		g.columns = 2
		g.add_theme_constant_override("h_separation", 14)
		g.add_theme_constant_override("v_separation", 5)
		box.add_child(g)
		for row in sec[1]:
			var k := Label.new()
			k.text = row[0]
			k.custom_minimum_size = Vector2(210, 0)
			g.add_child(k)
			var a := Label.new()
			a.text = row[1]
			a.add_theme_color_override("font_color", DIM)
			g.add_child(a)
	return vb
