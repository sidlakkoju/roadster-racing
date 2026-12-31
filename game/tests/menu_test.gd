extends SceneTree

var drive: DriveScene
var steps: Array[Callable] = []
var waits: Array[int] = []
var at := 0
var wait := 0
var shots := ""
var failures: PackedStringArray = []


func _initialize() -> void:
	OS.set_environment("PHONE_RACER_NO_SAVE", "1")
	# Leave the player's saved tracks out of it: the checks below expect the circuit.
	OS.set_environment("PHONE_RACER_TRACKS_DIR", "user://menu_test_no_tracks")
	shots = OS.get_environment("SHOTS")
	if shots != "":
		DirAccess.make_dir_recursive_absolute(shots)
	drive = load("res://scenes/drive.tscn").instantiate()
	drive.open_menu = 1
	get_root().add_child(drive)
	_queue(30, func() -> void:
		_check(drive.menu.active and drive.menu.screen == "car", "launch opens the menu on the car step")
		_check(drive.menu.car_def().id == "roadster", "the Roadster is first on launch")
	)
	_queue(5, func() -> void:
		_key(KEY_RIGHT)
	)
	_queue(3, func() -> void:
		_check(drive.menu.car_def().id == "gt3rs", "Right arrow moves from the Roadster to the Porsche")
		_key(KEY_RIGHT)
	)
	_queue(3, func() -> void:
		_check(drive.menu.car_def().id == "classic", "Right arrow picks the next car")
		_key(KEY_RIGHT)
	)
	_queue(3, func() -> void:
		_check(drive.menu.car_def().id == "roadster", "Right arrow reaches the Roadster")
		_key(KEY_DOWN)
		_key(KEY_RIGHT)
	)
	_queue(3, func() -> void:
		_check(drive.menu.paint_index() == 1, "Down then Right changes the paint, below the cars")
		_key(KEY_LEFT)
		_key(KEY_UP)
		_key(KEY_ENTER)
	)
	_queue(3, func() -> void:
		_check(drive.menu.screen == "track", "Enter moves on to the track step")
		_key(KEY_ESCAPE)
	)
	_queue(3, func() -> void:
		_check(drive.menu.screen == "car", "Esc goes back")
		_key(KEY_TAB)
	)
	_queue(3, func() -> void:
		_check(drive.settings_panel.visible, "Tab opens settings")
		var held := InputEventKey.new()
		held.physical_keycode = KEY_TAB
		held.pressed = true
		held.echo = true
		Input.parse_input_event(held)
		drive.settings_panel.focus = 99
	)
	_queue(3, func() -> void:
		_check(drive.settings_panel.visible, "holding Tab keeps settings open")
		_check(drive.settings_panel.focus == drive.settings_panel.rows().size() - 1, "the choice stays on a row when the list gets shorter")
		_key(KEY_ESCAPE)
	)
	_queue(3, func() -> void:
		_check(not drive.settings_panel.visible and drive.menu.screen == "car", "Esc closes settings")
		if DisplayServer.get_name() != "headless":
			var sz := drive.menu_ui.size
			_click(Vector2(sz.x - MenuUi.MARGIN - 150, sz.y - 60))
	)
	_queue(5, func() -> void:
		if DisplayServer.get_name() != "headless":
			_check(drive.menu.screen == "track", "clicking NEXT moves on to the track step")
			drive.menu.set_screen("car")
	)
	for lighting in Lighting.count():
		var preset := load(Lighting.PRESETS[lighting]) as SkyPreset
		_queue(5, func() -> void:
			drive.menu.set_value("lighting", lighting)
			drive.menu.set_screen("car")
		)
		for screen in ["car", "track", "mode"]:
			_queue(1, func() -> void: drive.menu.set_screen(screen))
			_queue(150, _shot.bind("%s_%s" % [screen, preset.key]))
	_queue(5, func() -> void:
		drive.menu.set_value("lighting", 0)
		_check(not drive.menu.set_value("track", "no_such_track") and drive.menu.track_id() == "circuit", "an unknown track is refused")
	)
	_queue(5, func() -> void:
		drive.menu.set_value("mode", "race")
		drive.menu.set_value("opponents", 3)
		drive.menu.start()
	)
	_queue(2, func() -> void:
		_check(drive.race.state == RaceDirector.State.COUNTDOWN, "race begins with the start lights")
	)
	_queue(58, func() -> void:
		_check(not drive.menu.active and drive.race.in_race() and drive.race.competitors.size() == 4, "race starts with 3 opponents")
	)
	_queue(1, _shot.bind("race_start"))
	_queue(5, func() -> void: drive.time.pause())
	_queue(20, _shot.bind("pause_menu"))
	_queue(5, func() -> void:
		_check(drive.pause_menu.visible, "pause menu shows when paused")
		var shown := drive.line_view.visible
		drive.pause_menu.choose("line")
		_check(drive.line_view.visible != shown and drive.time.paused, "pause -> Racing line switches it and stays paused")
		drive.pause_menu.choose("line")
		_point_at("pause:menu")
	)
	_queue(3, func() -> void:
		_check(drive.pause_menu.focus == drive.pause_menu.items().size() - 1, "pointing at a pause row picks it")
		_key(KEY_UP)
	)
	_queue(3, func() -> void:
		_check(drive.pause_menu.focus == drive.pause_menu.items().size() - 2, "Up moves on from under a resting mouse")
		# As a click on a row does: the menu closes before it draws again.
		_point_at("pause:menu")
		drive.time.resume()
	)
	_queue(5, func() -> void: drive.time.pause())
	_queue(5, func() -> void:
		_check(drive.pause_menu.visible and drive.pause_menu.focus == 0, "pausing again starts on Resume under a resting mouse")
		drive.pause_menu.choose("menu")
	)
	_queue(30, func() -> void:
		_check(drive.menu.active and drive.menu.screen == "car" and not drive.race.in_race() and not get_root().get_tree().paused, "pause -> Main menu returns to the menu")
		_check(drive.showroom.camera.current, "menu camera is current")
		drive.menu.set_value("mode", "free")
		drive.menu.start()
	)
	_queue(60, func() -> void:
		_check(not drive.menu.active and drive.place == "track" and not drive.race.in_race() and drive.car.visible, "free drive starts on the circuit")
		drive.menu.open("track")
	)
	_queue(10, func() -> void:
		drive.goto("ground")
		_check(drive.place == "track" and drive.car.global_position.distance_to(drive.track.start_transform().origin) < 3.0, "an old phone's test ground request goes to the circuit")
		drive.menu.open("mode")
		drive.menu.set_value("mode", "hotlap")
		drive.menu.start()
	)
	_queue(60, func() -> void:
		_check(drive.solo_hot_lap and not drive.race.in_race() and drive.race.competitors.is_empty(), "hot lap: player alone")
		drive.car.input_throttle = 1.0
	)
	_queue(30, _shot.bind("hot_lap"))
	_queue(5, func() -> void:
		drive.time.pause()
	)
	_queue(10, func() -> void:
		drive.pause_menu.choose("menu")
	)
	_queue(30, func() -> void:
		_check(drive.menu.active and not drive.solo_hot_lap, "hot lap -> Main menu")
		drive.settings_panel.open()
	)
	_queue(20, _shot.bind("settings"))
	_queue(1, func() -> void:
		var mail: String = drive.settings_panel.support_mail()
		_check(mail.begins_with("mailto:roadsterracing.support@gmail.com?subject=") and not " " in mail and not "\n" in mail, "Contact support opens a filled-in email"))
	_queue(5, func() -> void:
		if not Graphics.web() and not Graphics.mobile() and not Graphics.forced("scale"):
			var saved := drive.menu.settings().native_resolution
			drive.menu.set_value("native_resolution", 0)
			drive.settings_panel._act("native_resolution", 1)
			_check(is_equal_approx(drive.view_3d().scaling_3d_scale, 1.0), "Native renders at full scale")
			drive.settings_panel._act("native_resolution", -1)
			_check(is_equal_approx(drive.view_3d().scaling_3d_scale, Graphics.settings.scale), "Preset restores the tier scale")
			drive.menu.set_value("native_resolution", saved)
		var was := drive.menu.settings().units
		drive.menu.settings().units = SpeedUnits.MPH
		SpeedUnits.apply(SpeedUnits.MPH)
		_check(SpeedUnits.label() == "mph" and is_equal_approx(SpeedUnits.from_mps(10.0), 22.3694), "speeds show in mph")
		drive.settings_panel._act("units", 1)
		_check(drive.menu.settings().units == SpeedUnits.KMH and SpeedUnits.label() == "km/h" and is_equal_approx(SpeedUnits.from_mps(10.0), 36.0), "Settings -> Speed switches to km/h")
		drive.settings_panel._act("units", 1)
		_check(drive.menu.settings().units == SpeedUnits.MPH and not SpeedUnits.metric, "Settings -> Speed switches back to mph")
		drive.menu.set_value("units", was)
	)
	_queue(5, func() -> void: drive.settings_panel._act("tuning", 0))
	_queue(20, _shot.bind("advanced_tuning"))
	_queue(5, func() -> void:
		_check(drive.tuning_panel.visible, "Settings -> Advanced tuning opens the tuning panel")
		drive.tuning_panel.visible = false
	)
	_queue(5, func() -> void:
		var was := drive.menu.settings().steering_sensitivity
		drive.menu.set_value("steering_sensitivity", was + 1)
		_check(drive.menu._save_in > 0.0, "a new setting waits to be saved")
		get_root().propagate_notification(Node.NOTIFICATION_WM_CLOSE_REQUEST)
		_check(drive.menu._save_in < 0.0, "closing the window saves it")
		drive.menu.set_value("steering_sensitivity", was)
	)


func _queue(frames: int, f: Callable) -> void:
	waits.append(frames)
	steps.append(f)


func _check(ok: bool, what: String) -> void:
	print("%s  %s" % ["PASS" if ok else "FAIL", what])
	if not ok:
		failures.append(what)


func _key(code: Key) -> void:
	for down in [true, false]:
		var e := InputEventKey.new()
		e.physical_keycode = code
		e.keycode = code
		e.pressed = down
		Input.parse_input_event(e)


func _point_at(key: String) -> void:
	for h: Array in drive.pause_menu._hits:
		if h[2] == key:
			var m := InputEventMouseMotion.new()
			m.position = (h[0] as Rect2).get_center()
			drive.pause_menu._gui_input(m)


func _click(p: Vector2) -> void:
	var m := InputEventMouseMotion.new()
	m.position = p
	m.global_position = p
	Input.parse_input_event(m)
	for down in [true, false]:
		var e := InputEventMouseButton.new()
		e.button_index = MOUSE_BUTTON_LEFT
		e.position = p
		e.global_position = p
		e.pressed = down
		Input.parse_input_event(e)


func _shot(name: String) -> void:
	print("fps %-16s %.0f" % [name, Engine.get_frames_per_second()])
	if shots == "" or DisplayServer.get_name() == "headless":
		return
	var img := get_root().get_texture().get_image()
	img.save_png("%s/%s.png" % [shots, name])


func _process(_delta: float) -> bool:
	if at >= steps.size():
		print("menu_test: %d failures" % failures.size())
		quit(1 if failures.size() > 0 else 0)
		return false
	wait += 1
	if wait >= waits[at]:
		wait = 0
		steps[at].call()
		at += 1
	return false
