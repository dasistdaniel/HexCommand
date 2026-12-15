class_name NetClient
extends Node
## Verbindung zum Spielserver. Hält den Lobby-Zustand, schickt Befehle und
## spielt die Snapshots des Servers in ein GameState im Client-Modus (remote) ein.

signal connected
signal failed(reason: String)
signal lobby_changed(lobby: Dictionary)
signal chat_received(name: String, text: String, color: Color)
signal game_started(cfg: Dictionary, pid: int)
signal game_ended(team: int)
signal rooms_changed(rooms: Array)
signal room_left
signal notice(text: String)

var peer: ENetMultiplayerPeer
var my_id := 0
var player_name := "Spieler"
var lobby: Dictionary = {}      # Lobby des eigenen Raums (leer = in keinem Raum)
var rooms: Array = []           # Raumliste des Servers
var server_name := ""
## Gleich nach dem Verbinden einen Raum eröffnen (LAN-Spiel des Gastgebers): {name, password}
var auto_create: Dictionary = {}
var game: GameState
var pid := -1
var _snap := NetProto.new_snap()
var _synced := false            # voller Spielstand ist da, Änderungen dürfen darauf aufbauen
var address := ""
var build := NetProto.build_id()   # in Tests überschreibbar
var host := ""
var port := 0
## Schlüssel für den Wiedereinstieg ins laufende Spiel nach Verbindungsabbruch
var token := ""

const SETTINGS_FILE := "user://settings.cfg"
var _was_connected := false
var _error := ""


func connect_to(host_: String, port_: int, name_: String) -> Error:
	player_name = name_
	host = host_
	port = port_
	address = "%s:%d" % [host, port]
	if token == "":
		token = load_rejoin(address)   # nach Absturz/Neustart des Spiels
	# Namen bevorzugt als IPv4 auflösen: der Server ist über IPv6 nicht überall erreichbar
	var target := host
	if not host.is_valid_ip_address():
		var v4 := IP.resolve_hostname(host, IP.TYPE_IPV4)
		if v4 != "":
			target = v4
	peer = ENetMultiplayerPeer.new()
	var err := peer.create_client(target, port)
	if err != OK:
		peer = null
		return err
	peer.host.compress(ENetConnection.COMPRESS_ZSTD)
	peer.peer_connected.connect(func(_id: int): _on_connected())
	peer.peer_disconnected.connect(func(_id: int): _on_lost())
	return OK


func close() -> void:
	if peer != null:
		peer.close()
		peer = null


func is_admin() -> bool:
	return my_id != 0 and lobby.get("admin", -1) == my_id


func in_room() -> bool:
	return not lobby.is_empty()


func create_room(nm: String, pw: String) -> void:
	send("create", {"name": nm, "password": pw})


func join_room(room_id: int, pw: String) -> void:
	send("join", {"room": room_id, "password": pw})


func leave_room() -> void:
	send("leave_room")


func my_slot() -> int:
	var slots: Array = lobby.get("slots", [])
	for k in slots.size():
		if slots[k]["peer"] == my_id:
			return k
	return -1


func send(type: String, data = {}) -> void:
	if peer == null or peer.get_connection_status() != MultiplayerPeer.CONNECTION_CONNECTED:
		return
	peer.set_target_peer(1)
	peer.set_transfer_mode(MultiplayerPeer.TRANSFER_MODE_RELIABLE)
	peer.set_transfer_channel(0)
	peer.put_packet(NetProto.encode([type, data]))


## Befehl aus dem Spiel (GameState.cmd_sink)
func send_cmd(cmd: Dictionary) -> void:
	var c := cmd.duplicate()
	c.erase("player")
	send("cmd", c)


func _process(_delta: float) -> void:
	if peer == null:
		return
	# eigene Referenz halten: _on_lost setzt peer während poll() auf null,
	# ohne sie würde die Verbindung mitten im poll() freigegeben (Absturz)
	var keep := peer
	keep.poll()
	if peer == null:
		return
	if not _was_connected and peer.get_connection_status() == MultiplayerPeer.CONNECTION_DISCONNECTED:
		var p := peer
		peer = null
		p.close()
		failed.emit("Keine Verbindung zu %s" % address)
		return
	while peer != null and peer.get_available_packet_count() > 0:
		var msg := NetProto.decode(peer.get_packet())
		if not msg.is_empty():
			_handle(msg[0], msg[1])


func _on_connected() -> void:
	_was_connected = true
	# Abbrüche schneller erkennen (Standard bis 30 s)
	peer.get_peer(1).set_timeout(32, 3000, 8000)
	send("hello", {"name": player_name, "version": NetProto.VERSION, "build": build, "rejoin": token})


# ---------------------------------------------------------------- Wiedereinstieg

static func save_rejoin(addr: String, tk: String) -> void:
	var cfg := ConfigFile.new()
	cfg.load(SETTINGS_FILE)
	cfg.set_value("rejoin", "address", addr)
	cfg.set_value("rejoin", "token", tk)
	cfg.set_value("rejoin", "time", Time.get_unix_time_from_system())
	cfg.save(SETTINGS_FILE)


static func load_rejoin(addr: String) -> String:
	var cfg := ConfigFile.new()
	if cfg.load(SETTINGS_FILE) != OK or cfg.get_value("rejoin", "address", "") != addr:
		return ""
	if Time.get_unix_time_from_system() - float(cfg.get_value("rejoin", "time", 0.0)) > NetProto.REJOIN_SECS + 30.0:
		return ""
	return String(cfg.get_value("rejoin", "token", ""))


## Spiel vorbei oder verlassen: kein Wiedereinstieg mehr
func clear_rejoin() -> void:
	token = ""
	save_rejoin("", "")


func _on_lost() -> void:
	var reason := _error if _error != "" else "Verbindung zum Server verloren"
	peer = null
	failed.emit(reason)


func _handle(type: String, d) -> void:
	match type:
		"welcome":
			my_id = int(d["id"])
			server_name = String(d.get("server", ""))
			if not auto_create.is_empty():
				send("create", auto_create)
				auto_create = {}
			connected.emit()
		"error":
			_error = String(d)
		"notice":
			notice.emit(String(d))
		"rooms":
			rooms = d
			rooms_changed.emit(rooms)
		"left_room":
			lobby = {}
			room_left.emit()
		"lobby":
			lobby = d
			lobby_changed.emit(lobby)
		"chat":
			chat_received.emit(String(d["name"]), String(d["text"]), d["color"])
		"rejoin_failed":
			clear_rejoin()
		"start":
			token = String(d.get("token", ""))
			if token != "":
				save_rejoin(address, token)
			pid = int(d["pid"])
			_synced = false
			game_started.emit(d["cfg"], pid)
		"snap":
			_on_snap(d)
		"msg":
			if game != null and is_instance_valid(game):
				game.message.emit(int(d["p"]), String(d["text"]))
		"ann":
			if game != null and is_instance_valid(game):
				game.announce.emit(int(d["p"]), String(d["key"]), int(d["h"]))
		"over":
			if game != null and is_instance_valid(game):
				game.running = false
				game.winner = int(d["team"])
				if d.has("stats") and d["stats"] is Dictionary:
					game.apply_stats(d["stats"])
				game.game_over.emit(game.winner)
			clear_rejoin()
			game_ended.emit(int(d["team"]))


## Spielstand vom Server. Er enthält nur Änderungen: fehlt die Grundlage (Spiel war noch nicht
## geladen), wird ein voller Stand angefordert.
func _on_snap(d: Dictionary) -> void:
	send("ack")
	if game != null and is_instance_valid(game):
		if not game.running:
			return
		if _synced or d["full"]:
			_synced = NetProto.apply_snapshot(_snap, game, pid, d)
			if _synced:
				return
	send("resync")
