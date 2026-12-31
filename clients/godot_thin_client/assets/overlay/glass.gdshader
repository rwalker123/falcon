shader_type canvas_item;
render_mode unshaded;

// The glass: what is under the pane, blurred, under a brown tint, with faded edges.

#include "res://assets/overlay/glass_fade.gdshaderinc"

uniform sampler2D screen_texture : hint_screen_texture, repeat_disable, filter_linear_mipmap;
// The blur's spread, in canvas px.
uniform float blur_radius = 9.0;

varying vec2 local;

void vertex() {
	local = VERTEX;
}

void fragment() {
	// Canvas px per screen px, so the blur is the same size at every stretch.
	float radius = blur_radius / max(fwidth(local.x), 0.0001);
	float lod = max(log2(radius) - 0.5, 0.0);
	vec2 px = SCREEN_PIXEL_SIZE;
	vec2 low = px * 0.5;
	vec2 high = vec2(1.0) - px * 0.5;
	// A centre tap and two rings, weighted as a bell; the mipmap fills the gaps between taps.
	vec3 sum = textureLod(screen_texture, clamp(SCREEN_UV, low, high), lod).rgb * 0.16;
	for (int i = 0; i < 6; i++) {
		float a = float(i) * 1.0471976;
		vec2 at = SCREEN_UV + vec2(cos(a), sin(a)) * radius * 0.7 * px;
		sum += textureLod(screen_texture, clamp(at, low, high), lod).rgb * 0.09;
	}
	for (int i = 0; i < 10; i++) {
		float a = float(i) * 0.6283185 + 0.31;
		vec2 at = SCREEN_UV + vec2(cos(a), sin(a)) * radius * 1.5 * px;
		sum += textureLod(screen_texture, clamp(at, low, high), lod).rgb * 0.03;
	}
	COLOR = vec4(mix(sum, tint, opacity), edge_fade(local) * pane_alpha);
}
