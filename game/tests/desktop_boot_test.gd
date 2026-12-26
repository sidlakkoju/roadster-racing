extends SceneTree
## The desktop boot scene opens the garage, and its worker build hands the game a
## finished circuit and racing line, so nothing is built twice.
##
##   PHONE_RACER_PORT=0 godot --headless --path . --script res://tests/desktop_boot_test.gd

var failures := 0


func _initialize() -> void:
	OS.set_environment("PHONE_RACER_NO_SAVE", "1")
	_run.call_deferred()


func _check(ok: bool, message: String) -> void:
	print(("PASS " if ok else "FAIL ") + message)
	if not ok:
		failures += 1


func _run() -> void:
	for platform in ["linux", "macos", "windows"]:
		_check(ProjectSettings.get_setting("application/run/main_scene." + platform) == "res://scenes/boot_desktop.tscn", "%s starts on the loading screen" % platform)
	var boot: Node = load("res://scenes/boot_desktop.tscn").instantiate()
	root.add_child(boot)
	current_scene = boot
	for i in 5:
		await process_frame
	_check(not is_instance_valid(boot) and current_scene is DriveScene and current_scene.menu.active, "The loading screen gives way to the menu")
	current_scene.queue_free()
	await process_frame

	# The headless shortcut above already opened the Roadster. Start the
	# desktop build with a cold pick cache, like a fresh process.
	CarPicker._shapes.clear()
	var drive: DriveScene = load("res://scenes/drive.tscn").instantiate()
	drive.open_menu = 1
	await drive.prebuild()
	var line := drive.prebuilt_line
	var prepared := CarPicker._shapes.duplicate()
	var changed := []
	for shape: Shape3D in prepared.values():
		if shape != null:
			shape.changed.connect(func() -> void: changed.append(true), CONNECT_ONE_SHOT)
	_check((drive.get_node("RaceTrack") as RaceTrack).prepared, "The circuit is built before the game enters the tree")
	_check((drive.get_node("RaceTrack") as RaceTrack).finished, "The scenery is placed before the game enters the tree")
	root.add_child(drive)
	current_scene = drive
	_check(drive.race.line == line, "The game drives the racing line the loading screen built")
	_check(drive.track.find_children("TerrainBody", "", false, false).size() == 1, "The terrain has one collision body")
	_check(drive.menu.active, "The menu is open")
	await process_frame
	for id in ["roadster", "gt3rs"]:
		var car := drive.showroom.car_at(CarCatalog.index_of(id))
		_check(_picks_ready(car, prepared), "%s uses prepared or baked shapes with the exact mesh triangles" % id)
	_check(changed.is_empty(), "Attaching pick bodies leaves the cooked shapes unchanged")
	_check_replaced_shaders()
	print("RESULT desktop boot test %s" % ("failed" if failures else "passed"))
	quit(1 if failures else 0)


func _picks_ready(car: Car, prepared: Dictionary) -> bool:
	if CarPicker.for_car(car) == null:
		return false
	var bodies := car.find_children("Pick", "StaticBody3D", true, false)
	for body in bodies:
		var mesh := (body.get_parent() as MeshInstance3D).mesh
		var shape := (body.get_child(0) as CollisionShape3D).shape as ConcavePolygonShape3D
		# Non-factory rims carry an exact baked shape on the replacement mesh.
		var expected: Shape3D = mesh.get_meta("pick_shape") if mesh.has_meta("pick_shape") else prepared.get(mesh.get_instance_id())
		if shape == null or shape != expected or shape.get_faces() != mesh.get_faces():
			return false
	return not bodies.is_empty()


func _check_replaced_shaders() -> void:
	const FILES := ["Scene/a/replaced.cache", "Scene/a/own.cache", "Scene/b/replaced.cache", "Other/b/own.cache"]
	var saved := "user://boot_test_saved"
	var baked := "user://boot_test_baked"
	var outside := "user://boot_test_outside"
	for file: String in FILES:
		_write(saved.path_join(file))
		_write(outside.path_join(file))
		if file.ends_with("replaced.cache"):
			_write(baked.path_join(file))
	var boot: Script = load("res://scripts/drive/boot_desktop.gd")
	_check(boot.drop_replaced_shaders(saved, "user://boot_test_missing") == 0, "Without shipped shaders the saved ones stay")
	_check(boot.drop_replaced_shaders("user://boot_test_missing", baked) == 0, "Without saved shaders there is nothing to drop")

	if OS.get_name() != "Windows":
		var links := DirAccess.open(saved)
		links.rename("Scene/b", "Scene/moved")
		links.create_link(ProjectSettings.globalize_path(outside + "/Scene/b"), ProjectSettings.globalize_path(saved + "/Scene/b"))
		links.remove("Scene/a/replaced.cache")
		links.create_link(ProjectSettings.globalize_path(outside + "/Scene/a/replaced.cache"), ProjectSettings.globalize_path(saved + "/Scene/a/replaced.cache"))
		links.create_link(ProjectSettings.globalize_path(outside), ProjectSettings.globalize_path("user://boot_test_link"))
		_check(boot.drop_replaced_shaders(saved, baked) == 0 and boot.drop_replaced_shaders("user://boot_test_link", baked) == 0, "Links are skipped")
		_check(FILES.all(func(file: String) -> bool: return FileAccess.file_exists(outside.path_join(file))), "Nothing outside the saved shaders is dropped")
		links.remove("Scene/a/replaced.cache")
		_write(saved + "/Scene/a/replaced.cache")
		links.remove("Scene/b")
		links.rename("Scene/moved", "Scene/b")
		DirAccess.remove_absolute("user://boot_test_link")

		FileAccess.set_unix_permissions(saved + "/Scene/a", 0x140)
		var kept: int = boot.drop_replaced_shaders(saved, baked)
		FileAccess.set_unix_permissions(saved + "/Scene/a", 0x1C0)
		_check(kept == 1 and FileAccess.file_exists(saved + "/Scene/a/replaced.cache") and not FileAccess.file_exists(saved + "/Scene/b/replaced.cache"), "A folder that can't be changed doesn't stop the rest")
		_write(saved + "/Scene/b/replaced.cache")

	DirAccess.remove_absolute(saved + "/Scene/b/replaced.cache")
	_check(boot.drop_replaced_shaders(saved, baked) == 1 and not FileAccess.file_exists(saved + "/Scene/a/replaced.cache"), "The next start finishes an interrupted cleanup")
	_check(FileAccess.file_exists(saved + "/Scene/a/own.cache") and FileAccess.file_exists(saved + "/Other/b/own.cache"), "Other saved shaders stay")
	_check(FileAccess.file_exists(baked + "/Scene/a/replaced.cache"), "The shipped shaders are untouched")
	_check_dropped_once(boot, saved, baked)
	for root_folder in [saved, baked, outside]:
		for file: String in FILES:
			DirAccess.remove_absolute(root_folder.path_join(file))
		for child in ["Scene/a", "Scene/b", "Scene", "Other/b", "Other", ""]:
			DirAccess.remove_absolute(root_folder.path_join(child))


func _check_dropped_once(boot: Script, saved: String, baked: String) -> void:
	const REPLACED := ["Scene/a/replaced.cache", "Scene/b/replaced.cache"]
	var marker := "user://boot_test_dropped_for.txt"
	DirAccess.remove_absolute(marker)
	for file: String in REPLACED:
		_write(saved.path_join(file))
	_check(boot.drop_replaced_shaders_once(saved, "user://boot_test_missing", marker) == 0 and not FileAccess.file_exists(marker), "Without shipped shaders nothing is recorded")
	_check(boot.drop_replaced_shaders_once(saved, baked, marker) == 2, "The first start drops the replaced shaders")
	_write(saved.path_join(REPLACED[0]))
	_check(boot.drop_replaced_shaders_once(saved, baked, marker) == 0 and FileAccess.file_exists(saved.path_join(REPLACED[0])), "A shader this Mac had to compile again stays")
	_write(baked + "/Scene/a/new.cache")
	_check(boot.drop_replaced_shaders_once(saved, baked, marker) == 1, "Other shipped shaders start another cleanup")
	DirAccess.remove_absolute(baked + "/Scene/a/new.cache")
	DirAccess.remove_absolute(marker)
	_write(saved.path_join(REPLACED[1]))
	_check(boot.drop_replaced_shaders_once(saved, baked, marker) == 1 and FileAccess.file_exists(marker), "A cleanup that never finished runs again")
	DirAccess.remove_absolute(marker)


func _write(path: String) -> void:
	DirAccess.make_dir_recursive_absolute(path.get_base_dir())
	FileAccess.open(path, FileAccess.WRITE).store_string("x")
