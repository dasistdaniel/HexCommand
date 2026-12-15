class_name NetServer
extends Node
## Spielserver: nimmt Verbindungen an, prüft die Version und verwaltet die Räume.
## Jeder Raum (NetRoom) hat eigene Lobby und eigenes Spiel; mehrere Gruppen können
## so gleichzeitig auf einem Server spielen.
## Läuft als eigener Prozess ohne Grafik (godot --headless -- --server) oder,
## beim LAN-Spiel, im Spiel des Gastgebers. Spieler sind immer Clients.

var server_name := "HexCommand"
var port := NetProto.PORT
var peer: ENetMultiplayerPeer
var udp: PacketPeerUDP
var names := {}                 # Peer -> Name (nach "hello")
var rooms := {}                 # Raum-ID -> NetRoom
var room_of := {}               # Peer -> NetRoom
var rooms_dirty := false        # Raumliste neu an alle ohne Raum schicken
var rejoin_secs := NetProto.REJOIN_SECS   # Rückkehrzeit nach Verbindungsabbruch (Tests: kürzer)
var _next_room := 1
var _list_t := 0.0


func start(p: int = NetProto.PORT, name_: String = "HexCommand") -> Error:
	port = p
	server_name = name_
	peer = ENetMultiplayerPeer.new()
	var err := peer.create_server(port, 64)
	if err != OK:
		return err
	peer.host.compress(ENetConnection.COMPRESS_ZSTD)
	peer.peer_connected.connect(_on_connected)
	peer.peer_disconnected.connect(_on_disconnected)
	udp = PacketPeerUDP.new()
	if udp.bind(NetProto.DISCOVERY_PORT) != OK:
		udp = null   # zweiter Server auf demselben Rechner: dann ohne LAN-Suche
	print("[Server] %s läuft auf Port %d, Version %s" % [server_name, port, NetProto.build_id()])
	return OK


func stop() -> void:
	if peer != null:
		peer.close()
		peer = null
	if udp != null:
		udp.close()
		udp = null
	for r in rooms.values():
		r.close()
		r.queue_free()
	rooms.clear()
	room_of.clear()


func _process(delta: float) -> void:
	if peer == null:
		return
	peer.poll()
	while peer != null and peer.get_available_packet_count() > 0:
		var from := peer.get_packet_peer()
		var msg := NetProto.decode(peer.get_packet())
		if not msg.is_empty():
			_handle(from, msg[0], msg[1])
	_discovery()
	_list_t -= delta
	if rooms_dirty and _list_t <= 0.0:
		_list_t = 0.3
		rooms_dirty = false
		var msg := _rooms_msg()
		for pr in names.keys():
			if not room_of.has(pr):
				_send(pr, msg)


# ---------------------------------------------------------------- Senden

func _send(to: int, msg: Array, mode := MultiplayerPeer.TRANSFER_MODE_RELIABLE, channel := 0) -> void:
	if peer == null:
		return
	var p := peer.get_peer(to)
	if p == null or p.get_state() != ENetPacketPeer.STATE_CONNECTED:
		return   # gerade getrennt, die Meldung dazu kommt noch
	peer.set_target_peer(to)
	peer.set_transfer_mode(mode)
	peer.set_transfer_channel(channel)
	peer.put_packet(NetProto.encode(msg))


func _rooms_msg() -> Array:
	var list: Array = []
	for r in rooms.values():
		list.append(r.info())
	return ["rooms", list]


# ---------------------------------------------------------------- Verbindungen

func _on_connected(pr: int) -> void:
	# Abbrüche nach spätestens 8 s erkennen (Standard bis 30 s): zählt in die 60 s Rückkehrzeit
	peer.get_peer(pr).set_timeout(32, 3000, 8000)
	print("[Server] Verbindung von Peer %d" % pr)


## Alte Verbindung eines zurückgekehrten Spielers trennen (ohne ihn ausscheiden zu lassen)
func drop_peer(pr: int) -> void:
	room_of.erase(pr)
	names.erase(pr)
	var p := peer.get_peer(pr)
	if p != null:
		p.peer_disconnect_later()


func _on_disconnected(pr: int) -> void:
	var nm: String = names.get(pr, "?")
	_leave_room(pr)
	names.erase(pr)
	print("[Server] %s (Peer %d) getrennt" % [nm, pr])


func _kick(pr: int, reason: String) -> void:
	_send(pr, ["error", reason])
	peer.get_peer(pr).peer_disconnect_later()


func _leave_room(pr: int) -> void:
	var r: NetRoom = room_of.get(pr)
	if r == null:
		return
	room_of.erase(pr)
	r.remove_peer(pr)
	if r.is_empty():
		close_room(r)
	rooms_dirty = true


func close_room(r: NetRoom) -> void:
	if not rooms.has(r.id):
		return
	print("[Server] Raum „%s“ geschlossen" % r.room_name)
	rooms.erase(r.id)
	r.close()
	r.queue_free()
	rooms_dirty = true


# ---------------------------------------------------------------- Nachrichten

func _handle(from: int, type: String, d) -> void:
	if type == "hello":
		_on_hello(from, d)
		return
	if not names.has(from):
		return
	var r: NetRoom = room_of.get(from)
	match type:
		"create":
			if r != null or not (d is Dictionary):
				return
			if rooms.size() >= NetProto.MAX_ROOMS:
				_send(from, ["notice", "Der Server ist voll (höchstens %d Räume)" % NetProto.MAX_ROOMS])
				return
			var nm := String(d.get("name", "")).strip_edges().left(24)
			if nm == "":
				nm = "Spiel von %s" % names[from]
			var room := NetRoom.new(self, _next_room, nm, String(d.get("password", "")).left(32))
			_next_room += 1
			room.name = "Raum%d" % room.id
			add_child(room)
			rooms[room.id] = room
			print("[Server] Raum „%s“ eröffnet von %s" % [nm, names[from]])
			_enter(from, room)
		"join":
			if r != null or not (d is Dictionary):
				return
			var room: NetRoom = rooms.get(int(d.get("room", -1)))
			if room == null:
				_send(from, ["notice", "Diesen Raum gibt es nicht mehr"])
				_send(from, _rooms_msg())
				return
			var why := room.join_problem(String(d.get("password", "")))
			if why != "":
				_send(from, ["notice", why])
				return
			_enter(from, room)
		"leave_room":
			if r != null:
				_leave_room(from)
				_send(from, ["left_room", {}])
				_send(from, _rooms_msg())
		"rooms":
			_send(from, _rooms_msg())
		_:
			if r != null:
				r.handle(from, type, d)


func _enter(pr: int, room: NetRoom) -> void:
	room_of[pr] = room
	room.add_peer(pr, names[pr])
	rooms_dirty = true


func _on_hello(from: int, d) -> void:
	var theirs := "alt"
	if d is Dictionary:
		theirs = String(d.get("build", "alt"))
	if not (d is Dictionary) or int(d.get("version", 0)) != NetProto.VERSION or theirs != NetProto.build_id():
		_kick(from, "Andere Spielversion: du hast „%s“, der Server „%s“.\nNeue Version laden: %s" % [theirs, NetProto.build_id(), NetProto.DOWNLOAD_URL])
		return
	var nm := String(d.get("name", "Spieler")).strip_edges().left(16)
	if nm == "":
		nm = "Spieler"
	names[from] = nm
	_send(from, ["welcome", {"id": from, "server": server_name}])
	# Wiedereinstieg nach Verbindungsabbruch?
	var token := String(d.get("rejoin", ""))
	if token != "":
		for r in rooms.values():
			if r.tokens.has(token):
				room_of[from] = r
				if r.rejoin(from, token):
					rooms_dirty = true
					return
				room_of.erase(from)
		_send(from, ["notice", "Dein letztes Spiel ist ohne dich weitergegangen – du bist ausgeschieden."])
		_send(from, ["rejoin_failed", {}])
	_send(from, _rooms_msg())


# ---------------------------------------------------------------- LAN-Suche

func _discovery() -> void:
	if udp == null:
		return
	while udp.get_available_packet_count() > 0:
		var pkt := udp.get_packet()
		var ip := udp.get_packet_ip()
		var pport := udp.get_packet_port()
		if pkt.get_string_from_utf8() != NetProto.DISCOVERY_ASK:
			continue
		udp.set_dest_address(ip, pport)
		udp.put_packet(var_to_bytes({"name": server_name, "port": port, "players": names.size(),
			"rooms": rooms.size(), "version": NetProto.VERSION, "build": NetProto.build_id()}))
