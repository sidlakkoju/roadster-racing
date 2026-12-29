extends SceneTree
## The web build's shader warm-up (ShaderWarmup), forced on here with
## PHONE_RACER_WARMUP=1: it draws every material in the scene, leaves nothing behind,
## gives the camera back, warms a car up the first time the menu shows it and the
## playground the first time it's chosen, and runs again before driving when the
## lighting changed in the menu. Without the variable (a native build) it never runs.
##   PHONE_RACER_PORT=0 godot --headless --fixed-fps 120 --path . --script res://tests/shader_warmup_test.gd

var failures := 0


## A far shadow that stays busy until told otherwise.
class Baking extends FarShadow:
	var baking := true

	func busy() -> bool:
		return baking


func _check(ok: bool, what: String) -> void:
	print(("PASS  " if ok else "FAIL  ") + what)
	if not ok:
		failures += 1


func _initialize() -> void:
	OS.set_environment("PHONE_RACER_NO_SAVE", "1")
	_go.call_deferred()


func _frames(n: int) -> void:
	for i in n:
		await process_frame


func _scene(background := false) -> DriveScene:
	var d: DriveScene = load("res://scenes/drive.tscn").instantiate()
	d.open_menu = 1
	(d.get_node("RaceTrack") as RaceTrack).defer_terrain_collision = background
	get_root().add_child(d)
	return d


func _go() -> void:
	OS.set_environment("PHONE_RACER_WARMUP", "")
	var d := _scene()
	await _frames(5)
	for agent: Array in [
		["Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/158.0.0.0 Safari/537.36", true],
		["Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/158.0.0.0 Safari/537.36 Edg/158.0.0.0", true],
		["Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/27.0 Safari/605.1.15", false],
		["Mozilla/5.0 (iPhone; CPU iPhone OS 18_7 like Mac OS X) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/27.0 Mobile/15E148 Safari/604.1", false],
		["Mozilla/5.0 (iPhone; CPU iPhone OS 18_7 like Mac OS X) AppleWebKit/605.1.15 (KHTML, like Gecko) CriOS/158.0.0.0 Mobile/15E148 Safari/604.1", false],
		["Mozilla/5.0 (Linux; Android 10; K) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/158.0.0.0 Mobile Safari/537.36", false],
		["Mozilla/5.0 (Linux; Android 10; K) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/158.0.0.0 Safari/537.36", false],
		["Mozilla/5.0 (X11; Linux x86_64; rv:148.0) Gecko/20100101 Firefox/148.0", false],
	]:
		_check(ShaderWarmup.overlaps_in(agent[0]) == agent[1], "several shaders at once: %s in %s" % [agent[1], agent[0]])
	_check(d.warmup == null and d.find_children("*", "ShaderWarmup", true, false).is_empty(), "native builds don't warm up")
	d.free()
	await _frames(2)

	# Mirror the split export with the detailed Porsche still in transit.
	var gt := CarCatalog.find("gt3rs")
	gt.model_file = gt.model.resource_path
	WebContent._pack_of[gt.detailed_model_path] = "car-gt3rs"
	var deps := PacedLoad._dependencies(gt.detailed_model_path, {})
	_check(not deps.is_empty(), "the detailed car has files to load in order")
	var baked: Array = JSON.parse_string(JSON.stringify(deps))
	WebContent._model_deps[gt.detailed_model_path] = baked
	_check(WebContent.model_dependencies(gt.detailed_model_path).is_empty(), "a dependency list cannot make an unmounted model available")
	OS.set_environment("PHONE_RACER_WARMUP", "1")
	d = _scene(true)
	_check(not d.track.has_node("TerrainBody"), "the menu can open before physics builds the ground")
	var menu_camera := d.showroom.camera
	_check(d.warmup != null, "the web build warms up as the scene starts")
	var w := d.warmup
	var waited := 0
	var made := 0
	var checked_mesh := false
	var checked_batch := false
	while d.warmup != null and waited < 600:
		made = d.warmup.proxies
		await _frames(1)
		waited += 1
		if d.warmup != null and d.warmup._eye != null:
			_check_once("the warm-up draws offscreen without taking the menu camera", get_root().get_camera_3d() == menu_camera and d.warmup._background_view.get_camera_3d() == d.warmup._eye)
			for item: Array in w._up:
				for proxy: Node in item[1]:
					if proxy is MultiMeshInstance3D:
						checked_batch = true
						_check_once("instanced warm-up uses one triangle", proxy.multimesh.instance_count == 1 and proxy.multimesh.mesh == w._triangle())
					elif proxy is MeshInstance3D:
						checked_mesh = true
						_check_once("mesh warm-up uses one triangle", proxy.mesh == w._triangle())
	_check(checked_mesh and checked_batch, "checked both types of warm-up geometry")
	_check(d.track.has_node("TerrainBody") and not d.track.defer_terrain_collision, "the ground is present before driving")
	_check(d.warmup == null, "it finishes (%d frames, %d proxies)" % [waited, made])
	_check(get_root().get_camera_3d() == menu_camera, "the menu camera is current again")
	_check(d.find_children("*", "ShaderWarmup", true, false).is_empty(), "nothing of it is left in the scene")
	_check(ShaderWarmup.warmed_key == ShaderWarmup.state_key(), "it records what it covered")

	_outlives_its_source()

	# Every material in the scene was drawn, hidden geometry too.
	var missing := []
	for n in d.find_children("*", "GeometryInstance3D", true, false):
		var g := n as GeometryInstance3D
		for m in _materials(g):
			if not ShaderWarmup.planned.has(m.get_rid()):
				missing.append("%s %s" % [g.get_path(), m])
	_check(missing.is_empty(), "every material in the scene is drawn (%d missing%s)" % [missing.size(), (": " + str(missing.slice(0, 3))) if not missing.is_empty() else ""])
	for shader: Shader in [preload("res://scripts/car/cold_gas.gdshader"), preload("res://scripts/car/cold_gas_mist.gdshader")]:
		_check(ShaderWarmup.planned_keys.has(shader.get_rid()), "warmed before the first landing: " + shader.resource_path)
	_check(d.car._gas == null and d.car._jet_forces.is_empty(), "warming the jets leaves the player's car idle")
	_check(_drawn(d.line_view), "the hidden racing line is drawn")
	_check(_drawn(d.planner_view), "the hidden planner overlay is drawn")
	_check(_drawn(d.track.surfaces.marks), "the tyre marks are drawn")

	var shown := d.car.definition
	var preview := d.showroom.car_at(CarCatalog.index_of(gt.id))
	_check(d.showroom.cars().size() == 3 and shown.id == "roadster", "all three grid cars show without opening Lineup")
	_check(preview != null and preview.definition != gt and preview.definition.model_path() == gt.model_file, "the parked Porsche uses its core model")
	_check(ShaderWarmup.car_warm(CarCatalog.find("classic")), "the Classic is ready at startup")
	_check(WebContent._wanted.is_empty(), "showing the row doesn't request the detail pack")
	_check(not d.playground.complete and d.playground.lineup.is_empty() and d.playground.pieces.is_empty(), "the playground's pieces and parked cars wait")
	_check(ShaderWarmup.car_warm(shown), "the chosen car is warm")
	_check(_car_covered(d.showroom.display), "%s's shaders were all drawn, as the watched car" % shown.id)

	# Picking another car shows it behind a held frame and the busy card while it's
	# warmed up, once; after that it switches straight away.
	var other := gt
	_check(not ShaderWarmup.car_warm(other), "%s isn't warm yet" % other.id)
	d.menu.set_value("car", other.id)
	await _frames(1)
	_check(d.showroom.display.definition == shown and WebContent._wanted.has("car-gt3rs"), "selection requests the detailed model and waits")
	WebContent._mounted["car-gt3rs"] = true
	_check(WebContent.model_dependencies(gt.detailed_model_path) == deps, "the web list preserves the load order")
	await _frames(1)
	_check(d.warmup != null and d.cover != null and d.showroom.display == preview, "the Porsche upgrades in place behind a held frame")
	waited = 0
	while d.warmup != null and waited < 600:
		await _frames(1)
		waited += 1
	await _frames(1)
	_check(d.cover == null and d.showroom.display.definition == other, "then the menu shows %s (%d frames)" % [other.id, waited])
	_check(d.showroom.cars().size() == 3 and d.showroom.display.definition.model_path() == gt.detailed_model_path, "the full Porsche replaces its preview without losing the Roadster")
	for invalid in [null, "bad", [], [false], [gt.detailed_model_path], ["res://missing.png"]]:
		WebContent._model_deps[gt.detailed_model_path] = invalid
		_check(PacedLoad._model_dependencies(gt.detailed_model_path) == deps, "an invalid list falls back to the scene: %s" % [invalid])
	WebContent._model_deps.clear()
	_check(PacedLoad._model_dependencies(gt.detailed_model_path) == deps, "an old pack uses the scene's dependencies")
	_check(ShaderWarmup.car_warm(other) and _car_covered(d.showroom.display), "%s's shaders were all drawn" % other.id)
	d.menu.set_value("car", shown.id)
	await _frames(1)
	_check(d.warmup == null and d.showroom.display.definition == shown, "switching back to %s needs no warm-up" % shown.id)

	# A car picked while a warm-up runs waits its turn, and starting meanwhile waits
	# for both: the swap isn't dropped.
	var third := CarCatalog.get_car((CarCatalog.index_of(shown.id) + 2) % CarCatalog.count())
	d.warm_up_change(func() -> void: pass)
	await _frames(1)
	d.menu.set_value("car", third.id)
	await _frames(1)
	var started := []
	_check(d.warm_up_first(func() -> void: started.append(d.warmup == null)), "starting during a warm-up waits for it")
	waited = 0
	while (d.warmup != null or started.is_empty()) and waited < 900:
		await _frames(1)
		waited += 1
	await _frames(1)
	_check(d.showroom.display.definition == third, "the menu still swaps %s in (%d frames)" % [third.id, waited])
	_check(started == [true], "then starts once, after every warm-up")
	d.menu.set_value("car", shown.id)
	await _frames(1)

	# Choosing the playground builds it, behind the busy card, and warms it up.
	d.menu.open("track")
	await _frames(1)
	d.menu.set_value("track", "playground")
	var first_pass := d.warmup
	var resumed := []
	for i in 5:
		d.menu.set_value("track", "playground")
		d.playground_first(func() -> void: resumed.append(i))
	await _frames(1)
	_check(d.warmup != null and d.cover != null, "choosing the playground builds it behind a held frame")
	waited = 0
	while d.warmup != null and waited < 900:
		await _frames(1)
		waited += 1
	await _frames(1)
	_check(resumed == [4] and not is_instance_valid(first_pass), "rapid playground choices share one pass and resume the last request once")
	_check(d.playground.complete and d.playground.lineup.size() == Playground.LINEUP.size() and d.playground.pieces.size() == Playground.LAYOUT.size(), "then the playground has its pieces and parked cars (%d frames)" % waited)
	var parked := true
	for c in d.playground.lineup:
		parked = parked and c.global_position.distance_to(Playground.CENTER + Playground.LINEUP_AT) < 20.0
	_check(parked, "the parked cars are in their row")
	missing = []
	for n in d.playground.find_children("*", "GeometryInstance3D", true, false):
		for m in _materials(n as GeometryInstance3D):
			if not ShaderWarmup.planned_keys.has(ShaderWarmup.shader_key(m)):
				missing.append("%s %s" % [n.get_path(), m])
	_check(missing.is_empty(), "every material of the playground is drawn (%d missing%s)" % [missing.size(), (": " + str(missing.slice(0, 3))) if not missing.is_empty() else ""])

	# Every catalogue car is covered now, as a car nobody watches too.
	var others := 0
	for i in CarCatalog.count():
		var def := CarCatalog.get_car(i)
		var c := Car.new()
		c.definition = def
		c.tuning = def.load_tuning()
		c.process_mode = Node.PROCESS_MODE_DISABLED
		c.freeze = true
		d.add_child(c)
		# As the graphics rig does for every car it shows.
		Graphics.apply_car(c, false)
		if _car_covered(c):
			others += 1
		else:
			_check(false, "%s's shaders were all drawn" % def.id)
		c.free()
	_check(others == CarCatalog.count(), "all %d cars are covered" % others)
	d.menu.set_value("track", "circuit")

	# Give the forced warm-up a web-style 3D viewport. A first look
	# holds only its picture, so the player can switch back mid-pass.
	d.view = View3D.new()
	d.add_child(d.view)
	var first := d.menu.lighting_index()
	var next := (first + 1) % Lighting.count()
	d.menu.set_value("lighting", next)
	_check(d.warmup != null and d.warmup.preview and d.cover == null, "a new sky prepares offscreen without blocking input")
	await _frames(3)
	_check(d.view.viewport.render_target_update_mode == SubViewport.UPDATE_DISABLED, "the last 3D picture remains while preparing")
	d.menu.set_value("lighting", first)
	await _frames(2)
	_check(d.warmup == null and d.lighting().index == first and d.view.viewport.render_target_update_mode == SubViewport.UPDATE_ALWAYS, "a new tap cancels preparation and restores the original view")
	d.menu.set_value("lighting", next)
	waited = 0
	while d.warmup != null and waited < 600:
		await _frames(1)
		waited += 1
	_check(waited > 0 and d.warmup == null and d.lighting().index == next, "the cancelled sky can finish on a later visit")
	_check(ShaderWarmup.warmed_key != ShaderWarmup.state_key(), "preview does not claim to have prepared driving")
	d.menu.set_value("lighting", first)
	d.menu.set_value("lighting", next)
	_check(d.warmup == null and d.lighting().index == next, "a repeat visit needs no preparation")
	d.menu.set_value("lighting", first)

	# Starting with the same lighting goes straight on; with another one it warms up
	# first, behind a held frame, then starts.
	d.menu.open("mode")
	await _frames(2)
	_check(not d.warm_up_first(func() -> void: pass), "an unchanged lighting starts straight away")
	var old_materials := ShaderWarmup._kept_materials.duplicate()
	d.menu.set_value("lighting", 2)
	await _frames(2)
	d.menu.set_value("mode", "free")
	d.menu.start()
	_check(d.menu.active and d.warmup != null and d.cover != null, "a new lighting warms up first, behind a held frame")
	waited = 0
	while d.warmup != null and waited < 600:
		await _frames(1)
		waited += 1
	await _frames(2)
	_check(not d.menu.active, "then driving starts")
	_check(d.cover == null, "and the held frame is gone")
	_check(get_root().get_camera_3d() == d.camera, "on the chase camera")
	_check(ShaderWarmup.warmed_key == ShaderWarmup.state_key(), "the new lighting is recorded")

	_check(ShaderWarmup._kept_materials.size() == old_materials.size() and not is_same(old_materials[shown.id], ShaderWarmup._kept_materials[shown.id]), "changing lighting replaces the spare materials for each car")

	# The web's far shadow re-bakes when the lighting changes, also when it changes
	# back to one already warmed up: starting then waits for the bake, behind a held
	# frame. (A stand-in here: the real one needs the Compatibility renderer.)
	d.menu.open("mode")
	await _frames(2)
	var bake := Baking.new()
	d.far_shadow = bake
	d.menu.set_value("mode", "free")
	d.menu.start()
	_check(d.menu.active and d.warmup == null and d.cover != null, "a far shadow still baking holds the start, behind a held frame")
	await _frames(10)
	_check(d.menu.active, "for as long as it bakes")
	bake.baking = false
	await _frames(3)
	_check(not d.menu.active, "then driving starts")
	_check(d.cover == null, "and the held frame is gone")
	d.far_shadow = null
	bake.free()
	d.free()
	await _frames(2)
	print("shader_warmup_test: %d failures" % failures)
	quit(1 if failures > 0 else 0)


## Changing the car or its paint while the menu warms up frees geometry with jobs waiting.
func _outlives_its_source() -> void:
	var w := ShaderWarmup.new()
	var made := []
	for mat: Material in [StandardMaterial3D.new(), null]:
		var src := MeshInstance3D.new()
		var job := [src, 0, mat, null, 1, false]
		src.free()
		var p := w._proxy(job)
		made.append(p != null)
		if p != null:
			p.free()
	w.free()
	_check(made == [true, false], "a freed source still gets its material drawn, and is skipped without one")


var _said := {}


func _check_once(what: String, ok: bool) -> void:
	if _said.has(what):
		return
	_said[what] = true
	_check(ok, what)


## Whether every material of a car shares the shader of one the warm-up drew.
func _car_covered(c: Car) -> bool:
	for n in c.find_children("*", "GeometryInstance3D", true, false):
		for m in _materials(n as GeometryInstance3D):
			# A car's own copy of a material shares the shader of the one drawn.
			if not ShaderWarmup.planned_keys.has(ShaderWarmup.shader_key(m)):
				print("      not drawn: %s %s %s" % [n.get_path(), m, ShaderWarmup.shader_key(m)])
				return false
	return true


func _drawn(root: Node) -> bool:
	var any := false
	var nodes: Array = root.find_children("*", "GeometryInstance3D", true, false)
	if root is GeometryInstance3D:
		nodes.append(root)
	for n in nodes:
		for m in _materials(n as GeometryInstance3D):
			any = true
			if not ShaderWarmup.planned.has(m.get_rid()):
				return false
	return any


func _materials(g: GeometryInstance3D) -> Array:
	var out := []
	var mesh: Mesh = null
	if g is MeshInstance3D:
		mesh = (g as MeshInstance3D).mesh
	elif g is MultiMeshInstance3D and (g as MultiMeshInstance3D).multimesh != null:
		mesh = (g as MultiMeshInstance3D).multimesh.mesh
	if g.material_override != null:
		out.append(g.material_override)
	elif mesh != null:
		for i in mesh.get_surface_count():
			var m: Material = (g as MeshInstance3D).get_surface_override_material(i) if g is MeshInstance3D else null
			if m == null:
				m = mesh.surface_get_material(i)
			if m != null:
				out.append(m)
	return out
