extends Node
## Drives an exported player for check_player.py. It is loaded through override.cfg, so
## the game's own files stay exactly as shipped.
##
## CHECK_PLAN is a list of steps, separated by commas:
##   garage                       wait for the garage, save a picture
##   tier=<name>                  hold one quality level (low, medium, default, max, rt, path)
##   up=<index>                   Upscaling: 0 Native TAA, 1 FSR 2, 2 DLSS Quality
##   race=<sky>:<seconds>:<cars>  sky 0 sunny, 1 golden, 2 night, 3 rain; ends early when all finish
##   track=<oval|big|circuit>     change track. big has crossings and needs ten more models. Nothing is saved.
##   savetrack=<oval|big>         the same, but kept, so the next launch starts on it
##   shot=<name>                  save a picture
##   setunits, getunits           switch the speed unit and close, or print the saved one
##   close                        close the window the way a click on X does
##   wait                         stay open, for a click on X from outside
var out := OS.get_environment("CHECK_OUT")
var drive = null


func _ready() -> void:
	if DisplayServer.get_name() != "headless":
		_run.call_deferred()


func say(what: String, data := {}) -> void:
	data["t"] = Time.get_ticks_msec()
	print("CHECK ", what, " ", JSON.stringify(data))


func _frames(n: int) -> void:
	for i in n:
		await RenderingServer.frame_post_draw


func _shot(tag: String) -> void:
	await RenderingServer.frame_post_draw
	var image := get_viewport().get_texture().get_image()
	image.save_png(out.path_join(tag + ".png"))
	say("shot", {"name": tag, "size": str(image.get_size())})


func _status() -> Dictionary:
	return ClassDB.class_call_static(&"RenderingDevice", &"dlss_get_status")


func _close() -> void:
	say("closing")
	# What Window does for the close button: tell the game, then quit.
	get_tree().root.propagate_notification(NOTIFICATION_WM_CLOSE_REQUEST)
	get_tree().quit()


func _run() -> void:
	var tree := get_tree()
	var boot := tree.current_scene
	say("start", {"engine": Engine.get_version_info().hash, "os": OS.get_name(), "version": OS.get_version(),
		"gpu": RenderingServer.get_video_adapter_name(), "api": RenderingServer.get_video_adapter_api_version(),
		"driver": OS.get_video_adapter_driver_info(), "processors": OS.get_processor_count(), "user": OS.get_user_data_dir()})
	while tree.current_scene == boot:
		await tree.process_frame
	while is_instance_valid(boot):
		await tree.process_frame
	await RenderingServer.frame_post_draw
	drive = tree.current_scene
	say("garage_ready", {"menu": drive.menu.active, "track": drive.built_track_id()})
	for step in OS.get_environment("CHECK_PLAN").split(",", false):
		var value := step.get_slice("=", 1) if "=" in step else ""
		match step.get_slice("=", 0):
			"garage":
				await _frames(30)
				await _shot("garage")
			"tier":
				var at: int = Graphics.ALL_TIERS.find(value)
				if at >= Graphics.tier_count():
					say("tier", {"name": value, "available": false})
					continue
				var began := Time.get_ticks_msec()
				drive.menu.set_value("graphics", at)
				await _frames(20)
				say("tier", {"name": value, "available": true, "active": Graphics.tier_name(Graphics.tier_index()), "ms": Time.get_ticks_msec() - began})
			"up":
				var panel = drive.settings_panel.graphics_panel
				panel._select(int(value), panel.UPSCALING)
				await _frames(20)
				var vp = drive.view_3d()
				say("upscaling", {"asked": int(value), "selected": panel._selected(panel.UPSCALING, _status()), "status": _status(), "scale": vp.scaling_3d_scale, "size": str(vp.size)})
			"race":
				await _race(value)
			"track":
				await _track(value, false)
			"savetrack":
				await _track(value, true)
			"shot":
				await _shot(value)
			"setunits":
				var was: int = drive.menu.units_index()
				drive.menu.set_value("units", 1 - was)
				say("units", {"was": was, "now": drive.menu.units_index()})
				_close()
				return
			"getunits":
				say("units", {"now": drive.menu.units_index()})
			"close":
				_close()
				return
			"wait":
				return
	say("done")
	_close()


## A drawn oval, or five loops that cross four times, or back to the launch circuit.
func _track(shape: String, keep: bool) -> void:
	if not keep:
		OS.set_environment("PHONE_RACER_NO_SAVE", "1")
	var tree := get_tree()
	var catalog: Variant = load("res://scripts/world/track_catalog.gd")
	var id := "circuit"
	if shape != "circuit":
		var line := PackedVector2Array()
		for i in 300:
			var a := TAU * i / 300.0
			line.append(Vector2(380, 200) + (Vector2(300 * sin(a), 160 * sin(a * 5.0)) if shape == "big" else Vector2(300 * cos(a), 120 * sin(a))))
		var made: Dictionary = load("res://scripts/world/user_tracks.gd").create(line, 5000.0 if shape == "big" else 1600.0, shape)
		id = ""
		for i in range(2, catalog.count()):
			if catalog.id_at(i).ends_with(str(made.get("id", "?"))):
				id = catalog.id_at(i)
	say("track_change", {"name": shape, "id": id})
	var before = drive
	drive.menu.set_screen("track")
	var began := Time.get_ticks_msec()
	drive.menu.set_value("track", id)
	while tree.current_scene == before or tree.current_scene == null:
		await tree.process_frame
	var took := Time.get_ticks_msec() - began
	drive = tree.current_scene
	await _frames(30)
	say("track", {"name": shape, "ms": took, "built": drive.built_track_id(), "crossings": drive.get_node("RaceTrack").crossings.size() / 5})


func _race(value: String) -> void:
	var part := value.split(":")
	var race = drive.race
	drive.menu.set_value("lighting", int(part[0]))
	race.settings.opponents = float(part[2]) - 1.0
	race.settings.laps = 1.0
	race.settings.ai_level = 3.0
	race.bot_level = 3
	drive.goto("race")
	var times := PackedFloat32Array()
	var began := Time.get_ticks_msec()
	var last := Time.get_ticks_usec()
	var shot := false
	var done := 0
	while Time.get_ticks_msec() - began < float(part[1]) * 1000.0:
		await RenderingServer.frame_post_draw
		var now := Time.get_ticks_usec()
		times.append((now - last) / 1000.0)
		last = now
		if not shot and Time.get_ticks_msec() - began > float(part[1]) * 500.0:
			shot = true
			await _shot("race_sky%s_%s" % [part[0], Graphics.tier_name(Graphics.tier_index())])
			last = Time.get_ticks_usec()
		done = 0
		for c in race.competitors:
			done += 1 if c.finished else 0
		if done == race.competitors.size():
			break
	var sorted := times.duplicate()
	sorted.sort()
	var slow := 0
	for ms in times:
		slow += 1 if ms > 33.4 else 0
	say("race", {"sky": int(part[0]), "tier": Graphics.tier_name(Graphics.tier_index()), "cars": race.competitors.size(), "finished": done,
		"seconds": (Time.get_ticks_msec() - began) / 1000.0, "frames": times.size(), "speed": drive.car.speed_kmh() if drive.get("car") != null and drive.car.has_method("speed_kmh") else null,
		"median_ms": sorted[sorted.size() / 2], "p99_ms": sorted[int(sorted.size() * 0.99)], "max_ms": sorted[-1], "over_33ms": slow})
