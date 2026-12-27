extends SceneTree
## Drives races as a small child would at each difficulty: hands off, yanking the wheel
## about, and holding it hard over. ONLY=kids:random CARS=roadster runs just those.

const STYLES := ["none", "random", "left", "boost", "fly"]

var drive: DriveScene
var failures := 0


func _initialize() -> void:
	OS.set_environment("PHONE_RACER_NO_SAVE", "1")
	drive = load("res://scenes/drive.tscn").instantiate()
	drive.open_menu = 0
	get_root().add_child(drive)
	_run.call_deferred()


func _check(ok: bool, what: String) -> void:
	print("%s  %s" % ["ok  " if ok else "FAIL", what])
	failures += int(not ok)


func _pick(id: String) -> void:
	drive.menu.set_value("difficulty", id)


func _run() -> void:
	for i in 20:
		await process_frame
	var r := drive.receiver
	r.process_mode = Node.PROCESS_MODE_DISABLED
	r.connected = true
	_presets()
	var cars := OS.get_environment("CARS").split(",", false)
	if cars.is_empty():
		cars = ["roadster", "gt3rs", "classic"]
	for car in cars:
		drive.menu.set_value("car", car)
		drive._refresh_car()
		for style: String in STYLES:
			if style in ["boost", "fly"] and car != "roadster":
				continue
			# The whole set is ONLY=all. By default run the hardest ones, inside the five minutes a test gets.
			var hardest := style == "random" or (car == "roadster" and style in ["left", "fly"])
			if OS.get_environment("ONLY") in ["all", "kids:" + style] or (OS.get_environment("ONLY") == "" and hardest):
				await _race(car, "kids", style)
		if OS.get_environment("ONLY") in ["all", "easy"] or (OS.get_environment("ONLY") == "" and car == "roadster"):
			await _race(car, "easy", "flat out")
	if OS.get_environment("ONLY") in ["", "all"]:
		await _rescue()
		await _gas()
		await _standard()
	print("FAILED %d" % failures if failures else "all ok")
	quit(1 if failures else 0)


func _presets() -> void:
	var levels := []
	for id: String in DifficultyPreset.IDS:
		_pick(id)
		var p := drive.race.difficulty()
		levels.append(p.opponent_level)
		_check(drive.race.settings.ai_level == p.opponent_level and p.title != "" and p.blurb != "", "%s picks AI level %s" % [id, p.opponent_level])
	var sorted := levels.duplicate()
	sorted.sort()
	_check(levels == sorted, "opponents get faster with the difficulty")
	_check(not drive.menu.set_value("difficulty", "nonsense"), "an unknown difficulty is refused")
	_pick("standard")
	_check(drive.race.settings.ai_level == 3.0, "Standard has the usual opponents")
	_check(drive.race.difficulty().fit(drive.car.tuning) == drive.car.tuning, "and the car's own setup")
	_pick("kids")
	var row := drive.schema.find_row("top_speed")
	_check(drive.schema.value(row) == drive.race.difficulty().top_speed, "the tuning panel edits the difficulty in use")
	drive.schema.set_value(row, 120)
	_check(drive.race.difficulty().top_speed == 120.0 and DifficultyPreset.factory("kids").top_speed != 120.0, "a change is live and leaves the shipped preset alone")
	drive.schema.reset(row)
	_check(drive.race.difficulty().top_speed == DifficultyPreset.factory("kids").top_speed, "Reset brings the shipped value back")


func _race(car: String, id: String, style: String) -> void:
	_pick(id)
	drive.race.settings.opponents = 7
	drive.race.settings.laps = 2
	drive.goto("race")
	var rng := RandomNumberGenerator.new()
	rng.seed = 7
	var r := drive.receiver
	var p := drive.race.player
	var edge := 0.0
	var top := 0.0
	var high := 0.0
	var level := 1.0
	var aloft := 0
	var ticks := 0
	var hits := p.car.contact_count
	r.throttle = 1.0 if style == "flat out" else 0.0
	r.brake = 0.0
	r.last_packet_age_usec = 1000
	r.buttons = PhoneReceiver.BOOST if style == "boost" else 0
	while not p.finished and ticks < 120 * 400:
		if ticks % (24 if style == "flat out" else 60) == 0:
			if style == "flat out":
				# Late, rough steering for a point down the road, never lifting off.
				var i := drive.race.line.index_at(p.s + 10.0 + p.car.speed * 0.5)
				var to := p.car.to_local(drive.track.points[i])
				r.steer_rad = clampf(atan2(to.x, -to.z) * 1.6, -1.2, 1.2)
				ticks += 1
				await physics_frame
				continue
			r.steer_rad = {"none": 0.0, "random": rng.randf_range(-1.3, 1.3), "left": -1.3, "boost": 0.0, "fly": 0.0}[style]
		await physics_frame
		ticks += 1
		if style == "fly":
			# Hold Fly for four seconds, let go for four.
			r.buttons = PhoneReceiver.FLY if ticks % 960 < 480 else 0
			r.steer_rad = 0.6 * sin(ticks / 300.0)
			if p.car.wheels.all(func(w: Car.Wheel) -> bool: return not w.grounded):
				aloft += 1
				high = maxf(high, p.car.global_position.y - drive.track.surface_height(p.car.global_position.x, p.car.global_position.z))
				level = minf(level, p.car.global_basis.y.y)
		edge = maxf(edge, absf(p.d))
		top = maxf(top, p.car.speed * 3.6)
	var rival := 0.0
	for c in drive.race.competitors:
		rival = maxf(rival, c.progress if c != p else 0.0)
	r.buttons = 0
	if style == "fly":
		_check(aloft > 1200 and high < 9.0 and level > 0.8, "easy flying stays level and low: %.0f s in the air, up to %.1f m, never past %.0f° of lean" % [aloft / 120.0, high, rad_to_deg(acos(level))])
	print("      nearest rival %.0f m behind" % (p.progress - rival))
	print("      %s %s %s: P%d of 8, %.0f s, best lap %.1f, top %.0f km/h, widest %.1f m, off %d, spins %d, put back %d, contacts %d" % [car, id, style, p.position,
		ticks / 120.0, p.best_lap, top, edge, p.off_track_count, p.spins, p.resets, p.car.contact_count - hits])
	_check(p.finished, "%s: a driver steering '%s' finishes the race" % [car, style])
	if id == "easy":
		_check(p.off_track_count <= 6 and p.position <= 5, "and stays in the race on Easy")
		return
	_check(p.off_track_count <= 1 and p.spins == 0, "and stays on the road")
	# Flying is a slow, safe way round, so it costs places.
	if style not in ["left", "fly"]:
		_check(p.position <= 4, "and does well")


func _rescue() -> void:
	_pick("kids")
	drive.goto("track")
	drive.receiver.steer_rad = 0.0
	for i in 60:
		await physics_frame
	var track := drive.track
	drive.car.reset_to(Transform3D(Basis.looking_at(track.tangents[300].cross(Vector3.UP)), track.points[300] + track.tangents[300].cross(Vector3.UP).normalized() * 16.0 + Vector3.UP * 1.5))
	for i in 120 * 14:
		await physics_frame
	var d := drive.race.line.d_of(drive.car.global_position, track.nearest(drive.car.global_position, -1))
	_check(absf(d) < RaceTrack.HALF_WIDTH and drive.car.speed > 5.0, "a lost car is back on the road and driving (%.1f m, %.0f km/h)" % [d, drive.car.speed * 3.6])


## The COPVs from half full, after five seconds of driving.
func _gas() -> void:
	drive.menu.set_value("car", "roadster")
	drive._refresh_car()
	for id: String in ["kids", "standard"]:
		_pick(id)
		drive.goto("track")
		var car := drive.car
		drive.receiver.buttons = PhoneReceiver.BOOST
		while car._core.nitrogen_kg() > 125.0:
			await physics_frame
		drive.receiver.buttons = 0
		await physics_frame
		await physics_frame
		var from: float = car._core.nitrogen_kg()
		for i in 600:
			await physics_frame
		var gained: float = car._core.nitrogen_kg() - from
		_check(absf(gained - 125.0) < 3.0 if id == "kids" else gained <= 0.0, "%s regains %.0f of 250 kg of gas in 5 s" % [id, gained])


func _standard() -> void:
	_pick("standard")
	drive.goto("track")
	var r := drive.receiver
	r.steer_rad = 0.3
	r.throttle = 0.6
	for i in 30:
		await physics_frame
	_check(is_equal_approx(drive.car.input_throttle, 0.6) and is_equal_approx(drive.car.input_steer, drive.shaper.shape(0.3)), "Standard passes the driver's inputs through untouched")
	r.throttle = 0.0
	await physics_frame
	await physics_frame
	_check(drive.car.input_throttle == 0.0, "and never presses the throttle")
