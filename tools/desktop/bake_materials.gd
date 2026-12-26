extends SceneTree

const OUT := "res://baked_start/materials.res"
const LABELS := "res://baked_start/labels.scn"

var _found := {}
var _labels := {}
var _inputs := {}
var _built := false
var _scripts: Array[Script] = []
var _added: Array[GeometryInstance3D] = []


func _initialize() -> void:
	RenderingServer.render_loop_enabled = false
	node_added.connect(_on_added)
	_keep_dark(root)
	_bake.call_deferred()


func _on_added(node: Node) -> void:
	_keep_dark(node)
	if _built:
		return
	var car := node.get_parent()
	while car != null and not car is Car:
		car = car.get_parent()
	if car != null:
		var looked := {}
		for part: GeometryInstance3D in car.find_children("*", "GeometryInstance3D", true, false):
			_look(part, looked)


func _keep_dark(node: Node) -> void:
	if node is Viewport:
		RenderingServer.viewport_set_active((node as Viewport).get_viewport_rid(), false)
	elif node is ReflectionProbe:
		(node as ReflectionProbe).hide()
	elif node is GeometryInstance3D:
		_look(node as GeometryInstance3D, {})
		_added.append(node)


func _bake() -> void:
	var drive: DriveScene = load("res://scenes/drive.tscn").instantiate()
	drive.open_menu = 1
	for entry: Dictionary in ProjectSettings.get_global_class_list():
		if ResourceLoader.has_cached(entry["path"]):
			_scripts.append(load(entry["path"]))
	print("bake_materials: loaded the scene")
	root.add_child(drive)
	current_scene = drive
	await _settle(drive)
	_built = true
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
				await _frame()
			_walk()
			if not _add_ray_variants(drive.track.surfaces):
				push_error("The road has no ray tracing variant")
				quit(1)
				return
			await _settle(drive)
			print("bake_materials: %s, car %d, %d so far" % [tier, index, _found.size()])
	_add_shader_files("res://")
	var list: Array[Material] = []
	list.assign(_found.values())
	var data := Resource.new()
	data.set_meta("materials", list)
	if list.is_empty() or ResourceSaver.save(data, OUT, ResourceSaver.FLAG_COMPRESS) != OK:
		push_error("Cannot save the materials")
		quit(1)
		return
	var holder := Node3D.new()
	for label: Node in _labels.values():
		holder.add_child(label)
		label.owner = holder
	var labels := PackedScene.new()
	if labels.pack(holder) != OK or ResourceSaver.save(labels, LABELS) != OK:
		push_error("Cannot save the labels")
		quit(1)
		return
	holder.free()
	for key: String in _labels:
		_inputs[key] = true
	var inputs := PackedStringArray(_inputs.keys())
	inputs.sort()
	FileAccess.open("user://shader_inputs.txt", FileAccess.WRITE).store_string("\n".join(inputs))
	print("bake_materials: saved %d materials and %d labels" % [list.size(), _labels.size()])
	quit()


func _add_ray_variants(surfaces: TrackSurfaces) -> bool:
	var plain := {}
	for enabled: bool in [false, true]:
		surfaces.set_metal_rays(enabled)
		for road: ShaderMaterial in [surfaces.road_material, surfaces.road_far_material]:
			_add(road)
			if not enabled:
				plain[road.shader.code] = true
			elif plain.has(road.shader.code) or not road.shader.code.contains("#define METAL_RAYS"):
				return false
	return true


func _settle(drive: DriveScene) -> void:
	for i in 30:
		if i % 5 == 0:
			var looked := {}
			for node: GeometryInstance3D in root.find_children("*", "GeometryInstance3D", true, false):
				_look(node, looked)
		for viewport: Viewport in root.find_children("*", "Viewport", true, false):
			_keep_dark(viewport)
		_keep_dark(root)
		await _frame()
		if i == 0:
			_walk()
	_walk()


func _frame() -> void:
	await process_frame
	var looked := {}
	for node in _added:
		if is_instance_valid(node):
			_look(node, looked)
	_added.clear()


func _look(node: GeometryInstance3D, looked: Dictionary) -> void:
	var held: Array[Material] = [node.material_override, node.material_overlay]
	var mesh: Mesh = null
	if node is MeshInstance3D:
		mesh = (node as MeshInstance3D).mesh
	elif node is MultiMeshInstance3D and (node as MultiMeshInstance3D).multimesh != null:
		mesh = (node as MultiMeshInstance3D).multimesh.mesh
	if mesh != null:
		for i in mesh.get_surface_count():
			held.append(mesh.surface_get_material(i))
			if node is MeshInstance3D:
				held.append((node as MeshInstance3D).get_surface_override_material(i))
	for material in held:
		while material != null and not looked.has(material):
			looked[material] = true
			_add(material)
			material = material.next_pass


func _walk() -> void:
	var todo: Array = [root, _scripts]
	var visited := {}
	while not todo.is_empty():
		var value: Variant = todo.pop_back()
		if value is Array:
			todo.append_array(value)
		elif value is Dictionary:
			todo.append_array(value.values())
		elif typeof(value) == TYPE_OBJECT and is_instance_valid(value) and not (value is Texture or value is PackedScene):
			var object: Object = value
			if visited.has(object.get_instance_id()):
				continue
			visited[object.get_instance_id()] = true
			if object is Label3D or object is Sprite3D:
				_add_label(object as GeometryInstance3D)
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


func _add_shader_files(folder: String) -> void:
	for file in DirAccess.get_files_at(folder):
		if file.get_extension() == "gdshader" and ResourceLoader.has_cached(folder.path_join(file)):
			_add_shader(load(folder.path_join(file)))
	for child in DirAccess.get_directories_at(folder):
		_add_shader_files(folder.path_join(child))


func _add_label(source: GeometryInstance3D) -> void:
	var copy: GeometryInstance3D = ClassDB.instantiate(source.get_class())
	var key := source.get_class()
	for p in ["transparent", "shaded", "double_sided", "no_depth_test", "fixed_size", "billboard", "texture_filter", "alpha_antialiasing_mode", "alpha_cut"]:
		if p in source:
			copy.set(p, source.get(p))
			key += "|" + str(source.get(p))
	if _labels.has(key):
		copy.free()
	else:
		_labels[key] = copy


func _add_shader(shader: Shader) -> void:
	if shader != null and not _found.has(shader.get_rid()):
		var material := ShaderMaterial.new()
		material.shader = shader
		_found[shader.get_rid()] = material
		_inputs[shader.code] = true


func _add(material: Material) -> void:
	if material is ShaderMaterial:
		_add_shader((material as ShaderMaterial).shader)
		return
	if material.has_meta("gfx_filter") and material.get_meta("gfx_filter") != (material as BaseMaterial3D).texture_filter:
		var first := material.duplicate() as BaseMaterial3D
		first.texture_filter = material.get_meta("gfx_filter")
		first.remove_meta("gfx_filter")
		_add(first)
	var key := material.get_class()
	for p: Dictionary in material.get_property_list():
		if p["type"] in [TYPE_BOOL, TYPE_INT, TYPE_FLOAT] and not p["name"].begins_with("resource_"):
			key += "|" + str(material.get(p["name"]))
	if _found.has(key):
		return
	var copy: Material = material.duplicate()
	for p: Dictionary in copy.get_property_list():
		if p["type"] == TYPE_OBJECT and p["name"] != "script" and not material is ParticleProcessMaterial:
			copy.set(p["name"], null)
	for meta in copy.get_meta_list():
		copy.remove_meta(meta)
	_found[key] = copy
	_inputs[_shader_inputs(copy)] = true


func _shader_inputs(material: Material) -> String:
	var inputs := material.get_class()
	for p: Dictionary in material.get_property_list():
		if p["name"].begins_with("resource_"):
			continue
		if p["type"] in [TYPE_BOOL, TYPE_INT]:
			inputs += "|%s=%s" % [p["name"], material.get(p["name"])]
		elif not material is BaseMaterial3D:
			var value: Variant = material.get(p["name"])
			inputs += "|%s=%s" % [p["name"], value != null if p["type"] == TYPE_OBJECT else value]
	return inputs
