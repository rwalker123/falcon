shader_type canvas_item;
render_mode unshaded;

// The glass with the blur switched off: the tint and the faded edges, no screen read.

#include "res://assets/overlay/glass_fade.gdshaderinc"

varying vec2 local;

void vertex() {
	local = VERTEX;
}

void fragment() {
	COLOR = vec4(tint, opacity * edge_fade(local) * pane_alpha);
}
