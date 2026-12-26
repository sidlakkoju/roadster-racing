extends SceneTree

const LIGHTS := ["sunny", "golden", "night"]

var out_dir := ""


func drive() -> DriveScene:
	return DriveScene.current


func _initialize() -> void:
	OS.set_environment("PHONE_RACER_NO_SAVE", "1")
	var dir := "user://menu_shots_%d" % OS.get_process_id()
	OS.set_environment("PHONE_RACER_TRACKS_DIR", dir)
	UserTracks.create(_eight(), 2400.0, "Pretzel")
	out_dir = OS.get_environment("OUT")
	DirAccess.make_dir_recursive_absolute(out_dir)
	var d: DriveScene = load("res://scenes/drive.tscn").instantiate()
	d.open_menu = 1
	get_root().add_child(d)
	_go.call_deferred()


static func _eight(scale := 300.0, n := 220) -> PackedVector2Array:
	var out := PackedVector2Array()
	for i in n:
		var t := TAU * i / n
		out.append(Vector2(800, 470) + Vector2(sin(t), sin(t) * cos(t)) * Vector2(scale, scale * 0.9))
	return out


func _wait(n: int) -> void:
	for i in n:
		await process_frame


func _shot(name: String) -> void:
	await RenderingServer.frame_post_draw
	get_root().get_texture().get_image().save_png("%s/%s.png" % [out_dir, name])
	print("saved ", name)


func _sequence(name: String, frames: int, act: Callable) -> void:
	await _wait(2)
	act.call()
	for i in frames:
		await _shot("seq_%s_%02d" % [name, i])
		await process_frame


func _phone(on: bool) -> void:
	var r := drive().receiver
	r.process_mode = Node.PROCESS_MODE_DISABLED if on else Node.PROCESS_MODE_INHERIT
	r.connected = on
	r.last_packet_age_usec = 12345 if on else -1


func _key(code: Key) -> void:
	for down in [true, false]:
		var e := InputEventKey.new()
		e.physical_keycode = code
		e.keycode = code
		e.pressed = down
		Input.parse_input_event(e)


func _rebuilt() -> void:
	for i in 1200:
		await process_frame
		var d := drive()
		if d != null and d.is_node_ready() and not d.menu.rebuild_pending() and d.menu.active:
			return


func _go() -> void:
	await _wait(40)
	var m := drive().menu
	m.set_value("car", "gt3rs")
	m.set_value("paint", 1)
	m.set_value("track", "circuit")
	m.set_value("mode", "race")
	m.set_value("opponents", 7)
	m.set_value("laps", 3)
	m.set_value("ai_level", 3)
	_phone(true)
	await _wait(10)
	for li in LIGHTS.size():
		drive().menu.set_value("lighting", li)
		for screen in FrontEnd.SCREENS:
			drive().menu.set_screen(screen)
			await _wait(150)
			await _shot("%s_%s" % [screen, LIGHTS[li]])
	drive().menu.set_value("lighting", 1)
	drive().menu.set_screen("car")
	await _wait(120)
	await _sequence("car_pick", 30, func() -> void: _key(KEY_RIGHT))
	await _wait(20)
	await _sequence("paint_pick", 24, func() -> void:
		drive().menu_ui.focus = drive().menu_ui.rows().find("paint")
		_key(KEY_RIGHT))
	await _wait(20)
	await _sequence("light_switch", 30, func() -> void: drive().menu.set_value("lighting", 2))
	await _wait(30)
	drive().menu.set_value("lighting", 1)
	drive().menu.set_value("car", "gt3rs")
	await _wait(60)
	await _sequence("car_to_track", 36, func() -> void: drive().menu.next())
	await _wait(90)
	await _sequence("track_to_mode", 36, func() -> void: drive().menu.next())
	await _wait(90)
	await _sequence("stepper", 24, func() -> void:
		drive().menu_ui.focus = drive().menu_ui.rows().find("opponents")
		_key(KEY_RIGHT))
	await _wait(20)
	await _sequence("mode_pick", 24, func() -> void: _key(KEY_UP))
	await _wait(10)
	_key(KEY_UP)
	await _wait(30)
	_phone(false)
	drive().menu.set_screen("car")
	await _wait(120)
	await _shot("car_nophone")
	await _sequence("pair_open", 24, func() -> void: drive().menu_ui._toggle_pairing())
	await _wait(20)
	await _shot("car_pairing")
	await _sequence("pair_close", 20, func() -> void: drive().menu_ui._toggle_pairing())
	drive().menu.set_screen("mode")
	await _wait(90)
	drive().menu_ui._toggle_pairing()
	await _wait(40)
	await _shot("mode_pairing")
	drive().menu_ui._toggle_pairing()
	drive().menu.set_screen("track")
	_phone(true)
	await _wait(30)
	var drawn := TrackCatalog.ids()[TrackCatalog.TRACKS.size()]
	drive().menu.set_value("track", drawn)
	for i in 600:
		await process_frame
		if drive().menu.building() and drive().track_build_progress() > 0.3:
			break
	await _shot("track_building")
	await _rebuilt()
	_phone(true)
	await _wait(150)
	await _shot("track_drawn")
	await _sequence("dialog_delete", 24, func() -> void: drive().menu_ui.open_dialog("delete", drawn))
	drive().menu_ui.close_dialog()
	await _wait(10)
	drive().menu_ui.open_dialog("rename", drawn)
	await _wait(30)
	await _shot("dialog_rename")
	drive().menu_ui.close_dialog()
	drive().menu_ui.toast("Renamed to Pretzel")
	await _wait(20)
	await _shot("toast")
	await _wait(150)
	drive().menu.set_screen(FrontEnd.DRAW)
	await _wait(40)
	await _shot("draw_empty")
	await _sequence("draw_clean", 36, func() -> void:
		drive().track_sketch.stroke = _eight(320.0)
		drive().track_sketch.clean())
	await _wait(30)
	await _shot("draw_cleaned")
	var sk := drive().track_sketch
	var bad := PackedVector2Array([Vector2(300, 400), Vector2(320, 410)])
	for i in 10:
		bad.append(Vector2(340 + i * 4, 420))
	sk.stroke = bad
	sk.clean()
	sk.save()
	await _wait(40)
	await _shot("draw_error")
	sk.back()
	drive().menu.set_value("track", "circuit")
	await _rebuilt()
	_phone(true)
	await _wait(60)
	await _sequence("settings_open", 24, func() -> void: drive().settings_panel.open())
	await _wait(10)
	await _shot("settings")
	drive().settings_panel.close()
	drive().menu.set_value("mode", "race")
	drive().menu.set_value("opponents", 3)
	drive().menu.start()
	await _wait(240)
	await _sequence("pause_open", 24, func() -> void: drive().time.pause())
	await _wait(10)
	await _shot("pause")
	await _sequence("pause_focus", 20, func() -> void: _key(KEY_DOWN))
	quit()
