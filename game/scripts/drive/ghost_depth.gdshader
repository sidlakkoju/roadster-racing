shader_type spatial;
// Draws nothing but depth, before ghost.gdshader (its next pass, drawn later).
render_mode unshaded, blend_mix, depth_draw_always, cull_back, shadows_disabled, fog_disabled;

void fragment() {
	ALBEDO = vec3(0.0);
	ALPHA = 0.0;
}
