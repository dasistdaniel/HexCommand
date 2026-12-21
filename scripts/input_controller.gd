class_name InputController
extends Node
## Maus und Tastatur des lokalen Spielers. Erzeugt nur Befehle für GameState.

const AUTO_NAMES := ["Aus", "Defensiv", "Offensiv", "Aggressiv", "Front-Offensive", "Front halten", "Basis schützen", "Ressourcenjäger"]

var game: GameState
var view: WorldView
var rig: CameraRig
var hud: Hud
var audio: AudioManager
var pid := 0                   # -1 = Zuschauer: kann nur ansehen und auswählen
var drag_start := Vector2.ZERO
var mouse_down := false
var dragging := false
var placing := ""
var amove := false
var hover_hex := -1
var _last_squad_key := 0
var _last_squad_t := 0.0


func setup(g: GameState, v: WorldView, r: CameraRig, h: Hud, player_id: int) -> void:
	game = g
	view = v
	rig = r
	hud = h
	pid = player_id


func snd(sound: String) -> void:
	if audio != null:
		audio.ui(sound)


func _process(_delta: float) -> void:
	if game == null:
		return
	for id in view.selected.keys():
		if not game.ents.has(id):
			view.selected.erase(id)
	var mp := get_viewport().get_mouse_position()
	hover_hex = rig.pick_hex(mp)
	if placing != "":
		var p: PlayerState = game.players[pid]
		var q: Dictionary = p.queues["bld"]
		if q["item"] != placing or not q["ready"]:
			cancel_placing()
		else:
			view.show_ghost(hover_hex, game.can_place(p, placing, hover_hex) == "")
	if mouse_down and not dragging and drag_start.distance_to(mp) > 8.0:
		dragging = true


func start_placing(item: String) -> void:
	placing = item
	amove = false
	snd("select")


func cancel_placing() -> void:
	placing = ""
	view.hide_ghost()


func selected_units() -> Array:
	var out: Array = []
	for id in view.selected.keys():
		var e: Entity = game.ents.get(id)
		if e != null and e.kind == "unit" and e.owner_id == pid:
			out.append(e)
	return out


func _ids(arr: Array) -> Array:
	var out: Array = []
	for e in arr:
		out.append(e.id)
	return out


func _unhandled_input(event: InputEvent) -> void:
	if game == null or not game.running:
		return
	if event is InputEventMouseButton:
		var mb := event as InputEventMouseButton
		if mb.button_index == MOUSE_BUTTON_LEFT:
			if mb.pressed:
				if placing != "":
					_try_place()
					return
				if mb.double_click:
					_select_same_type(mb.position)
					mouse_down = false
					return
				mouse_down = true
				dragging = false
				drag_start = mb.position
			elif mouse_down:
				mouse_down = false
				if dragging:
					dragging = false
					_box_select(drag_start, mb.position, mb.shift_pressed)
				elif amove:
					amove = false
					issue_move(rig.pick_hex(mb.position), true)
				else:
					_click_select(mb.position, mb.shift_pressed)
		elif mb.button_index == MOUSE_BUTTON_RIGHT and mb.pressed:
			if placing != "":
				cancel_placing()
				snd("cancel")
			elif amove:
				amove = false
			else:
				_command(mb.position)
	elif event is InputEventKey and event.pressed and not event.echo:
		var k := event as InputEventKey
		if k.keycode == KEY_ESCAPE:
			# erst Abbrechen, sonst das Menü
			if hud.pause_open():
				hud.close_pause_menu()
			elif placing != "":
				cancel_placing()
			elif amove:
				amove = false
			else:
				hud.open_pause_menu()
		elif hud.pause_open():
			pass
		elif pid < 0 and hud.spectator_key(k):
			pass
		elif k.keycode >= KEY_1 and k.keycode <= KEY_9:
			var n := int(k.keycode - KEY_0)
			if k.ctrl_pressed:
				assign_squad(n, k.shift_pressed)
			else:
				var now := Time.get_ticks_msec() / 1000.0
				var double := n == _last_squad_key and now - _last_squad_t < 0.35
				_last_squad_key = n
				_last_squad_t = now
				select_squad(n, k.shift_pressed, double)
		elif Keys.is_action(k, "attack_move"):
			if not selected_units().is_empty():
				amove = true
				hud.show_message("Angriffsbewegung: Ziel mit Linksklick wählen")
		elif Keys.is_action(k, "auto"):
			var units := selected_units()
			if not units.is_empty():
				set_auto(units[0].auto_mode + 1 if units[0].auto_mode < 3 else 0)
		elif Keys.is_action(k, "front_push"):
			set_auto(4)
		elif Keys.is_action(k, "front_hold"):
			set_auto(5)
		elif Keys.is_action(k, "base_guard"):
			set_auto(6)
		elif Keys.is_action(k, "hunt"):
			set_auto(Defs.AUTO_HUNT)
		elif Keys.is_action(k, "stop"):
			game.submit_command({"type": "stop", "player": pid, "units": _ids(selected_units())})
			snd("cancel")
		elif Keys.is_action(k, "deploy"):
			game.submit_command({"type": "deploy", "player": pid, "units": _ids(selected_units())})
			snd("confirm")
		elif Keys.is_action(k, "music"):
			if audio != null:
				audio.toggle_music()
				hud.show_message("Musik " + ("an" if audio.music_level > 0 else "aus"))
		elif Keys.is_action(k, "pause"):
			if game.remote:
				hud.show_message("Pause gibt es nur im Einzelspiel")
			else:
				game.paused = not game.paused
		elif Keys.is_action(k, "base"):
			hud.jump_to_base()
		elif Keys.is_action(k, "alert"):
			hud.jump_to_alert()


# ---------------------------------------------------------------- Verbände

func squad_units(n: int) -> Array:
	var out: Array = []
	for e in game.ents.values():
		if e.kind == "unit" and e.owner_id == pid and e.squad == n:
			out.append(e)
	return out


## Auswahl als Verband n speichern (add: hinzufügen). Einheiten verlassen dabei ihren alten Verband.
func assign_squad(n: int, add: bool) -> void:
	var units := selected_units()
	if units.is_empty():
		return
	game.submit_command({"type": "squad", "player": pid, "units": _ids(units), "squad": n, "add": add})
	hud.show_message(("Zu Verband %d hinzugefügt" if add else "Verband %d gebildet") % n)
	snd("confirm")


func select_squad(n: int, add: bool, focus: bool) -> void:
	var units := squad_units(n)
	if units.is_empty():
		return
	if not add:
		view.selected.clear()
	var c := Vector3.ZERO
	for u in units:
		view.selected[u.id] = true
		c += u.pos
	if focus:
		rig.focus(c / units.size())
	snd("select")


# ---------------------------------------------------------------- Auswahl und Befehle

func _try_place() -> void:
	var p: PlayerState = game.players[pid]
	var reason := game.can_place(p, placing, hover_hex)
	if reason != "":
		hud.show_message(reason)
		snd("error")
		return
	game.submit_command({"type": "place", "player": pid, "item": placing, "hex": hover_hex})
	cancel_placing()
	snd("place")


func _screen_pos(e: Entity) -> Variant:
	var wp := view.world_pos(e)
	wp.y += 0.15
	if rig.cam.is_position_behind(wp):
		return null
	return rig.cam.unproject_position(wp)


func entity_at(sp: Vector2) -> Entity:
	var hx := rig.pick_hex(sp)
	var best: Entity = null
	var best_d := INF
	for e in game.ents.values():
		if not game.is_visible_to(e, pid):
			continue
		if e.kind == "building":
			if e.hex == hx:
				return e
			continue
		var p = _screen_pos(e)
		if p == null:
			continue
		var r := 14.0 if e.is_infantry() else 24.0
		var d: float = (p as Vector2).distance_to(sp)
		if d < r and d < best_d:
			best_d = d
			best = e
	return best


func _click_select(sp: Vector2, add: bool) -> void:
	var e := entity_at(sp)
	if not add:
		view.selected.clear()
	if e != null:
		if e.owner_id != pid:
			view.selected.clear()
		view.selected[e.id] = true
		snd("select")


func _select_same_type(sp: Vector2) -> void:
	var e := entity_at(sp)
	if e == null or e.owner_id != pid:
		return
	view.selected.clear()
	var size := get_viewport().get_visible_rect().size
	for o in game.ents.values():
		if o.owner_id == pid and o.type == e.type:
			var p = _screen_pos(o)
			if p != null and Rect2(Vector2.ZERO, size).has_point(p):
				view.selected[o.id] = true
	snd("select")


func _box_select(a: Vector2, b: Vector2, add: bool) -> void:
	var rect := Rect2(a, Vector2.ZERO).expand(b)
	if not add:
		view.selected.clear()
	for e in game.ents.values():
		if e.kind != "unit" or e.owner_id != pid:
			continue
		var p = _screen_pos(e)
		if p != null and rect.has_point(p):
			view.selected[e.id] = true
	if not view.selected.is_empty():
		snd("select")


func _command(sp: Vector2) -> void:
	var hx := rig.pick_hex(sp)
	if hx < 0:
		return
	var units := selected_units()
	var t := entity_at(sp)
	if t != null and t.owner_id != pid and not units.is_empty():
		game.submit_command({"type": "attack", "player": pid, "units": _ids(units), "target": t.id})
		view.marker(t.hex, Color(1, 0.2, 0.2))
		snd("attack")
		return
	if units.is_empty():
		for id in view.selected.keys():
			var b: Entity = game.ents.get(id)
			if b != null and b.kind == "building" and b.owner_id == pid:
				for cat in ["inf", "veh", "air"]:
					if Defs.PRODUCER[cat] == b.type:
						game.submit_command({"type": "rally", "player": pid, "cat": cat, "hex": hx})
						view.marker(hx, Color(1, 1, 0.3))
						hud.show_message("Sammelpunkt gesetzt")
						snd("confirm")
		return
	issue_move(hx, false)


func set_auto(level: int) -> void:
	var units := selected_units()
	if units.is_empty():
		return
	game.submit_command({"type": "auto", "player": pid, "units": _ids(units), "level": level})
	hud.show_message("Automatik: " + AUTO_NAMES[level])
	snd("confirm")


func issue_move(hx: int, attack_move: bool) -> void:
	var units := selected_units()
	if hx < 0 or units.is_empty():
		return
	game.submit_command({"type": "move", "player": pid, "units": _ids(units), "hex": hx, "amove": attack_move})
	view.marker(hx, Color(1, 0.4, 0.2) if attack_move else Color(0.3, 1, 0.3))
	snd("attack" if attack_move else "move")
