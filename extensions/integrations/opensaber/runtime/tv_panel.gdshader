shader_type spatial;
render_mode unshaded, cull_back;
uniform vec4 background_color : source_color = vec4(0.0431, 0.0667, 0.0980, 1.0);
uniform vec4 border_color : source_color = vec4(0.3765, 0.4471, 0.5255, 1.0);
uniform vec2 panel_pixels = vec2(696.0, 348.0);
void fragment() {
	vec2 edge = vec2(2.0) / panel_pixels;
	bool border = UV.x < edge.x || UV.x > 1.0-edge.x || UV.y < edge.y || UV.y > 1.0-edge.y;
	ALBEDO = border ? border_color.rgb : background_color.rgb;
}
