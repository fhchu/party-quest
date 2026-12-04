extends GdUnitTestSuite

const ClientLoader := preload("res://client/client_loader.gd")
const Units := preload("res://tests/units.gd")
const ItemShield := preload("res://shared/data/items/item_shield.gd")
const WorldRenderer := preload("res://client/world_renderer.gd")
const WorldView := preload("res://client/world_view.gd")
const RoomShape := preload("res://shared/room_shape.gd")


func test_a_floor_is_the_same_for_the_same_graphics_seed() -> void:
	var cells := Vector2i(20, 12)
	var weights: Array[float] = [1.0, 1.0, 1.0, 1.0]
	var floor_a := WorldRenderer.floor_density(42, cells, weights)
	assert_int(floor_a.size()).is_equal(cells.x * cells.y)
	assert_array(WorldRenderer.floor_density(42, cells, weights)).is_equal(floor_a)
	assert_array(WorldRenderer.floor_density(43, cells, weights)).is_not_equal(floor_a)


func test_floor_tiles_are_grouped_by_their_density_level() -> void:
	var tile_set := _tile_set_with_density_levels(
			{ Vector2i(0, 0): 2, Vector2i(1, 0): 0, Vector2i(2, 0): 2 })
	var grouped := WorldRenderer.tiles_by_density(tile_set)
	assert_int(grouped.size()).is_equal(3)
	assert_array(grouped[0]).is_equal([Vector2i(1, 0)])
	assert_array(grouped[1]).is_empty()
	assert_array(grouped[2]).contains_exactly_in_any_order([Vector2i(0, 0), Vector2i(2, 0)])


func test_a_charge_cue_grows_to_the_charge_length_then_holds_until_the_charge() -> void:
	var charge := Units.CHARGER.charge()
	var lock_sec := GameTime.seconds(GameTime.ticks(charge.aim_lock_sec))
	var grow_sec := lock_sec - WorldRenderer.CHARGE_CUE_HOLD_SEC
	var d := WorldView.Unit.new()
	d.unit_type = Units.charger_type
	assert_float(WorldRenderer.charge_cue_length(d)).is_zero()
	d.charge_windup_ticks_left = lock_sec * GameTime.TICK_RATE
	assert_float(WorldRenderer.charge_cue_length(d)).is_zero()
	d.charge_windup_ticks_left = (lock_sec - grow_sec / 2) * GameTime.TICK_RATE
	assert_float(WorldRenderer.charge_cue_length(d)).is_equal_approx(charge.length / 2, 0.001)
	d.charge_windup_ticks_left = WorldRenderer.CHARGE_CUE_HOLD_SEC * GameTime.TICK_RATE
	assert_float(WorldRenderer.charge_cue_length(d)).is_equal_approx(charge.length, 0.001)
	d.charge_windup_ticks_left = 1
	assert_float(WorldRenderer.charge_cue_length(d)).is_equal_approx(charge.length, 0.001)


func test_a_charge_cue_stops_at_the_floors_edge() -> void:
	var charge := Units.CHARGER.charge()
	var d := WorldView.Unit.new()
	d.unit_type = Units.charger_type
	d.facing = Vector2.RIGHT
	d.charge_windup_ticks_left = 1
	var floor_area := RoomShape.floor_area()
	d.pos = Vector2(floor_area.end.x - charge.length / 2, floor_area.get_center().y)
	var strip := WorldRenderer.charge_cue_strip(d)
	assert_int(strip.size()).is_equal(1)
	assert_float(_east_reach(strip[0])).is_equal_approx(floor_area.end.x, 0.001)


func test_a_charge_cue_away_from_walls_is_its_whole_length() -> void:
	var charge := Units.CHARGER.charge()
	var d := WorldView.Unit.new()
	d.unit_type = Units.charger_type
	d.facing = Vector2.RIGHT
	d.charge_windup_ticks_left = 1
	d.pos = RoomShape.floor_area().get_center()
	assert_float(_east_reach(WorldRenderer.charge_cue_strip(d)[0])).is_equal_approx(
			d.pos.x + Units.CHARGER.hurtbox_radius + charge.length, 0.001)


## How far east [param points] reach.
func _east_reach(points: PackedVector2Array) -> float:
	var out := -INF
	for point in points:
		out = maxf(out, point.x)
	return out


func test_a_shield_facing_east_lies_inside_the_circle_against_its_east_tangent() -> void:
	var r := ClientLoader.player_radius
	var corners := WorldRenderer.shield_corners(Vector2.RIGHT, _shield_look(3.0, 10.0))
	_assert_corners(corners, [
		Vector2(r - 3, -5), Vector2(r, -5), Vector2(r, 5), Vector2(r - 3, 5),
	])


func test_a_shield_turns_with_its_holders_facing() -> void:
	var r := ClientLoader.player_radius
	var corners := WorldRenderer.shield_corners(Vector2.DOWN, _shield_look(3.0, 10.0))
	_assert_corners(corners, [
		Vector2(5, r - 3), Vector2(5, r), Vector2(-5, r), Vector2(-5, r - 3),
	])


func test_a_live_unit_is_visible_and_a_slain_unit_blinks() -> void:
	var u := WorldView.Unit.new()
	assert_bool(WorldRenderer.unit_visible(u)).is_true()
	u.fade_ticks_left = ClientLoader.slain_fade_ticks
	assert_bool(WorldRenderer.unit_visible(u)).is_true()
	u.fade_ticks_left = ClientLoader.slain_fade_ticks - GameTime.ticks(
			WorldRenderer.SLAIN_BLINK_SEC)
	assert_bool(WorldRenderer.unit_visible(u)).is_false()
	u.fade_ticks_left = ClientLoader.slain_fade_ticks - GameTime.ticks(
			WorldRenderer.SLAIN_BLINK_SEC * 2.0)
	assert_bool(WorldRenderer.unit_visible(u)).is_true()


func test_circle_texture_is_cached_and_symmetric() -> void:
	var tex := WorldRenderer.circle_texture(8.0)
	assert_object(WorldRenderer.circle_texture(8.0)).is_same(tex)
	assert_vector(tex.get_size()).is_equal(Vector2(16, 16))
	var img := tex.get_image()
	assert_float(img.get_pixel(8, 8).a).is_equal(1.0)
	assert_float(img.get_pixel(0, 0).a).is_equal(0.0)
	_assert_point_symmetric(img)


func _assert_point_symmetric(img: Image) -> void:
	var w := img.get_width()
	var h := img.get_height()
	for y in h:
		for x in w:
			assert_float(img.get_pixel(x, y).a).override_failure_message(
					"pixel (%d, %d) differs from its opposite" % [x, y]) \
					.is_equal(img.get_pixel(w - 1 - x, h - 1 - y).a)


func _shield_look(thickness: float, length: float) -> ClientLoader.ShieldLook:
	var shield := ItemShield.new()
	shield.thickness_px = thickness
	shield.length_px = length
	return ClientLoader.ShieldLook.new(shield)


func _assert_corners(corners: PackedVector2Array, expected: Array[Vector2]) -> void:
	assert_int(corners.size()).is_equal(expected.size())
	for i in expected.size():
		assert_vector(corners[i]).override_failure_message(
				"corner %d: %s, not %s" % [i, corners[i], expected[i]]) \
				.is_equal_approx(expected[i], Vector2.ONE * 0.001)


## A tile set of one row of tiles, each atlas coordinate's tile with the
## density level [param levels] gives it.
func _tile_set_with_density_levels(levels: Dictionary) -> TileSet:
	var tile_set := TileSet.new()
	tile_set.add_custom_data_layer()
	tile_set.set_custom_data_layer_name(0, WorldRenderer.DENSITY_LEVEL_DATA)
	tile_set.set_custom_data_layer_type(0, TYPE_INT)
	var source := TileSetAtlasSource.new()
	source.texture = PlaceholderTexture2D.new()
	(source.texture as PlaceholderTexture2D).size = Vector2(
			tile_set.tile_size * Vector2i(levels.size(), 1))
	tile_set.add_source(source)
	for coords: Vector2i in levels:
		source.create_tile(coords)
		source.get_tile_data(coords, 0).set_custom_data(
				WorldRenderer.DENSITY_LEVEL_DATA, levels[coords])
	return tile_set
