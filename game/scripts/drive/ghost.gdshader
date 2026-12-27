shader_type spatial;
// The ghost car: a tinted shell, brightest around its outline. ghost_depth.gdshader has
// already drawn its nearest surfaces into the depth buffer, so what is behind them stays hidden.
render_mode unshaded, blend_mix, depth_draw_never, cull_back, shadows_disabled, fog_disabled;

uniform vec3 tint : source_color = vec3(0.55, 0.82, 1.0);
uniform float strength : hint_range(0.0, 1.0) = 1.0;

void fragment() {
	float edge = pow(1.0 - clamp(dot(NORMAL, VIEW), 0.0, 1.0), 1.8);
	ALBEDO = mix(tint * 0.8, mix(tint, vec3(1.0), 0.5), edge);
	ALPHA = strength * mix(0.35, 0.85, edge);
}
