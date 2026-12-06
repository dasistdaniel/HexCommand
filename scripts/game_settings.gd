class_name GameSettings
extends RefCounted
## Gespeicherte Einstellungen (user://settings.cfg): Ton, Anzeige, letzte Spielauswahl.
## Dieselbe Datei nutzt auch das Mehrspieler-Menü (Name, Server).

const FILE := "user://settings.cfg"
const DEFAULTS := {
	"audio/master": 80, "audio/music": 60, "audio/sfx": 80, "audio/voice": 90,
	"video/fullscreen": false, "video/vsync": true,
	"single/fac": 0, "single/color": 0, "single/size": 1, "single/win": 2,
	"single/ai_n": 0, "single/diff": 1, "single/ai_fac": 0,
}

static var _cfg: ConfigFile


static func _file() -> ConfigFile:
	if _cfg == null:
		_cfg = ConfigFile.new()
		_cfg.load(FILE)
	return _cfg


## key als "bereich/name", z. B. "audio/music"
static func get_v(key: String) -> Variant:
	var parts := key.split("/")
	return _file().get_value(parts[0], parts[1], DEFAULTS.get(key))


static func set_v(key: String, value: Variant) -> void:
	var parts := key.split("/")
	# neu laden: das Mehrspieler-Menü schreibt in dieselbe Datei
	_cfg = ConfigFile.new()
	_cfg.load(FILE)
	_cfg.set_value(parts[0], parts[1], value)
	_cfg.save(FILE)


## Lautstärke 0–100 -> Dezibel
static func db(v: float) -> float:
	return linear_to_db(maxf(v, 1.0) / 100.0)


static func apply_video() -> void:
	if DisplayServer.get_name() == "headless":
		return
	var full: bool = get_v("video/fullscreen")
	var mode := DisplayServer.window_get_mode()
	if full and mode != DisplayServer.WINDOW_MODE_FULLSCREEN:
		DisplayServer.window_set_mode(DisplayServer.WINDOW_MODE_FULLSCREEN)
	elif not full and mode == DisplayServer.WINDOW_MODE_FULLSCREEN:
		DisplayServer.window_set_mode(DisplayServer.WINDOW_MODE_WINDOWED)
	DisplayServer.window_set_vsync_mode(DisplayServer.VSYNC_ENABLED if get_v("video/vsync") else DisplayServer.VSYNC_DISABLED)
