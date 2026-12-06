// Copyright (c) 2026 Advanced Micro Devices, Inc. All Rights Reserved.
shader_type spatial;
varying vec2 world_grid;
void vertex() {
	world_grid = (MODEL_MATRIX * vec4(VERTEX, 1.0)).xz;
}
void fragment() {
	vec2 cell = abs(fract(world_grid) - 0.5);
	float edge = smoothstep(0.475, 0.495, max(cell.x, cell.y));
	ALBEDO = mix(vec3(0.54, 0.61, 0.65), vec3(0.39, 0.47, 0.52), edge);
	ROUGHNESS = 0.9;
}
