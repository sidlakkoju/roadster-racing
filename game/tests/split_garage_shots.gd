extends SceneTree
## Pictures of the garage with 2 to 4 players picking, and of the grid and race after it.
##   SIZE=1920x1080 OUT=$PWD/logs/shots tools/heavy.py --gb 6 tools/capture.sh res://tests/split_garage_shots.gd
## ONLY=2,wheels picks the pictures: alone, 2, 3, 4, wheels, night, track, mode, race.
## DIRECTION=vertical puts two players side by side.
## GIF=1 saves the frames of player 2 going through their choices instead.

var drive: DriveScene
var out := OS.get_environment("OUT")


func _initialize() -> void:
	drive = load("res://scenes/drive.tscn").instantiate()
	drive.open_menu = 1
	drive.carried_settings = RaceSettings.new()
	drive.carried_settings.car = CarCatalog.index_of("roadster")
	drive.carried_settings.opponents = 3.0
	if OS.get_environment("DIRECTION") != "":
		drive.carried_settings.split_direction = OS.get_environment("DIRECTION")
	root.add_child(drive)
	_run.call_deferred()


func _wait(seconds: float) -> void:
	await create_timer(seconds).timeout


func _save(name: String) -> void:
	await RenderingServer.frame_post_draw
	root.get_texture().get_image().save_png("%s/%s.png" % [out, name])


func _wants(name: String) -> bool:
	var only := OS.get_environment("ONLY")
	return only == "" or name in only.split(",")


func _pick(i: int, car: String, paint: int, rim: int, caliper: int) -> void:
	drive.menu.pick_spec(i, "car", CarCatalog.index_of(car))
	drive.menu.pick_spec(i, "paint", paint)
	if rim >= 0:
		drive.menu.pick_spec(i, "rims", rim)
	if car == "roadster":
		drive.menu.pick_spec(i, "calipers", caliper)


func _run() -> void:
	await _wait(3.0)
	if _wants("alone"):
		await _save("alone")
	_pick(0, "roadster", 1, 1, 2)
	_pick(1, "gt3rs", 3, 1, 0)
	_pick(2, "classic", 7, -1, 0)
	_pick(3, "roadster", 4, 3, 1)
	var garage: SplitGarage = drive.garage
	if OS.get_environment("GIF") == "1":
		await _film()
		quit()
		return
	for n in [2, 3, 4]:
		if _wants(str(n)):
			SplitDebug.players = n
			await _wait(2.5)
			await _save("garage_%d" % n)
	if _wants("wheels") or _wants("night"):
		SplitDebug.players = 4
		await _wait(1.0)
		garage.stand_of(1).focus = "rims"
		garage.stand_of(3).focus = "calipers"
		garage.stand_of(2).ready = true
		await _wait(2.0)
	if _wants("wheels"):
		await _save("wheels")
	if _wants("night"):
		drive.menu.set_value("lighting", 2)
		await _wait(3.0)
		await _save("night")
		drive.menu.set_value("lighting", 0)
	SplitDebug.players = 2
	if _wants("track"):
		drive.menu.set_screen("track")
		await _wait(3.0)
		await _save("track")
	if _wants("mode"):
		drive.menu.set_screen("mode")
		await _wait(4.0)
		await _save("mode")
	if _wants("race"):
		SplitDebug.bots = true
		drive.goto("race")
		await _wait(2.0)
		await _save("race")
	quit()


func _film() -> void:
	SplitDebug.players = 2
	await _wait(3.0)
	var presses := "right down right right down right down down select".split(" ")
	var frame := 0
	drive.garage.stand_of(0).ready = true
	for step in presses.size() + 3:
		if step < presses.size():
			drive.garage.navigate(1, presses[step])
		for k in 7:
			await _wait(0.1)
			await _save("film_%03d" % frame)
			frame += 1
