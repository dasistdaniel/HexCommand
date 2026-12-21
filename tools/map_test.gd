extends SceneTree
## Prüft die Sechseck-Karten: Form, sechsfache Drehsymmetrie (gleiche Bedingungen in jeder Ecke),
## Wege zwischen allen Startplätzen, Spielerzahlen 2 bis 6. Dazu: jedes Rechteck bleibt lückenlos.
## Aufruf: godot --headless --path . --script res://tools/map_test.gd

var errors := 0


func _init() -> void:
	for size in NetProto.SIZES.size():
		var land := 0.0
		var res := 0.0
		var runs := 60 if size < 3 else 12
		for sd in runs:
			var m := NetProto.map_cfg(size, 1, 2)
			var g := HexGrid.new(m["w"], m["h"])
			var count := 2 + sd % 5
			var starts := MapGen.generate_hex(g, sd * 7919, count)
			g.setup_astar()
			var r := g.w >> 1
			var inside := 0
			var ok := 0
			var rs := 0
			for i in g.n:
				if g.terrain[i] == Defs.T_VOID:
					_check(g.pick(g.px[i], g.pz[i]) == -1, "Feld außerhalb ist anklickbar")
					continue
				inside += 1
				ok += 1 if g.terrain_ok(i) else 0
				rs += g.resource[i]
				_check(g.pick(g.px[i], g.pz[i]) == i, "Feld nicht anklickbar")
				for j in MapGen._turns(g, i):
					_check(g.terrain[i] == g.terrain[j] and g.height[i] == g.height[j] and g.resource[i] == g.resource[j],
						"nicht drehsymmetrisch: Größe %d, Karte %d, Feld %d" % [size, sd, i])
			_check(inside == 3 * r * (r + 1) + 1, "falsche Felderzahl %d" % inside)
			_check(starts.size() == count, "Startplätze fehlen")
			for s in starts:
				_check(s == starts[0] or not g.find_path(starts[0], s).is_empty(), "kein Weg zwischen den Startplätzen")
				var near := 0
				for j in g.in_radius(s, 5):
					near += g.resource[j]
				_check(near == 2, "Start ohne zwei Rohstofffelder: %d" % near)
			land += 100.0 * ok / inside
			res += rs
		print("Größe %d: im Schnitt %.0f %% begehbar, %.1f Rohstofffelder" % [size, land / runs, res / runs])
	for size in NetProto.SIZES.size():
		for sd in 12:
			var m := NetProto.map_cfg(size, 0, 2)
			var g := HexGrid.new(m["w"], m["h"])
			var starts := MapGen.generate(g, sd * 7919, 2 + sd % 3)
			g.setup_astar()
			for s in starts:
				_check(s == starts[0] or not g.find_path(starts[0], s).is_empty(), "Rechteck %d: kein Weg zwischen den Startplätzen" % size)
			# Orte müssen in die Spielstände fürs Netz passen, siehe POS_STEP in native/src/net_snap.cpp
			_check(g.w * Defs.HEX_W < 250.0 and g.h * Defs.ROW_H < 250.0 and g.n < 65536, "Rechteck %d zu groß fürs Netz" % size)
	for count in range(2, 7):
		var m := NetProto.map_cfg(1, 0, count)
		_check(m["hex"] == (count > 4), "falsche Kartenform für %d Spieler" % count)
	print("ERGEBNIS: ", "OK" if errors == 0 else "%d FEHLER" % errors)
	quit(0 if errors == 0 else 1)


func _check(ok: bool, text: String) -> void:
	if not ok:
		errors += 1
		if errors <= 10:
			print("FEHLER: ", text)
