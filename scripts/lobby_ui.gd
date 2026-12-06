class_name LobbyUI
extends ColorRect
## Mehrspieler-Menü (Name, Server-Adresse, LAN-Suche, LAN-Spiel eröffnen) und Lobby
## (Plätze mit Farbe/Fraktion/Team, KI, Einstellungen, Bereit, Start, Chat).

const SETTINGS_FILE := "user://settings.cfg"

var main: Node
var hud: Hud
var client: NetClient
var page := ""
var body: VBoxContainer
var status: RichTextLabel
# Menü
var name_edit: LineEdit
var addr_edit: LineEdit
var lan_list: ItemList
var _lan: Dictionary = {}      # "ip:port" -> {info, t}
var _udp: PacketPeerUDP
var _ask_t := 0.0
# Raumliste
var room_list: ItemList
var room_name_edit: LineEdit
var room_pw_edit: LineEdit
var join_pw_edit: LineEdit
# Lobby
var slots_grid: GridContainer
var settings_box: HBoxContainer
var ready_btn: Button
var ai_btn: Button
var start_btn: Button
var chat_log: RichTextLabel
var chat_edit: LineEdit
var title_label: Label


func _ready() -> void:
	color = Color(0.05, 0.07, 0.09, 0.9)
	var center := CenterContainer.new()
	center.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	add_child(center)
	var panel := PanelContainer.new()
	center.add_child(panel)
	var margin := MarginContainer.new()
	for side in ["left", "right", "top", "bottom"]:
		margin.add_theme_constant_override("margin_" + side, 22)
	panel.add_child(margin)
	body = VBoxContainer.new()
	body.add_theme_constant_override("separation", 10)
	body.custom_minimum_size = Vector2(720, 0)
	margin.add_child(body)


func _exit_tree() -> void:
	if _udp != null:
		_udp.close()


func _clear() -> void:
	for c in body.get_children():
		body.remove_child(c)
		c.queue_free()


func _title(text: String) -> Label:
	var t := Label.new()
	t.text = text
	t.add_theme_font_size_override("font_size", 30)
	t.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	body.add_child(t)
	return t


# ---------------------------------------------------------------- Mehrspieler-Menü

func show_connect(msg: String = "") -> void:
	page = "connect"
	_clear()
	_title("Mehrspieler")
	var cfg := ConfigFile.new()
	cfg.load(SETTINGS_FILE)
	var g := GridContainer.new()
	g.columns = 3
	g.add_theme_constant_override("h_separation", 10)
	body.add_child(g)
	var l1 := Label.new()
	l1.text = "Dein Name"
	g.add_child(l1)
	name_edit = LineEdit.new()
	name_edit.max_length = 16
	name_edit.text = cfg.get_value("mp", "name", OS.get_environment("USER").capitalize())
	name_edit.custom_minimum_size = Vector2(300, 0)
	g.add_child(name_edit)
	g.add_child(Control.new())
	var l2 := Label.new()
	l2.text = "Server"
	g.add_child(l2)
	addr_edit = LineEdit.new()
	addr_edit.placeholder_text = "IP oder Name, z. B. spiel.example.de:7777"
	addr_edit.text = cfg.get_value("mp", "server", "")
	if addr_edit.text == "":
		addr_edit.text = NetProto.DEFAULT_SERVER
	addr_edit.text_submitted.connect(func(_t): _on_connect())
	g.add_child(addr_edit)
	var cb := Button.new()
	cb.text = "Verbinden"
	cb.pressed.connect(_on_connect)
	g.add_child(cb)

	var host := Button.new()
	host.text = "LAN-Spiel eröffnen (dieser Rechner ist Server)"
	host.custom_minimum_size = Vector2(0, 40)
	host.pressed.connect(_on_host)
	body.add_child(host)

	var ll := Label.new()
	ll.text = "Spiele im lokalen Netz (Doppelklick zum Beitreten):"
	body.add_child(ll)
	lan_list = ItemList.new()
	lan_list.custom_minimum_size = Vector2(0, 140)
	lan_list.item_activated.connect(_on_lan_join)
	body.add_child(lan_list)

	status = RichTextLabel.new()
	status.bbcode_enabled = true
	status.fit_content = true
	status.add_theme_color_override("default_color", Color(1, 0.6, 0.4))
	status.meta_clicked.connect(func(meta): OS.shell_open(str(meta)))
	status.text = _linkify(msg)
	body.add_child(status)
	var ver := Label.new()
	ver.text = "Deine Version: %s" % NetProto.build_id()
	ver.modulate = Color(0.6, 0.65, 0.7)
	body.add_child(ver)
	var back := Button.new()
	back.text = "Zurück"
	back.pressed.connect(func():
		main.mp_leave()
		hud.show_menu()
		queue_free())
	body.add_child(back)

	if _udp == null:
		_udp = PacketPeerUDP.new()
		_udp.set_broadcast_enabled(true)
		# feste Antwort-Ports 7780–7789, damit eine Firewall-Regel genügt (ufw allow 7777:7789/udp)
		var bound := false
		for pt in range(7780, 7790):
			if _udp.bind(pt) == OK:
				bound = true
				break
		if not bound:
			_udp.bind(40000 + randi() % 20000)
	_ask_t = 0.0


func _save() -> void:
	var cfg := ConfigFile.new()
	cfg.load(SETTINGS_FILE)
	cfg.set_value("mp", "name", name_edit.text.strip_edges())
	cfg.set_value("mp", "server", addr_edit.text.strip_edges())
	cfg.save(SETTINGS_FILE)


func _player_name() -> String:
	var n := name_edit.text.strip_edges()
	return n if n != "" else "Spieler"


func _on_connect() -> void:
	var a := addr_edit.text.strip_edges()
	if a == "":
		status.text = "Bitte eine Server-Adresse eingeben"
		return
	var host := a
	var port := NetProto.PORT
	var k := a.rfind(":")
	if k > 0 and a.substr(k + 1).is_valid_int():
		host = a.substr(0, k)
		port = int(a.substr(k + 1))
	_save()
	_join(host, port)


func _on_host() -> void:
	_save()
	var err: Error = main.mp_host(_player_name())
	if err != OK:
		status.text = "Server konnte nicht starten (Port %d belegt?): %s" % [NetProto.PORT, error_string(err)]


func _on_lan_join(idx: int) -> void:
	var key: String = lan_list.get_item_metadata(idx)
	var k := key.rfind(":")
	_save()
	_join(key.substr(0, k), int(key.substr(k + 1)))


func _join(host: String, port: int) -> void:
	main.cancel_reconnect()
	status.text = "Verbinde mit %s:%d …" % [host, port]
	var err: Error = main.mp_connect(host, port, _player_name())
	if err != OK:
		status.text = "Verbindung fehlgeschlagen: %s" % error_string(err)


func _process(delta: float) -> void:
	if page != "connect" or _udp == null:
		return
	_ask_t -= delta
	if _ask_t <= 0.0:
		_ask_t = 1.0
		# ins LAN rufen und zusätzlich direkt beim eigenen Rechner nachfragen
		for dest in ["255.255.255.255", "127.0.0.1"]:
			_udp.set_dest_address(dest, NetProto.DISCOVERY_PORT)
			_udp.put_packet(NetProto.DISCOVERY_ASK.to_utf8_buffer())
		var now := Time.get_ticks_msec()
		for key in _lan.keys():
			if now - int(_lan[key]["t"]) > 3500:
				_lan.erase(key)
		_refresh_lan()
	while _udp.get_available_packet_count() > 0:
		var pkt := _udp.get_packet()
		var ip := _udp.get_packet_ip()
		var info = bytes_to_var(pkt)
		if info is Dictionary and info.has("port"):
			var key := "%s:%d" % [ip, int(info["port"])]
			var fresh := not _lan.has(key)
			_lan[key] = {"info": info, "t": Time.get_ticks_msec()}
			if fresh:
				_refresh_lan()


func _refresh_lan() -> void:
	if lan_list == null:
		return
	var sel := lan_list.get_selected_items()
	var sel_key: String = lan_list.get_item_metadata(sel[0]) if not sel.is_empty() else ""
	lan_list.clear()
	for key in _lan.keys():
		var i: Dictionary = _lan[key]["info"]
		var st := "%d Räume" % int(i.get("rooms", 0))
		if int(i.get("version", 0)) != NetProto.VERSION or String(i.get("build", "")) != NetProto.build_id():
			st = "andere Version"
		var where: String = "dieser Rechner" if key.begins_with("127.") else key
		var idx := lan_list.add_item("%s   –   %d Spieler   –   %s   (%s)" % [i.get("name", "?"), int(i.get("players", 0)), st, where])
		lan_list.set_item_metadata(idx, key)
		if key == sel_key:
			lan_list.select(idx)


# ---------------------------------------------------------------- Raumliste

func show_rooms(msg: String = "") -> void:
	page = "rooms"
	_clear()
	_title("Server: %s" % client.server_name)
	var info := Label.new()
	info.text = "Verbunden mit %s – Spiel eröffnen oder einem offenen beitreten" % client.address
	info.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	info.modulate = Color(0.75, 0.8, 0.85)
	body.add_child(info)

	var ll := Label.new()
	ll.text = "Offene Spiele (Doppelklick zum Beitreten):"
	body.add_child(ll)
	room_list = ItemList.new()
	room_list.custom_minimum_size = Vector2(0, 180)
	room_list.item_activated.connect(func(_i): _on_join_room())
	body.add_child(room_list)
	var jrow := HBoxContainer.new()
	jrow.add_theme_constant_override("separation", 10)
	body.add_child(jrow)
	join_pw_edit = LineEdit.new()
	join_pw_edit.placeholder_text = "Passwort (nur bei 🔒)"
	join_pw_edit.secret = true
	join_pw_edit.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	join_pw_edit.text_submitted.connect(func(_t): _on_join_room())
	jrow.add_child(join_pw_edit)
	var jb := Button.new()
	jb.text = "Beitreten"
	jb.custom_minimum_size = Vector2(140, 0)
	jb.pressed.connect(_on_join_room)
	jrow.add_child(jb)

	body.add_child(HSeparator.new())
	var g := GridContainer.new()
	g.columns = 2
	g.add_theme_constant_override("h_separation", 10)
	body.add_child(g)
	var l1 := Label.new()
	l1.text = "Name des Spiels"
	g.add_child(l1)
	room_name_edit = LineEdit.new()
	room_name_edit.max_length = 24
	room_name_edit.text = "Spiel von %s" % client.player_name
	room_name_edit.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	g.add_child(room_name_edit)
	var l2 := Label.new()
	l2.text = "Passwort (optional)"
	g.add_child(l2)
	room_pw_edit = LineEdit.new()
	room_pw_edit.max_length = 32
	room_pw_edit.placeholder_text = "leer = jeder kann beitreten"
	room_pw_edit.secret = true
	g.add_child(room_pw_edit)
	var cb := Button.new()
	cb.text = "Neues Spiel eröffnen"
	cb.custom_minimum_size = Vector2(0, 40)
	cb.pressed.connect(func(): client.create_room(room_name_edit.text.strip_edges(), room_pw_edit.text))
	body.add_child(cb)

	status = RichTextLabel.new()
	status.bbcode_enabled = true
	status.fit_content = true
	status.add_theme_color_override("default_color", Color(1, 0.6, 0.4))
	status.text = _linkify(msg)
	body.add_child(status)
	var back := Button.new()
	back.text = "Trennen"
	back.pressed.connect(func():
		main.mp_leave()
		show_connect())
	body.add_child(back)
	_on_rooms(client.rooms)


func _on_rooms(list: Array) -> void:
	if page != "rooms" or room_list == null:
		return
	var sel := room_list.get_selected_items()
	var sel_id: int = room_list.get_item_metadata(sel[0]) if not sel.is_empty() else -1
	room_list.clear()
	if list.is_empty():
		var idx := room_list.add_item("Noch keine Spiele – eröffne unten eins")
		room_list.set_item_disabled(idx, true)
		room_list.set_item_metadata(idx, -1)
		return
	for r in list:
		var st := "Spiel läuft" if r.get("state", "") == "game" else "wartet auf Spieler"
		var idx := room_list.add_item("%s%s   –   %d/%d Plätze   –   %s" % ["🔒 " if r.get("locked", false) else "",
			r.get("name", "?"), int(r.get("players", 0)), int(r.get("max", 4)), st])
		room_list.set_item_metadata(idx, int(r["id"]))
		if r.get("state", "") == "game" or int(r.get("players", 0)) >= int(r.get("max", 4)):
			room_list.set_item_custom_fg_color(idx, Color(0.55, 0.58, 0.62))
		if int(r["id"]) == sel_id:
			room_list.select(idx)


func _on_join_room() -> void:
	var sel := room_list.get_selected_items()
	if sel.is_empty() or int(room_list.get_item_metadata(sel[0])) < 0:
		status.text = "Bitte ein Spiel in der Liste auswählen"
		return
	status.text = ""
	client.join_room(int(room_list.get_item_metadata(sel[0])), join_pw_edit.text)


func _on_notice(text: String) -> void:
	if page == "rooms" and status != null:
		status.text = _linkify(text)
	else:
		add_chat("", text, Color(1, 0.5, 0.4))


# ---------------------------------------------------------------- Lobby

func show_lobby() -> void:
	page = "lobby"
	_clear()
	title_label = _title("Lobby")
	var info := Label.new()
	info.text = "Verbunden mit %s" % client.address
	info.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	info.modulate = Color(0.75, 0.8, 0.85)
	body.add_child(info)

	slots_grid = GridContainer.new()
	slots_grid.columns = 6
	slots_grid.add_theme_constant_override("h_separation", 10)
	slots_grid.add_theme_constant_override("v_separation", 6)
	body.add_child(slots_grid)
	settings_box = HBoxContainer.new()
	settings_box.add_theme_constant_override("separation", 10)
	body.add_child(settings_box)

	var btns := HBoxContainer.new()
	btns.add_theme_constant_override("separation", 10)
	body.add_child(btns)
	ready_btn = Button.new()
	ready_btn.text = "Bereit"
	ready_btn.toggle_mode = true
	ready_btn.custom_minimum_size = Vector2(140, 38)
	ready_btn.toggled.connect(func(on: bool): client.send("ready", {"v": on}))
	btns.add_child(ready_btn)
	ai_btn = Button.new()
	ai_btn.text = "KI hinzufügen"
	ai_btn.pressed.connect(func(): client.send("add_ai"))
	btns.add_child(ai_btn)
	start_btn = Button.new()
	start_btn.text = "Spiel starten"
	start_btn.custom_minimum_size = Vector2(160, 38)
	start_btn.pressed.connect(func(): client.send("start"))
	btns.add_child(start_btn)
	var sp := Control.new()
	sp.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	btns.add_child(sp)
	var leave := Button.new()
	leave.text = "Raum verlassen"
	leave.pressed.connect(func(): client.leave_room())
	btns.add_child(leave)

	chat_log = RichTextLabel.new()
	chat_log.custom_minimum_size = Vector2(0, 150)
	chat_log.scroll_following = true
	chat_log.bbcode_enabled = true
	body.add_child(chat_log)
	chat_edit = LineEdit.new()
	chat_edit.placeholder_text = "Nachricht schreiben, Enter zum Senden"
	chat_edit.max_length = 200
	chat_edit.text_submitted.connect(func(t: String):
		if t.strip_edges() != "":
			client.send("chat", t)
		chat_edit.clear())
	body.add_child(chat_edit)
	_on_lobby(client.lobby)


func add_chat(nm: String, text: String, col: Color) -> void:
	if chat_log == null or not is_instance_valid(chat_log):
		return
	var safe := text.replace("[", "[lb]")
	if nm == "":
		chat_log.append_text("[i][color=#%s]%s[/color][/i]\n" % [col.to_html(false), safe])
	else:
		chat_log.append_text("[color=#%s]%s:[/color] %s\n" % [col.to_html(false), nm.replace("[", "[lb]"), safe])


func _on_lobby(lb: Dictionary) -> void:
	if lb.is_empty():
		return
	if page != "lobby":
		show_lobby()   # gerade einem Raum beigetreten; ruft _on_lobby erneut auf
		return
	var admin := client.is_admin()
	title_label.text = "%s%s%s" % ["🔒 " if lb.get("locked", false) else "", lb.get("name", ""), "  (Spiel läuft noch)" if lb.get("state", "") == "game" else ""]
	for c in slots_grid.get_children():
		slots_grid.remove_child(c)
		c.queue_free()
	for h in ["Spieler", "Farbe", "Fraktion", "Team", "Status", ""]:
		var l := Label.new()
		l.text = h
		l.modulate = Color(0.7, 0.75, 0.8)
		slots_grid.add_child(l)
	var slots: Array = lb.get("slots", [])
	var used := {}
	for s in slots:
		used[int(s["color"])] = true
	var me_ready := false
	for k in slots.size():
		var s: Dictionary = slots[k]
		var mine: bool = s["peer"] == client.my_id
		var editable: bool = mine or (s["ai"] and admin)
		var nl := Label.new()
		nl.text = String(s["name"]) + ("  (du)" if mine else "") + ("  ★" if s["peer"] == lb.get("admin", -1) else "")
		nl.add_theme_color_override("font_color", Defs.COLORS[int(s["color"])].lightened(0.25))
		nl.custom_minimum_size = Vector2(170, 0)
		slots_grid.add_child(nl)
		_slot_opt(k, "color", Defs.COLOR_NAMES, int(s["color"]), editable, used)
		_slot_opt(k, "faction", Defs.FACTIONS, int(s["faction"]), editable)
		_slot_opt(k, "team", NetProto.TEAM_NAMES, int(s["team"]), editable)
		if s["ai"]:
			_slot_opt(k, "diff", NetProto.DIFF_NAMES.map(func(n): return "KI: " + n), int(s["diff"]), admin)
		else:
			var st := Label.new()
			if s["peer"] == lb.get("admin", -1):
				st.text = "Spielleiter"
			else:
				st.text = "bereit ✔" if s["ready"] else "wartet …"
				st.add_theme_color_override("font_color", Color(0.4, 1, 0.4) if s["ready"] else Color(1, 0.8, 0.4))
			slots_grid.add_child(st)
		if s["ai"] and admin:
			var rb := Button.new()
			rb.text = "✕"
			rb.tooltip_text = "KI entfernen"
			rb.pressed.connect(func(): client.send("remove", {"slot": k}))
			slots_grid.add_child(rb)
		else:
			slots_grid.add_child(Control.new())
		if mine:
			me_ready = s["ready"]

	for c in settings_box.get_children():
		settings_box.remove_child(c)
		c.queue_free()
	var st: Dictionary = lb.get("settings", {})
	_setting("Karte", "size", NetProto.SIZE_NAMES, int(st.get("size", 1)), admin)
	_setting("Siegziel", "win", NetProto.WINS.map(func(w): return "%d %%" % int(w)), int(st.get("win", 2)), admin)

	ready_btn.visible = not admin
	ready_btn.set_pressed_no_signal(me_ready)
	ready_btn.text = "Bereit ✔" if me_ready else "Bereit"
	ai_btn.visible = admin
	ai_btn.disabled = slots.size() >= NetProto.MAX_PLAYERS
	start_btn.visible = admin


func _slot_opt(k: int, key: String, items: Array, sel: int, editable: bool, used: Dictionary = {}) -> void:
	var ob := OptionButton.new()
	for i in items.size():
		ob.add_item(items[i])
		if key == "color":
			ob.set_item_icon(i, _swatch(Defs.COLORS[i]))
			if used.has(i) and i != sel:
				ob.set_item_disabled(i, true)
	ob.select(sel)
	ob.disabled = not editable
	ob.item_selected.connect(func(i: int): client.send("set", {"slot": k, key: i}))
	slots_grid.add_child(ob)


func _setting(label: String, key: String, items: Array, sel: int, editable: bool) -> void:
	var l := Label.new()
	l.text = label
	settings_box.add_child(l)
	var ob := OptionButton.new()
	for it in items:
		ob.add_item(it)
	ob.select(sel)
	ob.disabled = not editable
	ob.item_selected.connect(func(i: int): client.send("settings", {key: i}))
	settings_box.add_child(ob)


## Text für das Statusfeld: [ ] entschärfen, Web-Adressen anklickbar machen
func _linkify(text: String) -> String:
	var t := text.replace("[", "[lb]")
	var re := RegEx.create_from_string("https?://\\S+")
	return re.sub(t, "[url=$0][color=#8cc8ff][u]$0[/u][/color][/url]", true)


func _swatch(c: Color) -> ImageTexture:
	var img := Image.create(14, 14, false, Image.FORMAT_RGBA8)
	img.fill(c)
	return ImageTexture.create_from_image(img)


# ---------------------------------------------------------------- Signale vom Client

func bind_client(c: NetClient) -> void:
	# Methoden statt Lambdas: Godot trennt die Verbindungen selbst, wenn das Menü gelöscht wird
	client = c
	c.connected.connect(_on_connected)
	c.lobby_changed.connect(_on_lobby)
	c.rooms_changed.connect(_on_rooms)
	c.room_left.connect(show_rooms)
	c.notice.connect(_on_notice)
	c.chat_received.connect(add_chat)
	c.failed.connect(_on_failed)


func _on_connected() -> void:
	if client.in_room():
		show_lobby()
	else:
		show_rooms()


func set_status(text: String) -> void:
	if status != null and is_instance_valid(status):
		status.text = _linkify(text)


func _on_failed(reason: String) -> void:
	if main.reconnecting:
		return   # main.mp_reconnect versucht es selbst weiter
	main.mp_leave()
	show_connect(reason)
