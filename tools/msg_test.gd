extends SceneTree
## Test: viele Hinweistexte schnell hintereinander, dann Timer ablaufen lassen.
var hud: Hud
var t := 0.0
var sent := false

func _initialize() -> void:
	hud = Hud.new()
	root.add_child(hud)

func _process(delta: float) -> bool:
	if not sent:
		sent = true
		hud.msg_box = VBoxContainer.new()
		hud.add_child(hud.msg_box)
		for k in 12:
			hud.show_message("Meldung %d" % k)
	t += delta
	return t > 5.0
