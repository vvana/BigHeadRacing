shader_type spatial;

uniform sampler2D asphalt : source_color, filter_linear_mipmap_anisotropic, repeat_enable;

vec2 cell_random(vec2 cell) {
	vec2 seed = vec2(dot(cell, vec2(127.1, 311.7)), dot(cell, vec2(269.5, 183.3)));
	return fract(sin(seed) * 43758.5453);
}

void fragment() {
	vec3 pavement = texture(asphalt, UV).rgb * vec3(0.40, 0.43, 0.47);
	vec2 grid = UV * 1.9;
	vec2 noise = cell_random(floor(grid));
	vec2 offset = fract(grid) - vec2(0.5) - (noise - vec2(0.5)) * 0.20;
	float angle = noise.y * 6.283185;
	mat2 rotation = mat2(vec2(cos(angle), sin(angle)), vec2(-sin(angle), cos(angle)));
	vec2 shape = (rotation * offset) / vec2(mix(0.18, 0.31, noise.x), mix(0.08, 0.17, noise.y));
	float edge = length(shape) + 0.12 * sin(shape.x * 8.0 + shape.y * 6.0)
			+ 0.08 * sin(shape.y * 15.0 - shape.x * 3.0);
	float present = step(0.30, noise.x);
	float soaked = (1.0 - smoothstep(0.86, 1.30, edge)) * present;
	float water = (1.0 - smoothstep(0.92, 1.02, edge)) * present;
	float rim = smoothstep(0.71, 0.96, edge) * clamp(0.45 + shape.y, 0.0, 1.0);
	vec3 reflection = mix(vec3(0.063, 0.079, 0.095), vec3(0.15, 0.176, 0.193),
			clamp(0.50 + shape.y * 0.30 + rim * 0.35, 0.0, 1.0));
	ALBEDO = mix(pavement * (1.0 - soaked * 0.36), reflection, water);
	ROUGHNESS = mix(0.88, 0.26, max(soaked * 0.25, water));
	SPECULAR = mix(0.14, 0.42, water);
}
