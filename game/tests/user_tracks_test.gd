extends SceneTree

## Saved drawn tracks: save, list, rebuild to the same layout, rename, delete, and
## pick one in the front end and race on it. Uses a temporary tracks folder.
##
##   PHONE_RACER_PORT=0 godot --headless --fixed-fps 120 --path game --script res://tests/user_tracks_test.gd

var steps: Array[Callable] = []
var waits: Array[int] = []
var at := 0
var wait := 0
var failures: PackedStringArray = []
var dir := ""
var eight := {}
var oval := {}
var drawn := {}


func drive() -> DriveScene:
	return DriveScene.current


static func figure_eight(scale := 300.0, n := 220) -> PackedVector2Array:
	var out := PackedVector2Array()
	for i in n:
		var t := TAU * i / n
		out.append(Vector2(640, 420) + Vector2(sin(t), sin(t) * cos(t)) * Vector2(scale, scale * 0.9))
	return out


static func oval_stroke(n := 160) -> PackedVector2Array:
	var out := PackedVector2Array()
	for i in n:
		var t := TAU * i / n
		out.append(Vector2(700, 450) + Vector2(cos(t) * 380.0, sin(t) * 190.0 + sin(3.0 * t) * 30.0))
	return out


func _initialize() -> void:
	OS.set_environment("PHONE_RACER_NO_SAVE", "1")
	dir = "user://test_tracks_%d" % OS.get_process_id()
	OS.set_environment("PHONE_RACER_TRACKS_DIR", dir)
	_check(UserTracks.list().is_empty(), "the temporary tracks folder starts empty")
	eight = UserTracks.create(figure_eight(), 2400.0, "")
	_check(not eight.has("error") and eight.get("name") == "Track 1", "a figure eight saves with a default name (%s)" % eight.get("name", eight.get("error")))
	_check(FileAccess.file_exists("%s/%s.json" % [dir, eight.get("id", "")]), "one JSON file per track")
	_check((eight.get("crossings", []) as Array).size() == 1, "the figure eight has one crossing")
	oval = UserTracks.create(oval_stroke(), 1600.0, "  Bean  ")
	_check(oval.get("name") == "Bean", "a given name is kept, trimmed")
	_check(UserTracks.next_name() == "Track 3", "the next default name counts on")
	var bad := UserTracks.create(PackedVector2Array([Vector2(1, 1), Vector2(2, 2)]), 2400.0)
	_check(bad.has("error"), "a scribble isn't saved (%s)" % bad.get("error", ""))
	UserTracks.reload_from_disk()
	var listed := UserTracks.list()
	_check(listed.size() == 2 and listed[0]["id"] == eight["id"] and listed[1]["id"] == oval["id"], "both tracks list, oldest first, after reading the folder again")
	var rec := UserTracks.find(UserTracks.catalog_id(eight))
	var cps := UserTracks.control_points(rec)
	_check(cps.size() >= 8 and RaceTrack.hash_of(cps) == int(rec["layout_hash"]), "the saved stroke rebuilds to the stored layout hash")
	_check(UserTracks.rename(UserTracks.catalog_id(oval), "Kidney"), "rename works")
	UserTracks.reload_from_disk()
	_check(UserTracks.find(UserTracks.catalog_id(oval)).get("name") == "Kidney", "the new name is on disk")
	_check(not UserTracks.rename(UserTracks.catalog_id(oval), "   "), "an empty name is refused")
	var ids := TrackCatalog.ids()
	var b := TrackCatalog.TRACKS.size()
	_check(ids.size() == b + 2 and ids[0] == "circuit" and ids[b] == UserTracks.catalog_id(eight), "the catalogue lists the built-in tracks, then the saved ones")
	_check(TrackCatalog.display_name(ids[b + 1]) == "Kidney" and TrackCatalog.detail(ids[b], null).contains("1 crossing"), "names and details come from the saved files")
	_check_preview()

	var d: DriveScene = load("res://scenes/drive.tscn").instantiate()
	d.open_menu = 1
	get_root().add_child(d)
	_queue(30, func() -> void:
		_check(drive().built_track_id() == "circuit", "the game starts on the circuit")
		drive().menu.set_value("lighting", 2)
		drive().menu.set_screen("track")
	)
	_queue(3, func() -> void:
		for i in TrackCatalog.count():
			_key(KEY_DOWN)
		_key(KEY_ENTER)
	)
	_queue(3, func() -> void:
		_check(drive().menu.screen == FrontEnd.DRAW and drive().track_sketch.visible, "Down past the last track, Enter opens the drawing screen")
		_check(drive().track_sketch._name_edit.text == "Track 3", "the name field defaults to the next name")
		var sk := drive().track_sketch
		sk.stroke = PackedVector2Array([Vector2(10, 200), Vector2(14, 204), Vector2(20, 210)])
		for i in 8:
			sk.stroke.append(Vector2(30 + i, 220))
		sk.clean()
		_check(sk.error and sk.cleaned.is_empty(), "a drawing that can't be cleaned shows a message: %s" % sk.message)
		sk.save()
		_check(UserTracks.list().size() == 2, "and isn't saved")
		_key(KEY_ESCAPE)
	)
	_queue(3, func() -> void:
		_check(drive().menu.screen == "track", "Esc goes back to the track step")
		# From Draw to the last track, then to the one before.
		_key(KEY_UP)
		_key(KEY_UP)
	)
	_queue(3, func() -> void:
		_check(drive().menu.track_id() == UserTracks.catalog_id(eight) and drive().menu.rebuild_pending(), "Up picks the saved track and a rebuild is due")
		_check(drive().menu_ui.visible, "the track step still shows")
	)
	_queue(150, func() -> void:
		var dr := drive()
		_check(dr.built_track_id() == UserTracks.catalog_id(eight), "the scene was rebuilt on the saved track")
		_check(dr.track.layout_hash() == int(eight["layout_hash"]), "the built track has the saved layout hash")
		_check(dr.track.crossings.size() == 5 and dr.track.structures != null, "its crossing has a structure")
		_check_crossing_boards(dr.track)
		var badge := dr.track.structures.signs._badge
		var id := dr.built_track_id()
		_check(badge != null and badge.title == "Track 1" and badge.route == TrackCatalog.outline(id), "the crossing shows the saved course name and route")
		_check(dr.menu.rename_track(id, "Switchback Point") and badge.title == "Switchback Point", "renaming the active course updates its signs without a rebuild")
		_check(dr.menu.rename_track(id, "Track 1"), "restore the default name")
		_check(dr.menu.active and dr.menu.screen == "track" and dr.menu.lighting_index() == 2, "the menu reopens on the track step with the same lighting")
		_check(dr.menu_ui._ai_tag(dr.menu.track_id())[0] != "", "the entry shows an AI status (%s)" % dr.menu_ui._ai_tag(dr.menu.track_id())[0])
		dr.menu.set_screen(FrontEnd.DRAW)
	)
	_queue(3, func() -> void:
		var sk := drive().track_sketch
		sk.stroke = oval_stroke()
		sk.set_length(2)
		_check(not sk.error and sk.cleaned.size() > 50 and sk.length() == 3400.0, "a drawing cleans on the drawing screen: %s" % sk.message)
		sk._name_edit.text = "Long bean"
		sk.save()
	)
	_queue(5, func() -> void:
		var list := UserTracks.list()
		_check(list.size() == 3 and list[2]["name"] == "Long bean" and float(list[2]["length"]) == 3400.0, "Save adds it to the list with its name and length")
		drawn = list[2]
		_check(drive().menu.screen == "track" and drive().menu.track_id() == UserTracks.catalog_id(drawn), "and selects it")
	)
	_queue(150, func() -> void:
		var dr := drive()
		_check(dr.built_track_id() == UserTracks.catalog_id(drawn) and dr.track.layout_hash() == int(drawn["layout_hash"]), "the new track is built")
		dr.menu.set_value("mode", "race")
		dr.menu.set_value("opponents", 2)
		dr.menu.set_value("laps", 1)
		dr.menu.set_screen("mode")
		_key(KEY_ENTER)
	)
	_queue(70, func() -> void:
		var dr := drive()
		_check(not dr.menu.active and dr.race.in_race() and dr.race.competitors.size() == 3, "a race starts on the saved track")
		_check(dr.lighting().preset != null and dr.menu.lighting_index() == 2, "with the chosen lighting")
		_check(UserTracks.find(UserTracks.catalog_id(drawn)).get("last_raced", "") != "", "and it is marked as raced")
		_check(UserTracks.record_lap(UserTracks.catalog_id(drawn), "gt3rs", 95.5) and not UserTracks.record_lap(UserTracks.catalog_id(drawn), "gt3rs", 97.0), "best laps keep the fastest per car")
		dr.menu.open("track")
	)
	_queue(10, func() -> void:
		drive().menu.set_value("track", "circuit")
		drive().menu.next()
	)
	_queue(150, func() -> void:
		var dr := drive()
		_check(dr.built_track_id() == "circuit" and not dr.track.custom and dr.track.layout_hash() == RaceTrack.CONTROL_POINTS.hash(), "going back to the circuit rebuilds the circuit")
		_check(dr.track.crossings.is_empty() and dr.track.structures == null and dr.race.tune != null, "with no structures and its shipped AI tune")
		_check(dr.menu.screen == "mode", "Next with a changed track moves on to the mode step")
		dr.menu.set_screen("track")
	)
	_queue(3, func() -> void: drive().menu_ui.open_dialog("rename", UserTracks.catalog_id(eight)))
	_queue(3, func() -> void:
		var ui := drive().menu_ui
		_check(ui._name_edit != null and ui._name_edit.visible and ui._name_edit.text == "Track 1", "the rename dialog shows the current name")
		ui._name_edit.text = "Figure of eight"
		_key(KEY_ENTER)
	)
	_queue(3, func() -> void:
		_check(drive().menu_ui.dialog.is_empty() and TrackCatalog.display_name(UserTracks.catalog_id(eight)) == "Figure of eight", "Enter renames it")
		for k in TrackCatalog.TRACKS.size():
			_key(KEY_DOWN)
	)
	_queue(3, func() -> void:
		_check(drive().menu.track_id() == UserTracks.catalog_id(eight), "Down selects it again")
		_key(KEY_DELETE)
	)
	_queue(3, func() -> void:
		_check(drive().menu_ui.dialog.get("kind", "") == "delete", "Del asks before deleting")
		_key(KEY_ESCAPE)
	)
	_queue(3, func() -> void:
		_check(drive().menu_ui.dialog.is_empty() and UserTracks.list().size() == 3, "Esc cancels")
		_key(KEY_DELETE)
	)
	_queue(3, func() -> void:
		_key(KEY_RIGHT)
		_key(KEY_ENTER)
	)
	_queue(3, func() -> void:
		_check(UserTracks.list().size() == 2 and not FileAccess.file_exists("%s/%s.json" % [dir, eight["id"]]), "moving off Cancel and Enter deletes it, file and all")
		_check(drive().menu.track_id() == "circuit", "the selection falls back to the circuit")
	)
	_queue(150, func() -> void:
		_check(drive().built_track_id() == "circuit", "and the circuit is shown")
	)


func _check_preview() -> void:
	var draft := UserTracks.new()
	var stroke := figure_eight(300.0, 6400)
	var shown := draft.preview(stroke, 2400.0)
	shown["layout_hash"] = -1
	shown["outline"][0] += Vector2(10, 10)
	shown["crossings"][0][0] += 10.0
	_compare_save(draft, stroke, 2400.0, "changing the preview can't change the saved track")
	_compare_save(draft, stroke, 3400.0, "a changed length gets its own analysis")
	stroke[1600] += Vector2(80, 70)
	_compare_save(draft, stroke, 2400.0, "an edit in the middle of a long stroke is saved")
	stroke.fill(Vector2.ZERO)
	var rev := UserTracks.revision()
	var bad := draft.save_drawing(stroke, 2400.0, "Line")
	_check(bad.has("error") and UserTracks.revision() == rev, "an invalid edit after preview isn't saved")


func _compare_save(draft: UserTracks, stroke: PackedVector2Array, length: float, what: String) -> void:
	var saved := draft.save_drawing(stroke, length, "Preview")
	var fresh := UserTracks.create(stroke, length, "Preview")
	if not saved.has("id") or not fresh.has("id"):
		_check(false, what)
		return
	var actual := FileAccess.get_file_as_string("%s/%s.json" % [dir, saved["id"]])
	var expected := fresh.duplicate()
	expected["id"] = saved["id"]
	expected["created"] = saved["created"]
	_check(actual == JSON.stringify(expected, "\t", false, true), what)
	UserTracks.remove(fresh["id"])
	UserTracks.remove(saved["id"])


func _queue(frames: int, f: Callable) -> void:
	waits.append(frames)
	steps.append(f)


## Pick an apex that puts the usual turn marker on the upper span.
## Grounding it there would plant the post in the road underneath.
func _check_crossing_boards(track: RaceTrack) -> void:
	var f := track.furniture
	var over := int(track.crossings[0])
	var line := RacingLine.new(track, null)
	line.line_v.resize(f.n)
	line.apexes.append((over + TrackFurniture.TURN_BOARD_LEAD) % f.n)
	var saved := f.board_items
	f.board_items = []
	f._braking_boards(line)
	_check(f.board_items.size() == 1, "the turn marker survives on the approach to the crossing")
	if f.board_items.size() == 1:
		var p: Vector3 = f.board_items[0][2].origin
		var j := track.nearest(p, -1)
		var offset := track.lateral_offset(p, j)
		_check(absf(offset) > RaceTrack.HALF_WIDTH + TrackFurniture.ROAD_CLEAR, "the grounded marker clears the road below")
		var side := 1 if offset > 0.0 else -1
		var before := fposmod(f.s_at[over] - f.s_at[j], f.length())
		_check(before < TrackFurniture.TURN_BOARD_LIMIT and track.structures.keep_clear[side][j] == 0, "the marker stands on the approach outside the parapet")
	f.board_items = saved


func _check(ok: bool, what: String) -> void:
	print("%s  %s" % ["PASS" if ok else "FAIL", what])
	if not ok:
		failures.append(what)


func _key(code: Key) -> void:
	for down in [true, false]:
		var e := InputEventKey.new()
		e.physical_keycode = code
		e.keycode = code
		e.pressed = down
		Input.parse_input_event(e)


func _cleanup() -> void:
	var abs_dir := ProjectSettings.globalize_path(dir)
	if DirAccess.dir_exists_absolute(abs_dir):
		for f in DirAccess.get_files_at(abs_dir):
			DirAccess.remove_absolute(abs_dir + "/" + f)
		DirAccess.remove_absolute(abs_dir)


func _process(_delta: float) -> bool:
	if at >= steps.size():
		_cleanup()
		print("user_tracks_test: %d failures" % failures.size())
		quit(1 if failures.size() > 0 else 0)
		return false
	if DriveScene.current == null and at > 0:
		return false
	# A track switch builds in the background; count frames only once it has landed.
	if DriveScene.current != null and DriveScene.current.track_building():
		return false
	wait += 1
	if wait >= waits[at]:
		wait = 0
		steps[at].call()
		at += 1
	return false
