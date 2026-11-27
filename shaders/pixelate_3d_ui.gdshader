shader_type canvas_item;

// Crisp pixel-art post-process for 3D-in-2D SubViewportContainers
// (Kingdom: Two Crowns style pixelated 3D objects mapped onto a 2D UI plane)
uniform float color_steps : hint_range(4.0, 32.0) = 12.0;
uniform vec4 outline_color : source_color = vec4(0.05, 0.06, 0.09, 1.0);
uniform bool enable_outline = true;

void fragment() {
	vec4 c = texture(TEXTURE, UV);
	if (c.a < 0.1) {
		if (enable_outline) {
			vec2 px = TEXTURE_PIXEL_SIZE;
			float a_up = texture(TEXTURE, UV + vec2(0.0, -px.y)).a;
			float a_dn = texture(TEXTURE, UV + vec2(0.0, px.y)).a;
			float a_lt = texture(TEXTURE, UV + vec2(-px.x, 0.0)).a;
			float a_rt = texture(TEXTURE, UV + vec2(px.x, 0.0)).a;
			if (max(max(a_up, a_dn), max(a_lt, a_rt)) > 0.35) {
				COLOR = outline_color;
			} else {
				COLOR = vec4(0.0);
			}
		} else {
			COLOR = vec4(0.0);
		}
	} else {
		vec3 q = floor(c.rgb * color_steps + 0.5) / color_steps;
		COLOR = vec4(q, c.a);
	}
}
