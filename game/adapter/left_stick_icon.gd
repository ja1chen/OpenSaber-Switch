extends Control
## Small controller diagram, drawn at the current UI scale.
func _draw() -> void:
	var center := size * 0.5
	var radius := minf(size.x, size.y) * 0.43
	draw_circle(center, radius, Color("323232"))
	draw_arc(center, radius, 0.0, TAU, 40, Color("a0a0a0"), maxf(1.0, radius * 0.08), true)
	draw_circle(center, radius * 0.68, Color("1e1e1e"))
	draw_arc(center, radius * 0.68, 0.0, TAU, 40, Color("c0c0c0"), maxf(1.0, radius * 0.07), true)
	var font := ThemeDB.fallback_font
	var font_size := maxi(10, roundi(radius * 1.12))
	var text_size := font.get_string_size("L", HORIZONTAL_ALIGNMENT_LEFT, -1, font_size)
	draw_string(font, Vector2(center.x - text_size.x * 0.5, center.y + font.get_ascent(font_size) * 0.5 - font.get_descent(font_size) * 0.5), "L", HORIZONTAL_ALIGNMENT_LEFT, -1, font_size, Color("f0f0f0"))
