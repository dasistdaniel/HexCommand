extends Node
## Einstieg: Umgebung (Licht, Himmel), Startmenü, Spielaufbau (Einzelspiel und Mehrspieler)
## und der Server-Modus ohne Grafik:  godot --headless --path . -- --server [--port=7777] [--name=Name]

var hud: Hud
var demo_game: GameState
var demo_view: WorldView
var demo_rig: CameraRig
var bench: Benchmark
var last_cfg: Dictionary = {}   # letztes Einzelspiel, für "Neu starten"
var reconnecting := false
var _reconnect_id := 0
var game: GameState
var threaded := true           # Einzelspiel in eigenem Thread rechnen (tools/trailer.gd schaltet das ab)
var view: WorldView
var rig: CameraRig
var input: InputController
var audio: AudioManager
var client: NetClient          # Mehrspieler: Verbindung zum Server
var local_server: NetServer    # LAN-Spiel: Server läuft in diesem Spiel


func _ready() -> void:
	var args := OS.get_cmdline_user_args()
	if "--server" in args:
		_run_dedicated(args)
		return
	_setup_environment()
	GameSettings.apply_video()
	audio = AudioManager.new()
	add_child(audio)
	_new_hud()
	hud.show_menu()
	if "--benchmark" in args:
		call_deferred("start_benchmark")
	# Automatischer Start für Tests: godot -- --autostart
	if "--fast" in args:
		Engine.time_scale = 10.0
	if "--autostart" in args:
		hud.call_deferred("_on_start")
	# Test: LAN-Spiel eröffnen, KI dazu, starten:  godot -- --mp-autostart
	# (--mp-lobby: nur bis in die Lobby)
	if "--mp-autostart" in args or "--mp-lobby" in args:
		hud.show_lobby_ui().show_connect()
		mp_host("Test")
		var go := "--mp-autostart" in args
		client.connected.connect(func():
			client.send("add_ai")
			client.send("set", {"slot": 0, "team": 1})
			client.send("chat", "Hallo!")
			if go:
				client.send("start"))


# ---------------------------------------------------------------- Demo hinter dem Hauptmenü

## Kleines Gefecht KI gegen KI als Hintergrund des Hauptmenüs (ohne Ton, ohne Eingaben)
func start_demo() -> void:
	if demo_game != null or game != null or DisplayServer.get_name() == "headless":
		return
	var players: Array = []
	var first := randi() % Defs.COLORS.size()
	for k in 3:
		players.append({"name": "KI %d" % (k + 1), "color": Defs.COLORS[(first + k * 2) % Defs.COLORS.size()],
			"faction": k % Defs.FACTIONS.size(), "ai": true, "difficulty": 2})
	demo_game = SimRunner.launch({"w": 32, "h": 24, "seed": randi(), "win": 70.0, "players": players})
	add_child(demo_game)
	demo_game.game_over.connect(_on_demo_over.bind(demo_game))
	demo_view = WorldView.new()
	demo_view.spectator = true
	add_child(demo_view)
	demo_view.setup(demo_game, 0)
	demo_rig = CameraRig.new()
	demo_rig.demo = true
	add_child(demo_rig)
	demo_rig.grid = demo_game.grid
	demo_rig.dist = 21.0
	demo_rig.pitch = -0.8
	demo_rig.yaw = randf() * TAU
	demo_rig.focus(Vector3(16 * Defs.HEX_W, 0, 12 * Defs.ROW_H))


func stop_demo() -> void:
	for n in [demo_rig, demo_view, demo_game]:
		if n != null and is_instance_valid(n):
			n.queue_free()
	demo_rig = null
	demo_view = null
	demo_game = null


func _on_demo_over(_team: int, g: GameState) -> void:
	await get_tree().create_timer(4.0).timeout
	if demo_game == g:   # Menü noch offen: nächstes Gefecht
		stop_demo()
		start_demo()


# ---------------------------------------------------------------- Benchmark

func start_benchmark() -> void:
	mp_leave()   # kein Netzspiel darf mitten in die Messung starten
	stop_demo()
	hud.close_menu()
	bench = Benchmark.new()
	bench.closed.connect(end_benchmark)
	bench.restart.connect(func():
		bench.free()
		start_benchmark(), CONNECT_DEFERRED)
	add_child(bench)


func end_benchmark() -> void:
	bench.queue_free()
	bench = null
	hud.show_menu()
	(hud.menu as MainMenu).show_page("bench")


func _new_hud() -> void:
	hud = Hud.new()
	hud.main = self
	hud.audio = audio
	add_child(hud)


func _arg(args: PackedStringArray, key: String, def: String) -> String:
	for a in args:
		if a.begins_with("--" + key + "="):
			return a.substr(key.length() + 3)
	return def


func _run_dedicated(args: PackedStringArray) -> void:
	Engine.max_fps = 60   # ohne Grafik nicht unnötig Rechenzeit verbrauchen
	var port := int(_arg(args, "port", OS.get_environment("HEX_PORT") if OS.get_environment("HEX_PORT") != "" else str(NetProto.PORT)))
	var nm := _arg(args, "name", OS.get_environment("HEX_NAME") if OS.get_environment("HEX_NAME") != "" else "HexCommand-Server")
	local_server = NetServer.new()
	add_child(local_server)
	var err := local_server.start(port, nm)
	if err != OK:
		printerr("Server konnte nicht starten: ", error_string(err))
		get_tree().quit(1)


func _setup_environment() -> void:
	var we := WorldEnvironment.new()
	var env := Environment.new()
	env.background_mode = Environment.BG_SKY
	var sky := Sky.new()
	var sm := ProceduralSkyMaterial.new()
	sm.sky_top_color = Color(0.32, 0.5, 0.75)
	sm.sky_horizon_color = Color(0.7, 0.78, 0.85)
	sm.ground_horizon_color = Color(0.4, 0.42, 0.4)
	sm.ground_bottom_color = Color(0.15, 0.16, 0.15)
	sky.sky_material = sm
	env.sky = sky
	env.ambient_light_source = Environment.AMBIENT_SOURCE_SKY
	env.ambient_light_energy = 0.35
	env.tonemap_mode = Environment.TONE_MAPPER_FILMIC
	we.environment = env
	add_child(we)
	var sun := DirectionalLight3D.new()
	sun.rotation_degrees = Vector3(-55, 35, 0)
	sun.light_energy = 0.85
	sun.shadow_enabled = true
	sun.directional_shadow_max_distance = 80.0
	sun.add_to_group("sun")   # Schatten an/aus: GameSettings.apply_video
	add_child(sun)


# ---------------------------------------------------------------- Spiel aufbauen

## Einzelspiel gegen die KI oder, mit "watch", KI gegen KI zum Zuschauen
func start_game(cfg: Dictionary) -> void:
	stop_demo()
	last_cfg = cfg.duplicate(true)
	if threaded:
		game = SimRunner.launch(cfg)
		add_child(game)
	else:
		game = GameState.new()
		add_child(game)
		game.setup(cfg)
	_build_world(-1 if cfg.get("watch", false) else 0)


## Einzelspiel: dieselbe Karte mit denselben Gegnern von vorn
func restart_game() -> void:
	var cfg := last_cfg.duplicate(true)
	_teardown_world()
	start_game(cfg)


## Mehrspieler: der Server simuliert, dieses Spiel zeigt nur an und schickt Befehle
func start_net_game(cfg: Dictionary, pid: int) -> void:
	cancel_reconnect()
	stop_demo()
	if game != null:
		_teardown_world()
	hud.close_menu()
	game = GameState.new()
	game.remote = true
	game.cmd_sink = client.send_cmd
	add_child(game)
	game.setup(cfg)
	client.game = game
	_build_world(pid)
	hud.attach_net(client)


## pid -1 = Zuschauer: sieht alles, kann aber nichts befehlen
func _build_world(pid: int) -> void:
	view = WorldView.new()
	view.spectator = pid < 0
	add_child(view)
	view.setup(game, maxi(pid, 0))
	rig = CameraRig.new()
	add_child(rig)
	rig.grid = game.grid
	_focus_base(pid)
	input = InputController.new()
	add_child(input)
	input.setup(game, view, rig, hud, pid)
	input.audio = audio
	audio.attach(game, rig, pid)
	view.fx_event.connect(audio.on_fx_event)
	hud.attach(game, input, pid)


func _focus_base(pid: int) -> void:
	if pid < 0:
		rig.dist = 45.0
		rig.focus(game.grid.map_center())
		return
	if game.remote:
		# Gebäude kommen erst mit dem ersten Snapshot: kurz warten
		for k in 60:
			for e in game.ents.values():
				if e.owner_id == pid and e.type == "bauhof":
					rig.focus(e.pos)
					return
			await get_tree().process_frame
		return
	for e in game.ents.values():
		if e.owner_id == pid and e.type == "bauhof":
			rig.focus(e.pos)


## Spielwelt und Oberfläche abbauen (neue, leere Oberfläche)
func _teardown_world() -> void:
	audio.detach()
	for n in [input, view, rig, game, hud]:
		if n != null and is_instance_valid(n):
			n.queue_free()
	input = null
	view = null
	rig = null
	game = null
	if client != null:
		client.game = null
	_new_hud()


## Verbindung mitten im Spiel weg: bis zu REJOIN_SECS lang neu verbinden und weiterspielen
func mp_reconnect(reason: String) -> void:
	var h := client.host
	var pt := client.port
	var nm := client.player_name
	var tk := client.token
	_teardown_world()
	var ui := hud.show_lobby_ui()
	ui.show_connect("")
	_reconnect_id += 1
	var my := _reconnect_id
	reconnecting = true
	var deadline := Time.get_ticks_msec() + int(NetProto.REJOIN_SECS * 1000.0)
	while Time.get_ticks_msec() < deadline and my == _reconnect_id:
		var left := (deadline - Time.get_ticks_msec()) / 1000
		ui.set_status("%s – verbinde neu, noch %d s bis zum Ausscheiden …" % [reason, left])
		mp_connect(h, pt, nm)
		client.token = tk
		var c := client
		var t := Time.get_ticks_msec() + 6000
		while Time.get_ticks_msec() < t and is_instance_valid(c) and c.peer != null and c.my_id == 0 and my == _reconnect_id:
			await get_tree().process_frame
		if my != _reconnect_id:
			return
		if is_instance_valid(c) and c.my_id != 0:
			reconnecting = false   # verbunden: der Server schickt das Spiel oder die Raumliste
			return
		await get_tree().create_timer(1.5).timeout
	if my == _reconnect_id:
		reconnecting = false
		mp_leave()
		ui.show_connect("Server nicht erreichbar – du bist aus dem Spiel ausgeschieden.")


func cancel_reconnect() -> void:
	_reconnect_id += 1
	reconnecting = false


## Spiel verlassen und zurück in die Lobby (wenn noch verbunden) bzw. ins Hauptmenü
func leave_game() -> void:
	if client != null and game != null and game.running:
		client.send("leave_game")
	if client != null:
		client.clear_rejoin()
	_teardown_world()
	if client != null and client.peer != null and client.my_id != 0:
		var ui := hud.show_lobby_ui()
		if client.in_room():
			ui.show_lobby()
		else:
			ui.show_rooms()
	else:
		mp_leave()
		hud.show_menu()


# ---------------------------------------------------------------- Mehrspieler

func mp_connect(host: String, port: int, player_name: String) -> Error:
	if client != null:
		client.close()
		client.queue_free()
	client = NetClient.new()
	add_child(client)
	client.game_started.connect(start_net_game)
	if hud.lobby != null:
		hud.lobby.bind_client(client)
	return client.connect_to(host, port, player_name)


func mp_host(player_name: String) -> Error:
	mp_leave()
	local_server = NetServer.new()
	add_child(local_server)
	var err := local_server.start(NetProto.PORT, "Spiel von %s" % player_name)
	if err != OK:
		local_server.queue_free()
		local_server = null
		return err
	var e := mp_connect("127.0.0.1", NetProto.PORT, player_name)
	if e == OK:
		client.auto_create = {"name": "Spiel von %s" % player_name, "password": ""}
	return e


func mp_leave() -> void:
	cancel_reconnect()
	if client != null:
		client.close()
		client.queue_free()
		client = null
	if local_server != null:
		local_server.stop()
		local_server.queue_free()
		local_server = null
