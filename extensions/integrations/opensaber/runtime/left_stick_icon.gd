extends Control
## Small controller symbols use geometry rather than font-dependent Unicode.
var kind := "stick"

func _line(from: Vector2, to: Vector2, color: Color = Color("e1e8ef")) -> void:
	draw_line(from, to, Color.BLACK, 3.0, true)
	draw_line(from, to, color, 1.25, true)

func _draw() -> void:
	var center := size * 0.5
	if kind == "vertical":
		_line(center + Vector2(0, -6), center + Vector2(0, 6))
		_line(center + Vector2(0, -6), center + Vector2(-3, -3))
		_line(center + Vector2(0, -6), center + Vector2(3, -3))
		_line(center + Vector2(0, 6), center + Vector2(-3, 3))
		_line(center + Vector2(0, 6), center + Vector2(3, 3))
		return
	if kind == "horizontal":
		_line(center + Vector2(-6, 0), center + Vector2(6, 0))
		_line(center + Vector2(-6, 0), center + Vector2(-3, -3))
		_line(center + Vector2(-6, 0), center + Vector2(-3, 3))
		_line(center + Vector2(6, 0), center + Vector2(3, -3))
		_line(center + Vector2(6, 0), center + Vector2(3, 3))
		return
	if kind == "A" or kind == "B":
		var radius := minf(size.x, size.y) * 0.43
		draw_circle(center, radius + 1.5, Color.BLACK)
		draw_circle(center, radius, Color("17222d"))
		draw_arc(center, radius, 0.0, TAU, 32, Color("d8e2ec"), 1.1, true)
		if kind == "A":
			_line(center + Vector2(-3, 4), center + Vector2(0, -4))
			_line(center + Vector2(0, -4), center + Vector2(3, 4))
			_line(center + Vector2(-2, 1), center + Vector2(2, 1))
		else:
			_line(center + Vector2(-2.5, -4), center + Vector2(-2.5, 4))
			_line(center + Vector2(-2.5, -4), center + Vector2(1, -4))
			_line(center + Vector2(1, -4), center + Vector2(2.5, -2.5))
			_line(center + Vector2(2.5, -2.5), center + Vector2(1, 0))
			_line(center + Vector2(1, 0), center + Vector2(-2.5, 0))
			_line(center + Vector2(1, 0), center + Vector2(2.5, 2.5))
			_line(center + Vector2(2.5, 2.5), center + Vector2(1, 4))
			_line(center + Vector2(1, 4), center + Vector2(-2.5, 4))
		return
	var radius := minf(size.x, size.y) * 0.43
	draw_circle(center, radius, Color("323232"))
	draw_arc(center, radius, 0.0, TAU, 40, Color("a0a0a0"), maxf(1.0, radius * 0.08), true)
	draw_circle(center, radius * 0.68, Color("1e1e1e"))
	draw_arc(center, radius * 0.68, 0.0, TAU, 40, Color("c0c0c0"), maxf(1.0, radius * 0.07), true)
	var font := ThemeDB.fallback_font
	var font_size := maxi(10, roundi(radius * 1.12))
	var text_size := font.get_string_size("L", HORIZONTAL_ALIGNMENT_LEFT, -1, font_size)
	draw_string(font, Vector2(center.x - text_size.x * 0.5, center.y + font.get_ascent(font_size) * 0.5 - font.get_descent(font_size) * 0.5), "L", HORIZONTAL_ALIGNMENT_LEFT, -1, font_size, Color("f0f0f0"))
