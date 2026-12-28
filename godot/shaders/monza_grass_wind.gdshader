shader_type spatial;
render_mode cull_disabled, world_vertex_coords;

uniform sampler2D base_texture : source_color, repeat_enable, filter_linear_mipmap;
uniform vec4 base_color : source_color = vec4(1.0);
uniform float roughness = 1.0;
uniform float wind_amplitude_m : hint_range(0.0, 0.04, 0.001) = 0.04;

const vec2 WIND_DIRECTION = vec2(0.8, 0.6);
const float FULL_TURN = 6.28318530718;

void vertex() {
	float weight = clamp(UV2.x, 0.0, 1.0);
	float main_gust = sin(dot(VERTEX.xz, vec2(0.39, 0.22)) + TIME * FULL_TURN / 6.0);
	float small_gust = sin(dot(VERTEX.xz, vec2(-0.21, 0.17)) + TIME * FULL_TURN / 4.0);
	float bend = clamp(wind_amplitude_m, 0.0, 0.04) * weight * weight;
	VERTEX.xz += WIND_DIRECTION * bend * (0.73 * main_gust + 0.27 * small_gust);
}

void fragment() {
	ALBEDO = base_color.rgb * texture(base_texture, UV).rgb;
	ROUGHNESS = roughness;
}
