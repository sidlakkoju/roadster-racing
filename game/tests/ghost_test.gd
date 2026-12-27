extends SceneTree
## The free drive ghost: recording the player's best lap, choosing an AI lap, rewinds and the menus.

const DT := 1.0 / 120.0

var drive: DriveScene
var ghost: GhostRacer
var failures := 0


func _initialize() -> void:
	OS.set_environment("PHONE_RACER_NO_SAVE", "1")
	drive = load("res://scenes/drive.tscn").instantiate()
	drive.open_menu = 0
	root.add_child(drive)
	_run.call_deferred()


func _check(ok: bool, what: String) -> void:
	print("%s  %s" % ["ok  " if ok else "FAIL", what])
	failures += int(not ok)


func _tick(at: Transform3D) -> void:
	drive.car.global_transform = at
	drive._clock += DT
	drive._update_lap()


## Carries the car round an AI lap, `pace` times as fast, from just before the line to just after it.
func _lap(from: GhostLap, pace: float, to := 1.0) -> void:
	drive._track_index = drive.track.points.size() - 2
	drive._lap_start = -1.0
	var t := from.time - 0.3
	while t < from.time:
		_tick(from.pose(t))
		t += DT * pace
	t = 0.0
	while t < from.time * to:
		_tick(from.pose(t))
		t += DT * pace
	if to >= 1.0:
		for k in 20:
			_tick(from.pose(k * DT * pace))


func _run() -> void:
	for i in 10:
		await process_frame
	ghost = drive.ghost
	drive.menu.set_value("ghost", "off")
	_check(ghost.offered() and not ghost.on() and ghost.car == null, "nothing is built while it's off")
	drive.menu.set_value("ghost", "ai")
	drive.time.pause()
	var frames := 0
	var spent := 0
	while (GhostRacer._ai.get(ghost._ai_key(), []) as Array).size() < GhostRacer.LEVELS and frames < 5000:
		await process_frame
		frames += 1
	var laps: Array = GhostRacer._ai[ghost._ai_key()]
	print("AI laps after %d paused frames: %s" % [frames, laps.map(func(l: GhostLap) -> String: return "%.3f" % l.time if l != null else "none")])
	_check(laps.size() == 5 and not laps.has(null), "every AI level has a lap")
	var refs := drive.race.tune.reference_laps
	for i in 5:
		_check(absf(laps[i].time - refs[i]) < 2.5, "%s laps in %.2f, about its reference %.2f" % [laps[i].title, laps[i].time, refs[i]])
		_check(i == 0 or laps[i].time < laps[i - 1].time, "and faster than the level below")
	_check(ghost.lap == laps[0], "with no lap yet the slowest AI is next")
	var n := drive.track.points.size()
	_check(laps[2].passed(0) < 0.1 and absf(laps[2].passed(n / 2) - laps[2].time * 0.5) < laps[2].time * 0.2 and laps[2].passed(n - 1) <= laps[2].time, "a lap knows when it passed each point")

	drive.process_mode = Node.PROCESS_MODE_DISABLED
	ghost.process_mode = Node.PROCESS_MODE_ALWAYS
	drive.menu.set_value("ghost", "best")
	await process_frame
	_check(ghost.lap == null and not ghost.shown() and ghost.best() == null, "no best lap, no ghost")
	_lap(laps[2], 1.01)
	await process_frame
	var first := ghost.best()
	_check(first != null and absf(first.time - laps[2].time / 1.01) < 0.05 and absf(first.time - drive.last_lap) < 0.0001, "a lap becomes the best, with the time on the clock")
	_check(ghost.lap == first, "and the ghost")
	var worst := 0.0
	for k in 200:
		var t := first.time * k / 200.0
		worst = maxf(worst, first.pose(t).origin.distance_to(laps[2].pose(t * 1.01).origin))
	_check(worst < 2.0, "it replays where the car went (%.2f m apart at most)" % worst)
	drive.menu.set_value("ghost", "ai")
	await process_frame
	_check(ghost.lap == laps[3], "a lap faster than Pro brings up Expert")
	_lap(laps[1], 1.0)
	_check(ghost.best() == first, "a slower lap changes nothing")

	# Half a lap, a rewind, and on.
	_lap(laps[3], 1.01, 0.5)
	var saved := drive.capture_state()
	var at := drive.lap_time
	for k in 240:
		_tick(laps[0].pose(k * DT))
	drive._lap_start = -1.0
	drive.restore_state(saved)
	var t := at * 1.01
	while t < laps[3].time + 0.1:
		t += DT * 1.01
		_tick(laps[3].pose(t))
	await process_frame
	_check(ghost.best() != first and absf(ghost.best().time - laps[3].time / 1.01) < 0.05, "a rewound lap still records")
	_check(ghost.lap == laps[4], "and Alien is next")
	# Rewound over the line: the lap goes on from its own rows.
	var second := ghost.best()
	_lap(laps[4], 1.01, 0.98)
	saved = drive.capture_state()
	var before := drive.lap_time
	for pass_ in 2:
		t = before * 1.01
		while t < laps[4].time + 0.3:
			t += DT * 1.01
			_tick(laps[4].pose(t))
		if pass_ == 0:
			_check(ghost.best() != second, "crossing the line sets the best")
			GhostRacer._best[ghost._key()] = second
			drive.restore_state(saved)
	_check(ghost.best() != second, "and does again after a rewind over it")
	await process_frame
	_check(ghost.lap == ghost.best() and ghost.lap.level == 0, "faster than every AI, only your best is left")
	var fastest := ghost.best()

	# Skipping most of the lap.
	drive._track_index = n - 2
	_tick(laps[2].pose(laps[2].time - 0.02))
	for k in 60:
		_tick(laps[2].pose(k * DT))
	for k in 60:
		_tick(laps[2].pose(laps[2].time - 0.5 + k * DT))
	for k in 10:
		_tick(laps[2].pose(k * DT))
	_check(drive.last_lap < 5.0 and ghost.best() == fastest, "a lap that skips the track is no ghost")

	# What is on screen.
	drive.time.paused = true
	drive._lap_start = drive._clock - 20.0
	drive._track_index = 200
	await process_frame
	_check(ghost.shown() and ghost.car.global_position.distance_to(fastest.pose(20.0 + DT).origin) < 0.5, "it is where that lap was at this time")
	_check(ghost.car.collision_layer == 0 and ghost.car.collision_mask == 0 and not drive._marking_cars().has(ghost.car), "it touches nothing and leaves no marks")
	_check(is_equal_approx(ghost.delta(), drive.lap_time - fastest.passed(200)), "the gap is to its time here")
	drive._lap_start = -1.0
	await process_frame
	_check(not ghost.shown(), "it waits for the start line")
	drive._lap_start = drive._clock - fastest.time - 2.0
	await process_frame
	_check(not ghost.shown(), "and goes after its finish")
	var rows := drive.settings_panel.rows()
	_check(rows.count("ghost") == 1, "the pause settings have a ghost row")
	drive.settings_panel._act("ghost", 1)
	await process_frame
	_check(drive.race.settings.ghost == "off" and ghost.car == null, "which turns it off")
	drive.menu.set_value("ghost", 1)
	_check(drive.race.settings.ghost == "best" and not drive.menu.set_value("ghost", "nobody"), "values are checked")
	drive.track.wet = true
	_check(ghost.best() == null, "a wet track has its own best")
	drive.track.wet = false

	drive.process_mode = Node.PROCESS_MODE_ALWAYS
	drive.goto("race")
	await process_frame
	_check(not ghost.on() and not "ghost" in drive.settings_panel.rows(), "a race has none")
	drive.menu.open("mode")
	drive.menu.set_value("mode", "free")
	_check("ghost" in drive.menu_ui._setup_rows(), "the free drive menu offers it")
	drive.menu.set_value("mode", "hotlap")
	_check(not "ghost" in drive.menu_ui._setup_rows(), "and only that")
	print("FAILED %d" % failures if failures else "all ok")
	quit(1 if failures else 0)
