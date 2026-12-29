extends "res://tests/paced_build_test.gd"
## A drawing's track starts building before it is saved (DriveScene.build_ahead). Saving it
## must give the same track, line and list as building it afterwards. A drawing that is
## redrawn or left must leave nothing behind. Runs on a worker and then paced, as on the web.
##
##   tools/test.sh build_ahead_test

const DIR := "user://build_ahead_test_tracks"


func _check(ok: bool, what: String) -> void:
	print(("PASS  " if ok else "FAIL  ") + what)
	if not ok:
		failures.append(what)


func _initialize() -> void:
	OS.set_environment("PHONE_RACER_NO_SAVE", "1")
	OS.set_environment("PHONE_RACER_TRACKS_DIR", DIR)
	_empty(DIR)
	# The AI learns a drawn track within seconds, and a track built after that takes its
	# improved line. Both builds compared here must use the plain one.
	node_added.connect(func(n: Node) -> void:
		if n is AiTuner:
			n.process_mode = Node.PROCESS_MODE_DISABLED)
	var drive: DriveScene = load("res://scenes/drive.tscn").instantiate()
	drive.open_menu = 1
	get_root().add_child(drive)
	_run()


func _run() -> void:
	await _settle()
	for mode in ["worker", "paced"]:
		OS.set_environment("PHONE_RACER_PACED", "1" if mode == "paced" else "0")
		await _saved_when_ready(mode)
		await _saved_while_building(mode)
		await _redrawn(mode)
		await _left(mode)
		await _another_picked(mode)
	_empty(DIR)
	print("build_ahead_test: %d failures" % failures.size())
	quit(0 if failures.is_empty() else 1)


func _saved_when_ready(mode: String) -> void:
	var sketch := await _draw(_eight())
	var drive := DriveScene.current
	var began := await _until(func() -> bool: return drive.ahead_id() != "")
	_check(began, mode + ": the track starts building once it is drawn")
	_check(not drive.track_building() and not drive.menu.rebuild_pending() and drive.building_track_id() == "", mode + ": the menu says nothing about it")
	_check(await _until(func() -> bool: return _ready_ahead(drive)), mode + ": it finishes and waits")
	await _settle()
	_check(DriveScene.current == drive and drive.menu.screen == FrontEnd.DRAW, mode + ": the drawing screen stays")
	var id := drive.ahead_id()
	_check(UserTracks.list().is_empty() and not UserTracks.exists(id) and _files(DIR) == 0, mode + ": no track is saved yet")
	_check(_files(RacingLine.USER_CACHE_DIR) == 0, mode + ": nor its line")
	var rec := sketch.save_as("Ahead")
	_check(UserTracks.catalog_id(rec) == id, mode + ": Save keeps the id it was built under")
	var t := Time.get_ticks_msec()
	await _swapped(drive)
	print("INFO  %s: %d ms from Save to the new track" % [mode, Time.get_ticks_msec() - t])
	_check(DriveScene.current.built_track_id() == id and UserTracks.find(id)["name"] == "Ahead", mode + ": the saved track is in")
	_check(_files(RacingLine.USER_CACHE_DIR) == 1, mode + ": its line is saved with it")
	var signs := DriveScene.current.track.structures.signs
	_check(signs == null or signs._badge.title == "Ahead", mode + ": its signs carry the name typed after it was built")
	await _settle()
	var ahead := _scene_hash(DriveScene.current)
	_drop_line_cache()
	await _rebuild("circuit", mode)
	_check(ahead == await _rebuild(id, mode), mode + ": it matches the same track built after saving")
	_clean_up()


func _saved_while_building(mode: String) -> void:
	var sketch := await _draw(_eight())
	var drive := DriveScene.current
	await _until(func() -> bool: return drive.ahead_id() != "")
	var ahead := drive._next
	var rec := sketch.save()
	await _until(func() -> bool: return drive.track_building())
	_check(drive._next == ahead and drive.building_track_id() == UserTracks.catalog_id(rec), mode + ": Save takes over a build under way")
	await _swapped(drive)
	_check(DriveScene.current == ahead and ahead.built_track_id() == UserTracks.catalog_id(rec), mode + ": and that build becomes the track")
	_check(_files(RacingLine.USER_CACHE_DIR) == 1, mode + ": with its line saved")
	# The same drawing saved again is another track.
	var draft := UserTracks.new()
	draft.preview(_eight(), 2400.0)
	var planned := draft.draft()
	var one := draft.save_drawing(_eight(), 2400.0, "One")
	var two := draft.save_drawing(_eight(), 2400.0, "Two")
	_check(UserTracks.catalog_id(one) == planned and one["id"] != two["id"], mode + ": saving a drawing twice makes two tracks")
	UserTracks.remove(planned)
	_check(UserTracks.find(planned).is_empty(), mode + ": a deleted track is gone, draft and all")
	_clean_up()


func _redrawn(mode: String) -> void:
	var sketch := await _draw(_eight())
	var drive := DriveScene.current
	await _until(func() -> bool: return drive.ahead_id() != "")
	var first := drive.ahead_id()
	for i in 5:
		await process_frame
	_stroke(sketch, _oval())
	_check(drive.ahead_id() == "", mode + ": drawing again drops the first track")
	await _until(func() -> bool: return drive.ahead_id() != "")
	_check(drive.ahead_id() != first and not drive.track_building(), mode + ": the new drawing builds instead, out of sight")
	var rec := sketch.save()
	await _swapped(drive)
	_check(DriveScene.current.built_track_id() == UserTracks.catalog_id(rec) and DriveScene.current.track.layout_hash() == rec["layout_hash"], mode + ": and is the one saved")
	_check(UserTracks.list().size() == 1 and _files(RacingLine.USER_CACHE_DIR) == 1, mode + ": the first leaves nothing behind")
	_clean_up()


func _left(mode: String) -> void:
	await _draw(_eight())
	var drive := DriveScene.current
	await _until(func() -> bool: return drive.ahead_id() != "")
	drive.menu.back()
	_check(await _until(func() -> bool: return drive.ahead_id() == "" and drive._next == null), mode + ": leaving the drawing drops its track")
	await _settle()
	_check(DriveScene.current == drive and drive.menu.screen == "track" and not drive.menu.rebuild_pending(), mode + ": and the menu carries on")
	_check(UserTracks.list().is_empty() and _files(DIR) == 0 and _files(RacingLine.USER_CACHE_DIR) == 0, mode + ": with nothing saved")


func _another_picked(mode: String) -> void:
	var saved := UserTracks.catalog_id(UserTracks.create(_oval(), 1600.0, "Oval"))
	await _draw(_eight())
	var drive := DriveScene.current
	await _until(func() -> bool: return drive.ahead_id() != "")
	drive.menu.show_saved_track(saved)
	await _swapped(drive)
	_check(DriveScene.current.built_track_id() == saved, mode + ": picking a saved track meanwhile builds that one")
	_clean_up()


func _draw(points: PackedVector2Array) -> TrackSketch:
	var drive := DriveScene.current
	drive.menu.set_screen("track")
	drive.menu_ui.open_draw()
	await _until(func() -> bool: return drive.track_sketch.visible)
	_stroke(drive.track_sketch, points)
	return drive.track_sketch


func _stroke(sketch: TrackSketch, points: PackedVector2Array) -> void:
	var c := sketch.canvas().get_center()
	sketch._start_stroke(c + points[0])
	for i in range(1, points.size()):
		sketch.stroke.append(c + points[i])
	sketch._end_stroke()


func _ready_ahead(drive: DriveScene) -> bool:
	return drive._ahead and drive._pacer != null and drive._paced_phase == 3


func _until(done: Callable) -> bool:
	var end := Time.get_ticks_msec() + 40000
	while not done.call():
		if Time.get_ticks_msec() > end:
			return false
		await process_frame
	return true


func _swapped(old: DriveScene) -> void:
	var was := old.get_instance_id()
	_check(await _until(func() -> bool: return DriveScene.current != null and DriveScene.current.get_instance_id() != was), "the new track came in")


func _clean_up() -> void:
	_empty(DIR)
	UserTracks.reload_from_disk()
	_drop_line_cache()


func _oval() -> PackedVector2Array:
	var out := PackedVector2Array()
	for k in 200:
		var t := TAU * k / 200.0
		out.append(Vector2(380.0 * cos(t), 190.0 * sin(t) + 30.0 * sin(3.0 * t)))
	return out


func _files(dir: String) -> int:
	return DirAccess.get_files_at(dir).size() if DirAccess.dir_exists_absolute(dir) else 0


func _empty(dir: String) -> void:
	var path := ProjectSettings.globalize_path(dir)
	if DirAccess.dir_exists_absolute(path):
		for f in DirAccess.get_files_at(path):
			DirAccess.remove_absolute(path + "/" + f)
