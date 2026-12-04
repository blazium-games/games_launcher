shader_type canvas_item;
render_mode unshaded;

// Draws a game picture so it fills the box (cropped from the middle, never stretched) with the
// same rounded corners as the placeholder cover.
uniform vec2 size_px = vec2(480.0, 240.0);
uniform vec2 tex_px = vec2(480.0, 270.0);
uniform float radius_px = 16.0;
uniform float square_bottom = 0.0;

float corner_cover(vec2 p, vec2 center, float r) {
	float dist = length(p - center) - r;
	float aa = max(fwidth(dist), 0.6);
	return 1.0 - smoothstep(-aa, aa, dist);
}

void fragment() {
	vec2 p = UV * size_px;
	float box = size_px.x / max(size_px.y, 1.0);
	float img = tex_px.x / max(tex_px.y, 1.0);
	vec2 uv = UV;
	if (img > box) {
		uv.x = 0.5 + (UV.x - 0.5) * (box / img);
	} else {
		uv.y = 0.5 + (UV.y - 0.5) * (img / box);
	}
	vec4 color = texture(TEXTURE, uv);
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
	COLOR = vec4(color.rgb, color.a * alpha);
}
