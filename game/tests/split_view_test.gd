extends SceneTree
## The split screen's viewports, cameras and HUDs come, follow the layout and go, and the
## window draws its own 3D again afterwards.

var drive: DriveScene
var failures := 0


func _initialize() -> void:
	OS.set_environment("PHONE_RACER_NO_SAVE", "1")
	drive = load("res://scenes/drive.tscn").instantiate()
	get_root().add_child(drive)
	_run.call_deferred()


func _check(ok: bool, what: String) -> void:
	print("%s  %s" % ["ok  " if ok else "FAIL", what])
	if not ok:
		failures += 1


func _ticks(n: int) -> void:
	for i in n:
		await physics_frame
	await process_frame


func _panes() -> Array[Node]:
	return drive.split.find_children("*", "SubViewport", false, false)


func _run() -> void:
	await _ticks(20)
	drive.goto("track")
	await _ticks(5)
	var hud_was := drive.hud.get_rect()
	_check(not drive.split.active and drive.split.get_child_count() == 0 and not root.disable_3d, "alone, nothing is allocated")
	for count in [2, 4, 3]:
		SplitDebug.players = count
		await _ticks(30)
		var panes := _panes()
		_check(drive.split.active and panes.size() == count and root.disable_3d, "%d players get %d viewports" % [count, count])
		var rects := SplitLayout.rects(count, Vector2(root.size))
		var fits := true
		for i in panes.size():
			var view := panes[i] as SubViewport
			fits = fits and Vector2(view.size) == rects[i].size and view.world_3d == root.find_world_3d()
			var hud := drive.players.list[i].hud
			fits = fits and hud.visible and hud.get_global_rect().is_equal_approx(drive.split.pane(i))
			fits = fits and hud.size.x >= SplitView.HUD_MIN.x - 1.0 and hud.size.y >= SplitView.HUD_MIN.y - 1.0
			var eye := view.get_camera_3d()
			fits = fits and eye != null and eye.global_position.distance_to(drive.players.list[i].camera.global_position) < 0.5
		_check(fits, "each pane matches its player's rect, HUD and camera")
	_check(root.get_camera_3d() == drive.camera, "the window's camera is still player 1's")
	SplitDebug.direction = "vertical"
	await _ticks(3)
	_check((_panes()[0] as SubViewport).size.x < root.size.x / 2, "a new direction applies live")
	SplitDebug.direction = ""
	SplitDebug.aspect = 21.0 / 9.0
	await _ticks(3)
	_check(drive.split.pane(0).position.y > 0.0, "a forced aspect letterboxes")
	SplitDebug.players = 1
	await _ticks(30)
	_check(_panes().size() == 1 and drive.split.active, "also for one player")
	SplitDebug.aspect = 0.0
	SplitDebug.players = 3
	await _ticks(30)
	drive.goto("race")
	await _ticks(30)
	_check(_panes().size() == 3, "a race keeps the panes")
	drive.menu.open("car")
	await _ticks(3)
	_check(_panes().size() == 3 and drive.split.garage_shown and drive.picking_cars(), "the garage has a pane for each player")
	drive.menu.set_screen("track")
	await _ticks(3)
	_check(not drive.split.active and _panes().is_empty() and not root.disable_3d, "the rest of the menu has the whole screen")
	SplitDebug.players = 0
	for p in drive.players.list:
		p.seen = -1
	drive.menu.close()
	drive.goto("track")
	await _ticks(30)
	_check(not drive.split.active and drive.split.get_child_count() == 0 and not root.disable_3d, "alone again, everything is freed")
	_check(drive.hud.get_rect() == hud_was and drive.hud.scale == Vector2.ONE and not drive.hud.clip_contents, "player 1's HUD covers the screen again")
	var hidden := drive.players.list.all(func(p: LocalPlayer) -> bool: return p.index == 0 or p.hud == null or not p.hud.visible)
	_check(hidden, "the other HUDs are hidden")
	print("FAILED %d" % failures if failures else "all ok")
	quit(1 if failures else 0)
