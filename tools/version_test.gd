extends SceneTree
## Versionsprüfung: Spieler mit anderem Stand wird mit Meldung und Link abgewiesen,
## Spieler mit gleichem Stand kommt in die Lobby.
func _initialize() -> void:
	_run()

func _try(build: String) -> Array:
	var c := NetClient.new()
	c.build = build
	root.add_child(c)
	var reason := [""]
	c.failed.connect(func(r: String): reason[0] = r)
	c.connect_to("127.0.0.1", 7792, "Tester")
	var t := Time.get_ticks_msec()
	while c.my_id == 0 and reason[0] == "" and Time.get_ticks_msec() - t < 4000:
		await process_frame
	var ok := c.my_id != 0
	c.close()
	c.queue_free()
	return [ok, reason[0]]

func _run() -> void:
	var s := NetServer.new()
	root.add_child(s)
	s.start(7792, "Test")
	var old: Array = await _try("v-alt")
	print("alter Stand: drin=", old[0], "  Meldung: ", old[1])
	var cur: Array = await _try(NetProto.build_id())
	print("gleicher Stand: drin=", cur[0])
	var ok: bool = not old[0] and String(old[1]).contains(NetProto.DOWNLOAD_URL) and cur[0]
	print("ERGEBNIS: ", "OK" if ok else "FEHLER")
	s.stop()
	quit(0 if ok else 1)
