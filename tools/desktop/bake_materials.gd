extends SceneTree

const OUT := "res://baked_start/materials.res"

var _found := {}


func _initialize() -> void:
	RenderingServer.render_loop_enabled = false
	node_added.connect(_keep_dark)
	_keep_dark(root)
	_bake.call_deferred()


func _keep_dark(node: Node) -> void:
	if node is Viewport:
		RenderingServer.viewport_set_active((node as Viewport).get_viewport_rid(), false)
	elif node is ReflectionProbe:
		(node as ReflectionProbe).hide()


func _bake() -> void:
	var drive: DriveScene = load("res://scenes/drive.tscn").instantiate()
	drive.open_menu = 1
	print("bake_materials: loaded the scene")
	root.add_child(drive)
	current_scene = drive
	await _settle(drive)
	print("bake_materials: reached the garage")
	drive.race.settings.opponents = 11.0
	var tiers := ["default"] if OS.get_environment("BAKE_TIERS") == "default" else ["max", "default"]
	for tier: String in tiers:
		drive.set_graphics(Graphics.ALL_TIERS.find(tier))
		for index in CarCatalog.LINEUP:
			drive.menu.open("car")
			drive.menu.set_value("car", index)
			await _settle(drive)
			drive.start_mode("race", "circuit")
			drive.camera.set_mode(ChaseCamera.COCKPIT)
			await _settle(drive)
			drive._warm_up()
			while drive.warmup != null:
				await process_frame
			_walk(ShaderWarmup._kept_materials)
			await _settle(drive)
			print("bake_materials: %s, car %d, %d so far" % [tier, index, _found.size()])
	for shader: Shader in Graphics._variants.values():
		_add_shader(shader)
	var list: Array[Material] = []
	list.assign(_found.values())
	var data := Resource.new()
	data.set_meta("materials", list)
	if list.is_empty() or ResourceSaver.save(data, OUT, ResourceSaver.FLAG_COMPRESS) != OK:
		push_error("Cannot save the materials")
		quit(1)
		return
	print("bake_materials: saved %d" % list.size())
	quit()


func _settle(drive: DriveScene) -> void:
	for i in 30:
		for viewport: Viewport in root.find_children("*", "Viewport", true, false):
			_keep_dark(viewport)
		_keep_dark(root)
		await process_frame
	_walk(root)


func _walk(start: Variant) -> void:
	var todo: Array = [start]
	var visited := {}
	while not todo.is_empty():
		var value: Variant = todo.pop_back()
		if value is Array:
			todo.append_array(value)
		elif value is Dictionary:
			todo.append_array(value.values())
		elif is_instance_valid(value) and (value is Node or value is Resource) and not (value is Texture or value is Script or value is PackedScene):
			var object: Object = value
			if visited.has(object.get_instance_id()):
				continue
			visited[object.get_instance_id()] = true
			if object is Node:
				todo.append_array((object as Node).get_children(true))
			elif object is Material:
				_add(object as Material)
			elif object is Mesh:
				for i in (object as Mesh).get_surface_count():
					todo.append((object as Mesh).surface_get_material(i))
				continue
			for p: Dictionary in object.get_property_list():
				if p["type"] in [TYPE_OBJECT, TYPE_ARRAY, TYPE_DICTIONARY]:
					var held: Variant = object.get(p["name"])
					if typeof(held) != TYPE_OBJECT or is_instance_valid(held) and not (held is Node):
						todo.append(held)


func _add_shader(shader: Shader) -> void:
	if shader != null and not _found.has(shader.get_rid()):
		var material := ShaderMaterial.new()
		material.shader = shader
		_found[shader.get_rid()] = material


func _add(material: Material) -> void:
	if material is ShaderMaterial:
		_add_shader((material as ShaderMaterial).shader)
		return
	var key: Variant = ShaderWarmup.shader_key(material)
	if _found.has(key):
		return
	var copy: Material = material.duplicate()
	for p: Dictionary in copy.get_property_list():
		if p["type"] == TYPE_OBJECT and p["name"] != "script" and not material is ParticleProcessMaterial:
			copy.set(p["name"], null)
	for meta in copy.get_meta_list():
		copy.remove_meta(meta)
	_found[key] = copy
