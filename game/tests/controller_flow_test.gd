extends SceneTree
## Plays through the menus with nothing but the phone's pad: arrows, Select, Back and the
## shortcuts of the panel the game says is open. Then checks that the arrows or a shortcut
## reach every control a mouse could click, so a new button can't be left out.

## Clickable, but another control does the same from the pad.
const SAME_AS := {
	"tabs": "Select and Back go through the steps",
	"top_back": "Back",
	"less": "Left",
	"more": "Right",
	"model": "the car's label",
	"sub": "Up and Down open the group",
	"page": "Up and Down turn the page",
	"section": "the Section shortcut",
	"part": "the setting in the list",
	"label": "the setting in the list",
	"reset": "the Reset shortcut",
	"reset_section": "the Reset section shortcut",
}

var drive: DriveScene
var menu: FrontEnd
var ui: MenuUi
var failures := 0
var track := ""


func _initialize() -> void:
	OS.set_environment("PHONE_RACER_NO_SAVE", "1")
	OS.set_environment("PHONE_RACER_TRACKS_DIR", "user://controller_flow_test_%d" % OS.get_process_id())
	var loop := PackedVector2Array()
	for i in 60:
		loop.append(Vector2(400, 300) + Vector2.from_angle(TAU * i / 60.0) * Vector2(220, 130))
	track = UserTracks.catalog_id(UserTracks.create(loop, 1600.0, "Pad loop"))
	drive = load("res://scenes/drive.tscn").instantiate()
	drive.open_menu = 1
	drive.carried_settings = RaceSettings.new()
	drive.carried_settings.car = CarCatalog.index_of("roadster")
	drive.carried_settings.track = "circuit"
	root.add_child(drive)
	_run.call_deferred()


func _check(ok: bool, what: String) -> void:
	print("%s  %s" % ["ok  " if ok else "FAIL", what])
	if not ok:
		failures += 1


func _wait(n := 3) -> void:
	for i in n:
		await process_frame


func _pad(actions: String) -> void:
	for action in actions.split(" ", false):
		menu._navigate({"panel": menu.phone_screen(), "action": action})
		await _wait(2)


## Presses until the focus is on `spot`, as someone looking at the screen would.
func _to(spot: String, action: String) -> void:
	for i in 40:
		if ui.focus == spot:
			return
		await _pad(action)
	_check(false, "%s reaches %s (stuck on %s)" % [action, spot, ui.focus])


func _pause_row(id: String) -> void:
	var pause := drive.pause_menu
	for i in pause.items().size():
		if pause.items()[pause.focus][0] == id:
			return
		await _pad("down")
	_check(false, "the pause menu has " + id)


## Connected, without a phone sending packets.
func _connect_phone(on := true) -> void:
	var r := drive.receiver
	r.process_mode = Node.PROCESS_MODE_DISABLED if on else Node.PROCESS_MODE_INHERIT
	r.connected = on
	r.last_packet_age_usec = 12345 if on else -1


func _run() -> void:
	await _wait(30)
	menu = drive.menu
	ui = drive.menu_ui
	_connect_phone()
	await _wait()
	await _garage()
	await _tune()
	await _phone_card()
	await _tracks()
	await _coverage()
	await _race()
	print("controller_flow_test: %d failures" % failures)
	quit(1 if failures else 0)


func _garage() -> void:
	_check(menu.phone_screen() == "car" and ui.focus == "car", "the garage starts on the cars")
	await _pad("down right right")
	_check(menu.paint_index() == 2, "Down and Right pick a paint")
	await _pad("down")
	await _to("wheels", "right")
	await _pad("select")
	_check(menu.phone_screen() == "rims", "Rims is a button the arrows reach")
	await _pad("down down")
	_check(menu.rim_index() == 2, "Down goes through the rims")
	await _to("calipers", "down")
	await _pad("right")
	_check(menu.caliper_index() == 1 and menu.rim_index() == menu.rim_options().size() - 1, "then Right goes through the calipers")
	await _pad("select")
	_check(menu.phone_screen() == "car" and ui.focus == "wheels", "Select keeps them and goes back to the button")
	_check(menu.paint_index() == 2 and menu.car_def().id == "roadster", "with the paint and the car as they were")
	await _to("lineup", "left")
	await _pad("select right select")
	_check(menu.car_def().id == "gt3rs" and menu.phone_screen() == "car" and ui.focus == "car", "Lineup, Right and Select pick another car")
	await _pad("left")
	_check(menu.car_def().id == "roadster", "Left goes back to the Roadster")
	await _to("gear", "up")
	await _pad("select")
	_check(menu.phone_screen() == "settings", "Up reaches Settings")
	await _pad("back")
	_check(menu.phone_screen() == "car" and ui.focus == "gear", "Back returns to where it was opened")
	await _to("car", "down")


func _tune() -> void:
	await _to("paint", "down")
	await _pad("down")
	await _to("tune", "right")
	await _pad("select")
	var panel := drive.tuning_panel
	_check(menu.phone_screen() == "tuning", "Tune is a button the arrows reach")
	var row := panel.selected_row()
	var before := drive.schema.value(row)
	await _pad("left")
	_check(drive.schema.value(row) != before, "Left changes the setting")
	await _pad("up")
	_check(menu.phone_screen() == "tuning_buttons" and panel.button_focus == "view", "Up from the first setting reaches the buttons")
	await _pad("up left select")
	_check(menu.phone_screen() == "confirm", "Reset all asks first")
	await _pad("select")
	_check(menu.phone_screen() == "tuning_buttons" and drive.schema.value(row) != before, "and starts on Cancel")
	await _pad("select right select")
	_check(is_equal_approx(drive.schema.value(row), before), "a move and Select reset everything")
	_check(panel.button_focus == "save", "and the focus moves off the button that has nothing left to do")
	await _pad("down down")
	_check(menu.phone_screen() == "tuning", "Down goes back to the settings")
	await _pad("left reset_section")
	_check(is_equal_approx(drive.schema.value(row), before), "Reset section is a shortcut")
	await _pad("back")
	_check(menu.phone_screen() == "car" and ui.focus == "tune", "Back returns to the garage")


func _phone_card() -> void:
	await _to("gear", "up")
	await _to("phone", "left")
	await _pad("select")
	_check(menu.phone_screen() == "phone" and ui.focus == "add", "the phone card opens on Add a player, not Disconnect")
	await _pad("select")
	_check(menu.phone_screen() == "pair", "which shows the code")
	await _pad("up right down")
	_check(menu.phone_screen() == "pair" and menu.car_def().id == "roadster", "the arrows leave what's behind it alone")
	await _pad("select")
	_check(menu.phone_screen() == "car", "Select is its Done")
	await _pad("select back")
	_check(menu.phone_screen() == "car", "Back closes the card")
	await _to("car", "down")


func _tracks() -> void:
	await _pad("select")
	_check(menu.phone_screen() == "track" and ui.focus == "track", "Select on the car goes on to the tracks")
	for i in TrackCatalog.count():
		if menu.track_id() == track:
			break
		await _pad("down")
	_check(menu.track_id() == track, "Down reaches the drawn track")
	await _pad("right select")
	_check(menu.phone_screen() == "manage", "Right and Select open what can be done with it")
	await _pad("right right select")
	_check(menu.phone_screen() == "delete", "along to Delete")
	await _pad("select")
	_check(menu.phone_screen() == "track" and TrackCatalog.index_of(track) >= 0, "a second Select cancels, it doesn't delete")
	await _pad("select right right select right select")
	_check(TrackCatalog.index_of(track) < 0, "moving to Delete does")
	for i in 600:
		if not menu.rebuild_pending():
			break
		await process_frame
	drive = DriveScene.current
	menu = drive.menu
	ui = drive.menu_ui
	_connect_phone()
	await _wait(10)
	_check(menu.phone_screen() == "track" and ui.focus == "track", "and the focus is back on the list")


## Presses the arrows about and notes every control they focus.
func _wander(keys: Dictionary) -> void:
	var rng := RandomNumberGenerator.new()
	rng.seed = 7
	for i in 1500:
		ui._go(["up", "down", "left", "right"][rng.randi() % 4])
		keys[ui._focus_key().get_slice(":", 0)] = true


func _covered(where: String, hits: Array, keys: Dictionary) -> void:
	var missed := {}
	var unseen := ""
	for h: Array in hits:
		var key := String(h[2])
		if key == "" or SAME_AS.has(key.get_slice(":", 0)):
			continue
		if not keys.has(key.get_slice(":", 0)):
			missed[key] = true
	_check(missed.is_empty(), "%s: the pad reaches every control %s" % [where, ", ".join(missed.keys())])
	_check(not hits.is_empty(), "%s was drawn" % where)


func _coverage() -> void:
	for screen: String in FrontEnd.SCREENS:
		menu.set_screen(screen)
		await _wait(60)
		var keys := {}
		_wander(keys)
		menu.set_value("car", "roadster")
		menu.set_value("track", "circuit")
		menu.set_value("mode", "race")
		await _wait(5)
		_covered(screen, ui._hits, keys)
		var focused := ui._hits.any(func(h: Array) -> bool: return h[2] == ui._focus_key())
		_check(focused, "%s: the ring has something to go round (%s)" % [screen, ui._focus_key()])
	menu.set_screen("car")
	await _wait(60)
	for open: Callable in [ui._open_rims, ui._toggle_lineup]:
		open.call()
		# The labels of the line-up wait for the camera.
		await _wait(300)
		var keys := {}
		_wander(keys)
		await _wait(5)
		_covered(ui.place(), ui._hits, keys)
		ui._back()
		menu.set_value("car", "roadster")
		await _wait(5)
	ui.phone_open = true
	await _wait(60)
	var on_card := {}
	_wander(on_card)
	var above := ui._hits.map(func(h: Array) -> String: return h[2])
	_covered("phone", ui._hits.slice(above.rfind("")), on_card)
	ui.phone_open = false

	drive.open_menu_tuning()
	await _wait(20)
	var panel := drive.tuning_panel
	drive.schema.nudge(panel.selected_row(), -1.0)
	var keys := {}
	await _pad("up")
	for i in 3:
		for lane: Array in panel._buttons():
			for id: String in lane:
				keys[id] = true
	for i: int in panel.schema.rows.size():
		keys["field"] = true
	keys["more"] = true
	await _wait(5)
	_covered("tuning", panel._hits, keys)
	await _pad("back")

	drive.settings_panel.open()
	await _wait(60)
	var rows := drive.settings_panel.rows()
	var links := {"link": true}
	for row: String in rows:
		links[row] = true
	_covered("settings", drive.settings_panel._hits, links)
	# A mouse left on a row must not hold the focus there.
	for h: Array in drive.settings_panel._hits:
		if h[2] == "link:Advanced tuning":
			drive.settings_panel.hover = (h[0] as Rect2).get_center()
	await _pad("down down")
	_check(drive.settings_panel.focus == 2, "settings: a resting mouse doesn't take the focus")
	await _pad("back")


func _race() -> void:
	menu.set_screen("car")
	menu.set_value("opponents", 3)
	await _wait(5)
	await _to("car", "up")
	await _pad("select select")
	_check(menu.phone_screen() == "mode", "Select, Select goes from the garage to the modes")
	await _to("opponents", "down")
	await _pad("left")
	_check(int(menu.settings().opponents) == 2, "Left takes away an opponent")
	await _pad("select")
	_check(menu.active and ui.focus == "next", "Select on an option goes to Start")
	await _pad("select")
	for i in 240:
		if not menu.active:
			break
		await process_frame
	_check(not menu.active and drive.race.in_race(), "and Select there starts the race")
	_check(menu.phone_screen() == "", "which gives the phone its driving controls")
	drive.time.pause()
	await _wait(5)
	_check(menu.phone_screen() == "pause", "pausing brings the pad back")
	var pause := drive.pause_menu
	await _pause_row("pair")
	await _pad("select")
	_check(menu.phone_screen() == "pair", "Add a player shows the code")
	await _pad("back")
	_check(menu.phone_screen() == "pause" and drive.time.paused, "Back closes only the code, not the pause menu")
	await _pause_row("settings")
	await _pad("select")
	_check(menu.phone_screen() == "settings", "Settings opens from the pause menu")
	await _pad("back")
	_check(menu.phone_screen() == "pause" and pause.items()[pause.focus][0] == "settings", "and Back returns to its row")
	await _pad("display")
	await _wait(20)
	_check(menu.phone_screen() == "display", "the Roadster's display opens")
	var console := drive.roadster_console
	if console == null:
		return
	for page in ["Home", "Dynamics", "Lights", "Listen", "Navigate", "Track", "Setup"]:
		console._page(page)
		await _wait(10)
		var start := console._hover
		var seen := {start: true}
		var todo := [start]
		while not todo.is_empty():
			var from: String = todo.pop_back()
			for dir in ["up", "down", "left", "right"]:
				console._hover = from
				console.navigate(dir)
				if not seen.has(console._hover):
					seen[console._hover] = true
					todo.append(console._hover)
		var missed := console.hits.keys().filter(func(id: String) -> bool: return not seen.has(id))
		_check(start != "" and missed.is_empty(), "display, %s: starts on %s and reaches everything %s" % [page, start, ", ".join(missed)])
	await _pad("back")
	await _pause_row("menu")
	await _pad("select")
	await _wait(10)
	_check(menu.phone_screen() == "car", "Main menu goes back to the garage")
