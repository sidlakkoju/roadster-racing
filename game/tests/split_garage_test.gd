extends SceneTree
## Several players pick a car, paint, rims and calipers side by side, each with their own
## phone, and drive what they picked. Alone, the menu is as before.

var drive: DriveScene
var failures := 0


func _initialize() -> void:
	OS.set_environment("PHONE_RACER_NO_SAVE", "1")
	drive = load("res://scenes/drive.tscn").instantiate()
	drive.open_menu = 1
	drive.carried_settings = RaceSettings.new()
	drive.carried_settings.car = CarCatalog.index_of("roadster")
	drive.carried_settings.opponents = 3.0
	root.add_child(drive)
	_run.call_deferred()


func _check(ok: bool, what: String) -> void:
	print("%s  %s" % ["ok  " if ok else "FAIL", what])
	if not ok:
		failures += 1


func _frames(n := 4) -> void:
	for i in n:
		await process_frame


func _phone(i: int, on := true) -> void:
	var r := drive.players.list[i].receiver
	r.process_mode = Node.PROCESS_MODE_DISABLED
	r.connected = on
	if not on:
		drive.players.list[i].seen = -1


## Presses on a player's phone, through the queue their packets fill.
func _pad(i: int, actions: String, panel := "spec") -> void:
	for action in actions.split(" ", false):
		drive.players.list[i].receiver.push_command({"op": "menu_nav", "panel": panel, "action": action})
		await _frames(2)


func _click(st: SplitGarage.Stand, key: String) -> void:
	var at := Vector2.INF
	for h: Array in st.pane._hits:
		if h[2] == key:
			at = st.pane.get_global_transform() * (h[0] as Rect2).get_center()
	_check(at.is_finite(), "%s has %s" % [st.player.title(), key])
	for down in [true, false]:
		var e := InputEventMouseButton.new()
		e.button_index = MOUSE_BUTTON_LEFT
		e.pressed = down
		e.position = at
		e.global_position = at
		root.push_input(e, true)
		await _frames(2)


func _run() -> void:
	await _frames(30)
	var menu := drive.menu
	var ui := drive.menu_ui
	var s := menu.settings()
	_check(not drive.picking_cars() and menu.phone_screen() == "car" and not drive.split.active, "alone, the garage has the whole screen")
	_phone(0)
	_phone(1)
	await _frames(8)
	var garage: SplitGarage = drive.garage
	_check(garage.active and garage.stands.size() == 2 and drive.split.active, "a second phone splits it")
	_check(menu.phone_screen() == "spec" and drive.time._state_for(drive.players.list[1])["nav"] == "spec", "both phones get the arrows")
	_check(s.spec(1).car == s.spec(0).car and s.spec(1).paint() != s.spec(0).paint(), "player 2 starts in the same car in another paint")
	var two := garage.stand_of(1)
	for st in garage.stands:
		_check(st.pane.visible and st.pane.get_global_rect().is_equal_approx(drive.split.pane(st.player.index)), "%s has a pane" % st.player.title())
		_check(st.pane.get_global_rect().position.y >= SplitGarage.BAR - root.get_visible_rect().size.y / root.size.y, "below the top bar, to the window's pixel")

	await _pad(1, "right")
	_check(s.spec(1).def().id == "gt3rs" and two.car.definition.id == "gt3rs" and menu.car_def().id == "roadster", "player 2 picks another car, only for themselves")
	await _pad(1, "down right right")
	var paint := s.spec(1).paint()
	await _pad(1, "down left")
	_check(s.spec(1).rim() == "stock" and two.car.rim_style == "stock", "and its rims")
	_check(two.car.body_color == two.car.definition.paint(paint), "and its paint")
	await _pad(1, "down down down")
	_check(two.focus == "ready", "Down ends on Ready")
	await _pad(1, "up up up left")
	_check(s.spec(1).def().id == "roadster" and "calipers" in garage.rows(two), "the Roadster adds brakes")
	await _pad(1, "down down down right")
	_check(s.spec(1).calipers == "orange" and two.car.roadster_calipers == "orange" and s.roadster_calipers == "red", "which player 1's car doesn't share")
	await _pad(1, "up up up right")
	_check(s.spec(1).paint() == paint and s.spec(1).rim() == "stock", "each car keeps its choices")

	await _click(two, "paint:4")
	_check(s.spec(1).paint() == 4 and two.focus == "paint" and menu.paint_index() == 0, "the mouse picks in any pane")
	await _click(two, "paint:%d" % paint)
	await _click(garage.stand_of(0), "more:car")
	_check(menu.car_def().id == "gt3rs", "also in player 1's")
	await _click(garage.stand_of(0), "less:car")

	for step in ["down", "right", "down", "right", "down", "right"]:
		menu._navigate({"panel": "spec", "action": step})
		await _frames(2)
	_check(menu.paint_index() == 1 and s.roadster_rims == "open" and s.roadster_calipers == "orange" and ui.focus == "calipers", "player 1's phone changes player 1's car")
	menu._navigate({"panel": "spec", "action": "select"})
	menu._navigate({"panel": "spec", "action": "select"})
	await _frames(120)
	_check(garage.stand_of(0).ready and menu.screen == "car", "one ready player waits for the other")
	await _pad(1, "select")
	_check(two.focus == "ready" and not two.ready, "Select on a choice only leads to Ready")
	await _pad(1, "select")
	_check(two.ready, "and then confirms")
	await _pad(1, "up left right")
	_check(not two.ready, "changing the car takes that back")
	await _pad(1, "select select", "car")
	_check(not two.ready, "a press meant for another screen is dropped")
	_phone(2)
	await _frames(8)
	_check(garage.stands.size() == 3 and drive.split.spare.has_area(), "a third player gets a pane too")
	_phone(2, false)
	await _frames(8)
	_check(garage.stands.size() == 2, "and gives it up")
	await _pad(1, "down select")
	await _frames(120)
	_check(menu.screen == "track" and not garage.active and not drive.split.active, "everyone ready goes on to the track")
	_check(drive.time._state_for(drive.players.list[1])["nav"] == "", "where only player 1 chooses")
	await _pad(1, "right left right")
	_check(s.spec(1).def().id == "gt3rs", "and player 2's presses do nothing")
	menu.set_screen("mode")
	await _frames(8)
	_check(garage.cars().size() == 1 and garage.cars()[0].definition.id == "gt3rs", "both cars stand on the grid")
	menu.set_screen("car")
	await _frames(8)
	_check(garage.active and not garage.stand_of(0).ready and not two.ready, "going back asks everyone again")
	ui._tune()
	await _frames(8)
	_check(drive.tuning_panel.visible and not garage.active and not drive.split.active, "Tune takes the whole screen")
	drive.tuning_panel.visible = false
	await _frames(8)
	_check(garage.active, "and gives it back")

	drive.goto("race")
	await _frames(20)
	var car := drive.players.list[1].car
	_check(not garage.active and garage.cars().is_empty(), "the garage's cars are gone in the race")
	_check(car.definition.id == "gt3rs" and car.tuning.car_id == "gt3rs" and car.body_color == car.definition.paint(paint) and car.rim_style == "stock", "player 2 races what they picked")
	_check(drive.car.definition.id == "roadster" and drive.car.rim_style == "open", "and so does player 1")
	var assist := drive.players.list[1].assist
	_check(assist._limits_of(drive.car) == drive.race.line.limits and assist._limits_of(car) != drive.race.line.limits, "the driving help knows each car")
	_check(assist._share_of_line(car, 40.0) <= 1.0, "and never asks for more than the line's speed")

	var file := "user://split_garage_test_%d.tres" % OS.get_process_id()
	ResourceSaver.save(s, file)
	var back := ResourceLoader.load(file, "", ResourceLoader.CACHE_MODE_IGNORE) as RaceSettings
	_check(back.spec(1).choices() == s.spec(1).choices(), "the choices are saved")
	DirAccess.remove_absolute(file)
	_phone(1, false)
	menu.open("car")
	await _frames(12)
	_check(not garage.active and menu.phone_screen() == "car" and not root.disable_3d, "alone again, the whole screen is player 1's")
	print("FAILED %d" % failures if failures else "all ok")
	quit(1 if failures else 0)
