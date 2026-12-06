class_name Hud
extends CanvasLayer
## Startmenü, Spieloberfläche (Geld, Gebietsanteile, Baumenü, Auswahl) und Endbildschirm.

var main: Node
var audio: AudioManager
var squad_box: HBoxContainer
var squad_slots: Array = []
var prod_squad_opt: OptionButton
var game: GameState
var input: InputController
var pid := 0

var root: Control
var menu: Control
var overlay: Control
var credits_label: Label
var income_label: Label
var pause_label: Label
var bars_box: HBoxContainer
var bars: Array = []
var grid_box: GridContainer
var tab_buttons: Dictionary = {}
var item_buttons: Dictionary = {}
var info_label: Label
var tile_label: Label
var deploy_btn: Button
var auto_box: VBoxContainer
var auto_buttons: Array = []
var new_auto_buttons: Array = []
var minimap: Minimap

const AUTO_COLORS := [Color(0.8, 0.8, 0.8), Color(0.35, 0.95, 0.35), Color(1.0, 0.85, 0.2), Color(1.0, 0.3, 0.25)]
const AUTO_TIPS := [
	"Automatik aus",
	"Defensiv: erobert nur freie neutrale Felder in unmittelbarer Umgebung (3 Felder)",
	"Offensiv: erobert auch gegnerische Felder in der Nähe, auf denen keine Gegner stehen",
	"Aggressiv: greift auch Felder an, die vom Gegner besetzt sind",
]
var msg_box: VBoxContainer
var cat := "bld"
var lobby: LobbyUI
var client: NetClient
var chat_box: VBoxContainer
var chat_edit: LineEdit

var _opts: Dictionary = {}


func _ready() -> void:
	root = Control.new()
	root.set_anchors_preset(Control.PRESET_FULL_RECT)
	root.mouse_filter = Control.MOUSE_FILTER_IGNORE
	add_child(root)


# ---------------------------------------------------------------- Startmenü

func show_menu() -> void:
	var bg := ColorRect.new()
	bg.color = Color(0.05, 0.07, 0.09, 0.85)
	bg.set_anchors_preset(Control.PRESET_FULL_RECT)
	root.add_child(bg)
	menu = bg
	var center := CenterContainer.new()
	center.set_anchors_preset(Control.PRESET_FULL_RECT)
	bg.add_child(center)
	var panel := PanelContainer.new()
	center.add_child(panel)
	var vb := VBoxContainer.new()
	vb.add_theme_constant_override("separation", 10)
	panel.add_child(vb)
	var margin := MarginContainer.new()
	for side in ["left", "right", "top", "bottom"]:
		margin.add_theme_constant_override("margin_" + side, 24)
	vb.reparent(margin)
	panel.add_child(margin)

	var title := Label.new()
	title.text = "HexCommand"
	title.add_theme_font_size_override("font_size", 40)
	title.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	vb.add_child(title)
	var sub := Label.new()
	sub.text = "Erobere Hexfelder. Wer zuerst den Zielanteil der Karte hält, gewinnt."
	sub.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	vb.add_child(sub)

	var gridc := GridContainer.new()
	gridc.columns = 2
	gridc.add_theme_constant_override("h_separation", 16)
	gridc.add_theme_constant_override("v_separation", 8)
	vb.add_child(gridc)
	_opt(gridc, "p_fac", "Deine Fraktion", Defs.FACTIONS, 0)
	_opt(gridc, "p_col", "Deine Farbe", Defs.COLOR_NAMES, 0)
	_opt(gridc, "ai_fac", "KI-Fraktion", Defs.FACTIONS, 1)
	_opt(gridc, "ai_col", "KI-Farbe", Defs.COLOR_NAMES, 1)
	_opt(gridc, "ai_diff", "KI-Stärke", ["Leicht", "Normal", "Schwer"], 1)
	_opt(gridc, "size", "Kartengröße", ["Klein (32×24)", "Mittel (44×32)", "Groß (60×44)"], 1)
	_opt(gridc, "win", "Siegziel (Kartenanteil)", ["40 %", "50 %", "60 %", "70 %", "80 %"], 2)
	_opt(gridc, "music", "Musik", ["Aus", "Leise", "Normal"], 2)
	_opt(gridc, "voice", "Ansagen (Sprachausgabe)", ["An", "Aus"], 0)

	var start := Button.new()
	start.text = "Spiel starten"
	start.custom_minimum_size = Vector2(0, 44)
	start.pressed.connect(_on_start)
	vb.add_child(start)
	var mp := Button.new()
	mp.text = "Mehrspieler (LAN / Internet)"
	mp.custom_minimum_size = Vector2(0, 38)
	mp.pressed.connect(func():
		_apply_audio_opts()
		show_lobby_ui().show_connect())
	vb.add_child(mp)

	var help := Label.new()
	help.text = _help_text()
	help.add_theme_font_size_override("font_size", 13)
	help.modulate = Color(0.8, 0.85, 0.9)
	vb.add_child(help)


func _opt(parent: Control, key: String, label: String, items: Array, sel: int) -> void:
	var l := Label.new()
	l.text = label
	parent.add_child(l)
	var ob := OptionButton.new()
	for it in items:
		ob.add_item(it)
	ob.select(sel)
	ob.custom_minimum_size = Vector2(220, 0)
	parent.add_child(ob)
	_opts[key] = ob


func _help_text() -> String:
	return "Steuerung:  Linksklick/Ziehen = Auswählen  ·  Rechtsklick = Bewegen/Angreifen  ·  Doppelklick = alle gleichen Typs\n" \
		+ "Mittlere Maustaste ziehen / WASD / Bildschirmrand = Schwenken  ·  Shift+Mitte oder Q/E = Drehen/Neigen  ·  Mausrad = Zoom\n" \
		+ "G = Auto-Erobern (Aus/Defensiv/Offensiv/Aggressiv)  ·  F = Angriffsbewegung  ·  X = Stopp  ·  B = Baufahrzeug aufbauen\n" \
		+ "Strg+1–9 = Gruppe  ·  H = zur Basis  ·  P = Pause  ·  Minikarte: Linksklick = Kamera, Rechtsklick = Einheiten schicken"


func _on_start() -> void:
	var sizes := [Vector2i(32, 24), Vector2i(44, 32), Vector2i(60, 44)]
	var sz: Vector2i = sizes[_opts["size"].selected]
	var pc: int = _opts["p_col"].selected
	var ac: int = _opts["ai_col"].selected
	if ac == pc:
		ac = (pc + 1) % Defs.COLORS.size()
	var cfg := {
		"w": sz.x, "h": sz.y,
		"seed": randi(),
		"win": [40.0, 50.0, 60.0, 70.0, 80.0][_opts["win"].selected],
		"players": [
			{"name": "Du", "color": Defs.COLORS[pc], "faction": _opts["p_fac"].selected, "ai": false},
			{"name": "KI", "color": Defs.COLORS[ac], "faction": _opts["ai_fac"].selected, "ai": true,
				"difficulty": _opts["ai_diff"].selected},
		],
	}
	_apply_audio_opts()
	close_menu()
	main.start_game(cfg)


func _apply_audio_opts() -> void:
	if audio != null and _opts.has("music"):
		audio.set_music_level(_opts["music"].selected)
		audio.voice_on = _opts["voice"].selected == 0


## Mehrspieler-Menü/Lobby anzeigen (ersetzt das Startmenü)
func show_lobby_ui() -> LobbyUI:
	if menu != null:
		menu.queue_free()
		menu = null
	if lobby == null:
		lobby = LobbyUI.new()
		lobby.main = main
		lobby.hud = self
		root.add_child(lobby)
		lobby.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
		if main.client != null:
			lobby.bind_client(main.client)
	return lobby


func close_menu() -> void:
	if menu != null:
		menu.queue_free()
		menu = null
	if lobby != null:
		lobby.queue_free()
		lobby = null


# ---------------------------------------------------------------- Mehrspieler im Spiel

func attach_net(c: NetClient) -> void:
	client = c
	c.chat_received.connect(_on_chat)
	c.failed.connect(_on_net_lost)
	chat_box = VBoxContainer.new()
	chat_box.anchor_top = 1.0
	chat_box.anchor_bottom = 1.0
	chat_box.offset_left = 8
	chat_box.offset_right = 420
	chat_box.offset_bottom = -minimap.custom_minimum_size.y - 32
	chat_box.offset_top = chat_box.offset_bottom - 170
	chat_box.alignment = BoxContainer.ALIGNMENT_END
	chat_box.mouse_filter = Control.MOUSE_FILTER_IGNORE
	root.add_child(chat_box)
	chat_edit = LineEdit.new()
	chat_edit.placeholder_text = "Chat – Enter zum Senden, Esc zum Abbrechen"
	chat_edit.max_length = 200
	chat_edit.visible = false
	chat_edit.anchor_top = 1.0
	chat_edit.anchor_bottom = 1.0
	chat_edit.offset_left = 8
	chat_edit.offset_right = 420
	chat_edit.offset_bottom = chat_box.offset_bottom + 30
	chat_edit.offset_top = chat_box.offset_bottom + 2
	chat_edit.text_submitted.connect(_on_chat_send)
	chat_edit.gui_input.connect(func(ev: InputEvent):
		if ev is InputEventKey and ev.pressed and ev.keycode == KEY_ESCAPE:
			chat_edit.clear()
			chat_edit.release_focus()
			chat_edit.visible = false
			chat_edit.accept_event())
	root.add_child(chat_edit)
	var leave := Button.new()
	leave.text = "Spiel verlassen"
	leave.tooltip_text = "Du scheidest aus: deine Einheiten und Gebäude verschwinden, deine Felder zählen weiter für dein Team."
	leave.pressed.connect(main.leave_game)
	bars_box.get_parent().add_child(leave)
	_on_chat("", "Enter: Chat an alle", Color.GRAY)


func _unhandled_key_input(event: InputEvent) -> void:
	if chat_edit == null or not (event is InputEventKey) or not event.pressed:
		return
	if event.keycode == KEY_ENTER or event.keycode == KEY_KP_ENTER:
		chat_edit.visible = true
		chat_edit.grab_focus()
		get_viewport().set_input_as_handled()


func _on_chat_send(text: String) -> void:
	if text.strip_edges() != "" and client != null:
		client.send("chat", text)
	chat_edit.clear()
	chat_edit.release_focus()
	chat_edit.visible = false


func _on_chat(nm: String, text: String, col: Color) -> void:
	if chat_box == null:
		return
	var l := RichTextLabel.new()
	l.bbcode_enabled = true
	l.fit_content = true
	l.scroll_active = false
	l.mouse_filter = Control.MOUSE_FILTER_IGNORE
	l.add_theme_constant_override("outline_size", 4)
	l.add_theme_color_override("font_outline_color", Color.BLACK)
	var safe := text.replace("[", "[lb]")
	if nm == "":
		l.text = "[i][color=#%s]%s[/color][/i]" % [col.to_html(false), safe]
	else:
		l.text = "[color=#%s]%s:[/color] %s" % [col.lightened(0.25).to_html(false), nm.replace("[", "[lb]"), safe]
	chat_box.add_child(l)
	while chat_box.get_child_count() > 7:
		var first := chat_box.get_child(0)
		chat_box.remove_child(first)
		first.queue_free()
	get_tree().create_timer(20.0).timeout.connect(l.queue_free)


func _on_net_lost(reason: String) -> void:
	if game == null or not game.running:
		return
	if client != null and client.token != "":
		main.mp_reconnect(reason)   # 60 s Zeit für den Wiedereinstieg
		return
	game.running = false
	_end_screen("VERBINDUNG GETRENNT", Color(1, 0.6, 0.3), reason, "Zum Hauptmenü")


# ---------------------------------------------------------------- Spieloberfläche

func attach(g: GameState, inp: InputController, player_id: int) -> void:
	game = g
	input = inp
	pid = player_id
	game.message.connect(_on_message)
	game.game_over.connect(_on_game_over)

	overlay = Control.new()
	overlay.set_anchors_preset(Control.PRESET_FULL_RECT)
	overlay.mouse_filter = Control.MOUSE_FILTER_IGNORE
	overlay.draw.connect(_draw_overlay)
	root.add_child(overlay)

	# Obere Leiste
	var top := PanelContainer.new()
	top.add_theme_stylebox_override("panel", _panel_style())
	top.set_anchors_preset(Control.PRESET_TOP_WIDE)
	top.custom_minimum_size = Vector2(0, 40)
	root.add_child(top)
	var hb := HBoxContainer.new()
	hb.add_theme_constant_override("separation", 18)
	top.add_child(hb)
	credits_label = Label.new()
	credits_label.add_theme_font_size_override("font_size", 20)
	credits_label.add_theme_color_override("font_color", Color(1, 0.85, 0.3))
	hb.add_child(credits_label)
	income_label = Label.new()
	hb.add_child(income_label)
	var spacer := Control.new()
	spacer.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	hb.add_child(spacer)
	pause_label = Label.new()
	pause_label.text = "PAUSE"
	pause_label.add_theme_color_override("font_color", Color(1, 0.4, 0.3))
	hb.add_child(pause_label)
	bars_box = HBoxContainer.new()
	bars_box.add_theme_constant_override("separation", 14)
	hb.add_child(bars_box)
	for p in game.players:
		var l := Label.new()
		bars_box.add_child(l)
		var pb := ProgressBar.new()
		pb.custom_minimum_size = Vector2(150, 18)
		pb.size_flags_vertical = Control.SIZE_SHRINK_CENTER
		pb.max_value = 100.0
		pb.show_percentage = false
		var sb := StyleBoxFlat.new()
		sb.bg_color = p.color
		pb.add_theme_stylebox_override("fill", sb)
		bars_box.add_child(pb)
		bars.append({"l": l, "pb": pb})
	var goal := Label.new()
	goal.text = "Ziel: %d %%" % int(game.win_percent)
	hb.add_child(goal)

	# Seitenleiste rechts
	var side := PanelContainer.new()
	side.add_theme_stylebox_override("panel", _panel_style())
	side.anchor_left = 1.0
	side.anchor_right = 1.0
	side.anchor_top = 0.0
	side.anchor_bottom = 1.0
	side.offset_left = -270
	side.offset_top = 48
	side.offset_right = -8
	side.offset_bottom = -8
	root.add_child(side)
	var vb := VBoxContainer.new()
	vb.add_theme_constant_override("separation", 8)
	side.add_child(vb)
	var tabs := HBoxContainer.new()
	vb.add_child(tabs)
	for c in [["bld", "Gebäude"], ["inf", "Infanterie"], ["veh", "Fahrzeuge"]]:
		var tb := Button.new()
		tb.text = c[1]
		tb.toggle_mode = true
		tb.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		tb.pressed.connect(_set_cat.bind(c[0]))
		tabs.add_child(tb)
		tab_buttons[c[0]] = tb
	grid_box = GridContainer.new()
	grid_box.columns = 2
	vb.add_child(grid_box)
	var nl := Label.new()
	nl.text = "Neue Einheiten:"
	vb.add_child(nl)
	var nb := HBoxContainer.new()
	vb.add_child(nb)
	for lvl in 4:
		var b := Button.new()
		b.text = ["Aus", "Def", "Off", "Agr"][lvl]
		b.toggle_mode = true
		b.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		b.tooltip_text = "Neu produzierte Einheiten starten so. " + AUTO_TIPS[lvl]
		b.add_theme_color_override("font_pressed_color", AUTO_COLORS[lvl])
		b.pressed.connect(func(): game.submit_command({"type": "new_auto", "player": pid, "level": lvl}))
		nb.add_child(b)
		new_auto_buttons.append(b)
	var sh := HBoxContainer.new()
	var sl := Label.new()
	sl.text = "Verstärkung für Verband:"
	vb.add_child(sl)
	vb.add_child(sh)
	prod_squad_opt = OptionButton.new()
	prod_squad_opt.add_item("–  keiner")
	for k in range(1, 10):
		prod_squad_opt.add_item("Verband %d" % k)
	prod_squad_opt.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	prod_squad_opt.tooltip_text = "Neue Einheiten treten diesem Verband bei, laufen zu ihm und übernehmen seinen Auto-Modus.\nAuch: Rechtsklick auf einen Verband in der Leiste unten."
	prod_squad_opt.item_selected.connect(func(i: int): game.submit_command({"type": "prod_squad", "player": pid, "squad": i}))
	sh.add_child(prod_squad_opt)
	vb.add_child(HSeparator.new())
	info_label = Label.new()
	info_label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	info_label.custom_minimum_size = Vector2(240, 0)
	vb.add_child(info_label)
	deploy_btn = Button.new()
	deploy_btn.text = "Bauhof aufbauen (B)"
	deploy_btn.pressed.connect(func(): game.submit_command({"type": "deploy", "player": pid, "units": input._ids(input.selected_units())}))
	vb.add_child(deploy_btn)
	auto_box = VBoxContainer.new()
	vb.add_child(auto_box)
	var al := Label.new()
	al.text = "Auto-Erobern (G):"
	auto_box.add_child(al)
	var ab := HBoxContainer.new()
	auto_box.add_child(ab)
	for lvl in 4:
		var b := Button.new()
		b.text = ["Aus", "Def", "Off", "Agr"][lvl]
		b.toggle_mode = true
		b.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		b.tooltip_text = AUTO_TIPS[lvl]
		b.add_theme_color_override("font_pressed_color", AUTO_COLORS[lvl])
		b.pressed.connect(func(): input.set_auto(lvl))
		ab.add_child(b)
		auto_buttons.append(b)
	vb.add_child(HSeparator.new())
	tile_label = Label.new()
	tile_label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	tile_label.custom_minimum_size = Vector2(240, 0)
	tile_label.modulate = Color(0.85, 0.9, 0.95)
	vb.add_child(tile_label)
	var sp2 := Control.new()
	sp2.size_flags_vertical = Control.SIZE_EXPAND_FILL
	vb.add_child(sp2)
	var help := Label.new()
	help.text = "Rechtsklick = Bewegen/Angreifen\nF = Angriffsbewegung · X = Stopp · G = Auto\nMittlere Maustaste ziehen = Karte schieben\nShift+Mitte / Q/E = Drehen · Mausrad = Zoom\nRechtsklick auf Baumenü = Abbrechen\nKaserne/Fabrik + Rechtsklick = Sammelpunkt"
	help.add_theme_font_size_override("font_size", 12)
	help.modulate = Color(0.7, 0.75, 0.8)
	vb.add_child(help)

	var mm_panel := PanelContainer.new()
	mm_panel.add_theme_stylebox_override("panel", _panel_style())
	root.add_child(mm_panel)
	minimap = Minimap.new()
	mm_panel.add_child(minimap)
	minimap.setup(game, input.view, input.rig, input, pid, 280.0)
	mm_panel.anchor_top = 1.0
	mm_panel.anchor_bottom = 1.0
	mm_panel.offset_left = 8
	mm_panel.offset_top = -minimap.custom_minimum_size.y - 24
	mm_panel.offset_bottom = -8
	_build_squad_bar()

	msg_box = VBoxContainer.new()
	msg_box.set_anchors_preset(Control.PRESET_CENTER_TOP)
	msg_box.offset_top = 56
	msg_box.offset_left = -300
	msg_box.offset_right = 300
	msg_box.mouse_filter = Control.MOUSE_FILTER_IGNORE
	root.add_child(msg_box)

	_set_cat("bld")


func _set_cat(c: String) -> void:
	cat = c
	for k in tab_buttons.keys():
		tab_buttons[k].button_pressed = (k == c)
	for ch in grid_box.get_children():
		ch.queue_free()
	item_buttons.clear()
	for item in Defs.BUILD_MENU[c]:
		var b := Button.new()
		b.custom_minimum_size = Vector2(122, 62)
		b.clip_text = true
		b.pressed.connect(_on_item.bind(item))
		b.gui_input.connect(_on_item_input.bind(item))
		grid_box.add_child(b)
		item_buttons[item] = b


func _on_item(item: String) -> void:
	var p: PlayerState = game.players[pid]
	var d := Defs.get_def(item)
	var q: Dictionary = p.queues[d["cat"]]
	if d["cat"] == "bld" and q["item"] == item and q["ready"]:
		input.start_placing(item)
		return
	game.submit_command({"type": "queue", "player": pid, "item": item})
	_snd("queue")


func _on_item_input(event: InputEvent, item: String) -> void:
	if event is InputEventMouseButton and event.pressed and event.button_index == MOUSE_BUTTON_RIGHT:
		game.submit_command({"type": "cancel", "player": pid, "item": item})
		_snd("cancel")


func _process(_delta: float) -> void:
	if game == null:
		return
	var p: PlayerState = game.players[pid]
	credits_label.text = "%d $" % int(p.credits)
	income_label.text = "+%.1f $/s   Felder: %d" % [p.income, p.tiles]
	pause_label.visible = game.paused
	for k in game.players.size():
		var pl: PlayerState = game.players[k]
		var tag := "[T%d] " % (pl.team + 1) if pl.team < 10 and game.remote else ""
		bars[k]["l"].text = "%s%s %.1f %%%s" % [tag, pl.pname, pl.percent, " (weg)" if pl.left else (" (getrennt, %d s)" % ceili(pl.away_t) if pl.away_t > 0.0 else "")]
		bars[k]["pb"].value = pl.percent / game.win_percent * 100.0
	for item in item_buttons.keys():
		_update_item_button(p, item)
	_update_info(p)
	_update_squads(p)
	overlay.queue_redraw()


func _update_item_button(p: PlayerState, item: String) -> void:
	var b: Button = item_buttons[item]
	var d := Defs.get_def(item)
	var q: Dictionary = p.queues[d["cat"]]
	var reason := game.can_build(p, item)
	var status := "%d $" % int(d["cost"])
	var queued: int = q["list"].count(item)
	if q["item"] == item:
		queued += 1
		if q["ready"]:
			status = "BEREIT" if d["cat"] == "bld" else "wartet auf Platz"
		else:
			status = "%d %%" % int(100.0 * float(q["progress"]) / float(d["cost"]))
	var cnt := "  ×%d" % queued if queued > 1 else ""
	b.text = "%s%s\n%s" % [d["name"], cnt, status]
	b.disabled = reason != ""
	b.tooltip_text = reason if reason != "" else String(d.get("desc", ""))
	if q["item"] == item and q["ready"] and d["cat"] == "bld":
		b.modulate = Color(0.6, 1.0, 0.6) if int(Time.get_ticks_msec() / 400) % 2 == 0 else Color.WHITE
	else:
		b.modulate = Color.WHITE


func _update_info(p: PlayerState) -> void:
	var sel: Array = []
	for id in input.view.selected.keys():
		var e: Entity = game.ents.get(id)
		if e != null:
			sel.append(e)
	var has_mcv := false
	if sel.is_empty():
		info_label.text = "Nichts ausgewählt"
	elif sel.size() == 1:
		var e: Entity = sel[0]
		var owner_name: String = game.players[e.owner_id].pname
		info_label.text = "%s (%s)\nLeben: %d / %d" % [e.def["name"], owner_name, int(e.hp), int(e.max_hp)]
		if e.kind == "unit" and e.owner_id == pid:
			info_label.text += "\nEroberungskraft: %.1f" % float(e.def["power"])
		has_mcv = e.def.get("mcv", false) and e.owner_id == pid
	else:
		var counts := {}
		for e in sel:
			counts[e.def["name"]] = counts.get(e.def["name"], 0) + 1
			if e.def.get("mcv", false):
				has_mcv = true
		var lines: Array = []
		for k in counts.keys():
			lines.append("%d× %s" % [counts[k], k])
		info_label.text = "%d ausgewählt\n%s" % [sel.size(), "\n".join(lines)]
	deploy_btn.visible = has_mcv
	for k in new_auto_buttons.size():
		new_auto_buttons[k].set_pressed_no_signal(k == p.new_auto)
	var own_units: Array = sel.filter(func(e): return e.kind == "unit" and e.owner_id == pid and float(e.def["power"]) > 0.0)
	auto_box.visible = not own_units.is_empty()
	if not own_units.is_empty():
		var mode: int = own_units[0].auto_mode
		for e in own_units:
			if e.auto_mode != mode:
				mode = -1
		for k in auto_buttons.size():
			auto_buttons[k].set_pressed_no_signal(k == mode)

	var hx := input.hover_hex
	if hx < 0 or p.explored[hx] == 0:
		tile_label.text = ""
		return
	var g := game.grid
	var t: String = Defs.TERRAIN_NAMES[g.terrain[hx]]
	if g.height[hx] > 0 and g.terrain_ok(hx):
		t += ", Hügel %d" % g.height[hx]
	if g.resource[hx] == 1:
		t += ", Rohstoffe"
	var own := "neutral"
	if g.tile_owner[hx] >= 0:
		own = game.players[g.tile_owner[hx]].pname
	elif g.capturer[hx] >= 0:
		own = "neutral (wird von %s eingenommen)" % game.players[g.capturer[hx]].pname
	var txt := "Feld: %s\nBesitz: %s" % [t, own]
	if g.terrain_ok(hx):
		txt += "\nKontrolle: %d %%\nBelegt: %d / %d" % [int(g.control[hx]), g.occ[hx], Defs.HEX_CAPACITY]
	tile_label.text = txt


func _draw_overlay() -> void:
	if game == null or input == null:
		return
	var cam := input.rig.cam
	for e in game.ents.values():
		if not game.is_visible_to(e, pid):
			continue
		var sel := input.view.selected.has(e.id)
		var auto_dot: bool = e.kind == "unit" and e.owner_id == pid and e.auto_mode > 0
		if not sel and e.hp >= e.max_hp and not auto_dot:
			continue
		var nd: Node3D = input.view.nodes.get(e.id)
		var wp: Vector3 = e.pos if nd == null else nd.global_position
		wp.y += 1.2 if e.kind == "building" else (0.35 if e.is_infantry() else 0.5)
		if cam.is_position_behind(wp):
			continue
		var sp := cam.unproject_position(wp)
		if auto_dot:
			overlay.draw_circle(sp + Vector2(0, -6), 3.5, Color.BLACK)
			overlay.draw_circle(sp + Vector2(0, -6), 2.5, AUTO_COLORS[e.auto_mode])
			if not sel and e.hp >= e.max_hp:
				continue
		var wdt := 44.0 if e.kind == "building" else (16.0 if e.is_infantry() else 28.0)
		var r := clampf(e.hp / e.max_hp, 0.0, 1.0)
		var col := Color(0.2, 0.9, 0.2) if r > 0.6 else (Color(0.95, 0.8, 0.2) if r > 0.3 else Color(0.95, 0.25, 0.2))
		overlay.draw_rect(Rect2(sp.x - wdt / 2.0 - 1, sp.y - 1, wdt + 2, 5), Color(0, 0, 0, 0.75))
		overlay.draw_rect(Rect2(sp.x - wdt / 2.0, sp.y, wdt * r, 3), col)
	if input.dragging:
		var mp := overlay.get_local_mouse_position()
		var rect := Rect2(input.drag_start, Vector2.ZERO).expand(mp)
		overlay.draw_rect(rect, Color(0.3, 1, 0.3, 0.12))
		overlay.draw_rect(rect, Color(0.3, 1, 0.3, 0.8), false, 1.0)


func show_message(text: String) -> void:
	if msg_box == null:
		return
	var l := Label.new()
	l.text = text
	l.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	l.add_theme_font_size_override("font_size", 18)
	l.add_theme_color_override("font_outline_color", Color.BLACK)
	l.add_theme_constant_override("outline_size", 5)
	msg_box.add_child(l)
	while msg_box.get_child_count() > 5:
		var first := msg_box.get_child(0)
		msg_box.remove_child(first)
		first.queue_free()
	# Direkt an die Methode des Labels binden: wird es vorher gelöscht, trennt Godot die Verbindung selbst.
	get_tree().create_timer(4.0).timeout.connect(l.queue_free)


func _on_message(player_id: int, text: String) -> void:
	if player_id == pid or player_id == -1:
		show_message(text)


func _on_game_over(winner_team: int) -> void:
	var won: bool = winner_team == game.players[pid].team
	var secs := int(game.time)
	_end_screen("SIEG!" if won else "NIEDERLAGE", Color(0.4, 1, 0.4) if won else Color(1, 0.35, 0.3),
		"Spieldauer %d:%02d" % [secs / 60, secs % 60], "Zurück zur Lobby" if game.remote else "Neues Spiel", true)


## Tabelle: eine Zeile pro Spieler
func _stats_table() -> GridContainer:
	var heads := ["Spieler", "Karte", "Felder erobert", "Felder verloren", "Einheiten gebaut",
		"Einheiten verloren", "Abschüsse", "Gebäude gebaut", "Gebäude verloren", "Gebäude zerstört", "Einnahmen"]
	var g := GridContainer.new()
	g.columns = heads.size()
	g.add_theme_constant_override("h_separation", 18)
	g.add_theme_constant_override("v_separation", 6)
	for h in heads:
		var l := Label.new()
		l.text = h
		l.modulate = Color(0.7, 0.75, 0.8)
		l.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
		g.add_child(l)
	for p in game.players:
		var s: Dictionary = p.stats
		var cells := [p.pname + (" ★" if p.team == game.winner else ""), "%.1f %%" % p.percent,
			s.get("captured", 0), s.get("tiles_lost", 0), s.get("units", 0), s.get("units_lost", 0),
			s.get("kills", 0), s.get("bld", 0), s.get("bld_lost", 0), s.get("bld_kills", 0),
			"%d $" % int(s.get("earned", 0.0))]
		for k in cells.size():
			var l := Label.new()
			l.text = str(cells[k])
			l.horizontal_alignment = HORIZONTAL_ALIGNMENT_LEFT if k == 0 else HORIZONTAL_ALIGNMENT_CENTER
			if k == 0:
				l.add_theme_color_override("font_color", p.color.lightened(0.2))
			g.add_child(l)
	return g


func _end_screen(title: String, col: Color, text: String, btn: String, with_stats := false) -> void:
	var bg := ColorRect.new()
	bg.color = Color(0, 0, 0, 0.6)
	bg.set_anchors_preset(Control.PRESET_FULL_RECT)
	root.add_child(bg)
	var center := CenterContainer.new()
	center.set_anchors_preset(Control.PRESET_FULL_RECT)
	bg.add_child(center)
	var vb := VBoxContainer.new()
	vb.add_theme_constant_override("separation", 16)
	center.add_child(vb)
	var l := Label.new()
	l.text = title
	l.add_theme_font_size_override("font_size", 64)
	l.add_theme_color_override("font_color", col)
	l.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	vb.add_child(l)
	var info := Label.new()
	info.text = text
	info.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	vb.add_child(info)
	if with_stats:
		var panel := PanelContainer.new()
		panel.add_theme_stylebox_override("panel", _panel_style())
		vb.add_child(panel)
		var svb := VBoxContainer.new()
		svb.add_theme_constant_override("separation", 12)
		panel.add_child(svb)
		svb.add_child(_stats_table())
		var cap := Label.new()
		cap.text = "Kartenanteil im Verlauf"
		cap.modulate = Color(0.7, 0.75, 0.8)
		svb.add_child(cap)
		var chart := StatsChart.new()
		chart.setup(game)
		svb.add_child(chart)
	var again := Button.new()
	again.size_flags_horizontal = Control.SIZE_SHRINK_CENTER
	again.text = btn
	again.custom_minimum_size = Vector2(220, 44)
	if game.remote:
		again.pressed.connect(main.leave_game)
	else:
		again.pressed.connect(func(): get_tree().reload_current_scene())
	vb.add_child(again)


func _panel_style() -> StyleBoxFlat:
	var sb := StyleBoxFlat.new()
	sb.bg_color = Color(0.1, 0.12, 0.14, 0.94)
	sb.border_color = Color(0.3, 0.35, 0.4)
	sb.set_border_width_all(1)
	sb.set_content_margin_all(8)
	return sb


func _snd(sound: String) -> void:
	if audio != null:
		audio.ui(sound)


# ---------------------------------------------------------------- Verbandsleiste

const SHORT := {"schuetze": "Sch", "raketen": "Rak", "buggy": "Bug", "panzer": "Pz", "baufahrzeug": "Bau"}


func _build_squad_bar() -> void:
	squad_box = HBoxContainer.new()
	squad_box.add_theme_constant_override("separation", 4)
	squad_box.anchor_left = 0.5
	squad_box.anchor_right = 0.5
	squad_box.anchor_top = 1.0
	squad_box.anchor_bottom = 1.0
	squad_box.offset_left = -330
	squad_box.offset_right = 330
	squad_box.offset_top = -66
	squad_box.offset_bottom = -8
	root.add_child(squad_box)
	for n in range(1, 10):
		var panel := PanelContainer.new()
		panel.custom_minimum_size = Vector2(70, 56)
		panel.add_theme_stylebox_override("panel", _panel_style())
		panel.mouse_filter = Control.MOUSE_FILTER_STOP
		panel.tooltip_text = "Verband %d\nKlick: auswählen (Shift: dazu) · Doppelklick: hinspringen\nRechtsklick: Verstärkung hierhin\nStrg+%d: Auswahl als Verband · Strg+Shift+%d: hinzufügen" % [n, n, n]
		var v := VBoxContainer.new()
		v.add_theme_constant_override("separation", 0)
		v.mouse_filter = Control.MOUSE_FILTER_IGNORE
		panel.add_child(v)
		var title := Label.new()
		title.add_theme_font_size_override("font_size", 13)
		title.mouse_filter = Control.MOUSE_FILTER_IGNORE
		v.add_child(title)
		var comp := Label.new()
		comp.add_theme_font_size_override("font_size", 10)
		comp.modulate = Color(0.8, 0.85, 0.9)
		comp.mouse_filter = Control.MOUSE_FILTER_IGNORE
		v.add_child(comp)
		var hp := ProgressBar.new()
		hp.custom_minimum_size = Vector2(0, 5)
		hp.show_percentage = false
		hp.max_value = 1.0
		hp.mouse_filter = Control.MOUSE_FILTER_IGNORE
		var fill := StyleBoxFlat.new()
		fill.bg_color = Color(0.3, 0.85, 0.3)
		hp.add_theme_stylebox_override("fill", fill)
		v.add_child(hp)
		panel.gui_input.connect(_on_squad_input.bind(n))
		squad_box.add_child(panel)
		squad_slots.append({"panel": panel, "title": title, "comp": comp, "hp": hp})


func _on_squad_input(event: InputEvent, n: int) -> void:
	if not (event is InputEventMouseButton) or not event.pressed:
		return
	var mb := event as InputEventMouseButton
	if mb.button_index == MOUSE_BUTTON_LEFT:
		input.select_squad(n, mb.shift_pressed, mb.double_click)
	elif mb.button_index == MOUSE_BUTTON_RIGHT:
		var p: PlayerState = game.players[pid]
		var target := 0 if p.prod_squad == n else n
		game.submit_command({"type": "prod_squad", "player": pid, "squad": target})
		show_message("Verstärkung: " + ("aus" if target == 0 else "Verband %d" % n))
		_snd("confirm")


func _update_squads(p: PlayerState) -> void:
	if squad_slots.is_empty():
		return
	var data := {}
	for e in game.ents.values():
		if e.kind != "unit" or e.owner_id != pid or e.squad == 0:
			continue
		if not data.has(e.squad):
			data[e.squad] = {"n": 0, "hp": 0.0, "max": 0.0, "types": {}, "auto": e.auto_mode, "sel": 0}
		var d: Dictionary = data[e.squad]
		d["n"] += 1
		d["hp"] += e.hp
		d["max"] += e.max_hp
		d["types"][e.type] = d["types"].get(e.type, 0) + 1
		if e.auto_mode != d["auto"]:
			d["auto"] = -1
		if input.view.selected.has(e.id):
			d["sel"] += 1
	for k in squad_slots.size():
		var n := k + 1
		var slot: Dictionary = squad_slots[k]
		var panel: PanelContainer = slot["panel"]
		var star := " ★" if p.prod_squad == n else ""
		if not data.has(n):
			slot["title"].text = "%d%s" % [n, star]
			slot["comp"].text = "leer"
			slot["hp"].value = 0.0
			panel.modulate = Color(1, 1, 1, 0.45)
			continue
		var d: Dictionary = data[n]
		var parts: Array = []
		for t in d["types"].keys():
			parts.append("%d %s" % [d["types"][t], SHORT.get(t, t)])
		slot["title"].text = "%d · %d%s" % [n, d["n"], star]
		slot["comp"].text = " ".join(parts)
		slot["hp"].value = d["hp"] / maxf(1.0, d["max"])
		var mode: int = d["auto"]
		var col: Color = AUTO_COLORS[mode] if mode > 0 else Color.WHITE
		slot["title"].add_theme_color_override("font_color", col)
		panel.modulate = Color(0.75, 1.0, 0.75) if d["sel"] > 0 else Color.WHITE
	prod_squad_opt.select(p.prod_squad)
