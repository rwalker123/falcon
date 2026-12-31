// The pane's edge fade, shared by the blurred and the flat glass: a horizontal ramp times a vertical
// one, four stops each (positions are fractions of the pane).

uniform vec2 pane_size = vec2(1.0);
uniform vec4 x_stops = vec4(0.0, 0.0, 1.0, 1.0);
uniform vec4 x_alphas = vec4(1.0);
uniform vec4 y_stops = vec4(0.0, 0.0, 1.0, 1.0);
uniform vec4 y_alphas = vec4(1.0);
uniform float opacity = 0.83;
uniform vec3 tint : source_color = vec3(0.180, 0.129, 0.086);
// The pane's own fade in and out; a material that assigns COLOR loses `modulate`.
uniform float pane_alpha = 1.0;

float ramp(float t, vec4 stops, vec4 alphas) {
	if (t <= stops.x) {
		return alphas.x;
	}
	if (t < stops.y) {
		return mix(alphas.x, alphas.y, (t - stops.x) / (stops.y - stops.x));
	}
	if (t < stops.z) {
		return mix(alphas.y, alphas.z, (t - stops.y) / (stops.z - stops.y));
	}
	if (t < stops.w) {
		return mix(alphas.z, alphas.w, (t - stops.z) / (stops.w - stops.z));
	}
	return alphas.w;
}

float edge_fade(vec2 local) {
	vec2 at = local / max(pane_size, vec2(1.0));
	return ramp(at.x, x_stops, x_alphas) * ramp(at.y, y_stops, y_alphas);
}
