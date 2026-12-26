extends Node
## Quits once the garage accepts input (tools/build_desktop.py).

var _frames := 0


func _process(_delta: float) -> void:
	_frames = 0 if get_window().has_node("BootDesktop") else _frames + 1
	if _frames == 5:
		print("garage_ready")
		get_tree().quit()
