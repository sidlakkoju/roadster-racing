extends SceneTree

## The garage uses the real player tune and world-space grid slots. Run with a
## display as well to exercise the click targets registered by _draw().
var drive: DriveScene
var failures := 0


func _initialize() -> void:
	OS.set_environment("PHONE_RACER_NO_SAVE", "1")
	drive = load("res://scenes/drive.tscn").instantiate()
	drive.open_menu = 1
	root.add_child(drive)
	_run.call_deferred()


func _check(ok: bool, message: String) -> void:
	if not ok:
		failures += 1
	print(("PASS  " if ok else "FAIL  ") + message)


func _wait(frames: int) -> void:
	for i in frames:
		await process_frame


func _click(ui: MenuDraw, key: String) -> void:
	for h: Array in ui._hits:
		if h[2] == key:
			var r: Rect2 = h[0]
			_check(Rect2(Vector2.ZERO, ui.size).encloses(r) and ui.click_at(r.get_center()), "click " + key)
			return
	_check(false, "missing target " + key)


func _run() -> void:
	await _wait(45)
	var m := drive.menu
	var room := drive.showroom
	var ui := drive.menu_ui
	var panel := drive.tuning_panel
	var rendered := DisplayServer.get_name() != "headless"
	_check(room.display.definition.id == "roadster" and drive.car.definition == m.car_def(), "the Roadster loads first in the garage and for driving")
	var order := ["roadster", "gt3rs", "classic"]
	var buttons: Array[String] = []
	if rendered:
		for h: Array in ui._hits:
			if String(h[2]).begins_with("car_list:"):
				buttons.append(CarCatalog.get_car(int(String(h[2]).get_slice(":", 1))).id)
		_check(buttons == order, "selector buttons run from Roadster to Porsche to Classic")
	m.set_value("car", "gt3rs")
	m.set_value("paint", 3)
	await _wait(60)
	var porsche := room.display
	var first := room.camera.global_position
	if rendered:
		_click(ui, "lineup")
	else:
		ui._toggle_lineup()
	await _wait(120)
	_check(room.lineup and room.cars().size() == CarCatalog.count(), "lineup shows every model")
	var last_x := 0.0
	for slot in order.size():
		var c := room.car_at(CarCatalog.index_of(order[slot]))
		var box := Showroom.grid_slot(drive.track, slot)
		_check(c != null and (c.global_position + Vector3.UP * c.visual_ground_offset()).distance_to(box[0]) < 0.01, "car %d is on its grid mark" % slot)
		if rendered and c != null:
			var x := room.camera.unproject_position(c.global_position).x
			_check(x > last_x and x < root.size.x, "lineup reads left to right at " + order[slot])
			last_x = x
	if rendered:
		_click(ui, "model:2")
	else:
		ui._pick("car", 2)
	await _wait(20)
	var midway := room.camera.global_position
	await _wait(100)
	_check(not room.lineup and room.display.definition.id == "roadster" and room.car_at(0) == porsche, "selection changes without replacing parked cars")
	_check(first.distance_to(midway) > 1.0 and midway.distance_to(room.camera.global_position) > 0.1, "camera travels to the selected car")
	_check(m.paint_index() == 0, "Roadster keeps its own paint")
	if rendered:
		_click(ui, "tune")
	else:
		ui._tune()
	await _wait(130)
	var schema := drive.schema
	_check(panel.visible and schema.car == drive.car and drive.car.definition == m.car_def(), "the selected model owns the active tune")
	var indices := []
	for j in panel._categories().size():
		panel.set_category(j)
		indices.append_array(panel._rows())
	indices.sort()
	_check(indices == range(schema.rows.size()), "every tuning row occurs once in the menu")
	if rendered:
		_click(panel, "part:rear_steer_low")
	else:
		panel.select_field("rear_steer_low")
	await _wait(3)
	_check(schema.field(panel.selected_row()) == "rear_steer_low" and schema.find_row("rear_steer_high") in panel._rows() and schema.find_row("torque_vectoring") in panel._rows(), "rear wheels group steering and torque vectoring")
	if rendered:
		_click(panel, "field:torque_vectoring")
	else:
		panel.select_field("torque_vectoring")
	var row := panel.selected_row()
	var before := schema.value(row)
	panel._step(row, 1.0 if before < schema.max_value(row) else -1.0)
	var edited := schema.value(row)
	_check(not is_equal_approx(before, edited), "adjustment edits the live car")
	if rendered:
		_click(panel, "part:downforce_rear")
	else:
		panel.select_field("downforce_rear")
	_check(schema.field(panel.selected_row()) == "downforce_rear", "rear aero targets rear downforce")
	panel.visible = false
	m.set_value("mode", "free")
	m.start()
	await _wait(5)
	_check(not m.active and is_equal_approx(drive.car.tuning.torque_vectoring, edited), "the adjustment carries into driving")
	m.open("car")
	m.set_value("car", "gt3rs")
	await _wait(15)
	_check(m.paint_index() == 3 and room.display == porsche, "returning restores the original paint and car")
	drive.settings_panel.open()
	drive.settings_panel._act("tuning", 0)
	_check(panel.visible and schema.car.definition.id == "gt3rs", "Settings opens the same garage on the new selection")
	if rendered:
		panel.confirming = true
		await _wait(55)
		_click(panel._overlay, "confirm_cancel")
		_check(not panel.confirming and panel.visible, "Cancel dismisses only the reset dialog")
	panel.visible = false
	if rendered:
		m.set_screen("track")
		await _wait(75)
		ui.focus = "draw"
		await _wait(30)
		_click(ui, "draw")
		await _wait(55)
		_check(m.screen == FrontEnd.DRAW, "the focused draw button opens the sketch pad")
		_click(drive.track_sketch, "top_back")
		_check(m.screen == "track", "the back button returns to the track list")
	print("overprint_test: %d failures" % failures)
	quit(1 if failures else 0)
