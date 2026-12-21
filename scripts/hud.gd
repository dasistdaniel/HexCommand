class_name Hud
extends CanvasLayer
## Spieloberfläche (Geld, Gebietsanteile, Baumenü, Auswahl) und Endbildschirm.

var main: Node
var audio: AudioManager
var squad_box: HBoxContainer
var squad_slots: Array = []
var prod_squad_opt: OptionButton
var game: GameState
var input: InputController
var pid := 0                  # -1 = Zuschauer (KI gegen KI)

var root: Control
var menu: Control
var overlay: Control
var _bars := ShapeBatch.new(4)      # Lebensbalken
var _dots := ShapeBatch.new(16)     # Punkte für den Auto-Modus
var credits_label: Label
var income_label: Label
var pause_label: Label
var top_box: HBoxContainer
var bars: Array = []          # ein Label je Spieler in der oberen Leiste
var stats_label: Label
var clock_label: Label
var share_bar: Control
var queue_label: Label
var item_bars: Dictionary = {}
var sel_panel: PanelContainer
var sel_portrait: PanelContainer
var sel_code: Label
var sel_hp: ProgressBar
var sel_hp_label: Label
var cmd_box: HBoxContainer
var mm_panel: PanelContainer
var alert_panel: PanelContainer
var _alert_hex := -1
var _alert_until := 0
var grid_box: GridContainer
var tab_buttons: Dictionary = {}
var item_buttons: Dictionary = {}
var info_label: Label
var tile_label: Label
var deploy_btn: Button
var derrick_btn: Button
var auto_box: VBoxContainer
var auto_buttons: Array = []
var new_auto_buttons: Array = []
var minimap: Minimap

const AUTO_COLORS := [Color(0.8, 0.8, 0.8), Color(0.35, 0.95, 0.35), Color(1.0, 0.85, 0.2), Color(1.0, 0.3, 0.25),
	Color(1.0, 0.55, 0.1), Color(0.3, 0.85, 1.0), Color(0.75, 0.6, 1.0), Color(0.3, 1.0, 0.85)]
const AUTO_TIPS := [
	"Automatik aus",
	"Defensiv: erobert nur freie neutrale Felder in unmittelbarer Umgebung (3 Felder)",
	"Offensiv: erobert auch gegnerische Felder in der Nähe, auf denen keine Gegner stehen",
	"Aggressiv: greift auch Felder an, die vom Gegner besetzt sind",
	"Front-Offensive: geht zur nächsten Grenze und schiebt sie Feld für Feld vor, auch gegen Gegner",
	"Front halten: verteilt sich entlang der Grenze (zuerst zum Gegner) und wehrt Einbrüche ab",
	"Basis schützen: bleibt rund um den nächsten Bauhof und greift Gegner an, die der Basis nahe kommen",
	"Ressourcenjäger: nimmt Rohstofffelder und die Felder ringsum ein und zerstört gegnerische Fördertürme",
]
var msg_box: VBoxContainer
var cat := "bld"
var lobby: LobbyUI
var client: NetClient
var chat_box: VBoxContainer
var chat_edit: LineEdit
var pause_menu: Control          # offen, solange nicht null
var _pause_main: Control
var _pause_settings: Control
var _pause_panel: SettingsPanel
var _was_paused := false
var _speed_btns: Dictionary = {}  # Zuschauer: Tempo -> Knopf, 0 = Pause
var _watch_rows: Array = []      # Zuschauer: je Spieler [Name, Karte, Einheiten, Einkommen]
var _show_teams := false         # Teamnummern anzeigen
var _key_texts: Array = []       # [Control, Text mit %s, Aktion]: zeigt die aktuelle Taste



func _ready() -> void:
	root = Control.new()
	root.set_anchors_preset(Control.PRESET_FULL_RECT)
	root.mouse_filter = Control.MOUSE_FILTER_IGNORE
	add_child(root)


# ---------------------------------------------------------------- Startmenü

func show_menu() -> void:
	if menu != null:
		return
	var m := MainMenu.new()
	m.main = main
	m.hud = self
	m.audio = audio
	root.add_child(m)
	menu = m
	main.start_demo()


## Einzelspiel mit den gespeicherten Einstellungen starten (Test: godot -- --autostart)
func _on_start() -> void:
	show_menu()
	(menu as MainMenu).start_single()


## Mehrspieler-Menü/Lobby anzeigen (ersetzt das Startmenü)
func show_lobby_ui() -> LobbyUI:
	show_menu()
	lobby = (menu as MainMenu).open_multiplayer()
	return lobby


func close_menu() -> void:
	if menu != null:
		menu.queue_free()
		menu = null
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
	chat_box.offset_bottom = mm_panel.offset_top - 40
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
	_on_chat("", "%s: Chat an alle" % Keys.label("chat"), Color.GRAY)


func _unhandled_key_input(event: InputEvent) -> void:
	if chat_edit == null or pause_menu != null or not (event is InputEventKey) or not event.pressed:
		return
	if Keys.is_action(event, "chat"):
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
	root.theme = UiStyle.theme()
	game.message.connect(_on_message)
	game.game_over.connect(_on_game_over)
	game.announce.connect(_on_announce)
	var team_ids := {}
	for p in game.players:
		team_ids[p.team] = true
	_show_teams = game.remote or team_ids.size() < game.players.size()

	overlay = Control.new()
	overlay.set_anchors_preset(Control.PRESET_FULL_RECT)
	overlay.mouse_filter = Control.MOUSE_FILTER_IGNORE
	overlay.draw.connect(_draw_overlay)
	root.add_child(overlay)

	_build_top_bar()
	if pid < 0:
		_build_watch_panel()
	else:
		_build_build_panel()
		_build_squad_bar()
	_build_minimap()
	_build_selection_panel()

	# Warnbanner und Meldungen oben in der Mitte
	alert_panel = PanelContainer.new()
	alert_panel.add_theme_stylebox_override("panel", UiStyle.box(Color(0.23, 0.11, 0.11, 0.95), UiStyle.RED, 4, 1, 8))
	alert_panel.set_anchors_preset(Control.PRESET_CENTER_TOP)
	alert_panel.grow_horizontal = Control.GROW_DIRECTION_BOTH
	alert_panel.offset_top = 48
	alert_panel.mouse_filter = Control.MOUSE_FILTER_IGNORE
	alert_panel.visible = false
	var alert_text := UiStyle.label("", 15, Color(1, 0.72, 0.72))
	_key_text(alert_text, "Basis wird angegriffen · %s springt hin", "alert")
	alert_panel.add_child(alert_text)
	root.add_child(alert_panel)
	msg_box = VBoxContainer.new()
	msg_box.set_anchors_preset(Control.PRESET_CENTER_TOP)
	msg_box.offset_top = 92
	msg_box.offset_left = -300
	msg_box.offset_right = 300
	msg_box.mouse_filter = Control.MOUSE_FILTER_IGNORE
	root.add_child(msg_box)

	if pid >= 0:
		_set_cat("bld")


func _hud_button(text: String, tip := "", toggle := false) -> Button:
	var b := Button.new()
	b.text = text
	b.tooltip_text = tip
	b.toggle_mode = toggle
	b.focus_mode = Control.FOCUS_NONE   # Tasten gehen weiter ans Spiel
	b.add_theme_font_size_override("font_size", 13)
	return b


## Beschriftung, die eine Taste nennt: bleibt nach dem Umbelegen aktuell
func _key_text(ctrl: Control, fmt: String, action: String) -> void:
	_key_texts.append([ctrl, fmt, action])
	ctrl.set("text", fmt % Keys.label(action))


func _refresh_key_texts() -> void:
	for t in _key_texts:
		t[0].set("text", String(t[1]) % Keys.label(t[2]))


# ---------------------------------------------------------------- Obere Leiste

func _build_top_bar() -> void:
	var top := PanelContainer.new()
	var sb := UiStyle.box(Color(UiStyle.PANEL, 0.96), UiStyle.LINE, 0, 0, 6)
	sb.border_width_bottom = 1
	sb.content_margin_left = 12
	sb.content_margin_right = 12
	top.add_theme_stylebox_override("panel", sb)
	top.set_anchors_preset(Control.PRESET_TOP_WIDE)
	top.custom_minimum_size = Vector2(0, 40)
	root.add_child(top)
	top_box = HBoxContainer.new()
	top_box.add_theme_constant_override("separation", 16)
	top.add_child(top_box)
	if pid < 0:
		top_box.add_child(UiStyle.label("KI gegen KI", 18, UiStyle.GOLD))
	else:
		credits_label = UiStyle.label("", 20, UiStyle.GOLD)
		credits_label.custom_minimum_size = Vector2(84, 0)
		top_box.add_child(credits_label)
		income_label = UiStyle.label("", 0, UiStyle.GREEN)
		top_box.add_child(income_label)
		stats_label = UiStyle.label("", 13, UiStyle.DIM)
		stats_label.tooltip_text = "Deine Felder · davon Rohstofffelder · deine Einheiten"
		stats_label.mouse_filter = Control.MOUSE_FILTER_STOP
		top_box.add_child(stats_label)
	share_bar = Control.new()
	share_bar.custom_minimum_size = Vector2(160, 14)
	share_bar.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	share_bar.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	share_bar.tooltip_text = "Kartenanteil: dein Team von links, Gegner von rechts." + ("" if game.win_base() else " Gestrichelt: Siegziel.") if pid >= 0 \
		else "Kartenanteil aller Spieler, Verbündete nebeneinander"
	share_bar.draw.connect(_draw_share)
	top_box.add_child(share_bar)
	if pid >= 0:   # Zuschauer haben dafür die Tabelle rechts
		for p in game.players:
			var l := UiStyle.label("", 13, p.color.lightened(0.3))
			l.tooltip_text = p.pname
			l.mouse_filter = Control.MOUSE_FILTER_STOP
			top_box.add_child(l)
			bars.append(l)
	var goal := UiStyle.label("Ziel: Basis zerstören" if game.win_base() else "Ziel %d %%" % int(game.win_percent), 13, UiStyle.GOLD)
	goal.mouse_filter = Control.MOUSE_FILTER_STOP
	goal.tooltip_text = "Wer seinen letzten Bauhof verliert, scheidet aus. Der Kartenanteil entscheidet nicht." if game.win_base() \
		else "So viel der Karte muss dein Team halten"
	top_box.add_child(goal)
	clock_label = UiStyle.label("0:00", 13, UiStyle.DIM)
	top_box.add_child(clock_label)
	pause_label = UiStyle.label("PAUSE", 0, Color(1, 0.4, 0.3))
	top_box.add_child(pause_label)
	var menu_btn := _hud_button("Menü", "Menü öffnen (Esc): Einstellungen, Steuerung, Spiel verlassen")
	menu_btn.pressed.connect(open_pause_menu)
	top_box.add_child(menu_btn)


func _draw_share() -> void:
	var w := share_bar.size.x
	var h := share_bar.size.y
	share_bar.draw_rect(Rect2(0, 0, w, h), Color(0.16, 0.2, 0.25))
	if pid < 0:
		var ps := game.players.duplicate()
		ps.sort_custom(func(a, b): return a.team < b.team or (a.team == b.team and a.id < b.id))
		var x := 0.0
		for p in ps:
			share_bar.draw_rect(Rect2(x, 0, w * p.percent / 100.0, h), p.color)
			x += w * p.percent / 100.0
		return
	var my_team: int = game.players[pid].team
	var left := 0.0
	var right := w
	# ich zuerst, dann Verbündete von links; Gegner von rechts
	var order: Array = [game.players[pid]]
	for p in game.players:
		if p.id != pid:
			order.append(p)
	for p in order:
		var pw: float = w * p.percent / 100.0
		if p.team == my_team:
			share_bar.draw_rect(Rect2(left, 0, pw, h), p.color)
			left += pw
		else:
			right -= pw
			share_bar.draw_rect(Rect2(right, 0, pw, h), p.color)
	if game.win_base():
		return
	var gx := w * game.win_percent / 100.0
	var y := -3.0
	while y < h + 3.0:
		share_bar.draw_line(Vector2(gx, y), Vector2(gx, minf(y + 3.0, h + 3.0)), UiStyle.GOLD, 2.0)
		y += 5.0


# ---------------------------------------------------------------- Zuschauer (KI gegen KI)

func _build_watch_panel() -> void:
	var side := PanelContainer.new()
	side.add_theme_stylebox_override("panel", UiStyle.panel())
	side.anchor_left = 1.0
	side.anchor_right = 1.0
	side.offset_left = -330
	side.offset_right = -8
	side.offset_top = 48
	root.add_child(side)
	var vb := VBoxContainer.new()
	vb.add_theme_constant_override("separation", 8)
	side.add_child(vb)
	var speeds := HBoxContainer.new()
	speeds.add_theme_constant_override("separation", 4)
	vb.add_child(speeds)
	for s in [0, 1, 2, 4]:
		var b := _hud_button("%d×" % s, "Spieltempo (Taste %d)" % s, true)
		if s == 0:
			b.tooltip_text = "Anhalten und weiter"
			_key_text(b, "Pause (%s)", "pause")
		b.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		b.pressed.connect(set_speed.bind(s))
		speeds.add_child(b)
		_speed_btns[s] = b
	var g := GridContainer.new()
	g.columns = 4
	g.add_theme_constant_override("h_separation", 10)
	g.add_theme_constant_override("v_separation", 4)
	vb.add_child(g)
	for h in ["Spieler", "Karte", "Einheiten", "Einkommen"]:
		var l := UiStyle.label(h, 12, UiStyle.DIM)
		if h != "Spieler":
			l.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
		g.add_child(l)
	for p in game.players:
		var nb := _hud_button(_tag(p) + p.pname, "%s · KI %s\nKlick: Kamera zur Basis" % [
			Defs.FACTIONS[p.faction], NetProto.DIFF_NAMES[p.difficulty]])
		nb.alignment = HORIZONTAL_ALIGNMENT_LEFT
		nb.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		for c in ["font_color", "font_hover_color"]:
			nb.add_theme_color_override(c, p.color.lightened(0.3))
		nb.pressed.connect(_focus_player.bind(p.id))
		g.add_child(nb)
		var row: Array = [nb]
		for k in 3:
			var l := UiStyle.label("", 13)
			l.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
			g.add_child(l)
			row.append(l)
		_watch_rows.append(row)
	vb.add_child(HSeparator.new())
	tile_label = UiStyle.label("", 13, Color(0.8, 0.85, 0.9))
	tile_label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	tile_label.custom_minimum_size = Vector2(240, 60)
	vb.add_child(tile_label)


func _update_watch() -> void:
	var units := PackedInt32Array()
	units.resize(game.players.size())
	for e in game.ents.values():
		if e.kind == "unit":
			units[e.owner_id] += 1
	for p in game.players:
		var row: Array = _watch_rows[p.id]
		row[1].text = "%d %%" % roundi(p.percent)
		row[2].text = str(units[p.id]) if p.alive else "besiegt"
		row[3].text = "+%d/s" % roundi(p.income) if p.alive else ""
		row[0].modulate.a = 1.0 if p.alive else 0.5
	for s in _speed_btns.keys():
		_speed_btns[s].set_pressed_no_signal(game.paused if s == 0 else (not game.paused and int(game.speed) == s))


## Tempo für Zuschauer: 0 = anhalten bzw. weiter, sonst 1-, 2- oder 4-fach
func set_speed(s: int) -> void:
	if s == 0:
		game.paused = not game.paused
	else:
		game.paused = false
		game.speed = s
	_snd("select")


## Tasten beim Zuschauen; true = hier erledigt
func spectator_key(k: InputEventKey) -> bool:
	if k.keycode in [KEY_1, KEY_2, KEY_4]:
		set_speed(int(k.keycode - KEY_0))
		return true
	return (k.keycode >= KEY_1 and k.keycode <= KEY_9) or Keys.is_action(k, "stop") or Keys.is_action(k, "deploy")


func _focus_player(id: int) -> void:
	var at: Entity = null
	for e in game.ents.values():
		if e.owner_id == id and (at == null or e.type == "bauhof"):
			at = e
			if e.type == "bauhof":
				break
	if at != null:
		input.rig.dist = minf(input.rig.dist, 20.0)
		input.rig.focus(at.pos)


## Teamnummer vor dem Namen, wenn es Teams gibt
func _tag(p: PlayerState) -> String:
	return "T%d " % (p.team + 1) if p.team < 10 and _show_teams else ""


# ---------------------------------------------------------------- Baumenü rechts

func _build_build_panel() -> void:
	var side := PanelContainer.new()
	side.add_theme_stylebox_override("panel", UiStyle.panel())
	side.anchor_left = 1.0
	side.anchor_right = 1.0
	side.anchor_bottom = 1.0
	side.offset_left = -266
	side.offset_top = 48
	side.offset_right = -8
	side.offset_bottom = -8
	root.add_child(side)
	var vb := VBoxContainer.new()
	vb.add_theme_constant_override("separation", 8)
	side.add_child(vb)
	var tabs := GridContainer.new()
	tabs.columns = 2
	tabs.add_theme_constant_override("h_separation", 4)
	tabs.add_theme_constant_override("v_separation", 4)
	vb.add_child(tabs)
	for c in Defs.CATS:
		var tb := _hud_button(Defs.CAT_NAMES[c], "", true)
		tb.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		tb.pressed.connect(_set_cat.bind(c))
		tabs.add_child(tb)
		tab_buttons[c] = tb
	grid_box = GridContainer.new()
	grid_box.columns = 2
	grid_box.add_theme_constant_override("h_separation", 6)
	grid_box.add_theme_constant_override("v_separation", 6)
	vb.add_child(grid_box)
	queue_label = UiStyle.label("", 13, UiStyle.DIM)
	queue_label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	queue_label.custom_minimum_size = Vector2(240, 0)
	vb.add_child(queue_label)
	vb.add_child(HSeparator.new())
	vb.add_child(UiStyle.label("Neue Einheiten starten mit", 13, UiStyle.DIM))
	var nb: HBoxContainer
	for lvl in Defs.AUTO_MAX + 1:
		if lvl == 0 or lvl == 4:
			nb = HBoxContainer.new()
			nb.add_theme_constant_override("separation", 4)
			vb.add_child(nb)
		var b := _hud_button(["Aus", "Def", "Off", "Agr", "Front +", "Front =", "Basis", "Rohst."][lvl], "Neu produzierte Einheiten starten so. " + AUTO_TIPS[lvl], true)
		b.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		b.add_theme_color_override("font_pressed_color", AUTO_COLORS[lvl])
		b.add_theme_color_override("font_hover_pressed_color", AUTO_COLORS[lvl])
		b.pressed.connect(func(): game.submit_command({"type": "new_auto", "player": pid, "level": lvl}))
		nb.add_child(b)
		new_auto_buttons.append(b)
	vb.add_child(UiStyle.label("Verstärkung für Verband", 13, UiStyle.DIM))
	prod_squad_opt = OptionButton.new()
	prod_squad_opt.focus_mode = Control.FOCUS_NONE
	prod_squad_opt.add_theme_font_size_override("font_size", 13)
	prod_squad_opt.add_item("–  keiner")
	for k in range(1, 10):
		prod_squad_opt.add_item("Verband %d" % k)
	prod_squad_opt.tooltip_text = "Neue Einheiten treten diesem Verband bei, laufen zu ihm und übernehmen seinen Auto-Modus.\nAuch: Rechtsklick auf einen Verband in der Leiste unten."
	prod_squad_opt.item_selected.connect(func(i: int): game.submit_command({"type": "prod_squad", "player": pid, "squad": i}))
	vb.add_child(prod_squad_opt)
	var grow := Control.new()
	grow.size_flags_vertical = Control.SIZE_EXPAND_FILL
	vb.add_child(grow)
	vb.add_child(HSeparator.new())
	tile_label = UiStyle.label("", 13, Color(0.8, 0.85, 0.9))
	tile_label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	tile_label.custom_minimum_size = Vector2(240, 84)
	vb.add_child(tile_label)


func _set_cat(c: String) -> void:
	cat = c
	for k in tab_buttons.keys():
		tab_buttons[k].set_pressed_no_signal(k == c)
	for ch in grid_box.get_children():
		grid_box.remove_child(ch)
		ch.queue_free()
	item_buttons.clear()
	item_bars.clear()
	for item in Defs.BUILD_MENU[c]:
		var b := _hud_button("")
		b.custom_minimum_size = Vector2(120, 74)
		b.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
		b.add_theme_font_size_override("font_size", 13)
		b.pressed.connect(_on_item.bind(item))
		b.gui_input.connect(_on_item_input.bind(item))
		var pb := ProgressBar.new()
		pb.show_percentage = false
		pb.max_value = 1.0
		pb.mouse_filter = Control.MOUSE_FILTER_IGNORE
		pb.set_anchors_preset(Control.PRESET_BOTTOM_WIDE)
		pb.offset_left = 6
		pb.offset_right = -6
		pb.offset_top = -11
		pb.offset_bottom = -6
		pb.visible = false
		b.add_child(pb)
		grid_box.add_child(b)
		item_buttons[item] = b
		item_bars[item] = pb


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
	pause_label.visible = game.paused
	clock_label.text = "%d:%02d" % [int(game.time) / 60, int(game.time) % 60]
	share_bar.queue_redraw()
	overlay.queue_redraw()
	if pid < 0:
		_update_watch()
		_update_info(null)
		return
	var p: PlayerState = game.players[pid]
	var units := 0
	for e in game.ents.values():
		if e.owner_id == pid and e.kind == "unit":
			units += 1
	credits_label.text = "%d $" % int(p.credits)
	income_label.text = "+%.1f/s" % p.income
	stats_label.text = "Felder %d · Rohstoffe %d · Einheiten %d" % [p.tiles, p.res_tiles, units]
	# viele Spieler auf schmalem Bildschirm: nur die Anteile in Spielerfarbe, Namen im Tooltip
	var short := game.players.size() > 4 and root.size.x < 1900.0
	for k in game.players.size():
		var pl: PlayerState = game.players[k]
		var st := " (weg)" if pl.left else (" (getrennt, %d s)" % ceili(pl.away_t) if pl.away_t > 0.0 else "")
		bars[k].text = "%s%s %d %%%s" % [_tag(pl), "" if short and pl.id != pid else pl.pname, roundi(pl.percent), st]
	alert_panel.visible = Time.get_ticks_msec() < _alert_until
	for item in item_buttons.keys():
		_update_item_button(p, item)
	_update_queue_label(p)
	_update_info(p)
	_update_squads(p)


func _update_item_button(p: PlayerState, item: String) -> void:
	var b: Button = item_buttons[item]
	var pb: ProgressBar = item_bars[item]
	var d := Defs.get_def(item)
	var q: Dictionary = p.queues[d["cat"]]
	var reason := game.can_build(p, item)
	var status := "%d $" % int(d["cost"])
	var queued: int = q["list"].count(item)
	var building := false
	if reason != "":
		status = reason
	elif q["item"] == item:
		queued += 1
		if q["ready"]:
			status = "BEREIT – platzieren" if d["cat"] == "bld" else "wartet auf Platz"
		else:
			building = true
			pb.value = float(q["progress"]) / float(d["cost"])
			status = "%d %%" % int(100.0 * pb.value)
	pb.visible = building
	var cnt := "  ×%d" % queued if queued > 1 else ""
	b.text = "%s%s\n%s" % [d["name"], cnt, status]
	b.disabled = reason != ""
	b.tooltip_text = reason if reason != "" else "%s\nRechtsklick: abbrechen" % String(d.get("desc", ""))
	if q["item"] == item and q["ready"] and d["cat"] == "bld":
		b.modulate = Color(0.6, 1.0, 0.6) if int(Time.get_ticks_msec() / 400) % 2 == 0 else Color.WHITE
	else:
		b.modulate = Color.WHITE


func _update_queue_label(p: PlayerState) -> void:
	var q: Dictionary = p.queues[cat]
	var names: Array = []
	var counts := {}
	var all: Array = ([q["item"]] if q["item"] != "" else []) + q["list"]
	for it in all:
		var nm := String(Defs.get_def(it)["name"])
		if not counts.has(nm):
			names.append(nm)
		counts[nm] = counts.get(nm, 0) + 1
	var parts: Array = []
	for nm in names:
		parts.append(nm if counts[nm] == 1 else "%s ×%d" % [nm, counts[nm]])
	queue_label.text = "Warteschlange: " + (", ".join(parts) if not parts.is_empty() else "leer")


# ---------------------------------------------------------------- Auswahl und Befehle unten

func _build_selection_panel() -> void:
	sel_panel = PanelContainer.new()
	sel_panel.add_theme_stylebox_override("panel", UiStyle.panel())
	sel_panel.anchor_left = 0.5
	sel_panel.anchor_right = 0.5
	sel_panel.anchor_top = 1.0
	sel_panel.anchor_bottom = 1.0
	sel_panel.offset_left = -345
	sel_panel.offset_right = 345
	sel_panel.offset_top = -232
	sel_panel.offset_bottom = -74
	root.add_child(sel_panel)
	var hb := HBoxContainer.new()
	hb.add_theme_constant_override("separation", 12)
	sel_panel.add_child(hb)
	var left := VBoxContainer.new()
	left.custom_minimum_size = Vector2(92, 0)
	left.add_theme_constant_override("separation", 5)
	hb.add_child(left)
	sel_portrait = PanelContainer.new()
	sel_portrait.custom_minimum_size = Vector2(92, 64)
	left.add_child(sel_portrait)
	sel_code = UiStyle.label("", 26)
	sel_code.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	sel_code.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	sel_portrait.add_child(sel_code)
	sel_hp = ProgressBar.new()
	sel_hp.custom_minimum_size = Vector2(0, 6)
	sel_hp.show_percentage = false
	sel_hp.max_value = 1.0
	left.add_child(sel_hp)
	sel_hp_label = UiStyle.label("", 12, UiStyle.DIM)
	sel_hp_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	left.add_child(sel_hp_label)

	var right := VBoxContainer.new()
	right.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	right.add_theme_constant_override("separation", 6)
	hb.add_child(right)
	info_label = UiStyle.label("", 13)
	info_label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	info_label.custom_minimum_size = Vector2(0, 36)
	right.add_child(info_label)
	cmd_box = HBoxContainer.new()
	cmd_box.add_theme_constant_override("separation", 6)
	right.add_child(cmd_box)
	var atk := _hud_button("", "Angriffsbewegung: danach Ziel mit Linksklick wählen. Unterwegs wird jeder Gegner bekämpft.")
	_key_text(atk, "Angriff (%s)", "attack_move")
	atk.pressed.connect(func():
		input.amove = true
		show_message("Angriffsbewegung: Ziel mit Linksklick wählen"))
	cmd_box.add_child(atk)
	var stop := _hud_button("", "Alle Befehle abbrechen und stehen bleiben")
	_key_text(stop, "Stopp (%s)", "stop")
	stop.pressed.connect(func():
		game.submit_command({"type": "stop", "player": pid, "units": input._ids(input.selected_units())})
		_snd("cancel"))
	cmd_box.add_child(stop)
	deploy_btn = _hud_button("", "Das Baufahrzeug wird auf seinem Feld zu einem Bauhof")
	_key_text(deploy_btn, "Bauhof aufbauen (%s)", "deploy")
	deploy_btn.pressed.connect(func(): game.submit_command({"type": "deploy", "player": pid, "units": input._ids(input.selected_units())}))
	cmd_box.add_child(deploy_btn)
	derrick_btn = _hud_button("", "Der Pionier wird auf einem eigenen Rohstofffeld, das ganz von eigenen Feldern umgeben ist, zum Förderturm")
	_key_text(derrick_btn, "Förderturm bauen (%s)", "deploy")
	derrick_btn.pressed.connect(func(): game.submit_command({"type": "deploy", "player": pid, "units": input._ids(input.selected_units())}))
	cmd_box.add_child(derrick_btn)
	cmd_box.add_child(UiStyle.label("Rechtsklick: bewegen", 12, UiStyle.DIM))
	auto_box = VBoxContainer.new()
	auto_box.add_theme_constant_override("separation", 4)
	right.add_child(auto_box)
	var row := HBoxContainer.new()
	row.add_theme_constant_override("separation", 4)
	auto_box.add_child(row)
	var al := UiStyle.label("", 13, UiStyle.DIM)
	_key_text(al, "Auto (%s)", "auto")
	al.custom_minimum_size = Vector2(62, 0)
	row.add_child(al)
	for lvl in Defs.AUTO_MAX + 1:
		if lvl == 4:
			row = HBoxContainer.new()
			row.add_theme_constant_override("separation", 4)
			auto_box.add_child(row)
		var b := _hud_button(["Aus", "Defensiv", "Offensiv", "Aggressiv", "", "", "", ""][lvl], AUTO_TIPS[lvl], true)
		if lvl >= 4:
			_key_text(b, ["Front-Offensive (%s)", "Front halten (%s)", "Basis schützen (%s)", "Ressourcenjäger (%s)"][lvl - 4],
				["front_push", "front_hold", "base_guard", "hunt"][lvl - 4])
		b.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		b.add_theme_color_override("font_pressed_color", AUTO_COLORS[lvl])
		b.add_theme_color_override("font_hover_pressed_color", AUTO_COLORS[lvl])
		b.pressed.connect(func(): input.set_auto(lvl))
		row.add_child(b)
		auto_buttons.append(b)


## p = null: Zuschauer
func _update_info(p: PlayerState) -> void:
	var sel: Array = []
	for id in input.view.selected.keys():
		var e: Entity = game.ents.get(id)
		if e != null:
			sel.append(e)
	sel_panel.visible = not sel.is_empty()
	var has_mcv := false
	if sel.size() == 1:
		var e: Entity = sel[0]
		var owner_name: String = game.players[e.owner_id].pname
		info_label.text = "%s (%s)" % [e.def["name"], owner_name]
		if e.kind == "unit" and e.owner_id == pid:
			info_label.text += " · Eroberungskraft %.1f" % float(e.def["power"])
		if String(e.def.get("desc", "")) != "":
			info_label.text += "\n" + String(e.def["desc"])
		has_mcv = e.def.get("mcv", false) and e.owner_id == pid
		sel_code.text = SHORT.get(e.type, String(e.def["name"]).left(3))
	elif sel.size() > 1:
		var counts := {}
		for e in sel:
			counts[e.def["name"]] = counts.get(e.def["name"], 0) + 1
			if e.def.get("mcv", false) and e.owner_id == pid:
				has_mcv = true
		var parts: Array = []
		for k in counts.keys():
			parts.append("%d× %s" % [counts[k], k])
		info_label.text = "%d ausgewählt: %s" % [sel.size(), ", ".join(parts)]
		sel_code.text = "×%d" % sel.size()
	if not sel.is_empty():
		var hp := 0.0
		var hp_max := 0.0
		for e in sel:
			hp += e.hp
			hp_max += e.max_hp
		var r := hp / maxf(1.0, hp_max)
		sel_hp.value = r
		sel_hp.add_theme_stylebox_override("fill", UiStyle.box(Color(0.2, 0.85, 0.3) if r > 0.6 else (Color(0.95, 0.8, 0.2) if r > 0.3 else Color(0.95, 0.25, 0.2)), Color(0, 0, 0, 0), 2, 0, 0))
		sel_hp_label.text = "%d / %d" % [int(hp), int(hp_max)]
		var col: Color = game.players[sel[0].owner_id].color
		sel_portrait.add_theme_stylebox_override("panel", UiStyle.box(col.darkened(0.55), col, 4, 1, 4))
	deploy_btn.visible = has_mcv
	for k in new_auto_buttons.size():
		new_auto_buttons[k].set_pressed_no_signal(k == p.new_auto)
	var own_units: Array = sel.filter(func(e): return e.kind == "unit" and e.owner_id == pid)
	derrick_btn.visible = own_units.any(func(e): return e.def.get("builder", false))
	var fighters: Array = own_units.filter(func(e): return float(e.def["power"]) > 0.0)
	cmd_box.visible = not own_units.is_empty()
	auto_box.visible = not fighters.is_empty()
	if not fighters.is_empty():
		var mode: int = fighters[0].auto_mode
		for e in fighters:
			if e.auto_mode != mode:
				mode = -1
		for k in auto_buttons.size():
			auto_buttons[k].set_pressed_no_signal(k == mode)

	var hx := input.hover_hex
	if hx < 0 or (p != null and p.explored[hx] == 0):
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
		txt += "\nKontrolle: %d %% · Belegt: %d / %d" % [int(g.control[hx]), g.occ[hx], Defs.HEX_CAPACITY]
	if g.resource[hx] == 1 and pid >= 0 and g.tile_owner[hx] == pid and g.building[hx] == 0:
		txt += "\nFörderturm: " + ("möglich (Pionier)" if game.derrick_reason(pid, hx) == "" else "erst wenn eingekreist")
	tile_label.text = txt


# ---------------------------------------------------------------- Minikarte, Warnung

func _build_minimap() -> void:
	mm_panel = PanelContainer.new()
	mm_panel.add_theme_stylebox_override("panel", UiStyle.panel())
	root.add_child(mm_panel)
	var vb := VBoxContainer.new()
	vb.add_theme_constant_override("separation", 6)
	mm_panel.add_child(vb)
	minimap = Minimap.new()
	vb.add_child(minimap)
	minimap.setup(game, input.view, input.rig, input, pid, 240.0)
	var row := HBoxContainer.new()
	row.add_theme_constant_override("separation", 4)
	row.visible = pid >= 0
	vb.add_child(row)
	var home := _hud_button("", "Kamera zum Bauhof")
	_key_text(home, "Basis (%s)", "base")
	home.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	home.pressed.connect(jump_to_base)
	row.add_child(home)
	var al := _hud_button("", "Kamera zur letzten Warnung")
	_key_text(al, "Alarm (%s)", "alert")
	al.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	al.pressed.connect(jump_to_alert)
	row.add_child(al)
	mm_panel.anchor_top = 1.0
	mm_panel.anchor_bottom = 1.0
	mm_panel.offset_left = 8
	mm_panel.offset_top = -minimap.custom_minimum_size.y - (62 if pid >= 0 else 26)
	mm_panel.offset_bottom = -8


func jump_to_base() -> void:
	if pid < 0:
		input.rig.focus(game.grid.map_center())
		return
	for e in game.ents.values():
		if e.owner_id == pid and e.type == "bauhof":
			input.rig.focus(e.pos)
			return


## Kamera zur letzten Warnung (Angriff auf die Basis, verlorenes Feld); ohne Warnung zur Basis
func jump_to_alert() -> void:
	if _alert_hex >= 0:
		input.rig.focus(game.grid.center(_alert_hex))
	else:
		jump_to_base()


func _on_announce(player_id: int, key: String, hx: int) -> void:
	if player_id != pid or hx < 0:
		return
	if key in ["base_attack", "derrick_attack"]:
		_alert_hex = hx
		_alert_until = Time.get_ticks_msec() + 7000
	elif key in ["tile_lost", "resource_lost"] and Time.get_ticks_msec() > _alert_until:
		_alert_hex = hx


func _draw_overlay() -> void:
	if game == null or input == null:
		return
	var cam := input.rig.cam
	var view := input.view
	_bars.begin(game.ents.size() * 2)
	_dots.begin(game.ents.size() * 2)
	for e in game.ents.values():
		if e.kind == "unit":
			if not view.units.is_shown(e.id):
				continue
		elif not game.is_visible_to(e, pid):
			continue
		var sel := view.selected.has(e.id)
		var auto_dot: bool = e.kind == "unit" and e.owner_id == pid and e.auto_mode > 0
		if not sel and e.hp >= e.max_hp and not auto_dot:
			continue
		var wp := view.world_pos(e)
		wp.y += 1.2 if e.kind == "building" else (0.35 if e.is_infantry() else 0.5)
		if cam.is_position_behind(wp):
			continue
		var sp := cam.unproject_position(wp)
		if auto_dot:
			_dots.add(sp + Vector2(0, -6), Vector2(7, 7), Color.BLACK)
			_dots.add(sp + Vector2(0, -6), Vector2(5, 5), AUTO_COLORS[e.auto_mode])
			if not sel and e.hp >= e.max_hp:
				continue
		var wdt := 44.0 if e.kind == "building" else (16.0 if e.is_infantry() else 28.0)
		var r := clampf(e.hp / e.max_hp, 0.0, 1.0)
		var col := Color(0.2, 0.9, 0.2) if r > 0.6 else (Color(0.95, 0.8, 0.2) if r > 0.3 else Color(0.95, 0.25, 0.2))
		_bars.add(Vector2(sp.x, sp.y + 1.5), Vector2(wdt + 2, 5), Color(0, 0, 0, 0.75))
		_bars.add(Vector2(sp.x - wdt * (1.0 - r) / 2.0, sp.y + 1.5), Vector2(wdt * r, 3), col)
	_dots.draw(overlay)
	_bars.draw(overlay)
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
	close_pause_menu()
	if pid < 0:
		_watch_over(winner_team)
		return
	var won: bool = winner_team == game.players[pid].team
	var secs := int(game.time)
	_end_screen("SIEG!" if won else "NIEDERLAGE", Color(0.4, 1, 0.4) if won else Color(1, 0.35, 0.3),
		"Spieldauer %d:%02d" % [secs / 60, secs % 60], "Zurück zur Lobby" if game.remote else "Neues Spiel", true)


func _watch_over(winner_team: int) -> void:
	var names: Array = []
	var col := Color.WHITE
	for p in game.players:
		if p.team == winner_team:
			if names.is_empty():
				col = p.color.lightened(0.2)
			names.append(p.pname)
	var secs := int(game.time)
	var title := "UNENTSCHIEDEN"
	if names.size() == 1:
		title = "%s GEWINNT" % names[0]
	elif names.size() > 1:
		title = "TEAM %d GEWINNT" % (winner_team + 1)
	var who := ", ".join(names) + " · " if names.size() > 1 else ""
	_end_screen(title, col, "%sSpieldauer %d:%02d" % [who, secs / 60, secs % 60], "Neues Spiel", true)


## Tabelle: eine Zeile pro Spieler
func _stats_table() -> GridContainer:
	# zweizeilig, sonst ist die Tabelle breiter als ein 1280er Fenster
	var heads := ["Spieler", "Karte", "Felder\nerobert", "Felder\nverloren", "Einheiten\ngebaut",
		"Einheiten\nverloren", "Abschüsse", "Gebäude\ngebaut", "Gebäude\nverloren", "Gebäude\nzerstört", "Einnahmen"]
	var g := GridContainer.new()
	g.columns = heads.size()
	g.add_theme_constant_override("h_separation", 18)
	g.add_theme_constant_override("v_separation", 6)
	for h in heads:
		var l := Label.new()
		l.text = h
		l.modulate = Color(0.7, 0.75, 0.8)
		l.horizontal_alignment = HORIZONTAL_ALIGNMENT_LEFT if h == "Spieler" else HORIZONTAL_ALIGNMENT_CENTER
		l.size_flags_vertical = Control.SIZE_SHRINK_END
		l.add_theme_constant_override("line_spacing", -2)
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
	vb.add_theme_constant_override("separation", 10 if with_stats else 16)
	center.add_child(vb)
	var l := Label.new()
	l.text = title
	l.add_theme_font_size_override("font_size", 48 if with_stats else 64)   # mit Statistik wird es sonst zu hoch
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
	return UiStyle.panel()


func _snd(sound: String) -> void:
	if audio != null:
		audio.ui(sound)


# ---------------------------------------------------------------- Pausenmenü

func pause_open() -> bool:
	return pause_menu != null


## Menü im Spiel (Esc oder Knopf oben rechts). Im Einzelspiel steht das Spiel dabei still,
## im Mehrspieler läuft es weiter.
func open_pause_menu() -> void:
	if pause_menu != null or game == null or not game.running:
		return
	_was_paused = game.paused
	if not game.remote:
		game.paused = true
	input.mouse_down = false
	input.dragging = false
	input.rig.locked = true
	_snd("select")
	var bg := ColorRect.new()
	bg.color = Color(0, 0, 0, 0.55)
	bg.set_anchors_preset(Control.PRESET_FULL_RECT)
	root.add_child(bg)
	pause_menu = bg
	var center := CenterContainer.new()
	center.set_anchors_preset(Control.PRESET_FULL_RECT)
	bg.add_child(center)
	var panel := PanelContainer.new()
	panel.add_theme_stylebox_override("panel", UiStyle.box(Color(UiStyle.PANEL, 0.98), UiStyle.LINE, 8, 1, 24))
	center.add_child(panel)
	var stack := VBoxContainer.new()
	panel.add_child(stack)

	# Hauptansicht
	var vb := VBoxContainer.new()
	vb.add_theme_constant_override("separation", 10)
	vb.custom_minimum_size = Vector2(300, 0)
	stack.add_child(vb)
	_pause_main = vb
	var title := UiStyle.label("MENÜ" if game.remote else "PAUSE", 30, UiStyle.GOLD)
	title.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	vb.add_child(title)
	var secs := int(game.time)
	var sub := UiStyle.label(("Das Spiel läuft weiter · %d:%02d" if game.remote else "Spielzeit %d:%02d") % [secs / 60, secs % 60], 13, UiStyle.DIM)
	sub.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	vb.add_child(sub)
	_pause_button(vb, "Weiterspielen").pressed.connect(close_pause_menu)
	_pause_button(vb, "Einstellungen").pressed.connect(_pause_show_settings.bind("video"))
	_pause_button(vb, "Steuerung").pressed.connect(_pause_show_settings.bind("keys"))
	if game.remote:
		var leave := _pause_button(vb, "Spiel verlassen")
		leave.tooltip_text = "Du scheidest aus: deine Einheiten und Gebäude verschwinden, deine Felder zählen weiter für dein Team."
		_confirm_button(leave, "Wirklich? Du scheidest aus", main.leave_game)
	else:
		var again := _pause_button(vb, "Neu starten")
		again.tooltip_text = "Dieselbe Karte mit denselben Gegnern von vorn"
		_confirm_button(again, "Wirklich neu starten?", main.restart_game)
		var quit := _pause_button(vb, "Zum Hauptmenü")
		_confirm_button(quit, "Wirklich? Das Gefecht endet", main.leave_game)

	# Einstellungen
	var sv := VBoxContainer.new()
	sv.add_theme_constant_override("separation", 12)
	sv.visible = false
	stack.add_child(sv)
	_pause_settings = sv
	var head := HBoxContainer.new()
	sv.add_child(head)
	var st := UiStyle.label("Einstellungen", 24)
	st.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	head.add_child(st)
	var back := Button.new()
	back.text = "Zurück"
	back.focus_mode = Control.FOCUS_NONE
	back.custom_minimum_size = Vector2(120, 34)
	back.pressed.connect(func():
		_pause_settings.visible = false
		_pause_main.visible = true)
	head.add_child(back)
	_pause_panel = SettingsPanel.new()
	_pause_panel.audio = audio
	_pause_panel.custom_minimum_size = Vector2(760, clampf(root.size.y - 150.0, 420.0, 680.0))
	_pause_panel.keys_changed.connect(_refresh_key_texts)
	sv.add_child(_pause_panel)


func _pause_button(parent: Control, text: String) -> Button:
	var b := Button.new()
	b.text = text
	b.focus_mode = Control.FOCUS_NONE
	b.custom_minimum_size = Vector2(300, 44)
	b.add_theme_font_size_override("font_size", 17)
	parent.add_child(b)
	return b


## Erst beim zweiten Klick ausführen, der erste fragt nach
func _confirm_button(b: Button, question: String, action: Callable) -> void:
	b.pressed.connect(func():
		if b.has_meta("asked"):
			action.call()
		else:
			b.set_meta("asked", true)
			b.text = question
			b.add_theme_color_override("font_color", Color(1, 0.6, 0.5))
			b.add_theme_color_override("font_hover_color", Color(1, 0.6, 0.5)))


func _pause_show_settings(tab: String) -> void:
	_pause_main.visible = false
	_pause_settings.visible = true
	_pause_panel.show_tab(tab)


func close_pause_menu() -> void:
	if pause_menu == null:
		return
	pause_menu.queue_free()
	pause_menu = null
	_refresh_key_texts()
	if game != null and not game.remote:
		game.paused = _was_paused
	if input != null and is_instance_valid(input.rig):
		input.rig.locked = false


# ---------------------------------------------------------------- Verbandsleiste

const SHORT := {"schuetze": "Sch", "raketen": "Rak", "buggy": "Bug", "panzer": "Pz", "baufahrzeug": "Bau",
	"scharf": "Ssz", "artillerie": "Art", "flak": "Flk", "heli": "Hel", "pionier": "Pio"}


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
		panel.add_theme_stylebox_override("panel", UiStyle.box(Color(UiStyle.PANEL, 0.94), UiStyle.LINE, 4, 1, 5))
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
