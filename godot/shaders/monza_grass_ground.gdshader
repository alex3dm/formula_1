shader_type spatial;
render_mode cull_disabled;

uniform sampler2D base_texture : source_color, repeat_enable, filter_linear_mipmap_anisotropic;
uniform vec4 base_color : source_color = vec4(1.0);
uniform float roughness = 1.0;

const float MIN_BLADE_HEIGHT_M = 0.08;
const float MAX_BLADE_HEIGHT_M = 0.12;
const float BLADE_SPACING_M = 0.016;
const vec2 FIELD_AXIS = vec2(0.8, 0.6);
const vec2 CROSS_AXIS = vec2(-0.6, 0.8);

varying vec3 world_position;

void vertex() {
	world_position = (MODEL_MATRIX * vec4(VERTEX, 1.0)).xyz;
}

vec3 blade_variation(vec2 cell) {
	vec3 seed = fract(cell.xyx * vec3(0.1031, 0.1030, 0.0973));
	seed += dot(seed, seed.yxz + 19.19);
	return fract((seed.xxy + seed.yzz) * seed.zyx);
}

vec2 field_warp(vec2 position) {
	// Bend the planting pattern gently so rows are not visible at shallow angles.
	return sin(position.yx * vec2(5.1, 6.4) + sin(position * vec2(2.9, 1.9))) * vec2(2.7, 2.3);
}

vec3 grass_canopy(vec2 cells, vec2 ray, vec2 lean, float feather) {
	vec2 origin = floor(cells);
	vec2 ground = fract(cells);
	vec2 canopy_top = ground + ray;
	vec2 cell = floor(canopy_top);
	vec2 step_to_ground = sign(-ray);
	vec2 cell_crossing = 1.0 / max(abs(ray), vec2(0.0001));
	vec2 next_crossing = mix(fract(canopy_top), 1.0 - fract(canopy_top), step(vec2(0.0), -ray))
			* cell_crossing;
	vec2 blade_ray = ray - lean;
	vec3 shade = vec3(0.0);
	float remaining = 1.0;

	// Visit the blades front to back so nearby leaves hide the roots and leaves behind them.
	// The grazing-angle clamp and field warp bound a 12 cm canopy ray to 45 cells.
	for (int index = 0; index < 45; index++) {
		vec3 variation = blade_variation(origin + cell);
		vec2 across = normalize(vec2(variation.x - 0.5, max(abs(variation.z - 0.5), 0.05)));
		float curvature = (variation.y - 0.5) * 1.12;
		vec2 jitter = fract(variation.xz + variation.zy) - 0.5;
		vec2 root = cell + 0.5 + jitter * (0.44 - 0.36 * abs(curvature)) - across * curvature * 0.45;
		vec2 plane_normal = vec2(-across.y, across.x);
		float alignment = dot(blade_ray, plane_normal);
		float height = dot(root - ground, plane_normal) * sign(alignment) / max(abs(alignment), 0.0001);
		float tip_height = mix(MIN_BLADE_HEIGHT_M, MAX_BLADE_HEIGHT_M, variation.z) / MAX_BLADE_HEIGHT_M;
		if (height > 0.0 && height < tip_height) {
			float blade_height = height / tip_height;
			float curve = curvature * blade_height * blade_height;
			float from_rib = abs(dot(ground - root + height * blade_ray, across) - curve);
			float width = mix(mix(0.11, 0.16, variation.y), 0.012, smoothstep(0.35, 1.0, blade_height));
			float coverage = 1.0 - smoothstep(width - feather, width + feather, from_rib);
			// Taper any overhanging edge before the ray leaves this blade's cell.
			vec2 cell_edge = abs(ground + height * ray - cell - 0.5);
			coverage *= 1.0 - smoothstep(0.5 - feather, 0.5, max(cell_edge.x, cell_edge.y));
			float rib = 1.0 - smoothstep(0.0, width * 0.42 + feather, from_rib);
			vec3 leaf = mix(vec3(0.40, 0.52, 0.39), vec3(1.51, 1.62, 1.10), smoothstep(0.04, 0.95, height));
			leaf *= mix(vec3(0.80, 0.94, 1.02), vec3(1.22, 1.09, 0.84), variation.x);
			shade += remaining * coverage * leaf * (0.88 + 0.20 * rib);
			remaining *= 1.0 - coverage;
		}
		if (remaining < 0.02 || min(next_crossing.x, next_crossing.y) >= 1.0) {
			break;
		}
		vec2 crossed = step(next_crossing, next_crossing.yx);
		cell += step_to_ground * crossed;
		next_crossing += cell_crossing * crossed;
	}

	// Dark thatch is visible only in gaps between the leaves.
	return shade + remaining * vec3(0.50, 0.61, 0.44);
}

void fragment() {
	vec2 world_xz = world_position.xz;
	vec2 detail_xz = vec2(dot(world_xz, FIELD_AXIS), dot(world_xz, CROSS_AXIS));
	vec3 meadow = texture(base_texture, world_xz / 31.0).rgb;
	vec3 thatch = texture(base_texture, detail_xz / vec2(1.07, 1.82) + meadow.rg * 3.7).rgb;
	vec3 turf_tint = OUTPUT_IS_SRGB ? vec3(1.21, 1.17, 1.18) : vec3(2.12, 1.90, 1.97);
	vec3 to_eye = CAMERA_POSITION_WORLD - world_position;
	float eye_distance = length(to_eye);
	vec2 cells = detail_xz / BLADE_SPACING_M;
	vec2 pixel = fwidth(cells);
	float footprint = max(pixel.x, pixel.y);
	// Use the filtered ground material where individual blades would flicker or be subpixel.
	float close_detail = (1.0 - smoothstep(0.28, 1.48, footprint)) * (1.0 - smoothstep(4.0, 7.0, eye_distance));
	vec3 shade = vec3(1.0);
	if (close_detail > 0.0) {
		vec3 eye_direction = to_eye / max(eye_distance, 0.001);
		vec2 eye_xz = vec2(dot(eye_direction.xz, FIELD_AXIS), dot(eye_direction.xz, CROSS_AXIS));
		vec2 top_offset = eye_xz * (MAX_BLADE_HEIGHT_M / max(eye_direction.y, 0.33));
		vec2 warp = field_warp(detail_xz);
		vec2 ray = top_offset / BLADE_SPACING_M + field_warp(detail_xz + top_offset) - warp;
		float breeze = sin(dot(world_xz, vec2(0.39, 0.22)) + TIME * 1.0472);
		vec2 lean = vec2(0.10 + 0.045 * breeze, 0.0);
		vec3 canopy = grass_canopy(cells + warp, ray, lean, clamp(footprint * 0.60, 0.012, 0.16));
		shade = mix(shade, OUTPUT_IS_SRGB ? sqrt(canopy) : canopy, close_detail);
	}
	ALBEDO = base_color.rgb * mix(meadow, thatch, mix(0.52, 0.32, close_detail)) * turf_tint * shade;
	SPECULAR = 0.22;
	ROUGHNESS = mix(roughness, 0.76, close_detail);
}
