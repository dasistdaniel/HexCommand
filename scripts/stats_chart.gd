class_name StatsChart
extends Control
## Liniendiagramm für den Endbildschirm: Kartenanteil jedes Spielers über die Zeit,
## dazu die Siegmarke als gestrichelte Linie.

var hist: Array = []
var colors: Array = []
var win := 60.0
var font: Font

const PAD_L := 44.0
const PAD_B := 22.0
const PAD_T := 8.0
const PAD_R := 12.0


func setup(g: GameState) -> void:
	hist = g.history
	win = g.win_percent
	for p in g.players:
		colors.append(p.color.lightened(0.15))
	custom_minimum_size = Vector2(720, 220)
	font = get_theme_default_font()


func _draw() -> void:
	var w := size.x - PAD_L - PAD_R
	var h := size.y - PAD_T - PAD_B
	if font == null:
		font = get_theme_default_font()
	var t_end := 1.0
	var top := win + 10.0
	for row in hist:
		t_end = maxf(t_end, float(row[0]))
		for v in row[1]:
			top = maxf(top, v + 5.0)
	top = minf(100.0, ceilf(top / 10.0) * 10.0)
	var to_px := func(t: float, v: float) -> Vector2:
		return Vector2(PAD_L + w * t / t_end, PAD_T + h * (1.0 - v / top))

	# Raster und Achsen
	var grid_col := Color(1, 1, 1, 0.08)
	var label_col := Color(0.7, 0.75, 0.8)
	var step := 10.0 if top <= 60.0 else 20.0
	var v := 0.0
	while v <= top + 0.01:
		var y: float = to_px.call(0.0, v).y
		draw_line(Vector2(PAD_L, y), Vector2(PAD_L + w, y), grid_col)
		draw_string(font, Vector2(4, y + 5), "%d %%" % int(v), HORIZONTAL_ALIGNMENT_LEFT, -1, 12, label_col)
		v += step
	var tstep := 60.0
	while t_end / tstep > 10.0:
		tstep *= 2.0
	var t := 0.0
	while t <= t_end + 0.01:
		var x: float = to_px.call(t, 0.0).x
		draw_line(Vector2(x, PAD_T), Vector2(x, PAD_T + h), grid_col)
		draw_string(font, Vector2(x - 12, size.y - 4), "%d:%02d" % [int(t) / 60, int(t) % 60], HORIZONTAL_ALIGNMENT_LEFT, -1, 12, label_col)
		t += tstep
	draw_line(Vector2(PAD_L, PAD_T + h), Vector2(PAD_L + w, PAD_T + h), label_col)
	draw_line(Vector2(PAD_L, PAD_T), Vector2(PAD_L, PAD_T + h), label_col)

	# Siegmarke (beim Siegziel "Basis zerstören" gibt es keine)
	if win != NetProto.WIN_BASE:
		var wy: float = to_px.call(0.0, win).y
		draw_dashed_line(Vector2(PAD_L, wy), Vector2(PAD_L + w, wy), Color(1, 0.85, 0.3, 0.7), 1.5, 6.0)
		draw_string(font, Vector2(PAD_L + w - 40, wy - 4), "Sieg", HORIZONTAL_ALIGNMENT_LEFT, -1, 12, Color(1, 0.85, 0.3))

	# Linien je Spieler
	if hist.size() < 2:
		return
	for k in colors.size():
		var pts := PackedVector2Array()
		for row in hist:
			var vals: PackedFloat32Array = row[1]
			if k < vals.size():
				pts.append(to_px.call(float(row[0]), vals[k]))
		if pts.size() >= 2:
			draw_polyline(pts, colors[k], 2.5, true)
