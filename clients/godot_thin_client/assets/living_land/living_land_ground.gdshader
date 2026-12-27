shader_type canvas_item;

// One instance is one patch of ground (a field, a yard, a quarry floor) laid flat under everything.
// INSTANCE_CUSTOM.x is the patch's index in the sheet.

uniform sampler2D patches : filter_linear_mipmap, repeat_disable;
uniform vec2 patch_grid;      // columns, rows

// Share of a patch trimmed off each side, so a small mip never reads the next patch.
const float INSET = 0.004;

void vertex() {
	float index = INSTANCE_CUSTOM.x;
	vec2 cell = vec2(mod(index, patch_grid.x), floor(index / patch_grid.x));
	UV = (cell + mix(vec2(INSET), vec2(1.0 - INSET), VERTEX)) / patch_grid;
}

void fragment() {
	COLOR = texture(patches, UV) * COLOR;
}
