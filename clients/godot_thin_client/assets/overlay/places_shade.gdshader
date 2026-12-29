shader_type canvas_item;

// The "Where they work" places view's shade (issue #844): darkens every hex except the lit ones.
//
// The hex under each fragment is found with the SAME odd-r pointy-top arithmetic MapView's `_offset_at` uses, then looked up
// in a one-texel-per-hex mask. One quad covers the whole view, so there is no per-hex draw call, no seam between hexes, and
// the wrap images are the same hexes read again (the column is taken modulo the grid width).

uniform vec2 origin = vec2(0.0);
uniform float radius = 48.0;
uniform ivec2 grid_size = ivec2(1, 1);
uniform bool wrap_horizontal = true;
uniform sampler2D lit_mask : filter_nearest, repeat_disable;
uniform vec4 shade_color : source_color = vec4(0.0, 0.0, 0.0, 0.68);

const float SQRT3 = 1.7320508;

varying vec2 local_pos;

void vertex() {
	local_pos = VERTEX;
}

void fragment() {
	vec2 rel = (local_pos - origin) / radius;
	float qf = (SQRT3 / 3.0) * rel.x - rel.y / 3.0;
	float rf = (2.0 / 3.0) * rel.y;
	float sf = -qf - rf;
	float rq = round(qf);
	float rr = round(rf);
	float rs = round(sf);
	float dq = abs(rq - qf);
	float dr = abs(rr - rf);
	float ds = abs(rs - sf);
	if (dq > dr && dq > ds) {
		rq = -rr - rs;
	} else if (dr > ds) {
		rr = -rq - rs;
	}
	int row = int(rr);
	int col = int(rq) + int(floor(float(row) * 0.5));
	if (wrap_horizontal) {
		col = ((col % grid_size.x) + grid_size.x) % grid_size.x;
	}
	if (row < 0 || row >= grid_size.y || col < 0 || col >= grid_size.x) {
		COLOR = vec4(0.0);
	} else {
		float lit = texelFetch(lit_mask, ivec2(col, row), 0).r;
		COLOR = lit > 0.5 ? vec4(0.0) : shade_color;
	}
}
