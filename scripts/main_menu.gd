class_name MainMenu
extends Control
## Hauptmenü: links die Navigation, rechts der Inhalt des gewählten Punkts
## (Einzelspieler, Mehrspieler, Einstellungen, Steuerung, Benchmark).

const GOLD := Color(0.94, 0.72, 0.25)
const BG := Color(0.07, 0.094, 0.118)
const PANEL := Color(0.105, 0.137, 0.17)
const LINE := Color(0.2, 0.25, 0.3)
const DIM := Color(0.6, 0.66, 0.72)
const NAV := [["single", "Einzelspieler"], ["multi", "Mehrspieler"], ["settings", "Einstellungen"],
	["controls", "Steuerung"], ["bench", "Benchmark"], ["quit", "Beenden"]]
const SIZE_INFO := ["kurze Partie", "mittlere Partie", "lange Partie", "sehr lange Partie", "riesige Partie"]

var settings: SettingsPanel
var _bench_shape: Array = []
var _bench_last: Label
var main: Node
var hud: Hud
var audio: AudioManager
var lobby: LobbyUI
var page := ""
var _nav: Dictionary = {}       # Schlüssel -> Button
var _pages: Dictionary = {}     # Schlüssel -> Control
var _content: MarginContainer
var _panel: PanelContainer
var _map_info: Label
var _slots: Array = []          # Spielerliste des Einzelspiels, siehe _load_slots
var _slots_grid: GridContainer
var _shape_btns: Array = []
var _add_btn: Button
var _start_btn: Button


func _ready() -> void:
	set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	theme = _make_theme()
	# dahinter läuft das Demo-Gefecht: leicht abdunkeln, links für die Navigation kräftiger
	var bg := ColorRect.new()
	bg.color = Color(BG, 0.35)
	bg.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	add_child(bg)
	var grad := Gradient.new()
	grad.set_color(0, Color(BG, 0.96))
	grad.set_color(1, Color(BG, 0.0))
	var gtex := GradientTexture2D.new()
	gtex.gradient = grad
	gtex.width = 64
	gtex.height = 4
	var shade := TextureRect.new()
	shade.texture = gtex
	shade.stretch_mode = TextureRect.STRETCH_SCALE
	shade.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	shade.anchor_bottom = 1.0
	shade.offset_right = 620
	shade.mouse_filter = Control.MOUSE_FILTER_IGNORE
	add_child(shade)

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
	panel.add_theme_stylebox_override("panel", _box(Color(PANEL, 0.95), LINE, 8))
	panel.visible = false   # erst nach Auswahl eines Menüpunkts
	_panel = panel
	hb.add_child(panel)
	_content = MarginContainer.new()
	for side in ["left", "right", "top", "bottom"]:
		_content.add_theme_constant_override("margin_" + side, 28)
	panel.add_child(_content)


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
func _choice(parent: Control, label: String, key: String, items: Array, on_change := Callable()) -> Array:
	_row_label(parent, label)
	var hb := HBoxContainer.new()
	hb.add_theme_constant_override("separation", 8)
	parent.add_child(hb)
	var out: Array = []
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
		out.append(b)
	return out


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
	# "Steuerung" ist ein Reiter der Einstellungen
	var pkey := "settings" if key == "controls" else key
	if not _pages.has(pkey):
		var p: Control
		match pkey:
			"single": p = _build_single()
			"multi": p = _build_multi()
			"bench": p = _build_bench()
			_: p = _build_settings()
		_pages[pkey] = p
		_content.add_child(p)
	page = key
	_panel.visible = true
	for k in _pages.keys():
		_pages[k].visible = k == pkey
	if key == "controls":
		settings.show_tab("keys")
	elif key == "settings" and settings.tab == "keys":
		settings.show_tab("video")
	_mark_nav(key)


func _mark_nav(key: String) -> void:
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
	_slots = _load_slots()
	var vb := VBoxContainer.new()
	vb.add_theme_constant_override("separation", 14)
	_heading(vb, "Neues Gefecht")
	# Auswahl scrollt auf kleinen Bildschirmen, der Start-Knopf bleibt immer sichtbar
	var scroll := ScrollContainer.new()
	scroll.size_flags_vertical = Control.SIZE_EXPAND_FILL
	scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	vb.add_child(scroll)
	var top := VBoxContainer.new()
	top.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	top.add_theme_constant_override("separation", 14)
	scroll.add_child(top)
	var g := GridContainer.new()
	g.columns = 2
	g.add_theme_constant_override("h_separation", 16)
	g.add_theme_constant_override("v_separation", 10)
	top.add_child(g)
	_choice(g, "Modus", "single/mode", ["Selbst spielen", "KI gegen KI"], _refresh_single)
	_choice(g, "Kartengröße", "single/size", NetProto.SIZE_NAMES, _refresh_single)
	_shape_btns = _choice(g, "Kartenform", "single/shape", NetProto.SHAPE_NAMES, _refresh_single)
	for b: Button in _choice(g, "Siegziel", "single/win", NetProto.WINS.map(NetProto.win_name), _refresh_single):
		b.custom_minimum_size.x = 72   # sechs Knöpfe, sonst zu breit für 1280er Fenster
	_slots_grid = GridContainer.new()
	_slots_grid.columns = 6
	_slots_grid.add_theme_constant_override("h_separation", 10)
	_slots_grid.add_theme_constant_override("v_separation", 6)
	top.add_child(_slots_grid)
	_add_btn = Button.new()
	_add_btn.text = "+ KI hinzufügen"
	_add_btn.focus_mode = Control.FOCUS_NONE
	_add_btn.size_flags_horizontal = Control.SIZE_SHRINK_BEGIN
	_add_btn.pressed.connect(func():
		_slots.append({"color": _free_color(), "fac": 0, "team": 0, "diff": 1})
		_slots_changed())
	top.add_child(_add_btn)
	var foot := HBoxContainer.new()
	vb.add_child(foot)
	_map_info = Label.new()
	_map_info.add_theme_color_override("font_color", DIM)
	_map_info.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_map_info.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	_map_info.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	foot.add_child(_map_info)
	_start_btn = _primary_button("Gefecht starten")
	_start_btn.pressed.connect(start_single)
	foot.add_child(_start_btn)
	_refresh_single()
	return vb


## Gespeicherte Spielerliste: je Platz {color, fac (0 = Zufall, sonst Fraktion + 1),
## team (siehe NetProto.TEAM_NAMES), diff}. Platz 0 bist du, außer bei KI gegen KI.
func _load_slots() -> Array:
	var out: Array = (GameSettings.get_v("single/slots") as Array).duplicate(true)
	if out.size() >= 2 and out.size() <= NetProto.MAX_PLAYERS:
		return out
	# noch keine Liste: aus der früheren Auswahl (Anzahl, Stärke und Fraktion der KI) übernehmen
	var col: int = int(GameSettings.get_v("single/color"))
	out = [{"color": col, "fac": int(GameSettings.get_v("single/fac")) + 1, "team": 0, "diff": 1}]
	for k in int(GameSettings.get_v("single/ai_n")) + 1:
		out.append({"color": (col + k + 1) % Defs.COLORS.size(), "fac": int(GameSettings.get_v("single/ai_fac")),
			"team": 0, "diff": int(GameSettings.get_v("single/diff"))})
	return out


func _slots_changed() -> void:
	GameSettings.set_v("single/slots", _slots)
	_snd()
	_refresh_single()


func _free_color() -> int:
	for c in Defs.COLORS.size():
		if not _slots.any(func(s): return int(s["color"]) == c):
			return c
	return 0


func _watching() -> bool:
	return int(GameSettings.get_v("single/mode")) == 1


func _slot_name(k: int) -> String:
	if _watching():
		return "KI %d" % (k + 1)
	if k == 0:
		return "Du"
	return "KI" if _slots.size() == 2 else "KI %d" % k


## Spielerliste, Kartenform und Fußzeile an die Auswahl anpassen
func _refresh_single() -> void:
	for c in _slots_grid.get_children():
		_slots_grid.remove_child(c)
		c.queue_free()
	for h in ["Spieler", "Farbe", "Fraktion", "Team", "Stärke", ""]:
		var l := Label.new()
		l.text = h
		l.add_theme_color_override("font_color", DIM)
		_slots_grid.add_child(l)
	for k in _slots.size():
		var s: Dictionary = _slots[k]
		var human := k == 0 and not _watching()
		var nl := Label.new()
		nl.text = _slot_name(k)
		nl.custom_minimum_size = Vector2(90, 0)
		nl.add_theme_color_override("font_color", Defs.COLORS[int(s["color"])].lightened(0.25))
		_slots_grid.add_child(nl)
		_slot_opt(k, "color", Defs.COLOR_NAMES)
		_slot_opt(k, "fac", ["Zufall"] + Defs.FACTIONS)
		_slot_opt(k, "team", NetProto.TEAM_NAMES)
		if human:
			_slots_grid.add_child(Control.new())
		else:
			_slot_opt(k, "diff", NetProto.DIFF_NAMES)
		if not human and _slots.size() > 2:
			var rb := Button.new()
			rb.text = "✕"
			rb.tooltip_text = "KI entfernen"
			rb.focus_mode = Control.FOCUS_NONE
			rb.pressed.connect(func():
				_slots.remove_at(k)
				_slots_changed())
			_slots_grid.add_child(rb)
		else:
			_slots_grid.add_child(Control.new())

	_add_btn.disabled = _slots.size() >= NetProto.MAX_PLAYERS
	var must_hex := _slots.size() > NetProto.RECT_PLAYERS   # so viele passen nur auf ein Sechseck
	var shape := 1 if must_hex else int(GameSettings.get_v("single/shape"))
	_shape_btns[0].disabled = must_hex
	_shape_btns[0].tooltip_text = "Mit 5 oder 6 Spielern nur als Sechseck" if must_hex else ""
	_shape_btns[shape].set_pressed_no_signal(true)
	_shape_btns[1 - shape].set_pressed_no_signal(false)

	var teams := {}
	for k in _slots.size():
		teams[NetProto.game_team(int(_slots[k]["team"]), k)] = true
	_start_btn.disabled = teams.size() < 2
	_start_btn.text = "Zuschauen" if _watching() else "Gefecht starten"
	if teams.size() < 2:
		_map_info.text = "Alle im selben Team – es braucht mindestens zwei Teams"
		return
	var size := int(GameSettings.get_v("single/size"))
	var map := NetProto.map_cfg(size, shape, _slots.size())
	var mode := "jeder gegen jeden" if teams.size() == _slots.size() else "%d Teams" % teams.size()
	var win: float = NetProto.WINS[int(GameSettings.get_v("single/win"))]
	_map_info.text = "%s · %s · %d Spieler, %s · %s" % [
		"Sechseck, Kantenlänge %d" % ((int(map["w"]) >> 1) + 1) if map["hex"] else "%d×%d Felder" % [map["w"], map["h"]],
		SIZE_INFO[size], _slots.size(), mode,
		"Sieg, wenn alle gegnerischen Bauhöfe zerstört sind" if win == NetProto.WIN_BASE else "Sieg bei %d %% der Karte" % int(win)]


func _slot_opt(k: int, key: String, items: Array) -> void:
	var ob := OptionButton.new()
	ob.focus_mode = Control.FOCUS_NONE
	for i in items.size():
		ob.add_item(items[i])
		if key == "color":
			ob.set_item_icon(i, LobbyUI.swatch(Defs.COLORS[i]))
			if i != int(_slots[k]["color"]) and _slots.any(func(s): return int(s["color"]) == i):
				ob.set_item_disabled(i, true)
	ob.select(int(_slots[k][key]))
	ob.item_selected.connect(func(i: int):
		_slots[k][key] = i
		_slots_changed())
	_slots_grid.add_child(ob)


func start_single() -> void:
	if _slots.is_empty():
		_slots = _load_slots()
	var players: Array = []
	for k in _slots.size():
		var s: Dictionary = _slots[k]
		players.append({"name": _slot_name(k), "color": Defs.COLORS[int(s["color"])],
			"faction": int(s["fac"]) - 1 if int(s["fac"]) > 0 else randi() % Defs.FACTIONS.size(),
			"ai": k > 0 or _watching(), "difficulty": int(s["diff"]),
			"team": NetProto.game_team(int(s["team"]), k)})
	var cfg := NetProto.map_cfg(int(GameSettings.get_v("single/size")), int(GameSettings.get_v("single/shape")), _slots.size())
	cfg.merge({"seed": randi(), "win": NetProto.WINS[int(GameSettings.get_v("single/win"))], "players": players,
		"watch": _watching()})
	hud.close_menu()
	main.start_game(cfg)


func _build_bench() -> Control:
	var vb := VBoxContainer.new()
	vb.add_theme_constant_override("separation", 18)
	_heading(vb, "Benchmark")
	var text := Label.new()
	text.text = "KIs kämpfen gegeneinander, dazu rückt in Stufen immer mehr Verstärkung an. Gemessen wird, bis wie viele Einheiten das Spiel auf diesem Rechner flüssig bleibt (60 FPS) und bis wie viele es noch spielbar ist (30 FPS).\n\nGemessen wird mit deinen Grafikeinstellungen, nur VSync und Bildraten-Grenze sind währenddessen aus. Das dauert je nach Rechner und Karte ein paar Minuten. Am besten andere Programme schließen und das Fenster im Vordergrund lassen."
	text.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	vb.add_child(text)
	var g := GridContainer.new()
	g.columns = 2
	g.add_theme_constant_override("h_separation", 16)
	g.add_theme_constant_override("v_separation", 10)
	vb.add_child(g)
	_choice(g, "Kartengröße", "bench/size", NetProto.SIZE_NAMES, _refresh_bench)
	_bench_shape = _choice(g, "Kartenform", "bench/shape", NetProto.SHAPE_NAMES, _refresh_bench)
	_choice(g, "Zahl der KIs", "bench/players", Benchmark.PLAYER_COUNTS.map(func(n): return str(n)), _refresh_bench)
	_choice(g, "Kamera", "bench/cam", ["Normal", "Ganze Karte"], _refresh_bench)
	_section(vb, "Letztes Ergebnis mit dieser Auswahl")
	_bench_last = Label.new()
	_bench_last.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	vb.add_child(_bench_last)
	_refresh_bench()
	var grow := Control.new()
	grow.size_flags_vertical = Control.SIZE_EXPAND_FILL
	vb.add_child(grow)
	var start := _primary_button("Benchmark starten")
	start.size_flags_horizontal = Control.SIZE_SHRINK_END
	start.pressed.connect(func(): main.start_benchmark())
	vb.add_child(start)
	return vb


func _refresh_bench() -> void:
	var o := Benchmark.options()
	var must_hex: bool = Benchmark.PLAYER_COUNTS[o[2]] > NetProto.RECT_PLAYERS
	_bench_shape[0].disabled = must_hex
	_bench_shape[0].tooltip_text = "Mit 6 KIs nur als Sechseck" if must_hex else ""
	for k in 2:
		_bench_shape[k].set_pressed_no_signal(k == o[1])
	var last := Benchmark.last_result(o)
	_bench_last.text = last if last != "" else "Noch nicht gemessen. Ergebnisse lassen sich nur bei gleicher Auswahl und gleichen Grafikeinstellungen vergleichen."


func _build_settings() -> Control:
	var vb := VBoxContainer.new()
	vb.add_theme_constant_override("separation", 14)
	_heading(vb, "Einstellungen")
	settings = SettingsPanel.new()
	settings.audio = audio
	settings.size_flags_vertical = Control.SIZE_EXPAND_FILL
	settings.tab_changed.connect(func(t: String): _mark_nav("controls" if t == "keys" else "settings"))
	vb.add_child(settings)
	return vb
