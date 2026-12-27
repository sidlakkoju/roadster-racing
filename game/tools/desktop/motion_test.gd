extends SceneTree
## Reads back the motion vectors the shutter and the ray tracing sample while a car
## drives, and compares them with the camera's own movement. Needs Vulkan. Run with
## --rendering-method forward_plus --fixed-fps 60 and PHONE_RACER_PORT=0
## PHONE_RACER_NO_SAVE=1, on Default (GFX_TIER=default) and on a traced level.


class Probe extends CompositorEffect:
	const SOURCE := """
	#version 450
	layout(local_size_x = 8, local_size_y = 8) in;
	layout(set=0, binding=0) uniform sampler2D motion;
	layout(set=0, binding=1) uniform sampler2D depths;
	layout(set=0, binding=2, rgba32f) uniform writeonly image2D result;
	void main() {
		ivec2 p = ivec2(gl_GlobalInvocationID.xy);
		imageStore(result, p, vec4(texelFetch(motion, p, 0).xy, texelFetch(depths, p, 0).r, 0));
	}
	"""
	var rd: RenderingDevice
	var program: RID
	var pipeline: RID
	var sampler: RID
	var result: RID
	var size := Vector2i.ZERO
	# The lens and the camera of this frame, and of the last one.
	var now := [Projection(), Transform3D()]
	var before := now

	func _init() -> void:
		effect_callback_type = EFFECT_CALLBACK_TYPE_PRE_TRANSPARENT
		needs_motion_vectors = true
		access_resolved_depth = true

	func _bind(type: int, slot: int, texture: RID) -> RDUniform:
		var u := RDUniform.new()
		u.uniform_type = type
		u.binding = slot
		if type == RenderingDevice.UNIFORM_TYPE_SAMPLER_WITH_TEXTURE:
			u.add_id(sampler)
		u.add_id(texture)
		return u

	func _render_callback(_type: int, data: RenderData) -> void:
		var buffers := data.get_render_scene_buffers() as RenderSceneBuffersRD
		if rd == null:
			rd = RenderingServer.get_rendering_device()
			var source := RDShaderSource.new()
			source.source_compute = SOURCE
			program = rd.shader_create_from_spirv(rd.shader_compile_spirv_from_source(source))
			pipeline = rd.compute_pipeline_create(program)
			sampler = rd.sampler_create(RDSamplerState.new())
		if size != buffers.get_internal_size():
			size = buffers.get_internal_size()
			if result.is_valid():
				rd.free_rid(result)
			var format := RDTextureFormat.new()
			format.format = RenderingDevice.DATA_FORMAT_R32G32B32A32_SFLOAT
			format.width = size.x
			format.height = size.y
			format.usage_bits = RenderingDevice.TEXTURE_USAGE_STORAGE_BIT | RenderingDevice.TEXTURE_USAGE_CAN_COPY_FROM_BIT
			result = rd.texture_create(format, RDTextureView.new())
		var sampled := RenderingDevice.UNIFORM_TYPE_SAMPLER_WITH_TEXTURE
		var list := rd.compute_list_begin()
		rd.compute_list_bind_compute_pipeline(list, pipeline)
		rd.compute_list_bind_uniform_set(list, UniformSetCacheRD.get_cache(program, 0, [
			_bind(sampled, 0, buffers.get_velocity_layer(0)), _bind(sampled, 1, buffers.get_depth_layer(0)),
			_bind(RenderingDevice.UNIFORM_TYPE_IMAGE, 2, result)]), 0)
		rd.compute_list_dispatch(list, ceili(size.x / 8.0), ceili(size.y / 8.0), 1)
		rd.compute_list_end()
		var scene := data.get_render_scene_data()
		before = now
		now = [scene.get_cam_projection(), scene.get_cam_transform()]

	## The lens shifts the picture by a part of a pixel in every frame. Motion leaves it out.
	func _jitter(lens: Projection) -> Vector2:
		return -Vector2(lens.z.x, lens.z.y)

	## How far a still point drawn at this place and depth was away from it in the last frame.
	func expected(clip: Vector2, depth: float) -> Vector2:
		var lens: Projection = now[0]
		var last: Projection = before[0]
		var eye: Transform3D = now[1]
		var last_eye: Transform3D = before[1]
		var at := lens.inverse() * Vector4(clip.x, clip.y, depth, 1.0)
		# Relative to the eye. Single precision is too coarse for track coordinates.
		var pos := eye.basis * (Vector3(at.x, at.y, at.z) / at.w) + eye.origin - last_eye.origin
		pos = last_eye.basis.inverse() * pos
		var old := last * Vector4(pos.x, pos.y, pos.z, 1.0)
		return Vector2(old.x, old.y) / old.w - _jitter(last) - clip + _jitter(lens)

	func release() -> void:
		for rid in [result, sampler, program]:
			if rid.is_valid():
				rd.free_rid(rid)


var drive: DriveScene
var failures := 0
var probe := Probe.new()


func _initialize() -> void:
	drive = load("res://scenes/drive.tscn").instantiate()
	drive.open_menu = 0
	drive.carried_settings = RaceSettings.new()
	drive.carried_settings.car = CarCatalog.index_of("roadster")
	drive.carried_settings.graphics = Graphics.tier_index()
	root.add_child(drive)
	_run.call_deferred()


func _check(ok: bool, what: String) -> void:
	print(("PASS " if ok else "FAIL ") + what)
	if not ok:
		failures += 1


func _frames(n: int) -> void:
	for i in n:
		await RenderingServer.frame_post_draw


func _measure(mode: String) -> void:
	var car := drive.car
	drive.goto("track")
	car.linear_velocity = -car.global_basis.z * 40.0
	for w in car.wheels:
		w.spin = 40.0 / w.radius
	await _frames(20)
	var ride: Node = drive._desktop.ride
	_check(ride.shutter.exposure > 0.1, "%s: the shutter is open at %.0f km/h" % [mode, car.speed * 3.6])
	var data := probe.rd.texture_get_data(probe.result, 0).to_float32_array()
	var size := probe.size
	# How many pixels have no vector, follow the camera, and find their last frame.
	var total := 0
	var marked := 0
	var follow := 0
	var found := 0
	var sky := 0
	var sky_follow := 0
	for y in range(4, size.y, 8):
		for x in range(4, size.x, 8):
			var i := (y * size.x + x) * 4
			var motion := Vector2(data[i], data[i + 1])
			var uv := (Vector2(x, y) + Vector2(0.5, 0.5)) / Vector2(size)
			var clip := uv * 2.0 - Vector2.ONE
			var expected := probe.expected(clip, data[i + 2]) * 0.5
			var close := ((motion - expected) * Vector2(size)).length() < 0.25
			total += 1
			marked += int(motion.x <= -1.0 and motion.y <= -1.0)
			follow += int(close)
			found += int(Rect2(0, 0, 1, 1).has_point(uv + motion))
			if data[i + 2] == 0.0:
				sky += 1
				sky_follow += int(close)
	print("%s: %dx%d, no vector %.1f%%, follow the camera %.1f%%, last frame on screen %.1f%%, sky %.1f%%" % [
		mode, size.x, size.y, 100.0 * marked / total, 100.0 * follow / total, 100.0 * found / total, 100.0 * sky / total])
	_check(marked == 0, mode + ": every pixel has a motion vector")
	# The rest is the car, the trees and anything else that moves by itself.
	_check(follow - sky_follow > 0.6 * (total - sky), mode + ": the scenery moves with the camera")
	_check(found > 0.8 * total, mode + ": the ray tracing finds the last frame")
	if mode != "Native TAA":  # The renderer leaves the sky at zero there.
		_check(sky > 0 and sky_follow > 0.95 * sky, mode + ": so does the sky")
	drive.camera.snap()
	await process_frame
	await process_frame
	_check(ride.shutter.exposure == 0.0, mode + ": no blur across a camera cut")


func _run() -> void:
	await _frames(10)
	if drive._desktop == null:
		push_error("Requires Vulkan and Default or a higher level")
		quit(1)
		return
	var compositor := drive.camera.compositor
	compositor.compositor_effects += [probe] as Array[CompositorEffect]
	var player := ClassDB.class_has_method(&"RenderingDevice", &"dlss_get_status")
	var modes := {"FSR 2": 0, "Native TAA": 0}
	if player and ClassDB.class_call_static(&"RenderingDevice", &"dlss_get_status").available & 1:
		modes["DLSS"] = 1
	for mode: String in modes:
		if player:
			ClassDB.class_call_static(&"RenderingDevice", &"dlss_set_mode", modes[mode])
		Graphics.set_desktop_upscaling(drive.view_3d(), mode != "Native TAA")
		await _measure(mode)
	compositor.compositor_effects = compositor.compositor_effects.filter(func(e: CompositorEffect) -> bool: return e != probe)
	await _frames(2)
	probe.release()
	print("Motion vector failures ", failures)
	drive.queue_free()
	await _frames(3)
	quit(mini(failures, 1))
