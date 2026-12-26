extends SceneTree
## Leaving the game while a track loads must not hang. The build asks the renderer for
## meshes and shaders, which only the main thread answers. A hang shows as a timeout.
##
##   tools/test.sh quit_while_loading_test


func _initialize() -> void:
	OS.set_environment("PHONE_RACER_NO_SAVE", "1")
	_run.call_deferred()


func _run() -> void:
	var failures := 0
	for frames in [1, 20]:
		var drive: DriveScene = load("res://scenes/drive.tscn").instantiate()
		root.add_child(drive)
		current_scene = drive
		await process_frame
		drive.rebuild_for_track(TrackCatalog.id_at(2))
		for frame in frames:
			await process_frame
		var building := drive._next_task >= 0 and not WorkerThreadPool.is_task_completed(drive._next_task)
		var began := Time.get_ticks_msec()
		root.remove_child(drive)
		var ok := building and drive._next == null and drive._next_task < 0
		print("%s left a build after %d frames, in %d ms" % ["PASS" if ok else "FAIL", frames, Time.get_ticks_msec() - began])
		failures += 0 if ok else 1
		drive.free()
	quit(1 if failures else 0)
