class_name GameSettings
extends RefCounted
## Gespeicherte Einstellungen (user://settings.cfg): Ton, Anzeige, letzte Spielauswahl.
## Dieselbe Datei nutzt auch das Mehrspieler-Menü (Name, Server).

const FILE := "user://settings.cfg"
const DEFAULTS := {
	"audio/master": 80, "audio/music": 60, "audio/sfx": 80, "audio/voice": 90,
	"video/fullscreen": false, "video/vsync": true,
	# msaa: 0 aus, 1 = 2×, 2 = 4× · fps: 0 = 30, 1 = 60, 2 = 120, 3 = unbegrenzt · scale in Prozent
	"video/shadows": true, "video/msaa": 2, "video/fps": 3, "video/scale": 100,
	"game/edge_scroll": true, "game/cam_speed": 100,
	"single/fac": 0, "single/color": 0, "single/size": 1, "single/win": 2,
	# mode: 0 = selbst spielen, 1 = KI gegen KI · shape: siehe NetProto.SHAPE_NAMES
	# slots: ein Eintrag je Spieler, siehe MainMenu._load_slots
	# Benchmark: players siehe Benchmark.PLAYER_COUNTS · cam: 0 = normal, 1 = ganze Karte
	"bench/size": 2, "bench/shape": 1, "bench/players": 2, "bench/cam": 0,
	"single/mode": 0, "single/shape": 0, "single/slots": [],
	"single/ai_n": 0, "single/diff": 1, "single/ai_fac": 0,   # alte Auswahl, nur noch zum Übernehmen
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


## Wie get_v, für Werte ohne Eintrag in DEFAULTS
static func get_or(key: String, fallback: Variant) -> Variant:
	var parts := key.split("/")
	var f := _file()
	return f.get_value(parts[0], parts[1]) if f.has_section_key(parts[0], parts[1]) else fallback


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
	var fps: Array = [30, 60, 120, 0]
	Engine.max_fps = fps[clampi(int(get_v("video/fps")), 0, 3)]
	var tree := Engine.get_main_loop() as SceneTree
	if tree == null:
		return
	var aa: Array = [Viewport.MSAA_DISABLED, Viewport.MSAA_2X, Viewport.MSAA_4X]
	tree.root.msaa_3d = aa[clampi(int(get_v("video/msaa")), 0, 2)]
	tree.root.scaling_3d_scale = clampf(float(get_v("video/scale")) / 100.0, 0.5, 1.0)
	for n in tree.get_nodes_in_group("sun"):
		(n as DirectionalLight3D).shadow_enabled = bool(get_v("video/shadows"))
