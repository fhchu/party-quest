shader_type canvas_item;

uniform sampler2D screen_texture : hint_screen_texture, repeat_disable, filter_nearest;
uniform vec2 base_size = vec2(320.0, 180.0);

const float BRIGHTEN_SCANLINES = 26.5;
const float BRIGHTEN_LCD = 5.2;
const vec3 OFFSETS = PI * vec3(0.5, 0.5 - 2.0 / 3.0, 0.5 - 4.0 / 3.0);

void fragment() {
	vec4 color = texture(screen_texture, SCREEN_UV);
	vec2 angle = 2.0 * PI * (UV * base_size);
	float yfactor = (BRIGHTEN_SCANLINES + sin(angle.y)) / (BRIGHTEN_SCANLINES + 1.0);
	vec3 xfactors = (BRIGHTEN_LCD + sin(angle.x + OFFSETS)) / (BRIGHTEN_LCD + 1.0);
	color.rgb *= yfactor * xfactors;

	COLOR = color;
}
