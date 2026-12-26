extends SceneTree
## Pictures of what the phone's pad has focused on each screen. Run with tools/capture.sh.
## TOUCH_VIEW=1 draws the touch layout, which has no focus.

var out := OS.get_environment("OUT")


func _initialize() -> void:
	OS.set_environment("PHONE_RACER_NO_SAVE", "1")
	OS.set_environment("PHONE_RACER_TRACKS_DIR", "user://focus_shots_%d" % OS.get_process_id())
	var loop := PackedVector2Array()
	for i in 60:
		loop.append(Vector2(400, 300) + Vector2.from_angle(TAU * i / 60.0) * Vector2(220, 130))
	UserTracks.create(loop, 1600.0, "Pad loop")
	var d: DriveScene = load("res://scenes/drive.tscn").instantiate()
	d.open_menu = 1
	d.carried_settings = RaceSettings.new()
	d.carried_settings.car = CarCatalog.index_of("roadster")
	root.add_child(d)
	_run.call_deferred()


func _wait(n: int) -> void:
	for i in n:
		await process_frame


func _phone() -> void:
	var r := DriveScene.current.receiver
	r.process_mode = Node.PROCESS_MODE_DISABLED
	r.connected = true
	r.last_packet_age_usec = 12345


func _shot(name: String, actions := "", settle := 50) -> void:
	var menu := DriveScene.current.menu
	for action in actions.split(" ", false):
		menu._navigate({"panel": menu.phone_screen(), "action": action})
		await _wait(3)
	await _wait(settle)
	await RenderingServer.frame_post_draw
	root.get_texture().get_image().save_png("%s/%s.png" % [out, name])
	print("saved ", name)


func _run() -> void:
	await _wait(60)
	var d := DriveScene.current
	if OS.get_environment("TOUCH_VIEW") == "1":
		await _shot("touch_car", "", 90)
		d.menu.set_value("car", "gt3rs")
		await _shot("touch_car_gt3rs", "", 90)
		quit()
		return
	_phone()
	await _wait(60)
	await _shot("car_cars")
	await _shot("car_paint", "down right right")
	await _shot("car_rims_button", "down right")
	await _shot("rims_list", "select down down")
	await _shot("rims_calipers", "down down right right")
	await _shot("rims_buttons", "down right", 80)
	await _shot("car_lineup", "back left select right", 170)
	await _shot("car_gt3rs", "select", 120)
	await _shot("car_top_bar", "left up")
	await _shot("phone_card", "left select")
	await _shot("settings", "back right select down down")
	await _shot("tuning_buttons", "back tune left up", 90)
	await _shot("tuning_field", "down down")
	await _shot("tuning_confirm", "up up up left select")
	d.tuning_panel.confirming = false
	d.tuning_panel.visible = false
	await _wait(30)
	d.menu.set_screen("track")
	await _shot("track_list", "", 60)
	await _shot("track_dialog", "down down right select right right select", 90)
	await _shot("track_next", "select right right", 60)
	d.menu_ui.dialog = {}
	d.menu.set_value("track", "circuit")
	for i in 900:
		await process_frame
		if not DriveScene.current.menu.rebuild_pending():
			break
	_phone()
	await _wait(30)
	DriveScene.current.menu.set_screen("mode")
	await _shot("mode_marker", "down", 60)
	await _shot("mode_option", "down down right", 40)
	await _shot("mode_start", "select", 40)
	DriveScene.current.menu.start()
	await _wait(240)
	DriveScene.current.time.pause()
	await _shot("pause", "down down", 60)
	await _shot("display", "display right", 60)
	DriveScene.current.goto("race")
	process_frame.connect(func() -> void:
		var race := DriveScene.current.race
		if race != null and race.player != null:
			race.player.finished = true
	)
	for i in 900:
		await process_frame
		if DriveScene.current.hud.results_ready():
			break
	_phone()
	await _shot("results", "right", 20)
	quit()
