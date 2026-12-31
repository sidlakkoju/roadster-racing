extends Node

const FRAMES := 800
const SETTLE := 180

var drive: DriveScene


func _ready() -> void:
	process_mode = Node.PROCESS_MODE_ALWAYS
	while get_window().has_node("BootDesktop"):
		await get_tree().process_frame
	await RenderingServer.frame_post_draw
	drive = DriveScene.current
	if drive == null or not drive.menu.active:
		push_error("The player did not open the garage")
		get_tree().quit(1)
		return
	print("Garage ready in %.3f ms" % (Time.get_ticks_usec() / 1000.0))

	DisplayServer.window_set_vsync_mode(DisplayServer.VSYNC_DISABLED)
	Engine.max_fps = 0
	seed(241)
	drive.race.settings.opponents = 11
	drive.start_mode("race", "circuit")
	for i in 120:
		await get_tree().process_frame
	if drive.race.competitors.size() != 12:
		push_error("Expected a race with 12 cars")
		get_tree().quit(1)
		return
	var view := drive.view_3d()
	print("Race with %d cars, %s %s, %s, scale %.2f, TAA %s" % [drive.race.competitors.size(),
		RenderingServer.get_current_rendering_method(), Graphics.tier, view.size, view.scaling_3d_scale, view.use_taa])

	drive.goto("track")
	drive.set_physics_process(false)
	drive.line_view.visible = false
	drive.camera.process_mode = Node.PROCESS_MODE_DISABLED
	drive.camera.fov = 68
	Engine.max_fps = 0
	DisplayServer.window_set_vsync_mode(DisplayServer.VSYNC_DISABLED)
	var times := PackedInt64Array()
	for index in [drive.track.points.size() - 30, 150]:
		await _measure(index, times)
	times.sort()
	var elapsed := 0
	for us in times:
		elapsed += us
	print("Frames %d, %.3f FPS, p50/p95/p99 %.3f/%.3f/%.3f ms" % [times.size(), times.size() * 1e6 / elapsed,
		times[ceili(0.5 * times.size()) - 1] / 1000.0, times[ceili(0.95 * times.size()) - 1] / 1000.0,
		times[ceili(0.99 * times.size()) - 1] / 1000.0])
	get_tree().root.propagate_notification(NOTIFICATION_WM_CLOSE_REQUEST)
	get_tree().quit()


func _measure(index: int, times: PackedInt64Array) -> void:
	var track := drive.track
	var p := track.points[index]
	var target := p + track.tangents[index] * 40.0
	var car := Vector3(p.x, track.surface_height(p.x, p.z) + 0.7, p.z)
	var ahead := (target - car) * Vector3(1, 0, 1)
	drive.car.reset_to(Transform3D(Basis.looking_at(ahead, Vector3.UP), car))
	drive.car.hold = true
	drive.camera.look_at_from_position(car - ahead.normalized() * 6.5 + Vector3.UP * 1.5, target)
	drive.camera.reset_physics_interpolation()
	for i in SETTLE:
		await get_tree().process_frame
	var last := Time.get_ticks_usec()
	for i in FRAMES:
		await get_tree().process_frame
		var now := Time.get_ticks_usec()
		times.append(now - last)
		last = now
