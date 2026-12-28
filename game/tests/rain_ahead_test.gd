extends SceneTree
## RainAhead gets every shader ready that a switch to Rain brings, for each car, with the
## vertex layout it's drawn with. Headless this is the simple rain of the lighter
## renderers; with a graphics card (tools/capture.sh) it's the desktop's. It leaves the car as it was and puts nothing on screen.
##   PHONE_RACER_PORT=0 godot --headless --fixed-fps 120 --path . --script res://tests/rain_ahead_test.gd

const RAIN := 3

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
func _drawn(ahead: RainAhead) -> Dictionary:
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
					var key := RainAhead.key(mesh, k, (m as ShaderMaterial).shader)
					if not found.has(key):
						found[key] = "%s on %s" % [(m as ShaderMaterial).shader.resource_path.get_file(), g.name]
				m = m.next_pass
	return found


func _go() -> void:
	var tier := "detailed rain" if Graphics.realistic() else "simple rain"
	for id: String in ["roadster", "gt3rs", "classic"]:
		var d: DriveScene = load("res://scenes/drive.tscn").instantiate()
		d.open_menu = 0
		get_root().add_child(d)
		for i in CarCatalog.LINEUP:
			if CarCatalog.get_car(i).id == id:
				d.race.settings.car = float(i)
		d.set_lighting(0)
		await _frames(20)
		var ahead := RainAhead.new(d)
		ahead.set_process(false)
		d.add_child(ahead)
		var nodes := d.car.find_children("*", "", true, false).size()
		var dry := _drawn(ahead)
		ahead.plan()
		while not ahead.done:
			ahead.step()
		_check(d.car.definition.id == id and ahead.get_child_count() > 0, "%s (%s): %d hidden meshes" % [id, tier, ahead.get_child_count()])
		_check(d.car.find_children("*", "", true, false).size() == nodes and _drawn(ahead).keys() == dry.keys(), id + " is left as it was")
		_check(ahead.get_children().all(func(n: Node3D) -> bool: return not n.visible), id + ": none of it is visible")
		d.set_lighting(RAIN)
		await _frames(20)
		var missed: Array[String] = []
		var wet := _drawn(ahead)
		for key: String in wet:
			if not dry.has(key) and not ahead.covers(key):
				missed.append(wet[key])
		_check(missed.is_empty(), "%s: all of rain's shaders were ready %s" % [id, missed])
		_check(wet.size() > dry.size(), id + ": rain did bring new shaders")
		d.queue_free()
		await _frames(3)
	print("ALL PASS" if failures == 0 else "%d FAILED" % failures)
	quit(1 if failures > 0 else 0)
