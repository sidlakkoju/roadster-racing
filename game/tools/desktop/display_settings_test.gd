extends SceneTree

# Run with a Forward+ window and a monitor taller than 540 pixels.
var drive: DriveScene
var failures := 0


func _initialize() -> void:
	OS.set_environment("PHONE_RACER_NO_SAVE", "1")
	drive = load("res://scenes/drive.tscn").instantiate()
	drive.open_menu = 0
	root.add_child(drive)
	_run.call_deferred()


func _frames() -> void:
	for i in 24:
		await process_frame


func _check(ok: bool, label: String) -> void:
	print("PASS " if ok else "FAIL ", label)
	if not ok:
		failures += 1


func _run() -> void:
	await _frames()
	var panel = drive.settings_panel.graphics_panel
	if panel == null:
		push_error("Requires desktop Forward+")
		quit(1)
		return
	drive.time.pause()
	drive.settings_panel.open()
	panel.open()
	panel._select(0, panel.DISPLAY)
	await _frames()
	panel._window_size(Vector2i(836, 472))
	await _frames()
	var old := root.size
	panel._step(panel.RESOLUTION, -1)
	await _frames()
	var prefs := drive.race.settings
	_check(root.size != old and prefs.window_size == root.size, "windowed size applied")
	panel._step(panel.RESOLUTION, 1)
	await _frames()
	_check(root.size == old, "stepping back restores the original custom window size")
	panel._select(1, panel.DISPLAY)
	await _frames()
	panel._step(panel.RESOLUTION, -1)
	await _frames()
	var target: Vector2i = panel._scene_size()
	_check(panel._fullscreen() and target.y < root.size.y and drive.view_3d().size == target, "fullscreen scene uses the selected pixel size")
	panel._select(2, panel.PRESET)
	panel._select(1, panel.UPSCALING)
	await _frames()
	_check(drive.view_3d().size == target and not prefs.auto_quality, "manual quality preserves fullscreen output")
	var file := "user://display_test_%d.tres" % OS.get_process_id()
	_check(ResourceSaver.save(prefs, file) == OK, "preferences saved")
	var saved := ResourceLoader.load(file, "", ResourceLoader.CACHE_MODE_IGNORE) as RaceSettings
	_check(saved.fullscreen_height == target.y and saved.desktop_mode == 1 and saved.graphics == 1 and not saved.auto_quality, "manual preferences survive reload")
	DirAccess.remove_absolute(ProjectSettings.globalize_path(file))
	panel._select(0, panel.PRESET)
	await _frames()
	_check(prefs.auto_quality and drive.view_3d().size == target, "Auto retains selected resolution")
	# Auto wants a higher level in a race: it waits for the garage.
	panel.hide()
	drive.settings_panel.hide()
	drive.time.resume()
	drive.set_graphics(1)
	drive.race.state = RaceDirector.State.RACING
	panel._scripted = false
	await _frames()
	panel._wanted = 2
	await _frames()
	_check(drive.menu.graphics_index() == 1, "a race keeps its quality when Auto wants more")
	drive.menu.open()
	# The step waits for the shader pipelines still compiling.
	for i in 100:
		if panel._wanted >= 0:
			await _frames()
	_check(drive.menu.graphics_index() == 2 and panel._wanted == -1, "the garage raises quality")
	# A step down waits for queued shaders, but not past its deadline.
	var queued := WorkerThreadPool.add_task(OS.delay_msec.bind(4000))
	panel._marker = queued
	panel._deadline = Time.get_ticks_msec() + 60000
	panel._wanted = 1
	await _frames()
	_check(drive.menu.graphics_index() == 2 and not WorkerThreadPool.is_task_completed(queued), "a lower level waits for queued shaders")
	panel._deadline = 0
	await _frames()
	_check(drive.menu.graphics_index() == 1 and not WorkerThreadPool.is_task_completed(queued), "a lower level stops waiting at its deadline")
	panel._auto.ceiling = 2
	var rebuilt: Control = load("res://tools/desktop/graphics_panel.gd").new(drive)
	_check(rebuilt.get("_auto").ceiling == 2, "a new scene keeps the levels Auto ruled out")
	rebuilt.free()
	panel._scripted = true
	panel._select(0, panel.DISPLAY)
	await _frames()
	_check(drive.view_3d().size == root.size and root.size == prefs.window_size, "windowed mode releases fullscreen scale")
	print("DONE ", failures, " failures")
	quit(int(failures > 0))
