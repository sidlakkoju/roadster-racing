shader_type spatial;
// The ghost car under temporal antialiasing, which smears anything see-through that moves:
// transparent surfaces have no motion vectors. This one is solid with holes in it that move
// each frame, and the antialiasing blends them. Otherwise it looks like ghost.gdshader.
render_mode unshaded, depth_draw_opaque, cull_back, shadows_disabled, fog_disabled;

uniform vec3 tint : source_color = vec3(0.55, 0.82, 1.0);
uniform float strength : hint_range(0.0, 1.0) = 1.0;
uniform float frame = 0.0;

void fragment() {
	float edge = pow(1.0 - clamp(dot(NORMAL, VIEW), 0.0, 1.0), 1.8);
	float noise = fract(52.9829189 * fract(dot(FRAGCOORD.xy + 5.588238 * frame, vec2(0.06711056, 0.00583715))));
	if (strength * mix(0.62, 1.0, edge) <= noise) {
		discard;
	}
	ALBEDO = mix(tint * 0.55, mix(tint, vec3(1.0), 0.4), edge);
}
