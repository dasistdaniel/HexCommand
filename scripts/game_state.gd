class_name GameState
extends Node
## Autoritative Spielsimulation. Alle Spieleraktionen laufen als Befehle über
## submit_command(). So kann später ein Netzwerk-Host dieselben Befehle verarbeiten.

signal message(player_id: int, text: String)
signal game_over(winner_team: int)   # Team des Siegers, -1 = niemand
## Ereignisse für Ansagen/Töne (key z. B. "unit_ready", "base_attack", "tile_lost")
signal announce(player_id: int, key: String, hex: int)

var grid: HexGrid
var players: Array = []
var ents: Dictionary = {}
var next_id := 1
var commands: Array = []
var events: Array = []          # für die Grafik: Schüsse, Explosionen
var teams := PackedInt32Array()  # Spieler -> Team (wie players[i].team, schneller zu lesen)
var core := SimCore.new()       # C++-Teil (native/src/sim_core.h): bewegt Einheiten, sucht Ziele, schießt, erobert
var ais: Array = []
var win_percent := 60.0
var walkable_total := 1
var running := false
var paused := false
var speed := 1.0               # Spieltempo (Zuschauer bei KI gegen KI: 1, 2 oder 4)
var winner := -1               # Siegerteam
var time := 0.0
## Mehrspieler-Client: keine eigene Simulation, Zustand kommt vom Server (NetClient.apply_snapshot)
var remote := false
var cmd_sink: Callable          # Befehle nicht selbst ausführen, sondern weitergeben (Server, SimRunner)
## Spiegel eines Spiels, das in einem eigenen Thread gerechnet wird (siehe SimRunner)
var runner: SimRunner
var frame: Dictionary = {}      # nur mit runner: neuester Stand aller Objekte, siehe unit_frame()
var _frame_time := -1.0

## Kartenanteil über die Zeit: [Zeit, [Prozent je Spieler]], alle HIST_STEP Sekunden
var history: Array = []
const HIST_STEP := 5.0
var _hist_t := 0.0
var _acc := 0.0
var _busy := false             # ein Schritt ist begonnen, aber noch nicht zu Ende gerechnet
var _work_n := 0               # Objekte, die in diesem Schritt dran sind
var _ai_i := 0
const AI_WEIGHT := 40          # eine KI zählt beim Verteilen so viel wie 40 Einheiten
var _income_t := 0.0
var _stats_t := 0.0
var _vis_t := 0.0
var _auto_t := 0.0
var _next_group := 1
var _auto_claims: Dictionary = {}   # Spieler -> {Feld: Ablaufzeit}


func setup(cfg: Dictionary) -> void:
	grid = HexGrid.new(cfg["w"], cfg["h"])
	var pcfgs: Array = cfg["players"]
	var starts: Array = MapGen.generate_hex(grid, cfg["seed"], pcfgs.size()) if cfg.get("hex", false) \
		else MapGen.generate(grid, cfg["seed"], pcfgs.size())
	grid.setup_astar()
	_setup_core()
	win_percent = cfg["win"]
	walkable_total = 0
	for i in grid.n:
		if grid.terrain_ok(i):
			walkable_total += 1
	for pi in pcfgs.size():
		var pc: Dictionary = pcfgs[pi]
		var p := PlayerState.new(pi, pc["name"], pc["color"], pc["faction"], pc["ai"], grid.n)
		p.team = int(pc.get("team", pi))
		p.credits = Defs.START_CREDITS
		p.new_auto = 0 if pc["ai"] else 2
		p.prod_group = _next_group
		_next_group += 1
		if pc["ai"]:
			var diff: int = pc.get("difficulty", 1)
			p.difficulty = diff
			p.income_mult = [0.75, 1.0, 1.3][diff]
			p.speed_mult = [0.8, 1.0, 1.25][diff]
		players.append(p)
		teams.append(p.team)
	if remote:
		running = true
		return
	# Startplätze nach Team vergeben: Verbündete starten nebeneinander
	var order: Array = range(players.size())
	order.sort_custom(func(a, b): return players[a].team < players[b].team or (players[a].team == players[b].team and a < b))
	for oi in order.size():
		var pi: int = order[oi]
		var s: int = starts[oi]
		for j in grid.in_radius(s, 2):
			if grid.terrain_ok(j):
				grid.tile_owner[j] = pi
				grid.control[j] = 100.0
		var b := spawn_building(pi, "bauhof", s)
		for k in 4:
			var t := "schuetze" if k < 3 else "buggy"
			var hx := _free_hex_near(s, int(Defs.UNITS[t]["slots"]))
			if hx >= 0:
				spawn_unit(pi, t, hx, b.pos)
		if players[pi].is_ai:
			ais.append(AIPlayer.new(self, pi))
	_rebuild_hex_units()
	_update_counts()
	_update_stats()
	_update_visibility()
	running = true


func _setup_core() -> void:
	# Plätze der Einheiten innerhalb eines Felds
	var inf := PackedVector2Array([Vector2.ZERO])
	for k in 6:
		inf.append(Vector2.from_angle(PI / 3.0 * k + PI / 6.0) * 0.34)
	for k in 12:
		inf.append(Vector2.from_angle(PI / 6.0 * k) * 0.64)
	var veh := PackedVector2Array([Vector2(-0.36, -0.34), Vector2(0.36, 0.34), Vector2(0.36, -0.34), Vector2(-0.36, 0.34), Vector2.ZERO])
	core.setup(self, grid, {"hex_w": Defs.HEX_W, "fly_height": Defs.FLY_HEIGHT, "capacity": Defs.HEX_CAPACITY,
		"cap_base": Defs.CAPTURE_BASE, "cap_per_power": Defs.CAPTURE_PER_POWER, "cap_max": Defs.CAPTURE_MAX}, inf, veh)


func submit_command(cmd: Dictionary) -> void:
	if cmd_sink.is_valid():
		cmd_sink.call(cmd)
		return
	if remote:
		return
	commands.append(cmd)


func _process(delta: float) -> void:
	if not running or paused or remote or runner != null:
		return
	delta = minf(delta, 1.0) * speed
	_acc += delta
	while running:
		if not _busy:
			if _acc < Defs.TICK:
				return
			_acc -= Defs.TICK
			_step_begin(Defs.TICK)
		# Die Arbeit eines Schritts auf die Bilder bis zum nächsten verteilen: alles in einem
		# Bild würde bei vielen Einheiten 20-mal pro Sekunde ruckeln.
		var part := (_acc + delta) / Defs.TICK
		if not _step_work(Defs.TICK, part):
			return
		_step_end(Defs.TICK)


## Für die Anzeige: Stand aller Objekte, siehe SimCore.snapshot(). Leer, wenn es seit dem letzten
## Aufruf nichts Neues gibt.
func unit_frame() -> Dictionary:
	if runner != null:
		var f := frame
		frame = {}
		return f
	if time == _frame_time:
		return {}
	_frame_time = time
	return SimCore.snapshot(ents, next_id)


## Ganzen Simulationsschritt auf einmal rechnen
func step(dt: float) -> void:
	if _busy:
		_step_work(dt, 1.0)
		_step_end(dt)
	_step_begin(dt)
	_step_work(dt, 1.0)
	_step_end(dt)


func _step_begin(dt: float) -> void:
	_busy = true
	time += dt
	_rebuild_hex_units()
	_update_counts()
	_process_commands()
	_update_auto(dt)
	for p in players:
		if p.alive and p.away_t <= 0.0:   # Verbindung weg: Produktion ruht
			for cat in Defs.CATS:
				_update_queue(p, cat, dt)
	_income_t += dt
	if _income_t >= 1.0:
		_income_t -= 1.0
		for p in players:
			if p.alive:
				p.credits += p.income
				p.stats["earned"] += p.income
	_work_n = core.begin_work()
	_ai_i = 0


## KIs und Objekte bis zum Anteil part (0..1) des Schritts abarbeiten; true = alles erledigt
func _step_work(dt: float, part: float) -> bool:
	var ai_n := ais.size()
	var total := ai_n * AI_WEIGHT + _work_n
	var upto := total if part >= 1.0 else int(total * part)
	while _ai_i < ai_n and _ai_i * AI_WEIGHT < upto:
		ais[_ai_i].update(dt)
		_ai_i += 1
	return core.work(dt, upto - ai_n * AI_WEIGHT) and _ai_i >= ai_n


func _step_end(dt: float) -> void:
	_busy = false
	core.capture(dt)
	_stats_t += dt
	if _stats_t >= 0.5:
		_stats_t = 0.0
		_update_stats()
	_vis_t += dt
	if _vis_t >= 0.25:
		_vis_t = 0.0
		_update_visibility()
	if events.size() > 3000:
		events.clear()


# ---------------------------------------------------------------- Abfragen

func can_build(p: PlayerState, item: String) -> String:
	var d := Defs.get_def(item)
	if d.is_empty() or not d.get("buildable", true):
		return "Nicht baubar"
	var prod: String = Defs.PRODUCER[d["cat"]]
	if p.counts.get(prod, 0) == 0:
		return "Benötigt " + String(Defs.get_def(prod)["name"])
	for r in d["req"]:
		if p.counts.get(r, 0) == 0:
			return "Benötigt " + String(Defs.get_def(r)["name"])
	return ""


func can_place(p: PlayerState, item: String, hx: int) -> String:
	if hx < 0:
		return "Außerhalb der Karte"
	if not grid.walkable(hx):
		return "Hier kann nicht gebaut werden"
	if grid.tile_owner[hx] < 0 or not allied(grid.tile_owner[hx], p.id) or grid.control[hx] < 100.0:
		return "Nur auf eigenen oder verbündeten Feldern"
	if grid.resource[hx] == 1:
		return "Nicht auf Rohstofffeldern"
	if grid.occ[hx] > 0:
		return "Feld ist belegt"
	for e in ents.values():
		if e.kind == "building" and e.owner_id == p.id and e.type == "bauhof":
			if grid.dist(e.hex, hx) <= Defs.BUILD_RADIUS:
				return ""
	return "Außerhalb des Bauradius"


## Gleiches Team (oder derselbe Spieler)?
func allied(a: int, b: int) -> bool:
	if a == b:
		return true
	if a < 0 or b < 0:
		return false
	return teams[a] == teams[b]


func is_visible_to(e: Entity, pid: int) -> bool:
	if pid < 0:
		return true   # Zuschauer
	if allied(e.owner_id, pid):
		return true
	var p: PlayerState = players[pid]
	if p.is_ai:
		return true
	if e.kind == "building":
		return p.explored[e.hex] == 1
	var v: int = p.visible[e.hex]
	if v == 0:
		return false
	if grid.terrain[e.hex] == Defs.T_FOREST and v < 2 and not e.is_air():
		return false
	return true


func building_at(hx: int) -> Entity:
	if hx < 0:
		return null
	var id := grid.building[hx]
	if id == 0:
		return null
	return ents.get(id)


# ---------------------------------------------------------------- Erzeugen / Entfernen

func spawn_building(pid: int, type: String, hx: int) -> Entity:
	var e := Entity.new()
	e.id = next_id
	next_id += 1
	e.kind = "building"
	e.type = type
	e.def = Defs.BUILDINGS[type]
	e.owner_id = pid
	e.hp = float(e.def["hp"])
	e.max_hp = e.hp
	e.hex = hx
	e.pos = grid.center(hx)
	grid.building[hx] = e.id
	grid.set_blocked(hx, true)
	grid.tile_owner[hx] = pid
	grid.control[hx] = 100.0
	grid.capturer[hx] = -1
	ents[e.id] = e
	core.add(e)
	return e


func spawn_unit(pid: int, type: String, hx: int, from_pos: Vector3) -> Entity:
	var e := Entity.new()
	e.id = next_id
	next_id += 1
	e.kind = "unit"
	e.type = type
	e.def = Defs.UNITS[type]
	e.owner_id = pid
	e.hp = float(e.def["hp"])
	e.max_hp = e.hp
	e.hex = hx
	e.goal = hx
	e.pos = from_pos
	e.facing = fmod(e.id * 2.4, TAU)   # bunt gemischt, ohne den gemeinsamen Zufall (Threads)
	grid.occ[hx] += int(e.def["slots"])
	ents[e.id] = e
	core.add(e)
	return e


# ---------------------------------------------------------------- Befehle

func _process_commands() -> void:
	var cmds := commands
	commands = []
	for c in cmds:
		_exec(c)


func _exec(c: Dictionary) -> void:
	var pid: int = c.get("player", -1)
	if pid < 0 or pid >= players.size() or not players[pid].alive:
		return
	var p: PlayerState = players[pid]
	var ctype := String(c.get("type", ""))
	if ctype in ["move", "attack", "stop", "deploy"]:
		for u in _owned_units(pid, c.get("units", [])):
			u.auto_mode = 0
	match ctype:
		"auto":
			_cmd_auto(pid, c["units"], int(c["level"]))
		"squad":
			_cmd_squad(pid, c["units"], int(c["squad"]), c.get("add", false))
		"prod_squad":
			p.prod_squad = clampi(int(c["squad"]), 0, 9)
		"new_auto":
			p.new_auto = clampi(int(c["level"]), 0, 3)
		"move":
			_cmd_move(pid, c["units"], c["hex"], c.get("amove", false))
		"attack":
			var t: Entity = ents.get(c["target"])
			if t == null or allied(t.owner_id, pid):
				return
			for u in _owned_units(pid, c["units"]):
				if float(u.def["dmg"]) > 0.0 and _can_hit(u, t):
					u.order = {"type": "attack", "target": t.id}
					u.repath_t = 0.0
		"stop":
			for u in _owned_units(pid, c["units"]):
				u.order = {}
				u.path.clear()
				u.target_id = 0
		"deploy":
			for u in _owned_units(pid, c["units"]):
				if u.def.get("mcv", false):
					u.order = {"type": "deploy"}
		"rally":
			p.rally[c["cat"]] = c["hex"]
		"queue":
			_cmd_queue(p, c["item"])
		"cancel":
			_cmd_cancel(p, c["item"])
		"place":
			_cmd_place(p, c["item"], c["hex"])


func _owned_units(pid: int, ids: Array) -> Array:
	var out: Array = []
	for id in ids:
		var e: Entity = ents.get(id)
		if e != null and not e.dead and e.kind == "unit" and e.owner_id == pid:
			out.append(e)
	return out


func _cmd_move(pid: int, ids: Array, hx: int, amove: bool) -> void:
	var units := _owned_units(pid, ids)
	if units.is_empty() or hx < 0 or hx >= grid.n:
		return
	var dests := _distribute(units, hx)
	var air_n := 0
	for u in units:
		if u.is_air():
			air_n += 1
	var fliers := 0
	for u in units:
		u.order = {"type": "amove" if amove else "move"}
		u.target_id = 0
		if u.is_air():
			# mehrere Flieger über demselben Feld: im Kreis verteilt, bei vielen in zwei Ringen
			if air_n == 1:
				u.slot = Vector2.ZERO
			else:
				var ring := 0.6 if fliers < 6 else 1.25
				u.slot = Vector2.from_angle(TAU * fliers / float(mini(air_n, 6))) * ring
			fliers += 1
		_move_to(u, dests[u.id])


## Verteilt eine Gruppe auf Felder rund um das Ziel, jedes Feld bis zur Kapazitätsgrenze.
func _distribute(units: Array, hx: int) -> Dictionary:
	var group := {}
	for u in units:
		group[u.id] = true
	var cands: Array[int] = []
	var seen := {hx: true}
	var queue: Array[int] = [hx]
	var head := 0
	while head < queue.size() and cands.size() < 60:
		var c := queue[head]
		head += 1
		if grid.walkable(c):
			cands.append(c)
		for nb in grid.nbs[c]:
			if not seen.has(nb) and grid.terrain_ok(nb):
				seen[nb] = true
				queue.append(nb)
	var free := {}
	for c in cands:
		var f := Defs.HEX_CAPACITY - grid.occ[c]
		for u in units:
			if u.hex == c or u.next_hex == c:
				f += int(u.def["slots"])
		free[c] = f
	var sorted := units.duplicate()
	sorted.sort_custom(func(a, b): return grid.dist(a.hex, hx) < grid.dist(b.hex, hx))
	var out := {}
	for u in sorted:
		var s := int(u.def["slots"])
		out[u.id] = hx
		if u.is_air():
			continue   # fliegt genau zum Ziel, egal welches Gelände
		for c in cands:
			if free[c] >= s:
				free[c] -= s
				out[u.id] = c
				break
	return out


## Verband n festlegen (add = false: ersetzt den Verband) oder Einheiten hinzufügen.
## Eine Einheit gehört immer nur zu einem Verband, dadurch werden Verbände zusammengelegt.
func _cmd_squad(pid: int, ids: Array, n: int, add: bool) -> void:
	n = clampi(n, 0, 9)
	var units := _owned_units(pid, ids)
	if n > 0 and not add:
		var keep := {}
		for u in units:
			keep[u.id] = true
		for e in ents.values():
			if e.kind == "unit" and e.owner_id == pid and e.squad == n and not keep.has(e.id):
				e.squad = 0
	for u in units:
		u.squad = n


func _cmd_auto(pid: int, ids: Array, level: int) -> void:
	var units := _owned_units(pid, ids).filter(func(u): return float(u.def["power"]) > 0.0)
	if units.is_empty():
		return
	var avg := Vector3.ZERO
	for u in units:
		avg += u.pos
	avg /= units.size()
	var anchor := grid.pick(avg.x, avg.z)
	if anchor < 0 or not grid.terrain_ok(anchor):
		anchor = units[0].hex
	var gid := _next_group
	_next_group += 1
	for u in units:
		u.auto_mode = clampi(level, 0, 3)
		u.auto_anchor = anchor
		u.auto_group = gid
		if level > 0 and u.order.get("type", "") != "attack":
			u.order = {}
			u.path.clear()
	_auto_t = 0.0


## Steuert Einheiten im Auto-Modus: untätige Trupps suchen sich das nächste Feld zum Erobern.
func _update_auto(dt: float) -> void:
	_auto_t -= dt
	if _auto_t > 0.0:
		return
	_auto_t = 1.0
	for pid in _auto_claims.keys():
		var cl: Dictionary = _auto_claims[pid]
		for k in cl.keys():
			if cl[k] < time or (allied(grid.tile_owner[k], pid) and grid.control[k] >= 100.0):
				cl.erase(k)
	var groups := {}
	for e in ents.values():
		if e.kind != "unit" or e.auto_mode <= 0:
			continue
		if not e.order.is_empty() or e.next_hex >= 0 or not e.path.is_empty():
			continue
		if not allied(grid.tile_owner[e.hex], e.owner_id) or grid.control[e.hex] < 100.0:
			continue   # Feld wird noch erobert: bleiben
		if not groups.has(e.auto_group):
			groups[e.auto_group] = []
		groups[e.auto_group].append(e)
	for gid in groups.keys():
		var idle: Array = groups[gid]
		while not idle.is_empty():
			var lead: Entity = idle.pop_back()
			var squad: Array = [lead]
			for k in range(idle.size() - 1, -1, -1):
				if squad.size() >= 5:
					break
				if grid.dist(idle[k].hex, lead.hex) <= 2:
					squad.append(idle[k])
					idle.remove_at(k)
			var tgt := _auto_target(lead.owner_id, lead.hex, lead.auto_anchor, lead.auto_mode)
			if tgt < 0:
				continue
			if not _auto_claims.has(lead.owner_id):
				_auto_claims[lead.owner_id] = {}
			_auto_claims[lead.owner_id][tgt] = time + 30.0
			var dests := _distribute(squad, tgt)
			for u in squad:
				u.order = {"type": "amove"}
				_move_to(u, dests[u.id])


func _auto_target(pid: int, from: int, anchor: int, level: int) -> int:
	var radius: int = [0, 3, 6, 10][level]
	var claims: Dictionary = _auto_claims.get(pid, {})
	var passes := 1 if level == 1 else 3
	var team := teams[pid]
	var tile_owner := grid.tile_owner
	var control := grid.control
	for pass_i in passes:
		var r := radius * (pass_i + 1)
		var best := -1
		var best_s := INF
		for i in grid.in_radius(anchor, r):
			var own := tile_owner[i]
			var friendly := own >= 0 and teams[own] == team
			if friendly and control[i] >= 100.0:
				continue   # der häufigste Fall zuerst
			if not grid.walkable(i) or claims.has(i):
				continue
			if level == 1 and own >= 0 and not friendly:
				continue
			if level < 3 and core.enemy_on(i, pid):
				continue
			var s := float(grid.dist(from, i)) + float((i * 7919) % 100) * 0.003
			if grid.resource[i] == 1:
				s -= 4.0
			if own >= 0 and not friendly:
				s -= 0.5
			if s < best_s:
				best_s = s
				best = i
		if best >= 0:
			return best
	return -1


func _move_to(u: Entity, dest: int) -> void:
	u.goal = dest
	if u.is_air():
		u.path = [dest]   # Luftlinie; wird bei Ankunft geleert
		return
	var start := u.next_hex if u.next_hex >= 0 else u.hex
	u.path = grid.find_path(start, dest)
	u.wait_t = 0.0


func _cmd_queue(p: PlayerState, item: String) -> void:
	var reason := can_build(p, item)
	if reason != "":
		message.emit(p.id, reason)
		return
	var d := Defs.get_def(item)
	var q: Dictionary = p.queues[d["cat"]]
	if d["cat"] == "bld":
		if q["item"] != "":
			message.emit(p.id, "Der Bauhof ist beschäftigt")
			return
		q["item"] = item
		q["progress"] = 0.0
		q["ready"] = false
	else:
		var total: int = q["list"].size() + (1 if q["item"] != "" else 0)
		if total >= 10:
			message.emit(p.id, "Warteschlange voll")
			return
		if q["item"] == "":
			q["item"] = item
			q["progress"] = 0.0
			q["ready"] = false
		else:
			q["list"].append(item)


func _cmd_cancel(p: PlayerState, item: String) -> void:
	var d := Defs.get_def(item)
	if d.is_empty():
		return
	var q: Dictionary = p.queues[d["cat"]]
	var lst: Array = q["list"]
	var k := lst.rfind(item)
	if k >= 0:
		lst.remove_at(k)
		return
	if q["item"] == item:
		p.credits += float(q["progress"])
		q["item"] = ""
		q["progress"] = 0.0
		q["ready"] = false
		message.emit(p.id, "Abgebrochen")


func _cmd_place(p: PlayerState, item: String, hx: int) -> void:
	var q: Dictionary = p.queues["bld"]
	if q["item"] != item or not q["ready"]:
		return
	var reason := can_place(p, item, hx)
	if reason != "":
		message.emit(p.id, reason)
		return
	spawn_building(p.id, item, hx)
	p.stats["bld"] += 1
	q["item"] = ""
	q["progress"] = 0.0
	q["ready"] = false


# ---------------------------------------------------------------- Produktion

func _update_counts() -> void:
	var counts := core.building_counts(players.size())
	for p in players:
		p.counts = counts[p.id]


func _update_queue(p: PlayerState, cat: String, dt: float) -> void:
	var q: Dictionary = p.queues[cat]
	if q["item"] == "":
		var lst: Array = q["list"]
		if lst.is_empty():
			return
		q["item"] = lst.pop_front()
		q["progress"] = 0.0
		q["ready"] = false
	if p.counts.get(Defs.PRODUCER[cat], 0) == 0:
		return
	var d := Defs.get_def(q["item"])
	if q["ready"]:
		if cat != "bld" and _spawn_produced(p, q["item"]):
			q["item"] = ""
			q["progress"] = 0.0
			q["ready"] = false
		return
	var cost := float(d["cost"])
	var rate := cost / float(d["time"]) * p.speed_mult
	var spend := minf(minf(rate * dt, cost - float(q["progress"])), p.credits)
	if spend > 0.0:
		p.credits -= spend
		q["progress"] = float(q["progress"]) + spend
	elif p.credits < 1.0:
		announce.emit(p.id, "low_funds", -1)
	if float(q["progress"]) >= cost - 0.01:
		q["ready"] = true
		if cat == "bld":
			message.emit(p.id, String(d["name"]) + " fertig – zum Platzieren anklicken")
			announce.emit(p.id, "building_ready", -1)


func _spawn_produced(p: PlayerState, item: String) -> bool:
	var d := Defs.get_def(item)
	var prod: String = Defs.PRODUCER[d["cat"]]
	var b: Entity = null
	for e in ents.values():
		if e.kind == "building" and e.owner_id == p.id and e.type == prod:
			b = e
			break
	if b == null:
		return false
	var hx := _free_hex_near(b.hex, int(d["slots"]))
	if hx < 0:
		return false
	var u := spawn_unit(p.id, item, hx, b.pos)
	if u.is_air():
		_move_to(u, hx)   # hebt vom Flugplatz ab und schwebt daneben
	p.stats["units"] += 1
	var joined := false
	if p.prod_squad > 0 and float(d["power"]) > 0.0:
		# Verstärkung: zum Verband laufen und dessen Auto-Modus übernehmen
		u.squad = p.prod_squad
		var mate: Entity = null
		for e in ents.values():
			if e.kind == "unit" and e.owner_id == p.id and e.squad == p.prod_squad and e.id != u.id:
				if mate == null or (mate.auto_mode == 0 and e.auto_mode > 0):
					mate = e
		if mate != null:
			joined = true
			u.order = {"type": "move"}
			_move_to(u, _distribute([u], mate.hex)[u.id])
			u.auto_mode = mate.auto_mode
			u.auto_anchor = mate.auto_anchor
			u.auto_group = mate.auto_group
	if not joined:
		var r: int = p.rally.get(d["cat"], -1)
		if r >= 0:
			u.order = {"type": "move"}
			_move_to(u, _distribute([u], r)[u.id])
		if p.new_auto > 0 and float(d["power"]) > 0.0:
			u.auto_mode = p.new_auto
			u.auto_anchor = r if r >= 0 else hx
			u.auto_group = p.prod_group
	message.emit(p.id, String(d["name"]) + " bereit")
	announce.emit(p.id, "unit_ready", hx)
	return true


## Freies Feld bei center_hex, am liebsten zur Kartenmitte hin; -1 = keins
func _free_hex_near(center_hex: int, slots: int) -> int:
	return core.free_hex_near(center_hex, slots)


# ---------------------------------------------------------------- Einheiten

## Wer steht wo: Stand zu Beginn des Schritts, mit dem core rechnet
func _rebuild_hex_units() -> void:
	core.rebuild(ents)


## Baufahrzeug ist am Ziel (ruft core auf)
func _deploy(u: Entity) -> void:
	var hx := u.hex
	var slots := int(u.def["slots"])
	u.order = {}
	if grid.building[hx] != 0 or not grid.terrain_ok(hx) or grid.resource[hx] == 1 or grid.occ[hx] > slots:
		message.emit(u.owner_id, "Hier kann kein Bauhof aufgebaut werden (Feld muss frei sein)")
		return
	grid.occ[hx] -= slots
	u.dead = true
	ents.erase(u.id)
	spawn_building(u.owner_id, "bauhof", hx)
	players[u.owner_id].stats["bld"] += 1
	for j in grid.nbs[hx]:
		if grid.terrain_ok(j) and grid.tile_owner[j] < 0:
			grid.tile_owner[j] = u.owner_id
			grid.control[j] = 100.0
			grid.capturer[j] = -1
	message.emit(u.owner_id, "Bauhof aufgebaut")
	announce.emit(u.owner_id, "mcv_deployed", hx)


# ---------------------------------------------------------------- Kampf

func _in_range(src: Entity, t: Entity) -> bool:
	return core.in_range(src, t)


## Fliegende Ziele trifft nur, wer Luftabwehr hat
func _can_hit(src: Entity, t: Entity) -> bool:
	return not t.air or src.aa


# ---------------------------------------------------------------- Statistik, Sicht, Sieg

func _update_stats() -> void:
	var tiles := PackedInt32Array()
	var res_tiles := PackedInt32Array()
	tiles.resize(players.size())
	res_tiles.resize(players.size())
	var tile_owner := grid.tile_owner
	for i in grid.n:
		var o := tile_owner[i]
		if o >= 0:
			tiles[o] += 1
			if grid.resource[i] == 1:
				res_tiles[o] += 1
	for p in players:
		p.tiles = tiles[p.id]
		p.res_tiles = res_tiles[p.id]
	var has := {}
	for e: Entity in ents.values():
		has[e.owner_id] = true
	var alive: Array = []
	for p in players:
		p.income = (p.tiles * Defs.INCOME_TILE + p.res_tiles * Defs.INCOME_RESOURCE) * p.income_mult
		p.percent = 100.0 * p.tiles / walkable_total
		if p.alive and not p.left and not has.has(p.id):
			p.alive = false
			message.emit(-1, p.pname + " wurde vernichtet")
			announce.emit(-1, "player_defeated", -1)
		if p.alive:
			alive.append(p)
	if not running:
		return
	if history.is_empty() or time - _hist_t >= HIST_STEP:
		_sample_history()
	# Sieg pro Team: Felder aller Teammitglieder zählen zusammen (auch ausgeschiedener)
	var tperc := {}
	for p in players:
		tperc[p.team] = tperc.get(p.team, 0.0) + p.percent
	var alive_teams := {}
	for p in alive:
		alive_teams[p.team] = true
	for tm in alive_teams.keys():
		if tperc[tm] >= win_percent:
			_end(tm)
			return
	if alive_teams.size() == 1:
		_end(alive_teams.keys()[0])
	elif alive_teams.is_empty():
		_end(-1)


## Prozentanteil eines Teams an der Karte
func team_percent(team: int) -> float:
	var t := 0.0
	for p in players:
		if p.team == team:
			t += p.percent
	return t


## Verbindung eines Spielers weg (secs > 0) bzw. wieder da (secs = 0). Solange er fehlt,
## bleiben seine Einheiten stehen und wehren sich nur, die Produktion ruht.
func player_away(pid: int, secs: float) -> void:
	if pid < 0 or pid >= players.size():
		return
	var p: PlayerState = players[pid]
	p.away_t = secs
	if secs > 0.0:
		for e in ents.values():
			if e.owner_id == pid and e.kind == "unit":
				e.auto_mode = 0
				e.order = {}
				e.path.clear()


## Spieler scheidet aus dem Mehrspieler-Spiel aus (verlassen oder nicht rechtzeitig zurück):
## seine Einheiten und Gebäude verschwinden, seine Felder zählen weiter für das Team,
## bis Gegner sie erobern.
func player_left(pid: int, reason := "hat das Spiel verlassen") -> void:
	if pid < 0 or pid >= players.size():
		return
	var p: PlayerState = players[pid]
	if p.left:
		return
	p.left = true
	p.alive = false
	p.away_t = 0.0
	for cat in Defs.CATS:
		p.queues[cat] ={"item": "", "progress": 0.0, "ready": false, "list": []}
	for e in ents.values():
		if e.owner_id == pid:
			_remove(e)
	message.emit(-1, "%s %s" % [p.pname, reason])
	_update_stats()


## Entfernt ein Objekt ohne Explosion und ohne Verlust-Statistik
func _remove(e: Entity) -> void:
	if e.dead:
		return
	e.dead = true
	if e.kind == "unit":
		var s := int(e.def["slots"])
		grid.occ[e.hex] -= s
		if e.next_hex >= 0:
			grid.occ[e.next_hex] -= s
	else:
		grid.building[e.hex] = 0
		grid.set_blocked(e.hex, false)
	ents.erase(e.id)


func _sample_history() -> void:
	_hist_t = time
	var row := PackedFloat32Array()
	for p in players:
		row.append(p.percent)
	history.append([time, row])


## Statistik für den Endbildschirm (auch zum Verschicken an die Spieler)
func stats_data() -> Dictionary:
	var st: Array = []
	for p in players:
		st.append(p.stats)
	return {"stats": st, "hist": history, "time": time}


func apply_stats(d: Dictionary) -> void:
	var st: Array = d.get("stats", [])
	for k in mini(st.size(), players.size()):
		players[k].stats = st[k]
	history = d.get("hist", [])
	time = float(d.get("time", time))


func _end(team: int) -> void:
	running = false
	winner = team
	_sample_history()
	game_over.emit(team)


## Sicht wird pro Team berechnet: Verbündete sehen, was die anderen sehen.
func _update_visibility() -> void:
	var team_rep := {}   # Team -> erster menschlicher Spieler, in dessen Sicht gerechnet wird
	for p in players:
		if p.is_ai:
			continue
		if not team_rep.has(p.team):
			team_rep[p.team] = p
			p.clear_visible()
	if team_rep.is_empty():
		return
	# je Team und Feld zählt nur die größte Sichtweite (viele Einheiten stehen auf demselben Feld)
	var sights := {}
	for tm in team_rep.keys():
		sights[tm] = {}
	for e in ents.values():
		var tm: int = players[e.owner_id].team
		if not sights.has(tm):
			continue
		var s := int(e.def.get("sight", 3))
		var by_hex: Dictionary = sights[tm]
		if s > by_hex.get(e.hex, -1):
			by_hex[e.hex] = s
	for tm in sights.keys():
		var rep: PlayerState = team_rep[tm]
		var vis := rep.visible
		var expl := rep.explored
		var by_hex: Dictionary = sights[tm]
		for hx in by_hex.keys():
			for j in grid.in_radius(hx, by_hex[hx] + grid.height[hx]):
				if vis[j] == 0:
					vis[j] = 1
					expl[j] = 1
			for j in grid.in_radius(hx, 1):
				vis[j] = 2
				expl[j] = 1
		rep.visible = vis
		rep.explored = expl
	for p in players:
		if p.is_ai:
			continue
		var rep: PlayerState = team_rep[p.team]
		if rep != p:
			p.visible = rep.visible.duplicate()
			p.explored = rep.explored.duplicate()
