extends SceneTree
## ShaderAhead gets every shader ready that starting a drive, the driver's seat and a switch
## to another sky bring, for each car, with the
## vertex layout it's drawn with. Headless this is the simple rain of the lighter
## renderers; with a graphics card (tools/capture.sh) it's the desktop's. It leaves the car as it was and puts nothing on screen.
##   PHONE_RACER_PORT=0 godot --headless --fixed-fps 120 --path . --script res://tests/shader_ahead_test.gd

const SUNNY := 0
const NIGHT := 2
const RAIN := 3
## Not a sky: start driving and look from the driver's seat.
const DRIVE := -1
## The car, the sky the game starts with and the one it switches to.
const CASES := [["roadster", SUNNY, RAIN], ["gt3rs", SUNNY, RAIN], ["classic", SUNNY, RAIN],
		["roadster", SUNNY, NIGHT], ["roadster", RAIN, SUNNY], ["roadster", NIGHT, SUNNY], ["roadster", NIGHT, RAIN],
		["roadster", SUNNY, DRIVE], ["gt3rs", SUNNY, DRIVE], ["classic", SUNNY, DRIVE]]

var failures := 0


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


## Every shader and vertex layout in the scene, with the first node that has it.
func _drawn(ahead: ShaderAhead) -> Dictionary:
	var found := {}
	for g: GeometryInstance3D in get_root().find_children("*", "GeometryInstance3D", true, false):
		if ahead.is_ancestor_of(g):
			continue
		var mesh: Mesh = null
		if g is MeshInstance3D:
			mesh = (g as MeshInstance3D).mesh
		elif g is MultiMeshInstance3D and (g as MultiMeshInstance3D).multimesh != null:
			mesh = (g as MultiMeshInstance3D).multimesh.mesh
		if mesh == null:
			continue
		for k in mesh.get_surface_count():
			var m: Material = g.material_override
			if m == null:
				m = (g as MeshInstance3D).get_active_material(k) if g is MeshInstance3D else mesh.surface_get_material(k)
			while m != null:
				if m is ShaderMaterial and (m as ShaderMaterial).shader != null:
					var key := ShaderAhead.key(mesh, k, m)
					if not found.has(key):
						found[key] = "%s on %s" % [(m as ShaderMaterial).shader.resource_path.get_file(), g.name]
				m = m.next_pass
	return found


func _go() -> void:
	var tier := "detailed rain" if Graphics.realistic() else "simple rain"
	for case: Array in CASES:
		var id: String = case[0]
		var what := "%s, %s to %s: " % [id, Lighting.preset_title(case[1]), "the driver's seat" if case[2] == DRIVE else Lighting.preset_title(case[2])]
		var d: DriveScene = load("res://scenes/drive.tscn").instantiate()
		d.open_menu = int(case[2] == DRIVE)
		get_root().add_child(d)
		for i in CarCatalog.LINEUP:
			if CarCatalog.get_car(i).id == id:
				d.race.settings.select_car(i)
		d.set_lighting(case[1])
		await _frames(20)
		var ahead := ShaderAhead.new(d)
		d.add_child(ahead)
		ahead.set_process(false)
		var car := ahead._car()
		var nodes := car.find_children("*", "", true, false).size()
		var dry := _drawn(ahead)
		ahead.plan()
		while not ahead.done:
			ahead.step()
		_check(car.definition.id == id and ahead.get_child_count() > 0, "%s%d hidden meshes (%s)" % [what, ahead.get_child_count(), tier])
		_check(car.find_children("*", "", true, false).size() == nodes and _drawn(ahead).keys() == dry.keys(), what + "the car is left as it was")
		_check(ahead.get_children().all(func(n: Node3D) -> bool: return not n.visible), what + "none of it is visible")
		if case[2] == DRIVE:
			# The renderer builds the hidden meshes' pipelines when it next draws.
			await _frames(5)
			var built := Performance.get_monitor(Performance.PIPELINE_COMPILATIONS_SURFACE)
			d.menu.start()
			await _frames(30)
			if d.camera.has_cockpit():
				d.camera.set_mode(ChaseCamera.COCKPIT)
			await _frames(30)
			built = Performance.get_monitor(Performance.PIPELINE_COMPILATIONS_SURFACE) - built
			_check(built == 0.0, what + "%d new pipelines" % built)
		else:
			d.set_lighting(case[2])
		await _frames(20)
		var missed: Array[String] = []
		var wet := _drawn(ahead)
		for key: String in wet:
			if not dry.has(key) and not ahead.covers(key):
				missed.append(wet[key])
		_check(missed.is_empty(), "%sall new shaders were ready %s" % [what, missed])
		_check(wet.keys().any(func(key: String) -> bool: return not dry.has(key)) or id == "classic" and case[2] == DRIVE, what + "there were new shaders")
		d.queue_free()
		await _frames(3)
	print("ALL PASS" if failures == 0 else "%d FAILED" % failures)
	quit(1 if failures > 0 else 0)
