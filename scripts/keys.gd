class_name Keys
extends RefCounted
## Tastenbelegung: jede Aktion hat eine Taste, die der Spieler in den Einstellungen ändern kann
## (gespeichert unter [keys] in user://settings.cfg). Fest bleiben: Esc (Menü/Abbrechen),
## 1–9 und Strg+1–9 (Verbände), Pfeiltasten (Kamera) und die Maus.

## [Kennung, Bezeichnung, Standardtaste, Gruppe]
const ACTIONS := [
	["attack_move", "Angriffsbewegung", KEY_F, "Befehle"],
	["stop", "Stopp", KEY_X, "Befehle"],
	["auto", "Auto-Erobern umschalten", KEY_G, "Befehle"],
	["front_push", "Front-Offensive", KEY_R, "Befehle"],
	["front_hold", "Front halten", KEY_T, "Befehle"],
	["base_guard", "Basis schützen", KEY_V, "Befehle"],
	["hunt", "Ressourcenjäger", KEY_C, "Befehle"],
	["deploy", "Bauhof / Förderturm bauen", KEY_B, "Befehle"],
	["cam_up", "Kamera nach oben", KEY_W, "Kamera"],
	["cam_down", "Kamera nach unten", KEY_S, "Kamera"],
	["cam_left", "Kamera nach links", KEY_A, "Kamera"],
	["cam_right", "Kamera nach rechts", KEY_D, "Kamera"],
	["rot_left", "Kamera links drehen", KEY_Q, "Kamera"],
	["rot_right", "Kamera rechts drehen", KEY_E, "Kamera"],
	["base", "Zur Basis springen", KEY_H, "Kamera"],
	["alert", "Zur letzten Warnung", KEY_SPACE, "Kamera"],
	["chat", "Chat (Mehrspieler)", KEY_ENTER, "Sonstiges"],
	["pause", "Pause (Einzelspiel)", KEY_P, "Sonstiges"],
	["music", "Musik an / aus", KEY_M, "Sonstiges"],
]
## Tasten, die fest vergeben sind und nicht gewählt werden können
const RESERVED := [KEY_ESCAPE, KEY_1, KEY_2, KEY_3, KEY_4, KEY_5, KEY_6, KEY_7, KEY_8, KEY_9,
	KEY_CTRL, KEY_SHIFT, KEY_ALT, KEY_META, KEY_UP, KEY_DOWN, KEY_LEFT, KEY_RIGHT]

static var _codes: Dictionary = {}


static func _load() -> void:
	if not _codes.is_empty():
		return
	for a in ACTIONS:
		_codes[a[0]] = int(GameSettings.get_or("keys/" + String(a[0]), a[2]))


static func code(action: String) -> int:
	_load()
	return _codes.get(action, KEY_NONE)


## Name der Taste für Anzeigen, z. B. "F" oder "Leertaste"
static func label(action: String) -> String:
	return key_name(code(action))


static func key_name(keycode: int) -> String:
	match keycode:
		KEY_NONE: return "–"
		KEY_SPACE: return "Leertaste"
		KEY_ENTER, KEY_KP_ENTER: return "Enter"
		KEY_TAB: return "Tab"
		KEY_BACKSPACE: return "Rücktaste"
		KEY_DELETE: return "Entf"
	return OS.get_keycode_string(keycode)


## Gehört dieser Tastendruck zur Aktion?
static func is_action(event: InputEventKey, action: String) -> bool:
	var c := code(action)
	if c == KEY_NONE:
		return false
	if c == KEY_ENTER and event.keycode == KEY_KP_ENTER:
		return true
	return event.keycode == c


## Wird die Taste der Aktion gerade gehalten?
static func held(action: String) -> bool:
	var c := code(action)
	return c != KEY_NONE and Input.is_key_pressed(c)


## Neue Taste für eine Aktion. Hatte eine andere Aktion die Taste, wird sie dort frei
## (Rückgabe: Bezeichnung dieser Aktion, sonst ""). Reservierte Tasten: Rückgabe "!".
static func rebind(action: String, keycode: int) -> String:
	_load()
	if keycode in RESERVED:
		return "!"
	var freed := ""
	for a in ACTIONS:
		if a[0] != action and _codes[a[0]] == keycode:
			_codes[a[0]] = KEY_NONE
			GameSettings.set_v("keys/" + String(a[0]), KEY_NONE)
			freed = String(a[1])
	_codes[action] = keycode
	GameSettings.set_v("keys/" + action, keycode)
	return freed


static func reset_all() -> void:
	for a in ACTIONS:
		_codes[a[0]] = int(a[2])
		GameSettings.set_v("keys/" + String(a[0]), int(a[2]))
