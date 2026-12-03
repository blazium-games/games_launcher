shader_type canvas_item;
render_mode unshaded;

uniform vec4 bright : source_color = vec4(0.55, 0.25, 0.75, 1.0);
uniform vec4 dark : source_color = vec4(0.08, 0.04, 0.12, 1.0);
uniform vec4 glow_tint : source_color = vec4(0.82, 0.55, 0.95, 1.0);
uniform vec2 size_px = vec2(480.0, 240.0);
uniform float radius_px = 16.0;
uniform float square_bottom = 0.0;

float corner_cover(vec2 p, vec2 center, float r) {
	float dist = length(p - center) - r;
	float aa = max(fwidth(dist), 0.6);
	return 1.0 - smoothstep(-aa, aa, dist);
}

void fragment() {
	vec2 p = UV * size_px;
	float across = UV.x;
	float down = UV.y;
	float mix_amount = clamp(across * 0.45 + down * 0.7, 0.0, 1.0);
	vec3 color = mix(bright.rgb, dark.rgb, mix_amount);
	float dx = across - 0.18;
	float dy = down - 0.12;
	float glow = clamp(1.0 - sqrt(dx * dx + dy * dy) * 1.7, 0.0, 1.0);
	color = mix(color, glow_tint.rgb, glow * 0.5);
	float radius = min(radius_px, min(size_px.x, size_px.y) * 0.5);
	float alpha = 1.0;
	if (radius > 0.5 && p.y < radius) {
		if (p.x < radius) {
			alpha = min(alpha, corner_cover(p, vec2(radius, radius), radius));
		} else if (p.x > size_px.x - radius) {
			alpha = min(alpha, corner_cover(p, vec2(size_px.x - radius, radius), radius));
		}
	}
	if (square_bottom < 0.5 && radius > 0.5 && p.y > size_px.y - radius) {
		if (p.x < radius) {
			alpha = min(alpha, corner_cover(p, vec2(radius, size_px.y - radius), radius));
		} else if (p.x > size_px.x - radius) {
			alpha = min(alpha, corner_cover(p, vec2(size_px.x - radius, size_px.y - radius), radius));
		}
	}
	COLOR = vec4(color, alpha);
}
