extends SceneTree

## The saved-track list is sorted once after an edit and not again while the menus
## draw. After every edit it must still match what is on disk, whoever changed the
## arrays it handed out. Counts sorts, not time. Uses temporary tracks folders.
##
##   PHONE_RACER_PORT=0 godot --headless --fixed-fps 120 --path game --script res://tests/track_list_test.gd

const N := 40

var failures: PackedStringArray = []
var dirs: PackedStringArray = []
var draws := 0


func _initialize() -> void:
	OS.set_environment("PHONE_RACER_NO_SAVE", "1")
	for k in 3:
		dirs.append("user://test_track_list_%d_%d" % [OS.get_process_id(), k])
	_use(dirs[0])
	_check(TrackCatalog.count() == TrackCatalog.TRACKS.size() and TrackCatalog.id_at(99) == "playground", "a missing folder lists only the built-in tracks")
	for k in N:
		UserTracks._write(_record("t%02d" % k, (k * 7) % 12))
	_agrees("adding %d tracks" % N)
	_edits()
	_callers()
	_folders()
	_corrupt()
	_random_edits()
	_use(dirs[0])
	_menus.call_deferred()


func _edits() -> void:
	_edit("an added track", func() -> bool: return UserTracks._write(_record("new", 5)))
	_edit("a renamed track", UserTracks.rename.bind("user:t03", "Renamed"))
	_edit("a deleted track", UserTracks.remove.bind("user:t05"))
	_edit("a track replaced by one with another date", func() -> bool: return UserTracks._write(_record("t07", 11)))
	_edit("a new best lap", UserTracks.record_lap.bind("user:t08", "gt3rs", 80.5))
	_edit("reading the folder again", func() -> bool:
		DirAccess.remove_absolute(ProjectSettings.globalize_path("%s/t09.json" % dirs[0]))
		UserTracks.reload_from_disk()
		return not UserTracks.exists("user:t09"))
	var made := UserTracks.create(_loop(), 1600.0, "Drawn")
	_check(not made.has("error"), "a drawing saves")
	_agrees("a drawing")
	var before := UserTracks.sorts
	_check(not UserTracks.rename("user:gone", "X") and not UserTracks.remove("user:gone"), "a missing track can't be renamed or deleted")
	_check(not UserTracks._write(_record("no/such/folder", 1)), "a track that can't be saved says so")
	_agrees("edits that failed")
	_check(UserTracks.sorts == before, "edits that failed don't sort")


func _callers() -> void:
	var before := UserTracks.sorts
	var list := UserTracks.list()
	list.reverse()
	list.pop_back()
	var ids := TrackCatalog.ids()
	ids.reverse()
	ids.append("user:nope")
	_agrees("a caller changing the arrays it was given")
	_check(UserTracks.sorts == before, "which takes no sort")
	list = UserTracks.list()
	ids = TrackCatalog.ids()
	var kept := [list.size(), ids.size()]
	UserTracks._write(_record("later", 6))
	_check([list.size(), ids.size()] == kept, "arrays handed out earlier don't change with a later edit")
	_agrees("that edit")


func _folders() -> void:
	_use(dirs[1])
	_agrees("switching to an empty folder")
	UserTracks._write(_record("other", 3))
	_agrees("a track in the second folder")
	_use(dirs[0])
	_check(TrackCatalog.index_of("user:other") < 0 and TrackCatalog.index_of("user:t01") >= 0, "PHONE_RACER_TRACKS_DIR takes effect on the next read")
	_agrees("switching back")


func _corrupt() -> void:
	_use(dirs[2])
	UserTracks._write(_record("good", 3))
	UserTracks._write(_record("cut", 4))
	for bad: Array in [["cut", '{"id": "cut", "stro'], ["empty", ""], ["list", "[1, 2]"], ["no_id", '{"stroke": []}'], ["bytes", "\u0001\u0002"]]:
		var f := FileAccess.open("%s/%s.json" % [dirs[2], bad[0]], FileAccess.WRITE)
		f.store_string(bad[1])
		f.close()
	# No date: it sorts first.
	var f := FileAccess.open("%s/undated.json" % dirs[2], FileAccess.WRITE)
	f.store_string('{"id": "undated", "stroke": []}')
	f.close()
	UserTracks.reload_from_disk()
	_check(UserTracks.list().map(func(r: Dictionary) -> String: return r["id"]) == ["undated", "good"], "damaged files are left out")
	_check(TrackCatalog.index_of("user:cut") < 0 and TrackCatalog.count() == TrackCatalog.TRACKS.size() + 2, "and out of the catalogue")


func _random_edits() -> void:
	_use(dirs[1])
	var rng := RandomNumberGenerator.new()
	rng.seed = 7
	var wrong := 0
	var most := 0
	for i in 200:
		var id := "r%02d" % rng.randi_range(0, 30)
		var before := UserTracks.sorts
		match rng.randi() % 5:
			0, 1: UserTracks._write(_record(id, rng.randi_range(1, 12)))
			2: UserTracks.rename("user:" + id, "Name %d" % i)
			3: UserTracks.remove("user:" + id)
			4: UserTracks.reload_from_disk()
		if not _matches_disk():
			wrong += 1
		most = maxi(most, UserTracks.sorts - before)
	_check(wrong == 0, "200 random edits all match the folder (%d don't)" % wrong)
	_check(most == 1, "with at most one sort each (%d)" % most)


## The real menu: neither step that shows a track may sort while it only draws.
func _menus() -> void:
	var drive: DriveScene = load("res://scenes/drive.tscn").instantiate()
	drive.open_menu = 1
	root.add_child(drive)
	for i in 30:
		await process_frame
	drive.menu_ui.draw.connect(func() -> void: draws += 1)
	for screen: String in ["track", "mode"]:
		drive.menu.set_screen(screen)
		for i in 30:
			await process_frame
		draws = 0
		var before := UserTracks.sorts
		for i in 60:
			await process_frame
		var sorted := UserTracks.sorts - before
		_check(draws >= 30, "the %s step draws (%d times in 60 frames)" % [screen, draws])
		_check(sorted == 0, "and never sorts the %d saved tracks (%d sorts)" % [UserTracks.list().size(), sorted])
	_cleanup()
	print("track_list_test: %d failures" % failures.size())
	quit(1 if failures.size() > 0 else 0)


func _edit(what: String, f: Callable) -> void:
	_check(f.call(), what)
	_agrees(what)


## Reads the list every way the menus do and expects one sort at the most.
func _agrees(after: String) -> void:
	var before := UserTracks.sorts
	var ok := _matches_disk()
	_check(ok and UserTracks.sorts - before <= 1, "after %s the list matches the folder, with %d sorts" % [after, UserTracks.sorts - before])


func _matches_disk() -> bool:
	var want := _on_disk()
	var ids := PackedStringArray(["circuit", "playground"])
	var names: Array = []
	for r: Dictionary in want:
		ids.append("user:" + String(r["id"]))
		names.append(r["name"])
	if TrackCatalog.ids() != ids or TrackCatalog.count() != ids.size() or TrackCatalog.index_of("user:nope") != -1:
		return false
	for i in ids.size():
		if TrackCatalog.id_at(i) != ids[i] or TrackCatalog.index_of(ids[i]) != i:
			return false
	return UserTracks.list().map(func(r: Dictionary) -> String: return r["name"]) == names


## The folder read and ordered without UserTracks.
func _on_disk() -> Array:
	var keyed := {}
	var dir := OS.get_environment("PHONE_RACER_TRACKS_DIR")
	for f in DirAccess.get_files_at(dir) if DirAccess.dir_exists_absolute(dir) else PackedStringArray():
		var r: Dictionary = JSON.parse_string(FileAccess.get_file_as_string("%s/%s" % [dir, f]))
		keyed["%s|%s" % [r["created"], r["id"]]] = r
	var keys := keyed.keys()
	keys.sort()
	return keys.map(func(k: String) -> Dictionary: return keyed[k])


static func _record(id: String, month: int) -> Dictionary:
	return {"id": id, "name": "Track " + id, "stroke": [], "created": "2026-%02d-01T00:00:00" % month, "lap_length": 2400.0, "outline": [[0, 0], [300, 0], [300, 200], [0, 200]], "crossings": []}


static func _loop() -> PackedVector2Array:
	var out := PackedVector2Array()
	for i in 160:
		var t := TAU * i / 160
		out.append(Vector2(700 + cos(t) * 380.0, 450 + sin(t) * 190.0))
	return out


func _use(dir: String) -> void:
	OS.set_environment("PHONE_RACER_TRACKS_DIR", dir)


func _check(ok: bool, what: String) -> void:
	print("%s  %s" % ["PASS" if ok else "FAIL", what])
	if not ok:
		failures.append(what)


func _cleanup() -> void:
	for dir in dirs:
		var abs_dir := ProjectSettings.globalize_path(dir)
		if DirAccess.dir_exists_absolute(abs_dir):
			for f in DirAccess.get_files_at(abs_dir):
				DirAccess.remove_absolute(abs_dir + "/" + f)
			DirAccess.remove_absolute(abs_dir)
