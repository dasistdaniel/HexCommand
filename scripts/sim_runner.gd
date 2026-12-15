class_name SimRunner
extends Node
## Rechnet ein Spiel in einem eigenen Thread, damit die Spiellogik das Zeichnen nicht aufhält.
##
## Es gibt zwei GameStates: 'sim' gehört dem Thread, 'mirror' gehört dem Hauptthread und ist das,
## was Anzeige, Oberfläche und Eingabe sehen. Beide berühren sich nie direkt: Der Thread legt nach
## jedem Schritt eine fertige Kopie ab (_publish), der Hauptthread übernimmt sie (pump), Befehle
## gehen über submit() den umgekehrten Weg. Nur die Felder unter _mx werden von beiden benutzt.
##
## Benutzung:  var game := SimRunner.launch(cfg)   # ist der Spiegel, kommt in den Szenenbaum

const MAX_DUE := 4              # so viele Schritte dürfen sich anstauen, danach läuft das Spiel langsamer
const APPLY_RESERVE := 1.3      # Spiegel etwas schneller nachführen, als neue Stände kommen

var sim: GameState
var mirror: GameState
## Wird im Thread vor jedem Schritt aufgerufen (Benchmark: Verstärkung). Darf nur 'sim' anfassen.
var before_step: Callable

# gemeinsam, nur mit _mx
var _mx := Mutex.new()
var _due := 0                   # noch zu rechnende Schritte
var _quit := false
var _cmds: Array = []
var _frame: Dictionary = {}     # neuester Stand, leer = schon abgeholt
var _new: Array = []            # seit der letzten Abholung entstandene Objekte
var _events: Array = []
var _signals: Array = []        # ["msg"|"ann"|"over", ...]

# nur Thread
var _sim_signals: Array = []
var _last_id := 0

# nur Hauptthread
var _thread: Thread
var _wake := Semaphore.new()
var _acc := 0.0
var _cur: Dictionary = {}
var _next := 0                  # nächstes Objekt aus _cur, das noch übernommen werden muss


## Neues Spiel anlegen; liefert den Spiegel. Der Thread startet mit dem ersten Bild.
static func launch(cfg: Dictionary) -> GameState:
	var r := SimRunner.new()
	r.sim = GameState.new()
	r.sim.setup(cfg)
	r.mirror = GameState.new()
	r.mirror.remote = true      # nur Karte und Spieler anlegen, keine Einheiten
	r.mirror.setup(cfg)
	r.mirror.remote = false
	r.mirror.runner = r
	r.mirror.cmd_sink = r.submit
	r.mirror.add_child(r)
	r.sim.message.connect(func(pid: int, text: String): r._sim_signals.append(["msg", pid, text]))
	r.sim.announce.connect(func(pid: int, key: String, hx: int): r._sim_signals.append(["ann", pid, key, hx]))
	r.sim.game_over.connect(func(team: int):
		r._sim_signals.append(["over", team, r.sim.stats_data().duplicate(true)]))
	r.sync()
	return r.mirror


func _process(delta: float) -> void:
	pump(delta)


func _notification(what: int) -> void:
	# auch beim Löschen, falls das Spiel nie im Szenenbaum war: der Thread darf nie übrig bleiben
	if what == NOTIFICATION_EXIT_TREE or what == NOTIFICATION_PREDELETE:
		stop()


## Thread beenden (wartet höchstens auf den laufenden Schritt) und die Simulation freigeben
func stop() -> void:
	if _thread != null:
		_mx.lock()
		_quit = true
		_mx.unlock()
		_wake.post()
		_thread.wait_to_finish()
		_thread = null
	if sim != null:
		sim.free()
		sim = null


func submit(cmd: Dictionary) -> void:
	_mx.lock()
	_cmds.append(cmd.duplicate(true))
	_mx.unlock()


## Stand sofort ganz übernehmen. Nur solange der Thread noch nicht läuft.
func sync() -> void:
	assert(_thread == null)
	_publish()
	_take()
	_apply(_cur["id"].size())


# ---------------------------------------------------------------- Thread

func _loop() -> void:
	while true:
		_wake.wait()
		while true:
			_mx.lock()
			var quit := _quit
			var go := _due > 0
			if go:
				_due -= 1
				sim.commands.append_array(_cmds)
				_cmds = []
			_mx.unlock()
			if quit:
				return
			if not go:
				break
			if not sim.running:
				continue
			if before_step.is_valid():
				before_step.call()
			sim.step(Defs.TICK)
			_publish()


## Kopie des Stands für den Hauptthread ablegen
func _publish() -> void:
	var es := sim.ents.values()
	var n := es.size()
	var ids := PackedInt32Array()
	var hexes := PackedInt32Array()
	var pos := PackedVector3Array()
	var vals := PackedFloat32Array()     # hp, Blickrichtung, Zielrichtung
	var marks := PackedByteArray()       # Auto-Modus + 8 * Verband
	ids.resize(n)
	hexes.resize(n)
	pos.resize(n)
	vals.resize(n * 3)
	marks.resize(n)
	var fresh: Array = []
	var last := _last_id
	for k in n:
		var e: Entity = es[k]
		ids[k] = e.id
		hexes[k] = e.hex
		pos[k] = e.pos
		var j := k * 3
		vals[j] = e.hp
		vals[j + 1] = e.facing
		vals[j + 2] = e.aim
		marks[k] = e.auto_mode + 8 * e.squad
		if e.id > last:
			fresh.append([e.id, e.type, e.owner_id, e.is_bld])
			_last_id = maxi(_last_id, e.id)
	var pl: Array = []
	for p: PlayerState in sim.players:
		var a := [p.income, p.tiles, p.res_tiles, p.percent, p.alive]
		if not p.is_ai:
			a.append_array([p.credits, p.queues.duplicate(true), p.rally.duplicate(), p.new_auto,
				p.prod_squad, p.counts.duplicate(), p.visible.duplicate(), p.explored.duplicate()])
		pl.append(a)
	var g := sim.grid
	var frame := {"t": sim.time, "id": ids, "hex": hexes, "pos": pos, "val": vals, "mark": marks, "pl": pl,
		"own": g.tile_owner.duplicate(), "ctl": g.control.duplicate(), "cap": g.capturer.duplicate(),
		"bld": g.building.duplicate(), "occ": g.occ.duplicate()}
	var evs := sim.events
	sim.events = []
	var sigs := _sim_signals
	_sim_signals = []
	_mx.lock()
	_frame = frame
	_new.append_array(fresh)
	_events.append_array(evs)
	_signals.append_array(sigs)
	_mx.unlock()


# ---------------------------------------------------------------- Hauptthread

## Jedes Bild: Zeit an den Thread weitergeben und den neuesten Stand häppchenweise übernehmen
func pump(delta: float) -> void:
	if sim == null:
		return
	if _thread == null:
		_thread = Thread.new()
		_thread.start(_loop)
	delta = minf(delta, 1.0) * mirror.speed
	var live := mirror.running and not mirror.paused
	var add := 0
	if live:
		_acc += delta
		add = int(_acc / Defs.TICK)
		_acc -= add * Defs.TICK
	_mx.lock()
	# Rückstand begrenzen; bei erhöhtem Spieltempo (Engine.time_scale) sind mehr Schritte je Bild normal
	_due = mini(_due + add, maxi(MAX_DUE, add * 2)) if live else 0
	_mx.unlock()
	if add > 0:
		_wake.post()
	if _next >= _cur["id"].size():
		_take()
	_apply(ceili(_cur["id"].size() * delta / Defs.TICK * APPLY_RESERVE))


## Neuesten Stand abholen. Alles außer den Werten der Einheiten gilt sofort.
func _take() -> void:
	_mx.lock()
	var d := _frame
	_frame = {}
	var fresh := _new
	_new = []
	var evs := _events
	_events = []
	var sigs := _signals
	_signals = []
	_mx.unlock()
	if d.is_empty():
		return
	_cur = d
	_next = 0
	mirror.frame = d
	mirror.time = d["t"]
	var g := mirror.grid
	g.tile_owner = d["own"]
	g.control = d["ctl"]
	g.capturer = d["cap"]
	g.building = d["bld"]
	g.occ = d["occ"]
	for k in mirror.players.size():
		var p: PlayerState = mirror.players[k]
		var a: Array = d["pl"][k]
		p.income = a[0]
		p.tiles = a[1]
		p.res_tiles = a[2]
		p.percent = a[3]
		p.alive = a[4]
		if a.size() > 5:
			p.credits = a[5]
			p.queues = a[6]
			p.rally = a[7]
			p.new_auto = a[8]
			p.prod_squad = a[9]
			p.counts = a[10]
			p.visible = a[11]
			p.explored = a[12]
	_update_list(d, fresh)
	mirror.events.append_array(evs)
	for s in sigs:
		match s[0]:
			"msg":
				mirror.message.emit(s[1], s[2])
			"ann":
				mirror.announce.emit(s[1], s[2], s[3])
			"over":
				_apply(_cur["id"].size())
				mirror.running = false
				mirror.winner = s[1]
				mirror.apply_stats(s[2])
				mirror.game_over.emit(s[1])


## Neue Objekte anlegen, verschwundene entfernen
func _update_list(d: Dictionary, fresh: Array) -> void:
	var ids: PackedInt32Array = d["id"]
	for a in fresh:
		var k := ids.bsearch(a[0])   # Nummern steigen, die Liste ist also sortiert
		if k >= ids.size() or ids[k] != a[0]:
			continue   # zwischen zwei Abholungen entstanden und schon wieder gefallen
		var e := Entity.new()
		e.id = a[0]
		e.kind = "building" if a[3] else "unit"
		e.type = a[1]
		e.def = Defs.get_def(a[1])
		e.max_hp = float(e.def["hp"])
		e.owner_id = a[2]
		mirror.ents[e.id] = e
		_set_values(e, d, k)
	if mirror.ents.size() == ids.size():
		return
	var there := {}
	for id in ids:
		there[id] = true
	for id in mirror.ents.keys():
		if not there.has(id):
			mirror.ents[id].dead = true
			mirror.ents.erase(id)


func _set_values(e: Entity, d: Dictionary, k: int) -> void:
	e.hex = d["hex"][k]
	e.pos = d["pos"][k]
	e.hp = d["val"][k * 3]
	e.facing = d["val"][k * 3 + 1]
	e.aim = d["val"][k * 3 + 2]
	e.auto_mode = d["mark"][k] % 8
	e.squad = d["mark"][k] / 8


## Werte der nächsten 'count' Objekte übernehmen
func _apply(count: int) -> void:
	var ids: PackedInt32Array = _cur["id"]
	var hexes: PackedInt32Array = _cur["hex"]
	var pos: PackedVector3Array = _cur["pos"]
	var vals: PackedFloat32Array = _cur["val"]
	var marks: PackedByteArray = _cur["mark"]
	var ents := mirror.ents
	var upto := mini(ids.size(), _next + count)
	for k in range(_next, upto):
		# wie _set_values(), hier ausgeschrieben, weil es für alle Einheiten läuft
		var e: Entity = ents[ids[k]]
		e.hex = hexes[k]
		e.pos = pos[k]
		var j := k * 3
		e.hp = vals[j]
		e.facing = vals[j + 1]
		e.aim = vals[j + 2]
		var m := marks[k]
		e.auto_mode = m % 8
		e.squad = m / 8
	_next = upto
