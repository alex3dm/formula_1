shader_type spatial;
render_mode cull_disabled;

uniform sampler2D base_texture : source_color, repeat_enable, filter_linear_mipmap;
uniform vec4 base_color : source_color = vec4(1.0);
uniform float roughness = 1.0;

varying vec2 world_xz;

void vertex() {
	world_xz = (MODEL_MATRIX * vec4(VERTEX, 1.0)).xz;
}

void fragment() {
	vec2 detail_xz = vec2(dot(world_xz, vec2(0.8, 0.6)), dot(world_xz, vec2(-0.6, 0.8)));
	vec3 meadow = texture(base_texture, world_xz / 9.0).rgb;
	vec3 detail = texture(base_texture, detail_xz / 2.7 + vec2(0.37, 0.11)).rgb;
	float warm_patch = 0.5 + 0.5 * sin(dot(world_xz, vec2(0.038, 0.041)));
	vec3 grass_tint = mix(vec3(0.94, 0.985, 0.99), vec3(1.065, 1.016, 0.89), warm_patch);
	ALBEDO = base_color.rgb * mix(meadow, detail, 0.56) * grass_tint;
	ROUGHNESS = roughness;
}
