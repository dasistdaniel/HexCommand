extends SceneTree
## Test für Pionier, Förderturm und den Befehl Ressourcenjäger, auch bei der KI.
## Aufruf: godot --headless --path . --script res://tools/derrick_test.gd

var fails := 0
var g: GameState
var said: Array = []


func check(ok: bool, text: String) -> void:
	print("  %s  %s" % ["OK    " if ok else "FEHLER", text])
	if not ok:
		fails += 1


func run(secs: float) -> void:
	for s in int(secs / Defs.TICK):
		g.step(Defs.TICK)
		g.events.clear()


func start(ai := false) -> void:
	if g != null:
		g.free()
	g = GameState.new()
	root.add_child(g)
	g.setup({
		"w": 44, "h": 32, "seed": 777, "win": 1000.0,
		"players": [
			{"name": "A", "color": Color.BLUE, "faction": 0, "ai": ai, "difficulty": 1},
			{"name": "B", "color": Color.RED, "faction": 1, "ai": ai, "difficulty": 1},
		],
	})
	said = []
	g.message.connect(func(pid, text): said.append([pid, text]))
	if not ai:
		for e in g.ents.values():
			if e.kind == "unit":
				g._remove(e)


func base(pid: int) -> int:
	for e in g.ents.values():
		if e.owner_id == pid and e.type == "bauhof":
			return e.hex
	return -1


func spawn(pid: int, type: String, count: int, at: int) -> Array:
	var out: Array = []
	for k in count:
		var hx := g._free_hex_near(at, int(Defs.UNITS[type]["slots"]))
		out.append(g.spawn_unit(pid, type, hx, g.grid.center(hx)))
	return out


func own(pid: int, hexes: Array) -> void:
	for i in hexes:
		if g.grid.terrain_ok(i):
			g.grid.tile_owner[i] = pid
			g.grid.control[i] = 100.0
			g.grid.capturer[i] = -1


func cmd(type: String, units: Array, more := {}) -> void:
	var c := {"type": type, "player": units[0].owner_id, "units": units.map(func(u): return u.id)}
	c.merge(more)
	g.submit_command(c)


## Rohstofffeld, auf dem gebaut werden könnte, möglichst nah an hx
func field(hx: int) -> int:
	var best := -1
	for i in g._resources:
		if g.grid.building[i] == 0 and not g._is_passage(i) and (best < 0 or g.grid.dist(i, hx) < g.grid.dist(best, hx)):
			best = i
	return best


func derricks(pid: int) -> int:
	return g.core.buildings(pid, "foerderturm").size()


func _init() -> void:
	print("Bauen")
	start()
	var f := field(base(0))
	own(0, [f])
	var p: Array = [g.spawn_unit(0, "pionier", f, g.grid.center(f))]
	var others: Array = []
	for k in 3:
		others.append(g.spawn_unit(0, "schuetze", f, g.grid.center(f)))
	cmd("deploy", p)
	run(1.0)
	check(derricks(0) == 0 and not p[0].dead, "nicht eingekreist: kein Turm, Pionier bleibt")
	check(said.any(func(m): return "umgeben" in m[1]), "Grund wird gemeldet")
	own(0, Array(g.grid.nbs[f]))
	run(1.0)
	var income: float = g.players[0].income
	cmd("deploy", p)
	run(8.0)
	check(derricks(0) == 1 and p[0].dead, "eingekreist: Turm steht, Pionier ist verbraucht")
	check(others.all(func(u): return not u.dead and u.hex != f), "andere Einheiten sind zur Seite gerückt")
	check(is_equal_approx(g.players[0].income - income, Defs.INCOME_DERRICK), "Einkommen steigt um %.2f $/s" % (g.players[0].income - income))
	check(g.grid.occ[f] == 0, "Platz auf dem Feld wieder frei gerechnet")
	for u in others:
		g._remove(u)

	print("Schutz")
	var tower: Entity = g.core.buildings(0, "foerderturm")[0]
	var foe := spawn(1, "schuetze", 1, Array(g.grid.nbs[f]).filter(func(j): return g.grid.walkable(j))[0])
	run(4.0)
	check(foe[0].hp < foe[0].max_hp, "Turm schießt auf Gegner")
	foe += spawn(1, "panzer", 4, foe[0].hex)
	cmd("move", foe, {"hex": f, "amove": true})
	var held := true
	for k in 60:
		run(1.0)
		if tower.dead:
			break
		held = held and g.grid.tile_owner[f] == 0 and g.grid.control[f] >= 100.0
	check(held, "Feld bleibt eigen, solange der Turm steht")
	check(tower.dead, "Panzer zerstören den Turm")
	cmd("auto", foe, {"level": Defs.AUTO_HUNT})
	run(60.0)
	check(g.grid.tile_owner[f] == 1, "danach lässt sich das Feld einnehmen")

	print("Ressourcenjäger")
	start()
	var u := spawn(0, "schuetze", 10, base(0))
	cmd("auto", u, {"level": Defs.AUTO_HUNT})
	run(240.0)
	var mine: Array = Array(g._resources).filter(func(i): return g.grid.tile_owner[i] == 0)
	var ringed: Array = mine.filter(func(i): return g.derrick_reason(0, i) == "")
	check(mine.size() >= 3, "Truppen nehmen Rohstofffelder ein (%d)" % mine.size())
	check(ringed.size() >= 2, "und kreisen sie ein (%d)" % ringed.size())
	p = spawn(0, "pionier", 2, base(0))
	cmd("auto", p, {"level": 2})
	run(0.1)
	check(p.all(func(x): return x.auto_mode == Defs.AUTO_HUNT), "Pioniere werden bei jeder Automatik Ressourcenjäger")
	run(90.0)
	check(derricks(0) == 2, "Pioniere finden die Felder und bauen (%d Türme)" % derricks(0))

	start()
	p = spawn(0, "pionier", 1, base(0))
	cmd("auto", p, {"level": Defs.AUTO_HUNT})
	run(240.0)
	check(derricks(0) == 1, "ein Pionier allein nimmt ein Feld ein, kreist es ein und baut")

	# gegnerischer Turm, den Spieler 0 schon gesehen hat
	start()
	f = field(base(0))
	own(1, [f] + Array(g.grid.nbs[f]))
	tower = g.spawn_building(1, "foerderturm", f)
	g.players[0].explored[f] = 1
	u = spawn(0, "panzer", 5, base(0))
	cmd("auto", u, {"level": Defs.AUTO_HUNT})
	run(120.0)
	check(tower.dead, "Truppen zerstören einen gegnerischen Förderturm")
	check(g.grid.tile_owner[f] == 0, "und nehmen das Feld")

	print("KI gegen KI")
	start(true)
	var built := 0
	var lost := 0
	for k in 600:
		var before := {}
		for t in g.core.buildings(-1, "foerderturm"):
			before[t.id] = t
		run(1.0)
		for t in g.core.buildings(-1, "foerderturm"):
			built += 0 if before.has(t.id) else 1
		for t in before.values():
			lost += 1 if t.dead else 0
		if not g.running:
			break
	check(built >= 3, "KIs bauen Fördertürme (%d in %d s)" % [built, int(g.time)])
	check(lost >= 1, "KIs zerstören gegnerische (%d)" % lost)

	print("Karten")
	var total := 0
	var blocked := 0
	for s in 10:
		g.free()
		g = GameState.new()
		root.add_child(g)
		var cfg := NetProto.map_cfg(1, 1, 6)
		cfg.merge({"seed": 100 + s, "win": 1000.0, "players": range(6).map(func(k): return {"name": "", "color": Color.RED, "faction": 0, "ai": false})})
		g.setup(cfg)
		for i in g._resources:
			total += 1
			blocked += 1 if g._is_passage(i) else 0
	check(blocked * 10 < total, "auf fast allen Rohstofffeldern darf gebaut werden (%d von %d gesperrt)" % [blocked, total])
	print("Fehler: %d" % fails)
	quit(1 if fails > 0 else 0)
