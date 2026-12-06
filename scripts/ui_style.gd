class_name UiStyle
extends RefCounted
## Gemeinsames Aussehen der Spieloberfläche: Farben, Flächen, Knöpfe.

const GOLD := Color(0.94, 0.72, 0.25)
const BG := Color(0.07, 0.094, 0.118)
const PANEL := Color(0.105, 0.137, 0.17)
const LINE := Color(0.2, 0.25, 0.3)
const DIM := Color(0.6, 0.66, 0.72)
const GREEN := Color(0.49, 0.85, 0.56)
const RED := Color(0.85, 0.29, 0.29)


static func box(bg: Color, border: Color, radius := 4, border_w := 1, margin := 8) -> StyleBoxFlat:
	var sb := StyleBoxFlat.new()
	sb.bg_color = bg
	sb.border_color = border
	sb.set_border_width_all(border_w)
	sb.set_corner_radius_all(radius)
	sb.set_content_margin_all(margin)
	return sb


## Fläche eines HUD-Bereichs
static func panel(alpha := 0.94) -> StyleBoxFlat:
	return box(Color(PANEL, alpha), LINE, 6)


## Knöpfe, Eingabefelder und Listen im Spiel
static func theme() -> Theme:
	var t := Theme.new()
	var normal := box(Color(0.15, 0.19, 0.235), Color(0.24, 0.3, 0.35), 4, 1, 6)
	var hover := box(Color(0.18, 0.23, 0.28), Color(0.34, 0.4, 0.46), 4, 1, 6)
	var pressed := box(Color(0.2, 0.19, 0.13), GOLD, 4, 1, 6)
	var disabled := box(Color(0.11, 0.14, 0.17), Color(0.17, 0.21, 0.25), 4, 1, 6)
	for cls in ["Button", "OptionButton"]:
		t.set_stylebox("normal", cls, normal)
		t.set_stylebox("hover", cls, hover)
		t.set_stylebox("pressed", cls, pressed)
		t.set_stylebox("hover_pressed", cls, pressed)
		t.set_stylebox("disabled", cls, disabled)
		t.set_stylebox("focus", cls, StyleBoxEmpty.new())
		t.set_color("font_pressed_color", cls, GOLD)
		t.set_color("font_hover_pressed_color", cls, GOLD)
		t.set_color("font_disabled_color", cls, Color(0.45, 0.5, 0.55))
	var field := box(BG, Color(0.24, 0.3, 0.35))
	t.set_stylebox("normal", "LineEdit", field)
	t.set_stylebox("focus", "LineEdit", box(BG, GOLD))
	t.set_stylebox("background", "ProgressBar", box(Color(0.16, 0.2, 0.25), Color(0, 0, 0, 0), 2, 0, 0))
	t.set_stylebox("fill", "ProgressBar", box(GOLD, Color(0, 0, 0, 0), 2, 0, 0))
	return t


static func label(text: String, size := 0, color := Color.WHITE) -> Label:
	var l := Label.new()
	l.text = text
	if size > 0:
		l.add_theme_font_size_override("font_size", size)
	if color != Color.WHITE:
		l.add_theme_color_override("font_color", color)
	return l
