extends Node
## Plays through the garage, every car, a race and the cockpit, then quits
## (check_session_shaders in tools/build_desktop.py).


func _ready() -> void:
	process_mode = Node.PROCESS_MODE_ALWAYS
	_play()


func _play() -> void:
	while get_window().has_node("BootDesktop"):
		await get_tree().process_frame
	await _show("garage")
	var drive := DriveScene.current
	for tier: String in OS.get_environment("CHECK_TIERS").split(",", false):
		drive.set_graphics(Graphics.ALL_TIERS.find(tier))
		await _show(tier)
		for index in CarCatalog.LINEUP:
			drive.menu.set_value("car", index)
			await _show("%s car %d" % [tier, index])
		drive.race.settings.opponents = 11.0
		drive.start_mode("race", "circuit")
		await _show(tier + " race")
		drive.camera.set_mode(ChaseCamera.COCKPIT)
		await _show(tier + " cockpit")
		drive.menu.open("car")
		await _show(tier + " menu")
	print("shader_session: finished")
	get_tree().quit()


func _show(step: String) -> void:
	for i in 40:
		await RenderingServer.frame_post_draw
	print("shader_session: %s, %d s" % [step, Time.get_ticks_msec() / 1000])
