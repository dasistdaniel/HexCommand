extends SceneTree
## Verbindet sich mit einem laufenden Server (Port 7791), KI dazu, Start, 4 s spielen.
func _initialize() -> void:
	_run()
func _run() -> void:
	var c := NetClient.new()
	root.add_child(c)
	c.game_started.connect(func(cfg: Dictionary, _pid: int):
		var g := GameState.new()
		g.remote = true
		g.cmd_sink = c.send_cmd
		root.add_child(g)
		g.setup(cfg)
		c.game = g)
	c.connect_to("127.0.0.1", 7791, "Tester")
	var t := Time.get_ticks_msec()
	while c.my_id == 0 and Time.get_ticks_msec() - t < 4000:
		await process_frame
	print("verbunden: ", c.my_id != 0, " Server: ", c.server_name)
	c.create_room("Smoke-Test", "")
	t = Time.get_ticks_msec()
	while not c.in_room() and Time.get_ticks_msec() - t < 4000:
		await process_frame
	print("Raum: ", c.lobby.get("name"))
	c.send("add_ai")
	c.send("start")
	t = Time.get_ticks_msec()
	while Time.get_ticks_msec() - t < 4000:
		await process_frame
	print("Einheiten sichtbar: ", c.game.ents.size() if c.game else -1, "  Zeit: ", c.game.time if c.game else -1.0)
	c.close()
	quit()
