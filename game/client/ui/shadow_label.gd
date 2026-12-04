extends Label
## Draws a second opaque drop shadow 1 px down behind the label, pairing with
## the theme's 1 px right shadow without filling the diagonal corner.

const Palette := preload("res://client/palette.gd")

var _down_shadow: Node2D


func _ready() -> void:
	_down_shadow = Node2D.new()
	_down_shadow.show_behind_parent = true
	_down_shadow.draw.connect(_draw_down_shadow)
	add_child(_down_shadow)
	draw.connect(_down_shadow.queue_redraw)


func _draw_down_shadow() -> void:
	if text.is_empty():
		return
	var font := get_theme_font(&"font")
	var font_size := get_theme_font_size(&"font_size")
	var ascent := font.get_ascent(font_size)
	if autowrap_mode != TextServer.AUTOWRAP_OFF or "\n" in text:
		_down_shadow.draw_multiline_string(font, Vector2(0.0, ascent + 1.0), text,
				horizontal_alignment, size.x, font_size, -1, Palette.black)
		return
	var y_off := 0.0
	if vertical_alignment == VERTICAL_ALIGNMENT_CENTER:
		y_off = floorf((size.y - font.get_height(font_size)) / 2.0)
	elif vertical_alignment == VERTICAL_ALIGNMENT_BOTTOM:
		y_off = size.y - font.get_height(font_size)
	_down_shadow.draw_string(font, Vector2(0.0, y_off + ascent + 1.0), text,
			horizontal_alignment, size.x, font_size, Palette.black)
