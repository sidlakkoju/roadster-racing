extends CompositorEffect
## A hardware ray query pass between opaque shading and particles/glass.
## Ultra RT augments raster lighting. Path lights a neutral material pass.

const Geometry := preload("geometry.gd")
const FORMAT := RenderingDevice.DATA_FORMAT_R16G16B16A16_SFLOAT
const HISTORY := [&"history_a", &"history_b"]
const BRANCHES := preload("res://tools/woodland/branches.webp")
const GLOSS := [&"gloss_a", &"gloss_b"]
const PANES := [&"glass_a", &"glass_b"]
const ROOT := "res://tools/desktop/rt/"

var rd: RenderingDevice
var path_tracing := false
var panorama: RID
var canopy: RID
var geometry := Geometry.new()
var trace: RID
var resolve: RID
var trace_pipeline: RID
var resolve_pipeline: RID
var sampler: RID
var glass: RID
var glass_pipeline: RID
var pane_radiance: RID
var params: RID
var light := PackedFloat32Array()
var sequence := 0
var frame_count := 0
var previous_eye := Vector3.ZERO
var previous_basis := Basis.IDENTITY
var previous_focal := 0.0
var last_size := Vector2i.ZERO
var failed := false
var ready := false
var diagnostic := 0
# Compute passes built ahead by prepare(): file -> [shader, pipeline].
static var _built := {}
static var _builder: Thread
static var _building: Array[String] = []


func _init() -> void:
	effect_callback_type = EFFECT_CALLBACK_TYPE_PRE_TRANSPARENT
	needs_normal_roughness = true
	needs_motion_vectors = true
	access_resolved_color = true
	access_resolved_depth = true


static func _files(path: bool) -> Array[String]:
	if path:
		return ["path.glslinc", "reconstruct.glslinc", "glass.glslinc"]
	return ["trace.glslinc", "resolve.glslinc"]


## Compiles a level's passes on another thread, so that switching to it doesn't have to
## wait: up to a second for Path the first time. True once they are ready. A thread of its
## own, because a small worker pool can deadlock when shader jobs wait for each other
## (godotengine/godot#125989).
static func prepare(path: bool) -> bool:
	if _builder == null:
		if _built.has(_files(path)[0]):
			return true
		forget()
		var builder := Thread.new()
		if builder.start(_build.bind(RenderingServer.get_rendering_device(), _files(path))) != OK:
			# No thread to spare. The switch compiles them itself.
			return true
		_builder = builder
		_building = _files(path)
		return false
	if _builder.is_alive():
		return false
	_join()
	return _built.has(_files(path)[0])


## Frees passes no effect took. Waits for the thread if it is still compiling, so call it
## only when the game closes.
static func forget() -> void:
	_join()
	for built: Array[RID] in _built.values():
		for i in [1, 0]:
			if built[i].is_valid():
				RenderingServer.get_rendering_device().free_rid(built[i])
	_built.clear()


static func _join() -> void:
	if _builder != null:
		_built = _builder.wait_to_finish()
		_builder = null
		_building = []


# Runs on the builder thread: no scripts or resources may be loaded here.
static func _build(device: RenderingDevice, files: Array[String]) -> Dictionary:
	var built := {}
	for file in files:
		built[file] = _compile(device, file)
	return built


static func _compile(device: RenderingDevice, file: String) -> Array[RID]:
	var source := RDShaderSource.new()
	var code := FileAccess.get_file_as_string(ROOT + file)
	if code.contains('#include "queries.glslinc"'):
		code = code.replace('#include "queries.glslinc"', FileAccess.get_file_as_string(ROOT + "queries.glslinc"))
	source.source_compute = code
	var spirv := device.shader_compile_spirv_from_source(source)
	if not spirv.compile_error_compute.is_empty():
		push_error(spirv.compile_error_compute)
		return [RID(), RID()]
	var shader := device.shader_create_from_spirv(spirv)
	return [shader, device.compute_pipeline_create(shader) if shader.is_valid() else RID()]


# The pass belongs to this effect from here on, which frees it in release().
func _pass(file: String) -> Array[RID]:
	if file in _building:
		_join()
	if _built.has(file):
		var ready_pass: Array[RID] = _built[file]
		_built.erase(file)
		return ready_pass
	return _compile(rd, file)


func _prepare() -> bool:
	rd = RenderingServer.get_rendering_device()
	if rd == null:
		return false
	geometry.rd = rd
	var files := _files(path_tracing)
	var built := _pass(files[0])
	trace = built[0]
	trace_pipeline = built[1]
	built = _pass(files[1])
	resolve = built[0]
	resolve_pipeline = built[1]
	if not trace_pipeline.is_valid() or not resolve_pipeline.is_valid():
		return false
	var filtering := RDSamplerState.new()
	if path_tracing:
		built = _pass(files[2])
		glass = built[0]
		glass_pipeline = built[1]
		if not glass_pipeline.is_valid():
			return false
		filtering.mag_filter = RenderingDevice.SAMPLER_FILTER_LINEAR
		filtering.min_filter = RenderingDevice.SAMPLER_FILTER_LINEAR
		canopy = RenderingServer.texture_get_rd_texture(BRANCHES.get_rid(), true)
		if not canopy.is_valid():
			return false
	sampler = rd.sampler_create(filtering)
	params = rd.uniform_buffer_create(256)
	return trace_pipeline.is_valid() and resolve_pipeline.is_valid() and sampler.is_valid() and params.is_valid()


func sync(fixed: Array, cars: Array, rebuild: bool, poses: Array[Transform3D], state: PackedFloat32Array, cut: bool, sky: Texture2D) -> void:
	if failed:
		return
	if rd == null and not _prepare():
		_disable()
		return
	if path_tracing:
		panorama = RenderingServer.texture_get_rd_texture(sky.get_rid()) if sky else RID()
		if not panorama.is_valid():
			_disable()
			return
	if cut or rebuild or light != state:
		sequence = 0
	light = state
	if not geometry.update(fixed, cars, rebuild, poses):
		_disable()
		return
	ready = true


func _disable() -> void:
	failed = true
	push_warning("Ray tracing unavailable. Returning to raster lighting.")
	release()


func release() -> void:
	ready = false
	if rd == null:
		return
	geometry.release()
	for rid in [trace_pipeline, resolve_pipeline, glass_pipeline, trace, resolve, glass, sampler, params]:
		if rid.is_valid():
			rd.free_rid(rid)
	rd = null


func _uniform(type: int, slot: int, rid: RID) -> RDUniform:
	var u := RDUniform.new()
	u.uniform_type = type
	u.binding = slot
	if type == RenderingDevice.UNIFORM_TYPE_SAMPLER_WITH_TEXTURE:
		u.add_id(sampler)
	u.add_id(rid)
	return u


func _sample(slot: int, texture: RID) -> RDUniform:
	return _uniform(RenderingDevice.UNIFORM_TYPE_SAMPLER_WITH_TEXTURE, slot, texture)


func _dispatch(shader: RID, pipeline: RID, uniforms: Array, size: Vector2i) -> void:
	var bindings := UniformSetCacheRD.get_cache(shader, 0, uniforms)
	var list := rd.compute_list_begin()
	rd.compute_list_bind_compute_pipeline(list, pipeline)
	rd.compute_list_bind_uniform_set(list, bindings, 0)
	rd.compute_list_dispatch(list, ceili(size.x / 8.0), ceili(size.y / 8.0), 1)
	rd.compute_list_end()


func _write_frame(scene: RenderSceneData) -> void:
	var cam := scene.get_cam_transform()
	var proj := scene.get_cam_projection()
	var data := PackedFloat32Array()
	for m: Projection in [proj, proj.inverse(), Projection(cam)]:
		for i in 4:
			var v: Vector4 = m[i]
			data.append_array([v.x, v.y, v.z, v.w])
	data.append_array(light)
	data[59] = diagnostic
	var reset := sequence == 0 or cam.origin.distance_squared_to(previous_eye) > 16.0
	# An orbit or lens cut can leave the same camera at the same position.
	# Transparent pixels may have no motion vector to reject stale history.
	reset = reset or cam.basis.z.dot(previous_basis.z) < 0.985 or cam.basis.y.dot(previous_basis.y) < 0.985
	reset = reset or absf(proj.y.y - previous_focal) > 0.1 * absf(proj.y.y)
	previous_basis = cam.basis
	previous_focal = proj.y.y
	data.append_array([previous_eye.x, previous_eye.y, previous_eye.z, -1.0 if reset else float(sequence % 4096)])
	rd.buffer_update(params, 0, data.size() * 4, data.to_byte_array())
	previous_eye = cam.origin


static func _path_size(size: Vector2i) -> Vector2i:
	# Spend spare rays on thin spokes and distant bodywork in smaller
	# windows. Keep the existing 3/5 scale at ultrawide and 4K.
	var scale := clampf(sqrt(1440000.0 / size.x / size.y), 0.6, 1.0)
	# Multiply as scalars. Rounding a Vector2 to float32 first can add
	# a spurious row and an extra workgroup at 1440p.
	return Vector2i(ceili(size.x * scale), ceili(size.y * scale))


func _render_callback(_type: int, data: RenderData) -> void:
	pane_radiance = RID()
	if not ready:
		return
	var buffers := data.get_render_scene_buffers() as RenderSceneBuffersRD
	if buffers == null or not buffers.has_texture(&"forward_clustered", &"normal_roughness"):
		return
	var size := buffers.get_internal_size()
	if size.x <= 0 or size.y <= 0:
		return
	if size != last_size:
		last_size = size
		sequence = 0
	var small := _path_size(size) if path_tracing else (size + Vector2i.ONE) / 2
	var context := &"road_path" if path_tracing else &"road_rt"
	var flags := RenderingDevice.TEXTURE_USAGE_SAMPLING_BIT | RenderingDevice.TEXTURE_USAGE_STORAGE_BIT
	var textures: Array[RID] = []
	for key in (HISTORY + GLOSS + PANES if path_tracing else HISTORY):
		textures.append(buffers.create_texture(context, key, FORMAT, flags, RenderingDevice.TEXTURE_SAMPLES_1, small, 1, 1, false, false))
	var color := buffers.get_color_layer(0)
	var depth := buffers.get_depth_layer(0)
	var normal := buffers.get_texture_slice(&"forward_clustered", &"normal_roughness", 0, 0, 1, 1)
	var output := textures[sequence % 2]
	_write_frame(data.get_render_scene_data())
	var uniform := _uniform(RenderingDevice.UNIFORM_TYPE_UNIFORM_BUFFER, 0, params)
	var inputs := [
		uniform, _sample(1, depth), _sample(2, normal), _sample(3, color),
		_sample(4, buffers.get_velocity_layer(0)), _sample(5, textures[1 - sequence % 2]),
		_uniform(RenderingDevice.UNIFORM_TYPE_IMAGE, 6, output),
		_uniform(RenderingDevice.UNIFORM_TYPE_ACCELERATION_STRUCTURE, 7, geometry.tlas),
		_uniform(RenderingDevice.UNIFORM_TYPE_STORAGE_BUFFER, 8, geometry.materials),
	]
	var output_pass := [
		uniform, _sample(1, depth), _sample(2, normal), _sample(3, output),
		_uniform(RenderingDevice.UNIFORM_TYPE_IMAGE, 4, color),
	]
	if path_tracing:
		var glossy := textures[2 + sequence % 2]
		inputs.append(_sample(9, panorama))
		inputs.append(_sample(10, textures[3 - sequence % 2]))
		inputs.append(_uniform(RenderingDevice.UNIFORM_TYPE_IMAGE, 11, glossy))
		inputs.append(_sample(12, canopy))
		pane_radiance = textures[4 + sequence % 2]
		inputs.append(_uniform(RenderingDevice.UNIFORM_TYPE_IMAGE, 13, pane_radiance))
		inputs.append(_sample(14, textures[5 - sequence % 2]))
		output_pass.append(_sample(5, glossy))
		output_pass.append(_sample(6, buffers.get_velocity_layer(0)))
	_dispatch(trace, trace_pipeline, inputs, small)
	_dispatch(resolve, resolve_pipeline, output_pass, size)
	frame_count += 1
	sequence += 1


# Composite against the glass after both panes have drawn. Applying this
# reflection to the cabin first tints it twice through the far window.
func composite_glass(data: RenderData) -> void:
	if not ready or not pane_radiance.is_valid() or diagnostic != 0 or light[10] > 0.5:
		return
	var buffers := data.get_render_scene_buffers() as RenderSceneBuffersRD
	_dispatch(glass, glass_pipeline, [
		_sample(0, pane_radiance),
		_uniform(RenderingDevice.UNIFORM_TYPE_IMAGE, 1, buffers.get_color_layer(0)),
	], buffers.get_internal_size())
