extends CompositorEffect
## Completes the motion vectors for the effects that read them. With FSR 2 the
## renderer only writes those of moving objects and marks every other pixel
## (-1, -1), which the upscaler works out from the depth by itself. The shutter
## took the mark for a streak across the whole screen, and the ray tracing for
## a place without history. Put this first in the compositor.

const SOURCE := """
#version 450
#define MAX_VIEWS 2
#include "godot/scene_data_inc.glsl"
layout(local_size_x = 8, local_size_y = 8) in;
layout(std140, set=0, binding=0) uniform Scene { SceneData now, before; };
layout(set=0, binding=1) uniform sampler2D depths;
layout(set=0, binding=2, rg16f) uniform image2D motion;

vec3 eye(mat3x4 view) { return vec3(view[0].w, view[1].w, view[2].w); }

void main() {
	ivec2 p = ivec2(gl_GlobalInvocationID.xy);
	ivec2 size = imageSize(motion);
	if (any(greaterThanEqual(p, size)) || any(greaterThan(imageLoad(motion, p).xy, vec2(-1.0)))) return;
	vec2 clip = (vec2(p) + 0.5) / vec2(size) * 2.0 - 1.0;
	vec4 at = now.inv_projection_matrix * vec4(clip, texelFetch(depths, p, 0).r, 1.0);
	// Relative to the eye. Track coordinates are too large for the road at the bumper.
	vec3 pos = vec4(at.xyz / at.w, 0.0) * now.inv_view_matrix + eye(now.inv_view_matrix) - eye(before.inv_view_matrix);
	vec4 old = before.projection_matrix * vec4(vec4(pos, 0.0) * before.view_matrix, 1.0);
	// Behind the last camera there is nothing to follow.
	vec2 moved = old.w > 0.0 ? old.xy / old.w - before.taa_jitter - clip + now.taa_jitter : vec2(0.0);
	imageStore(motion, p, vec4(0.5 * moved, 0.0, 0.0));
}
"""

var rd: RenderingDevice
var program: RID
var pipeline: RID
var sampler: RID


func _init() -> void:
	effect_callback_type = EFFECT_CALLBACK_TYPE_PRE_TRANSPARENT
	needs_motion_vectors = true
	access_resolved_depth = true


func _build() -> void:
	rd = RenderingServer.get_rendering_device()
	var source := RDShaderSource.new()
	source.source_compute = SOURCE
	var spirv := rd.shader_compile_spirv_from_source(source)
	if not spirv.compile_error_compute.is_empty():
		push_error(spirv.compile_error_compute)
		return
	program = rd.shader_create_from_spirv(spirv)
	pipeline = rd.compute_pipeline_create(program)
	sampler = rd.sampler_create(RDSamplerState.new())


func _notification(what: int) -> void:
	if what == NOTIFICATION_PREDELETE and program.is_valid():
		rd.free_rid(program)
		rd.free_rid(sampler)


func _render_callback(_type: int, data: RenderData) -> void:
	var buffers := data.get_render_scene_buffers() as RenderSceneBuffersRD
	# DLSS runs in the FSR 2 mode too, with complete vectors that this leaves alone.
	if buffers == null or buffers.get_scaling_3d_mode() != RenderingServer.VIEWPORT_SCALING_3D_MODE_FSR2:
		return
	if rd == null:
		_build()
	if not pipeline.is_valid():
		return
	var scene := RDUniform.new()
	scene.uniform_type = RenderingDevice.UNIFORM_TYPE_UNIFORM_BUFFER
	scene.add_id(data.get_render_scene_data().get_uniform_buffer())
	var depths := RDUniform.new()
	depths.uniform_type = RenderingDevice.UNIFORM_TYPE_SAMPLER_WITH_TEXTURE
	depths.binding = 1
	depths.add_id(sampler)
	depths.add_id(buffers.get_depth_layer(0))
	var motion := RDUniform.new()
	motion.uniform_type = RenderingDevice.UNIFORM_TYPE_IMAGE
	motion.binding = 2
	motion.add_id(buffers.get_velocity_layer(0))
	var size := buffers.get_internal_size()
	var list := rd.compute_list_begin()
	rd.compute_list_bind_compute_pipeline(list, pipeline)
	rd.compute_list_bind_uniform_set(list, UniformSetCacheRD.get_cache(program, 0, [scene, depths, motion]), 0)
	rd.compute_list_dispatch(list, ceili(size.x / 8.0), ceili(size.y / 8.0), 1)
	rd.compute_list_end()
