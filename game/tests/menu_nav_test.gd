extends SceneTree
## The arrows go where things are on the screen, in every menu: up and down through a
## vertical list, left and right along a row or through a value. The keyboard and the
## phone's pad run the same steps.

const KEYS := {"up": KEY_UP, "down": KEY_DOWN, "left": KEY_LEFT, "right": KEY_RIGHT, "select": KEY_ENTER, "back": KEY_ESCAPE, "light": KEY_L}

var drive: DriveScene
var menu: FrontEnd
var ui: MenuUi
var by := ""
var failures := 0


func _initialize() -> void:
	OS.set_environment("PHONE_RACER_NO_SAVE", "1")
	OS.set_environment("PHONE_RACER_TRACKS_DIR", "user://menu_nav_test_no_tracks")
	drive = load("res://scenes/drive.tscn").instantiate()
	drive.open_menu = 1
	get_root().add_child(drive)
	_run.call_deferred()


func _check(ok: bool, what: String) -> void:
	print("%s  %s: %s" % ["ok  " if ok else "FAIL", by, what])
	if not ok:
		failures += 1


func _wait(n := 3) -> void:
	for i in n:
		await process_frame


## The same action from either device.
func _press(action: String, times := 1) -> void:
	for i in times:
		if by == "phone":
			drive.menu._navigate({"panel": drive.menu.phone_screen(), "action": action})
		else:
			for down in [true, false]:
				var e := InputEventKey.new()
				e.physical_keycode = KEYS[action]
				e.keycode = KEYS[action]
				e.pressed = down
				Input.parse_input_event(e)
		await _wait(2)


func _row() -> String:
	return ui.focus


func _run() -> void:
	await _wait(30)
	for device in ["keyboard", "phone"]:
		by = device
		menu = drive.menu
		ui = drive.menu_ui
		await _car()
		await _track()
		await _mode()
		await _dialogs()
		await _settings()
		await _tuning()
		await _pause()
	by = "phone"
	_results()
	print("FAILED %d" % failures if failures else "all ok")
	quit(1 if failures else 0)


func _car() -> void:
	menu.set_screen("car")
	menu.set_value("car", "roadster")
	menu.set_value("paint", 0)
	await _wait()
	_check(_row() == "car", "the car screen starts on the cars")
	await _press("right")
	_check(menu.car_def().id == "gt3rs", "Right moves along the row of cars")
	await _press("left")
	await _press("up")
	_check(_row() == "gear", "Up goes to the top bar")
	await _press("down", 2)
	_check(_row() == "paint" and menu.car_def().id == "roadster", "Down goes to the paint below the cars")
	await _press("right")
	_check(menu.paint_index() == 1, "Right moves along the paints")
	await _press("select")
	_check(_row() == "next" and menu.screen == "car", "Select keeps the paint and goes to Track, without leaving")
	await _press("left", 3)
	_check(_row() == "lineup" and menu.car_def().id == "roadster" and menu.paint_index() == 1, "Left goes along the buttons and leaves the car alone")
	await _press("right")
	_check(_row() == "wheels", "with Rims beside Lineup")
	await _press("up", 2)
	_check(_row() == "car" and menu.paint_index() == 1, "Up goes back to the cars")

	ui._toggle_lineup()
	await _wait()
	var paint := menu.paint_index()
	await _press("down")
	_check(_row() == "lineup", "Down from the line-up goes to Close")
	await _press("up")
	_check(menu.car_def().id == "roadster" and _row() == "car", "Up goes back to the cars")
	await _press("right")
	_check(menu.car_def().id == "gt3rs", "Right moves along the line-up")
	await _press("left")
	_check(menu.paint_index() == paint, "and the hidden paint is left alone")
	ui._toggle_lineup()

	ui._open_rims()
	menu.set_value("rims", 0)
	menu.set_value("calipers", 0)
	await _wait()
	await _press("down")
	_check(menu.rim_index() == 1 and menu.caliper_index() == 0, "Down moves through the list of rims")
	await _press("up", 2)
	_check(menu.rim_index() == 0 and _row() == "rims", "Up stops at the first rim")
	await _press("right")
	_check(menu.rim_index() == 0 and menu.caliper_index() == 0, "Right changes nothing in a vertical list")
	await _press("down", menu.rim_options().size())
	_check(_row() == "calipers" and menu.rim_index() == menu.rim_options().size() - 1, "Down from the last rim goes to the calipers")
	await _press("right")
	_check(menu.caliper_index() == 1, "Right moves along the caliper colours")
	await _press("down")
	await _press("right")
	_check(_row() == "brakes", "the buttons are below, from left to right")
	await _press("select")
	_check(drive.showroom.brakes_visible(), "Select takes the wheel off")
	await _press("back")
	_check(not drive.showroom.rims_open and _row() == "wheels", "Back closes the wheels, on the button that opened them")


func _track() -> void:
	menu.set_screen("track")
	var ids := TrackCatalog.ids()
	menu.set_value("track", ids[0])
	menu.set_value("mode", "race")
	await _wait()
	await _press("right")
	await _press("left")
	_check(menu.track_id() == ids[0], "Left and Right don't move through the track list")
	await _press("up")
	for i in range(1, ids.size()):
		await _press("down")
		_check(menu.track_id() == ids[i] and _row() == "track", "Down picks the next track, %s" % ids[i])
	await _press("down")
	_check(_row() == "draw" and menu.track_id() == ids[-1], "Down from the last track goes to Draw")
	await _press("up")
	_check(_row() == "track" and menu.track_id() == ids[-1], "Up goes back to the last track")
	await _press("up", ids.size() - 1)
	_check(menu.track_id() == ids[0], "Up goes back to the first")
	_check(menu.mode() == "race", "and passing the playground, which has no races, keeps the mode")
	await _press("up")
	_check(_row() == "gear" and menu.track_id() == ids[0], "and to the top bar")
	await _press("down")
	await _press("right")
	_check(_row() == "next" and menu.track_id() == ids[0], "Right goes across to Next")
	await _press("left")
	_check(_row() == "draw", "Left goes back to the list, at its foot")
	await _press("up")
	_check(_row() == "track" and menu.track_id() == ids[0], "Up from Draw lands on the chosen track and doesn't change it")


func _mode() -> void:
	menu.set_value("track", "circuit")
	menu.set_value("mode", "race")
	menu.set_value("opponents", 3)
	menu.set_screen("mode")
	await _wait()
	var modes: Array = FrontEnd.MODE_NAMES.keys().filter(func(m: String) -> bool: return m in menu.modes())
	_check(modes[0] == "race" and ui.mode_focus == "race", "the mode screen starts on the chosen mode")
	await _press("right")
	_check(_row() == "next", "Right goes across to Start")
	await _press("left")
	_check(menu.mode() == "race" and ui.mode_focus == "race", "Left and Right don't move through the modes")
	var seen := []
	for i in modes.size() + 6:
		seen.append(ui.mode_focus if _row() == "mode" else _row())
		await _press("down")
	_check(seen == modes + ["difficulty", "ai_level", "opponents", "laps", "lighting", "next"], "Down visits every row once, top to bottom: %s" % ", ".join(seen))
	_check(_row() == "next" and menu.mode() == "race", "stops at Start and leaves the mode alone")
	await _press("up", 3)
	await _press("right")
	_check(_row() == "opponents" and int(menu.settings().opponents) == 4, "Right raises the value of a row")
	await _press("left")
	_check(int(menu.settings().opponents) == 3, "Left lowers it")
	await _press("select")
	_check(_row() == "next" and menu.active, "Select on an option goes to Start and doesn't start yet")
	await _press("up", 5 + modes.size() - 1)
	_check(_row() == "mode" and ui.mode_focus == modes[1], "Up goes back into the modes")
	await _press("select")
	_check(menu.mode() == modes[1] and menu.active and menu.screen == "mode", "Select picks the mode and stays on the screen")
	await _press("down", modes.size() + 1)
	_check(_row() == "lighting", "the rows below follow the new mode")
	menu.set_value("mode", "race")
	menu.set_value("lighting", 0)
	await _wait()
	if by == "keyboard":
		# tools/web/test_texture_units.mjs reaches night this way.
		await _press("light", 2)
		_check(menu.lighting_index() == 2, "L steps the lighting from any row")
		menu.set_value("lighting", 0)


func _dialogs() -> void:
	ui.dialog = {"kind": "delete", "id": ""}
	ui.dialog_focus = 0
	await _wait()
	await _press("down")
	_check(ui.dialog_focus == 0, "Down does nothing on a dialog's row of buttons")
	await _press("right")
	_check(ui.dialog_focus == 1, "Right moves along the buttons")
	await _press("left")
	_check(ui.dialog_focus == 0, "Left moves back")
	ui.close_dialog()


func _settings() -> void:
	var panel := drive.settings_panel
	panel.open()
	await _wait()
	var seen := []
	for i in panel.rows().size():
		seen.append(panel.rows()[panel.focus])
		await _press("down")
	_check(seen == panel.rows() and panel.focus == 0, "Down visits every setting once")
	panel.focus = panel.rows().find("units")
	var units := menu.units_index()
	await _press("right")
	_check(menu.units_index() != units, "Right changes a setting")
	await _press("left")
	_check(menu.units_index() == units, "Left changes it back")
	await _press("back")
	_check(not panel.visible, "Back closes the settings")


func _tuning() -> void:
	var panel := drive.tuning_panel
	menu.set_screen("car")
	await _wait()
	drive.open_menu_tuning()
	panel.set_category(0)
	await _wait()
	var sections := panel._categories().size()
	var total := 0
	for i in sections:
		total += (panel._garage.groups[panel._categories()[i]] as Array).size()
	var seen := {}
	var order := [0]
	for i in total:
		seen[panel.selected_row()] = true
		await _press("down")
		if panel.category != order[-1]:
			order.append(panel.category)
	_check(seen.size() == total and order == range(sections), "Down goes through each section's rows, then into the next section")
	_check(panel.button_focus == "save", "and from the last setting round to the buttons at the top")
	await _press("right")
	_check(panel.button_focus == "close", "Right goes along them")
	await _press("up")
	_check(panel.button_focus == "" and panel.category == sections - 1 and panel.selected == panel._rows().size() - 1, "Up goes back to the last setting")
	panel.set_category(1)
	await _press("up")
	_check(panel.category == 0 and panel.selected == panel._rows().size() - 1, "Up goes back into the section above, from its last row")
	panel.select_field("tire_grip")
	var row := panel.selected_row()
	var before := drive.schema.value(row)
	await _press("right")
	_check(drive.schema.value(row) > before and panel.selected_row() == row, "Right raises the value")
	await _press("left")
	_check(is_equal_approx(drive.schema.value(row), before), "Left lowers it")
	await _press("back")
	_check(not panel.visible, "Back closes the tuning")


func _pause() -> void:
	menu.start()
	for i in 240:
		if not menu.active and not menu.rebuilding():
			break
		await process_frame
	drive.time.pause()
	await _wait()
	var pause := drive.pause_menu
	_check(pause.visible and pause.focus == 0, "pausing starts on Resume")
	await _press("right")
	_check(pause.focus == 0, "Left and Right don't move through the pause list")
	for i in range(1, pause.items().size()):
		await _press("down")
		_check(pause.focus == i, "Down goes to %s" % pause.items()[i][1])
	await _press("up")
	_check(pause.focus == pause.items().size() - 2, "Up goes back one")
	pause.choose("menu")
	await _wait(10)


func _results() -> void:
	var hud := drive.hud
	hud.results_focus = 0
	hud.navigate_results("down")
	_check(hud.results_focus == 0, "Down does nothing on the results' row of buttons")
	hud.navigate_results("right")
	_check(hud.results_focus == 1, "Right moves along them")
	hud.navigate_results("left")
	_check(hud.results_focus == 0, "Left moves back")
