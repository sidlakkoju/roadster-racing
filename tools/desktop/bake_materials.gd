extends SceneTree

const OUT := "res://baked_start/materials.res"
const LABELS := "res://baked_start/labels.scn"

var _found := {}
var _labels := {}
var _scripts: Array[Script] = []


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
	for entry: Dictionary in ProjectSettings.get_global_class_list():
		if ResourceLoader.has_cached(entry["path"]):
			_scripts.append(load(entry["path"]))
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
			_walk()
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
	print("bake_materials: saved %d materials and %d labels" % [list.size(), _labels.size()])
	quit()


func _settle(drive: DriveScene) -> void:
	for i in 30:
		for viewport: Viewport in root.find_children("*", "Viewport", true, false):
			_keep_dark(viewport)
		_keep_dark(root)
		await process_frame
		if i < 4:
			_walk()
	_walk()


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


func _add(material: Material) -> void:
	if material is ShaderMaterial:
		_add_shader((material as ShaderMaterial).shader)
		return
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
