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


## Whether the GPU time Auto judges a frame by is what these viewports take together.
func _counts(panel: Control, views: Array) -> bool:
	await _frames()
	panel._auto.pause()
	panel._auto.settle = 0.0
	var took := 0.0
	var all := true
	for i in 8:
		await process_frame
		for view: Viewport in views:
			var time := RenderingServer.viewport_get_measured_render_time_gpu(view.get_viewport_rid())
			all = all and time > 0.0
			took += time / 8.0
	var counted: float = panel._auto.gpu / maxi(1, panel._auto.samples)
	print("GPU time a frame: %.2f ms, counted %.2f ms" % [took, counted])
	return all and absf(counted - took) < took * 0.3


## Whether the measured times stay as they are, because nothing measures them.
func _still(views: Array) -> bool:
	var seen := {}
	for i in 10:
		await process_frame
		for view: Viewport in views:
			seen[RenderingServer.viewport_get_measured_render_time_gpu(view.get_viewport_rid())] = true
	return seen.size() <= views.size()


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
	_check(not await _still([root, drive.view_3d()]), "Auto keeps measuring GPU time")
	prefs.auto_quality = false
	await _frames()
	_check(panel._measured.is_empty() and await _still([root, drive.view_3d()]), "a fixed preset doesn't measure GPU time")
	prefs.auto_quality = true
	await _frames()
	# The window draws only the HUD here, and the 3D has viewports of its own.
	_check(root.disable_3d and await _counts(panel, [root, drive.view_3d()]), "Auto counts the 3D at a lower resolution")
	SplitDebug.players = 2
	drive.players.gather()
	await _frames()
	var panes: Array = drive.split.find_children("*", "SubViewport", false, false)
	_check(panes.size() == 2 and await _counts(panel, [root] + panes), "Auto counts every pane of a split screen")
	SplitDebug.players = 0
	drive.players.leave_all()
	await _frames()
	_check(not drive.split.active and await _counts(panel, [root, drive.view_3d()]), "Auto counts the whole view again after a split")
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
	var pool := WorkerThreadPool
	var slow := pool.add_task(OS.delay_msec.bind(4000))
	panel._marker = slow
	panel._deadline = Time.get_ticks_msec() + 60000
	panel._wanted = 1
	await _frames()
	_check(drive.menu.graphics_index() == 2 and not pool.is_task_completed(slow), "a lower level waits for queued shaders")
	panel._deadline = 0
	await _frames()
	_check(drive.menu.graphics_index() == 1 and not pool.is_task_completed(slow), "a lower level stops waiting at its deadline")
	_check(panel._marker == -1 and slow in panel._spent, "an unfinished wait is kept for collection")
	# The next request waits for its own shaders, whatever became of the last one's task.
	panel._deadline = Time.get_ticks_msec() + 60000
	panel._wanted = 0
	await process_frame
	await process_frame
	_check(panel._marker != slow, "a second request doesn't reuse the first one's task")
	for i in 100:
		if panel._wanted >= 0:
			await _frames()
	_check(drive.menu.graphics_index() == 0, "a second request changes level")
	# Cancelled with its task finished: a later request must not take that for an answer.
	var stale := pool.add_task(Time.get_ticks_usec)
	while not pool.is_task_completed(stale):
		await process_frame
	panel._marker = stale
	panel._wanted = 1
	panel._reset_auto()
	_check(panel._wanted == -1 and panel._marker == -1 and stale not in panel._spent, "a reset drops a finished wait")
	# A race that starts first queues more shaders, so the garage asks again afterwards.
	drive.menu.active = false
	panel._wanted = 1
	panel._marker = pool.add_task(OS.delay_msec.bind(500))
	await _frames()
	_check(panel._wanted == 1 and panel._marker == -1 and drive.menu.graphics_index() == 0, "a race drops the garage's wait and keeps the request")
	drive.menu.active = true
	panel._cancel()
	# Leaving the track hands an unfinished wait to the next scene without blocking.
	# A panel that never entered the tree hasn't given its counter to the HUD.
	var leaving: Control = load("res://tools/desktop/graphics_panel.gd").new(drive)
	var unfinished := pool.add_task(OS.delay_msec.bind(1500))
	leaving.set("_marker", unfinished)
	var left := Time.get_ticks_msec()
	leaving._exit_tree()
	leaving.get("counter").free()
	leaving.free()
	_check(Time.get_ticks_msec() - left < 500 and unfinished in panel._spent, "leaving a track doesn't wait for shaders")
	# Auto goes no higher than Ultra RT, or than Max where nothing can be traced.
	panel._reset_auto()
	var rays := Graphics.tier_count() > Graphics.TIERS.size()
	_check(Graphics.tier_name(panel._auto.ceiling) == ("rt" if rays else "max"), "Auto's highest level is Ultra RT with ray tracing and Max without")
	var capable := Graphics._rt_capable
	Graphics._rt_capable = false
	panel._reset_auto()
	_check(Graphics.tier_name(panel._auto.ceiling) == "max", "Auto stops at Max without ray tracing")
	Graphics._rt_capable = capable
	panel._reset_auto()
	if rays:
		var path := Graphics.ALL_TIERS.find("path")
		drive.set_graphics(path)
		prefs.auto_quality = false
		await _frames()
		_check(drive.menu.graphics_index() == path, "Path stays when it is picked by hand")
		drive.menu.active = false
		prefs.auto_quality = true
		await _frames()
		_check(drive.menu.graphics_index() == path, "a race saved on Path keeps it with Auto on")
		drive.menu.active = true
		for i in 100:
			if drive.menu.graphics_index() == path:
				await _frames()
		_check(Graphics.tier_name(drive.menu.graphics_index()) == "rt", "the garage takes Auto from Path to Ultra RT")
	else:
		print("SKIP no ray tracing here")
	for i in 100:
		if not panel._spent.is_empty():
			await _frames()
	_check(panel._spent.is_empty(), "finished waits are collected")
	panel._auto.ceiling = 2
	var rebuilt: Control = load("res://tools/desktop/graphics_panel.gd").new(drive)
	_check(rebuilt.get("_auto").ceiling == 2, "a new scene keeps the levels Auto ruled out")
	rebuilt.get("counter").free()
	rebuilt.free()
	panel._scripted = true
	panel._select(0, panel.DISPLAY)
	await _frames()
	_check(drive.view_3d().size == root.size and root.size == prefs.window_size, "windowed mode releases fullscreen scale")
	print("DONE ", failures, " failures")
	quit(int(failures > 0))
