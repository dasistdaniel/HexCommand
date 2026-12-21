class_name AIPlayer
extends RefCounted
## Einfache KI: baut die Basis aus, produziert Einheiten, erobert Felder in Gruppen
## und verteidigt die Basis. Sie nutzt dieselben Befehle wie ein menschlicher Spieler.

const WAVE_FIRST := 240.0      # Siegziel "Basis zerstören": erster Großangriff, danach alle WAVE_SECS
const WAVE_SECS := 75.0
const WAVE_MIN := 8
const GROUPS_PER_STEP := 2      # so viele Trupps bekommen je Simulationsschritt ein Ziel

var game: GameState
var pid: int
var rng := RandomNumberGenerator.new()
var _t := 0.0
var _taste: Array = []        # Gegner -> Zufallszahl 0..1, siehe _enemy_base()
var _def_t := 0.0
var _wave_t := WAVE_FIRST
var _step := 0                # nächster Teil der Planung: 0 Bauen, 1 Produktion, 2 Armee
var _idle: Array = []         # untätige Einheiten, die noch ein Ziel brauchen
var _resources := PackedInt32Array()
var claims: Dictionary = {}   # Zielfeld -> Ablaufzeit
var ban: Array = []           # Einheiten, die diese KI nicht baut (nur für tools/balance.gd)


func _init(g: GameState, player_id: int) -> void:
	game = g
	pid = player_id
	rng.randomize()
	_t = 1.0 + player_id * 0.3
	for k in g.players.size():
		_taste.append(rng.randf())
	for i in g.grid.n:
		if g.grid.resource[i] == 1:
			_resources.append(i)


## Geplant wird einmal pro Sekunde, aber auf mehrere Simulationsschritte verteilt:
## alles auf einmal würde bei vielen Einheiten ein sichtbares Ruckeln verursachen.
func update(dt: float) -> void:
	_t -= dt
	_def_t -= dt
	var p: PlayerState = game.players[pid]
	if not p.alive:
		return
	for k in GROUPS_PER_STEP:
		if _idle.is_empty():
			break
		_send_group()
	if _t > 0.0:
		return
	match _step:
		0: _build(p)
		1: _produce(p)
		2: _army()
	_step = (_step + 1) % 3
	if _step == 0:
		_t += 1.0


func _cmd(c: Dictionary) -> void:
	c["player"] = pid
	game.submit_command(c)


func _my_units() -> Array:
	return game.core.units(pid)


func _my_buildings(type: String = "") -> Array:
	return game.core.buildings(pid, type)


## Bauhof des nächsten Gegners, -1 = keiner. Bei gleichem Abstand entscheidet eine feste Vorliebe je
## Spiel, sonst hätten es bei mehreren KIs alle auf denselben Spieler abgesehen.
func _enemy_base() -> int:
	var bases: Array = []
	var mine: Array = []
	for e: Entity in game.core.buildings(-1, "bauhof"):
		if e.owner_id == pid:
			mine.append(e.hex)
		elif not game.allied(e.owner_id, pid):
			bases.append(e)
	var best := -1
	var best_s := INF
	for b: Entity in bases:
		var s: float = _taste[b.owner_id]
		if not mine.is_empty():
			s += game.grid.dist(mine[0], b.hex)
		if s < best_s:
			best_s = s
			best = b.hex
	return best


# ---------------------------------------------------------------- Basisbau

func _build(p: PlayerState) -> void:
	if p.counts.get("bauhof", 0) == 0:
		for u in _my_units():
			if u.def.get("mcv", false) and u.order.is_empty():
				_cmd({"type": "deploy", "units": [u.id]})
		return
	var q: Dictionary = p.queues["bld"]
	if q["item"] != "":
		if q["ready"]:
			var hx := _build_spot(p, q["item"])
			if hx >= 0:
				_cmd({"type": "place", "item": q["item"], "hex": hx})
		return
	var want := {"kaserne": 1, "fabrik": 1, "turm": mini(5, 1 + int(game.time / 100.0)),
		"flugplatz": 1 if game.time > 240.0 and p.counts.get("turm", 0) >= 2 and not ("heli" in ban) else 0}
	for item in ["kaserne", "fabrik", "flugplatz", "turm"]:
		if p.counts.get(item, 0) < want[item] and game.can_build(p, item) == "":
			if p.credits >= float(Defs.BUILDINGS[item]["cost"]) * 0.5:
				_cmd({"type": "queue", "item": item})
			return


func _build_spot(p: PlayerState, item: String) -> int:
	var best := -1
	var best_s := INF
	var enemy := _enemy_base()
	for b in _my_buildings("bauhof"):
		for i in game.grid.in_radius(b.hex, Defs.BUILD_RADIUS):
			if game.can_place(p, item, i) != "":
				continue
			var crowded := false
			for j in game.grid.nbs[i]:
				if game.grid.building[j] != 0:
					crowded = true
					break
			if crowded:
				continue
			var s := game.grid.dist(i, b.hex) + rng.randf() * 0.8
			if item == "turm" and enemy >= 0:
				s = game.grid.dist(i, enemy) + rng.randf() * 1.5
			if s < best_s:
				best_s = s
				best = i
	return best


# ---------------------------------------------------------------- Produktion

## Einheit in Auftrag geben; gesperrte werden durch die Standardeinheit ihrer Art ersetzt
func _queue(item: String) -> void:
	if item in ban:
		item = "schuetze" if Defs.UNITS[item]["cat"] == "inf" else "panzer"
	if not (item in ban):
		_cmd({"type": "queue", "item": item})


func _produce(p: PlayerState) -> void:
	var qi: Dictionary = p.queues["inf"]
	# Pioniere für eingekreiste Rohstofffelder; sie finden dann selbst dorthin
	if p.credits > 500.0 and not ("pionier" in ban) and game.can_build(p, "pionier") == "" \
			and qi["item"] != "pionier" and not qi["list"].has("pionier"):
		var pioneers := game.core.count_units(pid, "pionier")
		if pioneers < 2:
			var sites := 0
			for i in _resources:
				if game.derrick_reason(pid, i) == "":
					sites += 1
			if sites > pioneers:
				_cmd({"type": "queue", "item": "pionier"})
	if game.can_build(p, "schuetze") == "" and qi["list"].size() < 3 and p.credits > 150.0:
		var ri := rng.randf()
		_queue("raketen" if ri < 0.3 else ("scharf" if ri < 0.42 else "schuetze"))
	# Hubschrauber: höchstens drei; dafür wird zeitweise auf Fahrzeuge verzichtet und gespart
	var qa: Dictionary = p.queues["air"]
	if game.can_build(p, "heli") == "" and qa["item"] == "" and not ("heli" in ban):
		if game.core.count_units(pid, "heli") < 3:
			if p.credits >= float(Defs.UNITS["heli"]["cost"]):
				_cmd({"type": "queue", "item": "heli"})
				return
			if int(game.time / 40.0) % 2 == 0:
				return
	var qv: Dictionary = p.queues["veh"]
	if game.can_build(p, "panzer") != "" or qv["list"].size() >= 2:
		return
	if p.counts.get("bauhof", 0) == 0:
		var has_mcv := false
		for u in _my_units():
			if u.def.get("mcv", false):
				has_mcv = true
		if not has_mcv:
			_cmd({"type": "queue", "item": "baufahrzeug"})
		return
	if p.credits > 600.0:
		# Flak nur, wenn die vorhandene Luftabwehr nicht reicht: ein Flakpanzer deckt zwei Flieger,
		# drei Raketentrupps einen. Höchstens zwei Flakpanzer, am Boden sind sie wenig wert.
		var my_flak := game.core.count_units(pid, "flak")
		var my_rockets := game.core.count_units(pid, "raketen")
		var rv := rng.randf()
		if my_flak < 2 and game.core.enemy_air(pid) > my_flak * 2 + my_rockets / 3:
			_queue("flak")
		else:
			_queue("panzer" if rv < 0.5 else ("artillerie" if rv < 0.68 else "buggy"))


# ---------------------------------------------------------------- Armee

func _army() -> void:
	_idle = []
	var g := game.grid
	# Verteidigung: Gegner nahe der eigenen Gebäude
	if _def_t <= 0.0:
		var threat := game.core.threat(pid, 5)   # Feld des ältesten Gegners nahe einem eigenen Gebäude
		if threat >= 0:
			_def_t = 6.0
			var near: Array = game.core.armed_units(pid).filter(func(u): return g.dist(u.hex, threat) <= 12)
			near.sort_custom(func(a, b): return g.dist(a.hex, threat) < g.dist(b.hex, threat))
			var ids: Array = []
			for u in near.slice(0, 8):
				ids.append(u.id)
			if not ids.is_empty():
				_cmd({"type": "move", "units": ids, "hex": threat, "amove": true})
				return

	if game.win_base() and game.time >= _wave_t:
		_wave()

	# Untätige Einheiten (auf gesichertem eigenen Feld) ziehen los, um Felder zu erobern
	for k in claims.keys():
		if claims[k] < game.time or (game.allied(g.tile_owner[k], pid) and g.control[k] >= 100.0):
			claims.erase(k)
	_idle = game.core.idle_units(pid)


## Großangriff auf den nächsten Bauhof: zwei Drittel der Bodentruppen, die nächsten zuerst
func _wave() -> void:
	var g := game.grid
	var goal := _enemy_base()
	var army: Array = game.core.armed_units(pid).filter(func(u): return not u.is_air())
	if goal < 0 or army.size() < WAVE_MIN:
		_wave_t = game.time + 10.0
		return
	_wave_t = game.time + WAVE_SECS
	army.sort_custom(func(a, b): return g.dist(a.hex, goal) < g.dist(b.hex, goal))
	_cmd({"type": "move", "units": army.slice(0, ceili(army.size() * 2.0 / 3.0)).map(func(u): return u.id), "hex": goal, "amove": true})


## Ohne Befehl und, bei Bodeneinheiten, auf gesichertem eigenen Feld
func _is_idle(u: Entity) -> bool:
	if u.dead or not u.order.is_empty() or u.next_hex >= 0 or not u.path.is_empty():
		return false
	var g := game.grid
	return u.is_air() or (game.allied(g.tile_owner[u.hex], pid) and g.control[u.hex] >= 100.0)


## Nächsten untätigen Trupp (bis 6 Einheiten nahe beieinander) oder Flieger losschicken
func _send_group() -> void:
	var g := game.grid
	var lead: Entity = _idle.pop_back()
	if not _is_idle(lead):   # seit der Planung gefallen oder schon beschäftigt
		return
	if lead.is_air():
		_send_air(lead)
		return
	var ids: Array = [lead.id]
	for k in range(_idle.size() - 1, -1, -1):
		if ids.size() >= 6:
			break
		var u: Entity = _idle[k]
		if not u.is_air() and g.dist(u.hex, lead.hex) <= 3 and _is_idle(u):
			ids.append(u.id)
			_idle.remove_at(k)
	var tgt := game.core.capture_target(pid, lead.hex, _resources, claims, rng)
	if tgt < 0:
		return
	claims[tgt] = game.time + 30.0
	_cmd({"type": "move", "units": ids, "hex": tgt, "amove": true})


## Flieger erobern nicht: sie jagen die nächste Einheit ohne Luftabwehr, sonst die Basis
func _send_air(u: Entity) -> void:
	var g := game.grid
	var prey := game.core.air_prey(pid, u.hex)
	if prey < 0:
		prey = _enemy_base()
	if prey >= 0 and g.dist(u.hex, prey) > 1:
		_cmd({"type": "move", "units": [u.id], "hex": prey, "amove": true})
