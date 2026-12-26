extends SceneTree
## The desktop loading screen's threaded load of the game always ends.
##
## A script that load()s while Godot sets its static variables can freeze it
## (godotengine/godot#120827): the loader needs the script lock on another thread. That
## thread has to get there first, which is rare on a free processor. So on Linux the load
## runs in processes held to one processor each, where it's the usual result.
##
##   tools/gd.sh threaded_load_test

const DRIVE := "res://scenes/drive.tscn"
const CHILD := "THREADED_LOAD_CHILD"
const TRIES := 3
const LIMIT := 20


## Name no game class in this file: that would load the scripts before the test does.
func _initialize() -> void:
	if not OS.has_environment(CHILD) and OS.get_name() == "Linux":
		_run_children()
		return
	var start := Time.get_ticks_msec()
	ResourceLoader.load_threaded_request(DRIVE)
	while ResourceLoader.load_threaded_get_status(DRIVE) == ResourceLoader.THREAD_LOAD_IN_PROGRESS:
		if Time.get_ticks_msec() - start > LIMIT * 1000:
			print("FAIL The threaded load of the game never ended")
			# A normal quit would wait for the stuck loader.
			OS.kill(OS.get_process_id())
		await process_frame
	_finish(ResourceLoader.load_threaded_get(DRIVE) is PackedScene)


func _run_children() -> void:
	OS.set_environment(CHILD, "1")
	var processors := _allowed_processors()
	for i in TRIES:
		var output := []
		var code := OS.execute("taskset", ["-c", processors[i % processors.size()], OS.get_executable_path(),
			"--headless", "--path", ProjectSettings.globalize_path("res://"),
			"--script", "res://tests/threaded_load_test.gd"], output, true)
		if code != 0:
			print("Load %d of %d exited with %d:\n%s" % [i + 1, TRIES, code, "".join(output)])
			_finish(false)
			return
	_finish(true)


func _finish(ok: bool) -> void:
	print(("PASS" if ok else "FAIL") + " The threaded load of the game ends")
	print("RESULT threaded load test %s" % ("passed" if ok else "failed"))
	quit(0 if ok else 1)


## The processors this process may use, last first: the first ones are the busiest.
func _allowed_processors() -> PackedStringArray:
	var output := []
	OS.execute("taskset", ["-cp", str(OS.get_process_id())], output)
	var found := PackedStringArray()
	for part in "".join(output).get_slice(": ", 1).strip_edges().split(",", false):
		var ends := part.split("-")
		for processor in range(int(ends[0]), int(ends[-1]) + 1):
			found.append(str(processor))
	found.reverse()
	return found if not found.is_empty() else PackedStringArray(["0"])
