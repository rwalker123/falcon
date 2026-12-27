shader_type canvas_item;

// One instance is one sprite: a still, a walk frame, a shadow or a puff. The mesh is a unit square.
// INSTANCE_CUSTOM = (cell, painted width as a share of the cell and negative when mirrored, painted
// height, sway phase or -1), written by `native/src/living_land/draw.rs`.

uniform sampler2D atlas : filter_linear_mipmap, repeat_disable;
uniform vec2 atlas_size;
uniform vec2 still_grid;      // cell size in pixels, columns
uniform vec3 walk_grid;       // cell size in pixels, columns, first row's top in pixels
uniform vec3 wonder_grid;     // the same, for the paintings larger than a hex
uniform float clock;          // seconds; held while the map is still

const float WALK_BASE = 1024.0;
const float WONDER_BASE = 2048.0;
const float NO_SWAY = -0.5;
// The wind: a slow lean and a quick shiver, as shares of the plant's height at its tip.
const vec2 LEAN = vec2(1.1, 0.035);
const vec2 SHIVER = vec2(2.7, 0.012);
const float SHIVER_PHASE = 3.0;
// Sampling stops this many texels short of the painted edge, so a small mip never reads the next cell.
const float INSET = 1.0;

void vertex() {
	float cell = INSTANCE_CUSTOM.x;
	vec3 grid = cell >= WONDER_BASE ? wonder_grid : cell >= WALK_BASE ? walk_grid : vec3(still_grid, 0.0);
	float index = cell >= WONDER_BASE ? cell - WONDER_BASE : cell >= WALK_BASE ? cell - WALK_BASE : cell;
	vec2 corner = vec2(mod(index, grid.y), floor(index / grid.y)) * grid.x;
	corner.y += grid.z;
	vec2 painted = vec2(abs(INSTANCE_CUSTOM.y), INSTANCE_CUSTOM.z) * grid.x;
	vec2 at = vec2(INSTANCE_CUSTOM.y < 0.0 ? 1.0 - VERTEX.x : VERTEX.x, VERTEX.y);
	UV = (corner + mix(vec2(INSET), painted - INSET, at)) / atlas_size;
	if (INSTANCE_CUSTOM.w > NO_SWAY) {
		float up = 1.0 - VERTEX.y;
		float tall = INSTANCE_CUSTOM.z / abs(INSTANCE_CUSTOM.y);
		float phase = INSTANCE_CUSTOM.w;
		VERTEX.x += up * up * tall * (sin(clock * LEAN.x + phase) * LEAN.y
			+ sin(clock * SHIVER.x + phase * SHIVER_PHASE) * SHIVER.y);
	}
}

void fragment() {
	COLOR = texture(atlas, UV) * COLOR;
}
