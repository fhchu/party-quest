extends GdUnitTestSuite
## The LCD pixel-grid filter activates only when enabled and the viewport
## upscales by at least 2x on both axes.

const GameRenderer := preload("res://client/game_renderer.gd")
const GameRendererScene := preload("res://client/game_renderer.tscn")


func test_lcd_filter_turns_on_only_at_2x_or_higher_scale() -> void:
	var cases: Array[Array] = [
		["1x", Vector2i(1, 1), false],
		["2x wide, 1x tall", Vector2i(2, 1), false],
		["1x wide, 2x tall", Vector2i(1, 2), false],
		["2x", Vector2i(2, 2), true],
		["3x", Vector2i(3, 3), true],
	]
	for entry in cases:
		var label: String = entry[0]
		var scale: Vector2i = entry[1]
		var expected: bool = entry[2]
		var vp := _viewport_at_scale(scale)
		var renderer: GameRenderer = GameRendererScene.instantiate()
		vp.add_child(renderer)
		assert_bool(renderer.is_lcd_filter_active()) \
				.override_failure_message(label).is_equal(expected)


func test_lcd_filter_reacts_to_viewport_resize() -> void:
	var base := _base_size()
	var vp := _viewport_at_scale(Vector2i(1, 1))
	var renderer: GameRenderer = GameRendererScene.instantiate()
	vp.add_child(renderer)
	assert_bool(renderer.is_lcd_filter_active()).is_false()
	vp.size = base * 2
	assert_bool(renderer.is_lcd_filter_active()).is_true()
	vp.size = base
	assert_bool(renderer.is_lcd_filter_active()).is_false()


func test_lcd_filter_toggle_controls_filter_at_upscaled_viewport() -> void:
	var vp := _viewport_at_scale(Vector2i(2, 2))
	var renderer: GameRenderer = GameRendererScene.instantiate()
	vp.add_child(renderer)
	assert_bool(renderer.is_lcd_filter_active()).is_true()
	renderer.lcd_filter_enabled = false
	assert_bool(renderer.is_lcd_filter_active()).is_false()
	renderer.lcd_filter_enabled = true
	assert_bool(renderer.is_lcd_filter_active()).is_true()


func _base_size() -> Vector2i:
	return Vector2i(
			ProjectSettings.get_setting("display/window/size/viewport_width"),
			ProjectSettings.get_setting("display/window/size/viewport_height"))


func _viewport_at_scale(scale: Vector2i) -> SubViewport:
	var base := _base_size()
	var vp: SubViewport = auto_free(SubViewport.new())
	vp.size = base * scale
	vp.size_2d_override = base
	vp.size_2d_override_stretch = true
	add_child(vp)
	return vp
