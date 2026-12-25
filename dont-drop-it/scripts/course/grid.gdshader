shader_type spatial;
// Flat colour with 1 m world-space grid lines, so speed and distance are easy to read.

uniform vec3 color : source_color = vec3(0.6);
varying vec3 world_position;
varying vec3 world_normal;

void vertex() {
	world_position = (MODEL_MATRIX * vec4(VERTEX, 1.0)).xyz;
	world_normal = abs(normalize(mat3(MODEL_MATRIX) * NORMAL));
}

void fragment() {
	vec3 to_line = abs(fract(world_position - 0.5) - 0.5);
	// Ignore the axis the face points along, or a whole face on a grid plane would be a line.
	to_line += step(0.7, world_normal);
	float nearest = min(to_line.x, min(to_line.y, to_line.z));
	ALBEDO = color * mix(0.78, 1.0, smoothstep(0.0, 0.03, nearest));
	ROUGHNESS = 0.9;
}
