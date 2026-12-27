extends Node
## Scene-tree side of Ultra RT and Path. Keep scene nodes off the render thread.
## Keep one effect on the active camera, out of the mirror and probe viewports.

const Effect := preload("effect.gd")
const Track := preload("track.gd")
const Motion := preload("../../rain/motion.gd")
const Cars := preload("res://scripts/rain/ray_cars.gd")

var drive: DriveScene
var effect := Effect.new()
var car_meshes := Cars.new()
var source: Camera3D
var saved: Compositor
var base_env: Environment
var material_env: Environment
var saved_mask: int
var saved_env: Environment
var panorama: Texture2D
var applied: Compositor
var signature := []
var nodes: Array[Node3D] = []
var offsets: Array[Transform3D] = []
var batches := []
var collected := false


class GlassPass extends CompositorEffect:
	var tracer: Effect

	func _init(parent: Effect) -> void:
		tracer = parent
		effect_callback_type = EFFECT_CALLBACK_TYPE_POST_TRANSPARENT
		access_resolved_color = true

	func _render_callback(_type: int, data: RenderData) -> void:
		tracer.composite_glass(data)


func start(scene: DriveScene) -> void:
	drive = scene
	effect.path_tracing = Graphics.path_traced()
	car_meshes.smooth_glass = effect.path_tracing
	name = "RayTracing"
	process_priority = 96


func _fixed(vertices: PackedVector3Array, indices: PackedInt32Array, base: Color, kind: int, poses: Array[Transform3D], uv := PackedVector2Array()) -> void:
	if vertices.size() >= 3 and not poses.is_empty():
		batches.append([vertices, indices, base, kind, poses, uv])


func _moving(vertices: PackedVector3Array, indices: PackedInt32Array, base: Color, kind: int, node: Node3D, offset: Transform3D, normals := PackedVector2Array()) -> void:
	if vertices.size() >= 3:
		batches.append([vertices, indices, base, kind, [], normals])
		nodes.append(node)
		offsets.append(offset)


# Use Forward+ as a material pass for the primary rays. Leave local lamp
# textures, decals, emissions and the transparent weather layers intact.
func _materials(light: Lighting) -> void:
	var env := light.world_env.environment
	if env == base_env and source.environment == material_env:
		return
	base_env = env
	material_env = env.duplicate() as Environment
	material_env.ssao_enabled = false
	material_env.ssil_enabled = false
	material_env.ssr_enabled = false
	# Expose for the darker bounced light under the trees.
	if light.preset.key != "night":
		material_env.tonemap_exposure *= 1.15
		material_env.tonemap_agx_contrast = 1.22
		material_env.adjustment_contrast = 1.02
	material_env.ambient_light_source = Environment.AMBIENT_SOURCE_COLOR
	material_env.ambient_light_sky_contribution = 0.0
	material_env.ambient_light_color = Color.WHITE
	material_env.ambient_light_energy = 1.0
	material_env.reflected_light_source = Environment.REFLECTION_SOURCE_DISABLED
	source.environment = material_env
	source.cull_mask = saved_mask & ~Graphics.SUN_LAYER
	if light.preset.key == "rain":
		panorama = env.sky.sky_material.get_shader_parameter("storm")
	else:
		panorama = light._preview(light.preset)


func _detach() -> void:
	if is_instance_valid(source) and source.compositor == applied:
		source.compositor = saved
	if is_instance_valid(source) and material_env != null:
		if source.environment == material_env:
			source.environment = saved_env
		source.cull_mask = saved_mask
	material_env = null
	base_env = null
	saved_env = null
	source = null
	applied = null
	saved = null


func _process(_delta: float) -> void:
	var eye := drive.view_3d().get_camera_3d()
	if effect.failed:
		_detach()
		set_process(false)
		return
	if eye == null:
		return
	var cut := eye != source
	if cut:
		_detach()
		source = eye
		saved = eye.compositor
		saved_env = eye.environment
		saved_mask = eye.cull_mask
		applied = Compositor.new()
		var passes: Array[CompositorEffect] = [Motion.new(), effect]
		if effect.path_tracing:
			passes.append(GlassPass.new(effect))
		if saved != null:
			passes.append_array(saved.compositor_effects.filter(func(e: CompositorEffect) -> bool: return e is not Motion))
		applied.compositor_effects = passes
		eye.compositor = applied

	# Wait until the track and all its static batches have entered the tree.
	var fixed := []
	if not collected:
		var track := Track.new()
		track.trace_leaves = effect.path_tracing
		track.collect(drive, _fixed)
		fixed = batches
		batches = []
		collected = true
	var cars := drive._marking_cars()
	var id := []
	for car: Car in cars:
		id.append([car.get_node_or_null("Visuals"), car.body_color, car._finish_watched,
				car.rim_style, car.roadster_calipers])
	var rebuild := signature != id
	if rebuild:
		signature = id
		nodes.clear()
		offsets.clear()
		for car: Car in cars:
			car_meshes.collect(car, _moving)
	var transforms: Array[Transform3D] = []
	for i in nodes.size():
		if not is_instance_valid(nodes[i]):
			signature = []
			return
		transforms.append(nodes[i].get_global_transform_interpolated() * offsets[i])
	var light := drive.lighting()
	if effect.path_tracing:
		_materials(light)
	var sun := light.sun
	var direction := sun.global_basis.z.normalized()
	var sky: String = light.preset.key
	var state := PackedFloat32Array([
		direction.x, direction.y, direction.z, sun.light_energy if sun.visible else 0.0,
		sun.light_color.r, sun.light_color.g, sun.light_color.b, float(sky == "rain"),
		float(sky == "night"), float(sky == "golden"), float(eye == drive.camera and drive.camera.is_inside()), 0.0,
	])
	RenderingServer.call_on_render_thread(effect.sync.bind(fixed, batches, rebuild, transforms, state, cut, panorama))
	batches = []


func _exit_tree() -> void:
	_detach()
	RenderingServer.call_on_render_thread(effect.release)
