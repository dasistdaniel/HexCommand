class_name AudioManager
extends Node
## Spielt Oberflächentöne, Kampfgeräusche (Lautstärke nach Entfernung zur Kamera),
## Ansagen (Sprachausgabe des Systems, sonst Signalton) und Hintergrundmusik.

const ANNOUNCE := {
	# key: [Text, Ton, Mindestabstand in s]
	"building_ready": ["Bau abgeschlossen", "chime", 2.0],
	"unit_ready": ["Einheit bereit", "unit_ready", 5.0],
	"base_attack": ["Unsere Basis wird angegriffen", "alarm", 15.0],
	"tile_lost": ["Feld verloren", "lost", 12.0],
	"resource_lost": ["Rohstofffeld verloren", "lost", 8.0],
	"resource_captured": ["Rohstofffeld erobert", "resource", 6.0],
	"tile_captured": ["", "capture", 0.35],
	"mcv_deployed": ["Bauhof aufgebaut", "place", 2.0],
	"derrick_built": ["Förderturm errichtet", "place", 2.0],
	"derrick_attack": ["Förderturm wird angegriffen", "alarm", 15.0],
	"low_funds": ["Unzureichende Geldmittel", "low_funds", 25.0],
	"player_defeated": ["Spieler vernichtet", "explosion_big", 3.0],
	"victory": ["Mission erfüllt", "victory", 1.0],
	"defeat": ["Mission gescheitert", "defeat", 1.0],
}

var sounds: Dictionary = {}
var game: GameState
var rig: CameraRig
var pid := 0
var voice_on := true
var music_level := 2        # 0 aus, 1 leise, 2 normal
var voice_id := ""
var _pool: Array = []
var _next := 0
var _cool: Dictionary = {}
var _music: AudioStreamPlayer
var _thread: Thread
var _speaking_until := 0.0
var _voice_player: AudioStreamPlayer
var _voice_clips: Dictionary = {}
var _voice_volume := 80     # Lautstärke der System-Sprachausgabe (0–100)


func _ready() -> void:
	_ensure_bus("SFX", 0.0)
	_ensure_bus("Music", 0.0)
	_ensure_bus("Voice", 0.0)
	sounds = SfxSynth.make_all()
	for i in 20:
		var p := AudioStreamPlayer.new()
		p.bus = "SFX"
		add_child(p)
		_pool.append(p)
	_music = AudioStreamPlayer.new()
	_music.bus = "Music"
	add_child(_music)
	_voice_player = AudioStreamPlayer.new()
	_voice_player.bus = "Voice"
	add_child(_voice_player)
	apply_settings()
	_load_voice_clips()
	_thread = Thread.new()
	_thread.start(_build_music)
	if DisplayServer.has_feature(DisplayServer.FEATURE_TEXT_TO_SPEECH):
		var voices := DisplayServer.tts_get_voices_for_language("de")
		if voices.size() > 0:
			voice_id = voices[0]


func _exit_tree() -> void:
	if _thread != null and _thread.is_started():
		_thread.wait_to_finish()


func _ensure_bus(bus_name: String, vol_db: float) -> void:
	if AudioServer.get_bus_index(bus_name) >= 0:
		return
	AudioServer.add_bus()
	var idx := AudioServer.bus_count - 1
	AudioServer.set_bus_name(idx, bus_name)
	AudioServer.set_bus_send(idx, "Master")
	AudioServer.set_bus_volume_db(idx, vol_db)


func _build_music() -> void:
	var stream := SfxSynth.make_music()
	call_deferred("_music_ready", stream)


func _music_ready(stream: AudioStreamWAV) -> void:
	_music.stream = stream
	if music_level > 0:
		_music.play()


## Lautstärken aus den gespeicherten Einstellungen übernehmen (0–100 je Regler)
func apply_settings() -> void:
	var master: float = GameSettings.get_v("audio/master")
	var music: float = GameSettings.get_v("audio/music")
	var voice: float = GameSettings.get_v("audio/voice")
	AudioServer.set_bus_volume_db(0, GameSettings.db(master))
	AudioServer.set_bus_mute(0, master <= 0.0)
	AudioServer.set_bus_volume_db(AudioServer.get_bus_index("Music"), GameSettings.db(music) - 8.0)
	var sfx_i := AudioServer.get_bus_index("SFX")
	AudioServer.set_bus_volume_db(sfx_i, GameSettings.db(GameSettings.get_v("audio/sfx")))
	AudioServer.set_bus_mute(sfx_i, float(GameSettings.get_v("audio/sfx")) <= 0.0)
	AudioServer.set_bus_volume_db(AudioServer.get_bus_index("Voice"), GameSettings.db(voice) + 2.0)
	voice_on = voice > 0.0
	_voice_volume = int(voice * 0.9)
	set_music_level(2 if music > 0.0 else 0)


## 0 = stumm, sonst an (Taste M schaltet um); die Lautstärke kommt aus den Einstellungen
func set_music_level(level: int) -> void:
	music_level = level
	var idx := AudioServer.get_bus_index("Music")
	AudioServer.set_bus_mute(idx, level == 0)
	if _music.stream != null:
		if level > 0 and not _music.playing:
			_music.play()


func toggle_music() -> void:
	set_music_level(0 if music_level > 0 else 2)


func has_voice() -> bool:
	return voice_id != "" or not _voice_clips.is_empty()


## Vorab erzeugte Ansage (tools/make_voice.sh) laden, falls vorhanden.
func _voice_clip(key: String) -> AudioStreamWAV:
	return _voice_clips.get(key)


func _load_voice_clips() -> void:
	var dir := ProjectSettings.globalize_path("res://assets/voice")
	for key in ANNOUNCE.keys():
		var path: String = dir.path_join(key + ".wav")
		var res: String = "res://assets/voice/" + key + ".wav"
		if FileAccess.file_exists(path) and not OS.has_feature("template"):
			# im Projektordner: Datei direkt lesen (neu erzeugte Ansagen ohne erneuten Import)
			var s := AudioStreamWAV.load_from_file(path)
			if s != null:
				_voice_clips[key] = s
		elif ResourceLoader.exists(res):
			# exportiertes Spiel: importierte Ressource aus dem Paket
			_voice_clips[key] = load(res)


func attach(g: GameState, r: CameraRig, player_id: int) -> void:
	game = g
	rig = r
	pid = player_id
	game.announce.connect(_on_announce)
	game.game_over.connect(_on_game_over)


func _on_game_over(team: int) -> void:
	if pid < 0:
		return   # Zuschauer
	_on_announce(pid, "victory" if team == game.players[pid].team else "defeat", -1)


## Spiel wird beendet (zurück in Lobby/Menü)
func detach() -> void:
	game = null
	rig = null


# ---------------------------------------------------------------- Abspielen

func _ready_for(key: String, cooldown: float) -> bool:
	var now := Time.get_ticks_msec() / 1000.0
	if now < float(_cool.get(key, -100.0)) + cooldown:
		return false
	_cool[key] = now
	return true


func play(sound: String, vol_db := 0.0, pitch_var := 0.05) -> void:
	if not sounds.has(sound):
		return
	var p: AudioStreamPlayer = null
	for k in _pool.size():
		var c: AudioStreamPlayer = _pool[(_next + k) % _pool.size()]
		if not c.playing:
			p = c
			break
	if p == null:
		p = _pool[_next % _pool.size()]
	_next = (_next + 1) % _pool.size()
	p.stream = sounds[sound]
	p.volume_db = vol_db
	p.pitch_scale = 1.0 + randf_range(-pitch_var, pitch_var)
	p.play()


func ui(sound: String) -> void:
	if _ready_for("ui_" + sound, 0.06):
		play(sound, -3.0, 0.02)


## Geräusch an einer Weltposition: leiser mit Abstand zum Kamerafokus.
func world(sound: String, pos: Vector3, base_db := 0.0) -> void:
	if rig == null:
		return
	var d := Vector2(pos.x - rig.target.x, pos.z - rig.target.z).length()
	var reach := 10.0 + rig.dist * 0.9
	if d > reach:
		return
	if not _ready_for("w_" + sound, 0.05 if sound == "mg" else 0.08):
		return
	var zoom_db := -clampf((rig.dist - 10.0) * 0.35, 0.0, 10.0)
	play(sound, base_db + zoom_db - 18.0 * d / reach, 0.08)


func on_fx_event(ev: Dictionary) -> void:
	match String(ev["t"]):
		"shot":
			var w := String(ev["w"])
			if w == "sniper":
				world("mg", ev["a"], -2.0)   # einzelner, lauterer Schuss
			else:
				world("mg" if w == "mg" else ("rocket" if w == "rocket" else "cannon"), ev["a"], -6.0 if w == "mg" else -3.0)
		"boom":
			var s: float = ev["s"]
			world("explosion_big" if s >= 1.0 else ("explosion" if s >= 0.5 else "hit"), ev["p"], 0.0)


func _on_announce(player_id: int, key: String, _hex: int) -> void:
	if player_id != pid and player_id != -1:
		return
	if not ANNOUNCE.has(key):
		return
	var a: Array = ANNOUNCE[key]
	if not _ready_for("a_" + key, float(a[2])):
		return
	play(String(a[1]), -2.0, 0.0)
	var text := String(a[0])
	if text == "" or not voice_on or (voice_id == "" and not _voice_clips.has(key)):
		return
	var now := Time.get_ticks_msec() / 1000.0
	if now < _speaking_until and key in ["unit_ready", "tile_lost", "resource_captured"]:
		return   # unwichtige Ansagen nicht stapeln
	_speaking_until = now + 1.6
	var clip := _voice_clip(key)
	if clip != null:
		if _voice_player.playing and not key in ["base_attack", "victory", "defeat"]:
			return
		_voice_player.stream = clip
		_voice_player.play()
		_speaking_until = now + clip.get_length() + 0.2
		return
	DisplayServer.tts_speak(text, voice_id, _voice_volume, 1.0, 1.1, 0, key in ["base_attack", "victory", "defeat"])
