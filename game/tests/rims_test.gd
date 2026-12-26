extends SceneTree

var drive: DriveScene
var failures := 0


func _initialize() -> void:
	OS.set_environment("PHONE_RACER_NO_SAVE", "1")
	drive = load("res://scenes/drive.tscn").instantiate()
	drive.open_menu = 1
	drive.carried_settings = RaceSettings.new()
	drive.carried_settings.car = CarCatalog.index_of("roadster")
	root.add_child(drive)
	_run.call_deferred()


func _check(ok: bool, what: String) -> void:
	print(("PASS  " if ok else "FAIL  ") + what)
	if not ok:
		failures += 1


func _wait(n := 3) -> void:
	for i in n:
		await process_frame


func _key(code: Key) -> void:
	for down in [true, false]:
		var e := InputEventKey.new()
		e.physical_keycode = code
		e.keycode = code
		e.pressed = down
		root.push_input(e, true)
	await _wait()


func _wheels(car: Car) -> Array[Mesh]:
	var out: Array[Mesh] = []
	for w in car.wheels:
		var wheel := Car.Rims.active(w)
		if wheel == null or w.spinner.get_parent() != w.steered or w.steered.get_parent() != w.pivot:
			return []
		out.append(wheel.mesh)
	return out


func _tyres(mesh: Mesh) -> Dictionary:
	var found := {}
	for i in mesh.get_surface_count():
		var mat := mesh.surface_get_material(i)
		if mat != null and mat.resource_name in ["rubber", "tyre_wall"]:
			found[mat.resource_name] = mat
	return found


func _custom(wheels: Array[Mesh], stock: Array[Mesh]) -> bool:
	if wheels.size() != 4 or stock.size() != 4:
		return false
	for i in 4:
		var tyres := _tyres(stock[i])
		if wheels[i] == stock[i] or tyres.size() != 2 or _tyres(wheels[i]) != tyres:
			return false
		if not wheels[i].get_aabb().is_equal_approx(stock[i].get_aabb()):
			return false
	return true


func _surface(mesh: Mesh, key: String) -> int:
	for i in mesh.get_surface_count():
		if mesh.surface_get_material(i).resource_name == key:
			return i
	return -1


func _stock_open(wheels: Array[Mesh], stock: Array[Mesh]) -> bool:
	if not _custom(wheels, stock):
		return false
	# Each axle uses its right wheel bake, rotated to face out on the left.
	for i in [1, 3]:
		var expected := stock[i].duplicate() as ArrayMesh
		expected.surface_remove(_surface(expected, "rim_disc"))
		if wheels[i - 1] != wheels[i] or wheels[i].get_faces() != expected.get_faces():
			return false
		for j in expected.get_surface_count():
			if wheels[i].surface_get_material(j) != expected.surface_get_material(j):
				return false
	return true


func _brakes(car: Car, color: Color) -> bool:
	for w in car.wheels:
		var disc := w.spinner.find_child("disc_*", false, false) as MeshInstance3D
		var caliper := w.steered.find_child("caliper_*", false, false) as MeshInstance3D
		if disc == null or caliper == null or _surface(disc.mesh, "ceramic_track") < 0:
			return false
		if (disc.basis.x.x < 0) != w.left or not caliper.basis.is_equal_approx(disc.basis):
			return false
		var span := 0.324 if w.front else 0.308
		if not is_equal_approx(caliper.get_aabb().size.y, span) or not is_equal_approx(disc.get_aabb().size.y, 0.428):
			return false
		var enamel := _surface(caliper.mesh, "caliper_enamel")
		if enamel < 0 or not caliper.get_active_material(enamel).albedo_color.is_equal_approx(color):
			return false
		var ink := _surface(caliper.mesh, "caliper_ink")
		if ink < 0:
			return false
		for normal: Vector3 in caliper.mesh.surface_get_arrays(ink)[Mesh.ARRAY_NORMAL]:
			if normal.x < 0.99:
				return false
		var dark_letters: bool = caliper.get_active_material(ink).albedo_color.get_luminance() < 0.5
		if dark_letters != (car.roadster_calipers in ["red", "yellow", "lime", "silver"]):
			return false
	return true


func _porsche_wheels(car: Car, style: String) -> bool:
	if car.rim_style != style or car.wheels.size() != 4:
		return false
	for w in car.wheels:
		var stock := w.spinner.find_child("wheel_*", false, false) as MeshInstance3D
		var active := Car.Rims.active(w)
		if not active.visible or stock.visible != (style == "stock"):
			return false
		if style == "stock":
			if active != stock:
				return false
			continue
		var rubber := _surface(active.mesh, "rubber")
		if active.get_active_material(rubber) != stock.get_active_material(_surface(stock.mesh, "rubber")):
			return false
		if style == "white":
			if active.mesh != stock.mesh or active.transform != stock.transform:
				return false
			var white := active.get_active_material(_surface(active.mesh, "rim")) as ShaderMaterial
			if white == null or white.get_shader_parameter("enamel") != Car.Rims.WHITE:
				return false
			if white.get_shader_parameter("outward") != (-1.0 if w.left else 1.0):
				return false
			if white.get_shader_parameter("branded") != car.definition.show_branding:
				return false
			continue
		var face := _surface(active.mesh, "rim_face")
		if face < 0 or not active.mesh.has_meta("pick_shape") or _tyres(active.mesh) != _tyres(stock.mesh):
			return false
		# The HD tyre is offset along the axle. Compare bounds after turning
		# the right-hand bake around to fit the left wheel.
		if not (active.transform * active.get_aabb()).is_equal_approx(stock.transform * stock.get_aabb()):
			return false
		var color: Color = active.get_active_material(face).albedo_color
		if style == "black" and color.get_luminance() > 0.18:
			return false
	return true


func _grid_paint() -> void:
	var m := drive.menu
	var room := drive.showroom
	m.set_value("mode", "race")
	m.set_value("opponents", 3)
	m.set_screen("mode")
	await _wait(1)
	var first := room.grid_cars[0]
	var model := first.model()
	var tuning := first.tuning
	m.set_value("paint", 4)
	await _wait(2)
	_check(room.grid_cars.size() == 3 and first.model() == model and first.tuning == tuning,
			"changing paint while the grid fills keeps the first opponent's model and tune")
	_check(first.model().paint_material.metallic < 0.1 and _porsche_wheels(first, "stock"),
			"the first opponent gets solid White and keeps the stock wheels")
	m.set_value("opponents", 0)
	m.set_value("paint", 1)
	await _wait()
	_check(room.cars() == [room.display], "zero opponents hides the whole grid")
	m.set_value("opponents", 1)
	await _wait()
	var last := room.grid_cars[2]
	_check(first.model() == model and first.body_color == m.car_def().paint(2),
			"showing one opponent repaints it in place")
	_check(not last.visible and last.body_color == m.car_def().paint(4),
			"the hidden slots get their new paint too")
	m.set_value("lighting", 2)
	m.set_value("paint", 0)
	await _wait()
	_check(first.model().tail_material.emission_energy_multiplier == CarLights.TAIL_NIGHT,
			"changing the sky and paint together picks up the night lamps")
	m.set_value("lighting", 0)


func _porsche() -> void:
	var m := drive.menu
	var room := drive.showroom
	var car := room.display
	_check(car.definition.paint_name(m.paint_index()) == "White" and car.body_color == car.definition.paint(m.paint_index())
			and _porsche_wheels(car, "white"), "GT3 RS defaults to white paint and four white wheels")
	_check(car.definition.paint_name(0) == "GT Silver" and car.model().paint_material.metallic < 0.1,
			"the portable finish uses solid White without renumbering GT Silver")
	_check(not room.rims_open and not m.set_value("calipers", 5), "switching to the Porsche closes the Roadster controls")
	await _key(KEY_R)
	_check(room.rims_open and room.rim_detail, "R opens the Porsche rim preview")
	var light := Car.new()
	light.freeze = true
	light.definition = car.definition.duplicate()
	light.definition.detailed_model_path = ""
	light.definition.show_branding = false
	root.add_child(light)
	CarPicker.for_car(car)
	var front := car.wheels[0]
	var pick := Car.Rims.active(front).get_node("Pick") as StaticBody3D
	var meshes := []
	for style in ["white", "black", "stock"]:
		light.set_rims(style)
		Graphics.apply_car(car, true)
		var active := Car.Rims.active(front)
		var mesh := active.mesh
		_check(pick.get_parent() == active, style + " keeps the pick shape on the visible Porsche wheel")
		_check(_porsche_wheels(car, style) and _porsche_wheels(light, style) and (mesh in meshes) == (style == "stock"),
				style + " fits both GT3 RS models with their own tyres")
		meshes.append(mesh)
		if style != "stock":
			await _key(KEY_DOWN)
	light.free()
	await _key(KEY_UP)
	await _key(KEY_UP)
	_check(m.rim_index() == 0 and _porsche_wheels(car, "white"), "Up goes back to white")
	await _key(KEY_SPACE)
	await _key(KEY_DOWN)
	_check(not room.rim_detail and _porsche_wheels(car, "black"), "select Black in the whole-car view")
	m.set_value("paint", 0)
	for old_style in ["forge", "silver", "retired"]:
		m.set_value("rims", 1)
		await _wait()
		m.settings().gt3rs_rims = old_style
		await _wait()
		_check(m.rim_index() == 0 and _porsche_wheels(car, "white") and m.paint_index() == 0,
				old_style + " falls back to white wheels and keeps GT Silver paint")
	_check(not m.set_value("rims", -1) and not m.set_value("rims", 3), "out-of-range rim choices are rejected")
	m.set_value("rims", 1)
	await _key(KEY_ESCAPE)
	m.set_value("car", "classic")
	await _key(KEY_R)
	_check(not room.rims_open and not m.set_value("rims", 2), "the Classic has no rim selector")
	m.set_value("car", "gt3rs")
	await _wait()
	_check(m.paint_index() == 0 and room.display.model().paint_material.metallic > 0.5 and _porsche_wheels(room.display, "black"),
			"returning restores metallic GT Silver and Black")
	await _grid_paint()
	m.start()
	await _wait()
	_check(drive.car.body_color == car.definition.paint(0) and _porsche_wheels(drive.car, "black"),
			"the Porsche starts the race in the selected paint and rims")
	var ai := drive.race.ai_cars()
	_check(ai.size() == 1 and _porsche_wheels(ai[0], "stock"), "Porsche opponents keep the original wheels")
	drive.menu.open("car")
	await _wait()


func _run() -> void:
	for id: String in ["gt3rs", "roadster"]:
		var icons: Texture2D = MenuUi.WHEEL_ICONS[id]
		var count := Car.Rims.options(id).size() + (2 if id == "roadster" else 0)
		_check(icons.get_height() > 0 and icons.get_width() == icons.get_height() * count,
				id + " has a thumbnail for every wheel and brake layer")
	await _wait(15)
	var m := drive.menu
	var room := drive.showroom
	var stock := _wheels(room.display)
	_check(m.rim_index() == 0 and m.settings().roadster_rims == "stock" and stock.size() == 4, "factory wheels by default")
	var wheel := room.display.wheels[2].spinner.get_node("wheel_rl") as MeshInstance3D
	var basis := wheel.basis
	CarPicker.for_car(room.display)
	var pick := wheel.get_node("Pick") as StaticBody3D
	var wet := StandardMaterial3D.new()
	wheel.set_surface_override_material(_surface(wheel.mesh, "tyre_wall"), wet)
	var alloy := StandardMaterial3D.new()
	wheel.set_surface_override_material(_surface(wheel.mesh, "wheel_frame"), alloy)
	await _key(KEY_R)
	_check(room.rims_open, "R opens the Roadster rim preview")
	var rear := room.display.wheels[3].spinner.get_node("wheel_rr") as MeshInstance3D
	_check(_brakes(room.display, Car.Brakes.COLORS[0]),
			"428 mm discs with fixed red calipers spanning 324 mm in front and 308 mm at the rear")
	await _key(KEY_B)
	_check(room.brakes_visible() and not rear.visible, "B reveals the brake behind the stock cover")
	await _key(KEY_C)
	_check(m.caliper_index() == 1 and _brakes(room.display, Car.Brakes.COLORS[1]), "C changes the calipers")
	await _key(KEY_DOWN)
	_check(not rear.visible and Car.Rims.active(room.display.wheels[3]).visible and not room.brakes_visible(), "picking a rim refits the wheel")
	var opened := _wheels(room.display)
	_check(room.display.rim_style == "open" and _stock_open(opened, stock), "Stock Open removes only the white inserts on both axles")
	var fitted := Car.Rims.active(room.display.wheels[2])
	_check(pick.get_parent() == fitted and pick.get_child(0).shape == fitted.mesh.get_meta("pick_shape"),
			"the picker follows the visible rim and uses its baked shape")
	_check(not wheel.visible and fitted.visible and fitted.basis.x.x < -0.99 and fitted.get_active_material(_surface(fitted.mesh, "tyre_wall")) == wet, "left face points out and keeps the sidewall override")
	_check(fitted.get_active_material(_surface(fitted.mesh, "wheel_frame")) == alloy, "Stock Open inherits the factory spoke finish")
	wheel.set_surface_override_material(_surface(wheel.mesh, "tyre_wall"), null)
	Graphics.apply_car(room.display, true)
	_check(fitted.get_surface_override_material(_surface(fitted.mesh, "tyre_wall")) == null, "graphics refresh clears the old sidewall override")
	wheel.set_surface_override_material(_surface(wheel.mesh, "tyre_wall"), wet)
	Graphics.apply_car(room.display, true)
	_check(fitted.get_active_material(_surface(fitted.mesh, "tyre_wall")) == wet, "graphics refresh follows the factory sidewall")
	await _key(KEY_SPACE)
	_check(room.rims_open and not room.rim_detail and _wheels(room.display) == opened, "whole-car view keeps the same wheels")
	await _key(KEY_B)
	_check(room.brakes_visible() and room.rim_detail, "brake detail opens from the full car")
	await _key(KEY_B)
	_check(Car.Rims.active(room.display.wheels[3]).visible and not room.brakes_visible(), "B refits the wheel")
	for i in Car.Brakes.IDS.size():
		m.set_value("calipers", i)
		await _wait()
		_check(_brakes(room.display, Car.Brakes.COLORS[i]) and _wheels(room.display) == opened,
				"%s changes only the calipers" % Car.Brakes.IDS[i])
	await _key(KEY_C)
	_check(m.caliper_index() == 0, "caliper colours wrap")
	await _key(KEY_DOWN)
	var apex := _wheels(room.display)
	_check(room.display.rim_style == "apex" and _custom(apex, stock) and apex[0].get_faces() != opened[0].get_faces(),
			"Apex keeps its own spokes and the stock tyres")
	var face := _surface(fitted.mesh, "rim_face")
	_check(face >= 0 and fitted.get_surface_override_material(face) == null, "Apex does not inherit the Stock Open finish")
	await _key(KEY_DOWN)
	var discs := _wheels(room.display)
	_check(room.display.rim_style == "disc" and _custom(discs, stock) and discs[0].get_faces() != apex[0].get_faces(),
			"the Aero Disc has its own geometry and keeps all four stock tyre profiles")
	_check(pick.get_parent() == fitted and fitted.mesh.has_meta("pick_shape"), "the disc has a baked pick shape")
	for i in m.rim_index():
		await _key(KEY_UP)
	_check(m.rim_index() == 0 and _wheels(room.display) == stock, "cycling restores the original GLB meshes")
	_check(pick.get_parent() == wheel and wheel.visible and not fitted.visible, "the picker returns to the visible factory wheel")
	_check(wheel.basis == basis and wheel.get_active_material(_surface(wheel.mesh, "tyre_wall")) == wet, "restores the original orientation and finish")
	for i in 3:
		await _key(KEY_DOWN)
	await _key(KEY_B)
	await _key(KEY_ESCAPE)
	_check(Car.Rims.active(room.display.wheels[3]).visible and not room.brakes_visible(), "closing brake detail restores the wheel")
	_check(not room.rims_open and m.screen == "car" and m.settings().roadster_rims == "disc", "Down reaches the last rim and Esc keeps the choice")
	m.settings().roadster_calipers = "retired"
	m.settings().roadster_rims = "forge"
	await _wait()
	_check(m.rim_index() == 0 and _wheels(room.display) == stock, "a saved Forge selection falls back to factory wheels")
	_check(m.caliper_index() == 0 and _brakes(room.display, Car.Brakes.COLORS[0]), "unknown caliper paint falls back to red")
	m.set_value("calipers", 4)
	m.set_value("rims", 1)
	await _key(KEY_R)
	await _key(KEY_ENTER)
	_check(not room.rims_open and m.screen == "car", "Enter exits the preview without advancing")
	await _key(KEY_R)
	await _key(KEY_B)
	var parked := Car.Rims.active(room.display.wheels[3])
	m.set_value("car", "gt3rs")
	await _wait()
	_check(parked.visible and not room.brakes_visible(), "switching cars closes brake detail")
	await _porsche()
	var path := "user://rims_test_%d.tres" % OS.get_process_id()
	_check(ResourceSaver.save(m.settings(), path) == OK, "save while a different car is selected")
	var saved := ResourceLoader.load(path, "", ResourceLoader.CACHE_MODE_IGNORE) as RaceSettings
	DirAccess.remove_absolute(ProjectSettings.globalize_path(path))
	_check(saved != null and saved.roadster_rims == "open" and saved.roadster_calipers == "blue", "the Roadster style survives a settings round trip")
	saved.select_car(CarCatalog.LINEUP[0])
	saved.select_car(CarCatalog.index_of("gt3rs"))
	_check(saved.paint == 0.0 and saved.gt3rs_rims == "black", "a cold start on pole keeps saved GT Silver and Black")
	m.set_value("car", "roadster")
	await _wait()
	_check(m.rim_index() == 1 and _wheels(room.display) == opened, "returning to the Roadster restores Stock Open")
	_check(_brakes(room.display, Car.Brakes.COLORS[4]), "returning to the Roadster restores the calipers")
	await _key(KEY_R)
	await _key(KEY_B)
	m.set_value("opponents", 1)
	m.start()
	await _wait()
	_check(drive.car.rim_style == "open" and _wheels(drive.car) == opened, "the player races on the selected rims")
	_check(parked.visible and _brakes(drive.car, Car.Brakes.COLORS[4]), "starting from brake detail keeps the paint and refits the wheel")
	var ai := drive.race.ai_cars()
	_check(ai.size() == 1 and _wheels(ai[0]) == stock, "a newly spawned opponent still has stock rims")
	_check(ai.size() == 1 and _brakes(ai[0], Car.Brakes.COLORS[0]), "the player paint never reaches opponents")
	for c in drive.race.competitors:
		c.driver = null
	drive.race.end_race()
	await _wait()
	print("rims_test: %d failures" % failures)
	quit(1 if failures else 0)
