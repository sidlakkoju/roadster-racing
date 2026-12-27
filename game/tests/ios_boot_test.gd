extends SceneTree
## Exercise the splash scene that ships on the device. The simulator and
## ordinary scene tests normally go straight to drive.tscn.
## A rendered ios_metal pack also exercises a track change. Set SKETCH_TRACK
## to a drawing to start on an uncached custom layout and return to stock.

var failures := 0
var frames := 0
var prepared_on_entry := false
var initial_grip := 0.0
var previous := 0
var longest := 0


func _initialize() -> void:
	preload("touch_display.gd").prepare(root)
	OS.set_environment("PHONE_RACER_NO_SAVE", "1")
	OS.set_environment("PHONE_RACER_TOUCH", "1")
	OS.set_environment("GFX_MOBILE", "1")
	_run.call_deferred()


func _check(ok: bool, message: String) -> void:
	print(("PASS " if ok else "FAIL ") + message)
	if not ok:
		failures += 1


func _added(node: Node) -> void:
	if node is DriveScene:
		# child_entered_tree fires before child _ready callbacks. Checking after
		# the first draw would miss a synchronous track build on entry.
		var track := node.get_node("RaceTrack") as RaceTrack
		prepared_on_entry = track.prepared and track.finished and node.prebuilt_line != null
		if prepared_on_entry:
			initial_grip = node.prebuilt_line.limits.mu_lat


func _run() -> void:
	var splash := load("res://scenes/boot_ios.tscn").instantiate() as CanvasLayer
	root.child_entered_tree.connect(_added)
	previous = Time.get_ticks_msec()
	var start := previous
	root.add_child(splash)
	current_scene = splash
	while is_instance_valid(splash) and frames < 1200:
		await process_frame
		var now := Time.get_ticks_msec()
		longest = maxi(longest, now - previous)
		previous = now
		frames += 1
	root.child_entered_tree.disconnect(_added)
	print("iOS splash took %d ms over %d frames, longest interval %d ms" % [previous - start, frames, longest])
	var drive := current_scene as DriveScene
	if is_instance_valid(splash) or drive == null:
		push_error("The splash never handed off to the garage")
		quit(1)
		return
	_check(prepared_on_entry, "Track, scenery and racing line ready before the game enters the tree")
	_check(drive.menu.active and drive.touch != null and drive.showroom.display != null, "Garage opens with touch controls")
	_check(drive.car.definition.id == "roadster", "Roadster selected on launch")
	_check(drive.track.has_node("TerrainBody") and not drive.track.defer_terrain_collision, "Terrain collision ready for immediate play")
	_check(drive.race.line.track == drive.track and drive.race.line.line_v.size() == drive.track.points.size(), "Racing line matches the active circuit")
	if OS.get_environment("SKETCH_TRACK") != "":
		_check(drive.track.custom, "The splash opened the requested custom layout")
	_check(drive.track.wet == (drive.lighting().preset.key == "rain"), "Surface matches the launch weather")
	if OS.get_environment("RAIN") == "1":
		_check(drive.track.wet, "Rain requested at launch reduces grip")
	_check(is_equal_approx(initial_grip, drive.race.line.limits.mu_lat), "Initial solve uses the driving grip")
	if DisplayServer.get_name() != "headless":
		_check(_has_scenery(drive), "Detailed scenery is present on the opening circuit")
	if OS.has_feature("ios_metal"):
		# In the device pack, switching back to the stock track used to
		# dispatch its entire baked preload list again from a pool worker.
		drive.rebuild_for_track("circuit")
		_check(drive._pacer != null and drive._next_job == null, "Track changes use paced loading on Metal")
		for frame in 1200:
			await process_frame
			if current_scene is DriveScene and current_scene != drive:
				break
		if not current_scene is DriveScene or current_scene == drive:
			push_error("Circuit rebuild timed out")
			quit(1)
			return
		drive = current_scene as DriveScene
		_check(drive.track.finished and drive.track.built_id == "circuit" and drive.menu.active, "The stock circuit opens in the menu")
		if DisplayServer.get_name() != "headless":
			_check(_has_scenery(drive), "Detailed scenery is present after the track change")
	drive.goto("track")
	for i in 12:
		await physics_frame
	_check(not drive.menu.active and drive.car.visible and drive.car.global_position.is_finite(), "Free Drive starts")
	drive.queue_free()
	await process_frame
	await process_frame
	print("ios_boot_test: %d failures" % failures)
	quit(1 if failures else 0)


func _has_scenery(drive: DriveScene) -> bool:
	var venue := drive.track.furniture
	if venue == null or not venue.hd:
		return false
	for child in venue.get_node("Visuals").get_children():
		if child is MultiMeshInstance3D and child.multimesh != null and child.multimesh.instance_count > 0:
			return true
	return false
