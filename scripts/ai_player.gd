class_name AIPlayer
extends RefCounted
## Einfache KI: baut die Basis aus, produziert Einheiten, erobert Felder in Gruppen
## und verteidigt die Basis. Sie nutzt dieselben Befehle wie ein menschlicher Spieler.

const GROUPS_PER_STEP := 2      # so viele Trupps bekommen je Simulationsschritt ein Ziel

var game: GameState
var pid: int
var rng := RandomNumberGenerator.new()
var _t := 0.0
var _taste: Array = []        # Gegner -> Zufallszahl 0..1, siehe _enemy_base()
var _def_t := 0.0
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
	var out: Array = []
	for e in game.ents.values():
		if e.kind == "unit" and e.owner_id == pid:
			out.append(e)
	return out


func _my_buildings(type: String = "") -> Array:
	var out: Array = []
	for e in game.ents.values():
		if e.kind == "building" and e.owner_id == pid and (type == "" or e.type == type):
			out.append(e)
	return out


## Bauhof des nächsten Gegners, -1 = keiner. Bei gleichem Abstand entscheidet eine feste Vorliebe je
## Spiel, sonst hätten es bei mehreren KIs alle auf denselben Spieler abgesehen.
func _enemy_base() -> int:
	var bases: Array = []
	var mine: Array = []
	for e: Entity in game.ents.values():
		if e.type == "bauhof":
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
	if game.can_build(p, "schuetze") == "" and qi["list"].size() < 3 and p.credits > 150.0:
		var ri := rng.randf()
		_queue("raketen" if ri < 0.3 else ("scharf" if ri < 0.42 else "schuetze"))
	# Hubschrauber: höchstens drei; dafür wird zeitweise auf Fahrzeuge verzichtet und gespart
	var qa: Dictionary = p.queues["air"]
	if game.can_build(p, "heli") == "" and qa["item"] == "" and not ("heli" in ban):
		var helis := 0
		for u in _my_units():
			if u.is_air():
				helis += 1
		if helis < 3:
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
		var enemy_air := 0
		var my_flak := 0
		var my_rockets := 0
		for e in game.ents.values():
			if e.kind != "unit":
				continue
			if e.owner_id == pid:
				if e.type == "flak":
					my_flak += 1
				elif e.type == "raketen":
					my_rockets += 1
			elif e.is_air() and not game.allied(e.owner_id, pid):
				enemy_air += 1
		var rv := rng.randf()
		if my_flak < 2 and enemy_air > my_flak * 2 + my_rockets / 3:
			_queue("flak")
		else:
			_queue("panzer" if rv < 0.5 else ("artillerie" if rv < 0.68 else "buggy"))


# ---------------------------------------------------------------- Armee

func _army() -> void:
	_idle.clear()
	var g := game.grid
	var mine: Array = []
	for e: Entity in game.ents.values():
		if e.owner_id == pid and e.armed and not e.is_bld:
			mine.append(e)

	# Verteidigung: Gegner nahe der eigenen Gebäude
	if _def_t <= 0.0:
		var threat := _threat()
		if threat >= 0:
			_def_t = 6.0
			var near: Array = mine.filter(func(u): return g.dist(u.hex, threat) <= 12)
			near.sort_custom(func(a, b): return g.dist(a.hex, threat) < g.dist(b.hex, threat))
			var ids: Array = []
			for u in near.slice(0, 8):
				ids.append(u.id)
			if not ids.is_empty():
				_cmd({"type": "move", "units": ids, "hex": threat, "amove": true})
				return

	# Untätige Einheiten (auf gesichertem eigenen Feld) ziehen los, um Felder zu erobern
	for k in claims.keys():
		if claims[k] < game.time or (game.allied(g.tile_owner[k], pid) and g.control[k] >= 100.0):
			claims.erase(k)
	for u in mine:
		if _is_idle(u):
			_idle.append(u)


## Feld des Gegners, der am längsten lebt und nahe an einem eigenen Gebäude steht, -1 = keiner
func _threat() -> int:
	var others := ~(1 << game.teams[pid])
	var first: Entity = null
	for b: Entity in _my_buildings():
		for j in game.grid.in_radius(b.hex, 5):
			if game.hex_teams[j] & others == 0:
				continue
			for e: Entity in game.hex_units.get(j, []):
				if not e.dead and not game.allied(e.owner_id, pid) and (first == null or e.id < first.id):
					first = e
	return first.hex if first != null else -1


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
	var tgt := _capture_target(lead.hex)
	if tgt < 0:
		return
	claims[tgt] = game.time + 30.0
	_cmd({"type": "move", "units": ids, "hex": tgt, "amove": true})


## Flieger erobern nicht: sie jagen die nächste Einheit ohne Luftabwehr, sonst die Basis
func _send_air(u: Entity) -> void:
	var g := game.grid
	var prey := -1
	var prey_s := INF
	var teams := game.teams
	var team := teams[pid]
	for en: Entity in game.ents.values():
		if en.is_bld or teams[en.owner_id] == team:
			continue
		var s := float(g.dist(u.hex, en.hex)) + (8.0 if en.aa else 0.0)
		if s < prey_s:
			prey_s = s
			prey = en.hex
	if prey < 0:
		prey = _enemy_base()
	if prey >= 0 and g.dist(u.hex, prey) > 1:
		_cmd({"type": "move", "units": [u.id], "hex": prey, "amove": true})


## Bestes Feld zum Erobern: nah, gern Rohstoffe, lieber gegnerisch als neutral.
## Rohstofffelder werden alle geprüft, die übrigen ringweise von innen nach außen, bis kein
## weiter entferntes mehr gewinnen kann (der Bonus für gegnerische Felder ist 1,5).
func _capture_target(from: int) -> int:
	var g := game.grid
	var best := -1
	var best_s := INF
	for i in _resources:
		if g.tile_owner[i] == pid and g.control[i] >= 100.0:
			continue
		var s := _capture_score(from, i)
		if s < best_s:
			best_s = s
			best = i
	var d := 0
	var tile_owner := g.tile_owner
	var control := g.control
	var resource := g.resource
	var teams := game.teams
	var team := teams[pid]
	while d - 1.5 < best_s:
		var tiles := g.ring(from, d)
		if tiles.is_empty():
			break
		for i in tiles:
			if tile_owner[i] == pid and control[i] >= 100.0:
				continue   # schnelle Vorprüfung, im eigenen Gebiet der Normalfall
			if resource[i] == 1 or claims.has(i):
				continue
			# wie _capture_score(), hier ausgeschrieben, weil es für sehr viele Felder läuft
			var own := tile_owner[i]
			var friendly := own >= 0 and teams[own] == team
			if (friendly and control[i] >= 100.0) or not g.walkable(i):
				continue
			var s := d + rng.randf() * 1.5
			if own >= 0 and not friendly:
				s -= 1.5
			if s < best_s:
				best_s = s
				best = i
		d += 1
	return best


## Kleiner ist besser, INF = kein Ziel
func _capture_score(from: int, i: int) -> float:
	var g := game.grid
	var own := g.tile_owner[i]
	var friendly := own >= 0 and game.allied(own, pid)
	if (friendly and g.control[i] >= 100.0) or claims.has(i) or not g.walkable(i):
		return INF
	var s := float(g.dist(from, i)) + rng.randf() * 1.5
	if g.resource[i] == 1:
		s -= 6.0
	if own >= 0 and not friendly:
		s -= 1.5
	return s
