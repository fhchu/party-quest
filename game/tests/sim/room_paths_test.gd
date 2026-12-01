extends GdUnitTestSuite
## A room's grid finds the next point on a way around circles in the way.

const RoomPaths := preload("res://sim/room_paths.gd")

const CELL := 16.0
## Ten cells by six.
const FLOOR := Rect2(32, 32, CELL * 10, CELL * 6)

var paths := RoomPaths.new(FLOOR, CELL)


func _blocker(center: Vector2, radius: float) -> RoomPaths.Blocker:
	var out := RoomPaths.Blocker.new()
	out.center = center
	out.radius = radius
	return out


## The center of cell ([param x], [param y]).
func _cell(x: int, y: int) -> Vector2:
	return FLOOR.position + (Vector2(x, y) + Vector2.ONE * 0.5) * CELL


func test_with_nothing_in_the_way_it_steps_toward_the_goal() -> void:
	var next := paths.next_point(_cell(1, 2), _cell(8, 2), [])
	assert_vector(next).is_equal(_cell(2, 2))


func test_it_steps_around_a_circle_in_the_way() -> void:
	var blockers: Array[RoomPaths.Blocker] = [_blocker(_cell(2, 2), CELL)]
	var next := paths.next_point(_cell(1, 2), _cell(8, 2), blockers)
	assert_float(next.distance_to(_cell(2, 2))).is_greater_equal(CELL)
	# One CELL 16 diagonal: 16 * sqrt(2).
	assert_float(next.distance_to(_cell(1, 2))).is_less_equal(22.628)


func test_with_no_way_through_it_heads_straight_for_the_goal() -> void:
	# A wall of circles across the whole floor.
	var blockers := _wall_of_circles_down_column(5)
	var goal := _cell(8, 2)
	assert_vector(paths.next_point(_cell(1, 2), goal, blockers)).is_equal(goal)


func test_blockers_are_forgotten_after_each_query() -> void:
	var blockers: Array[RoomPaths.Blocker] = [_blocker(_cell(2, 2), CELL)]
	paths.next_point(_cell(1, 2), _cell(8, 2), blockers)
	assert_vector(paths.next_point(_cell(1, 2), _cell(8, 2), [])).is_equal(_cell(2, 2))


func test_repeated_queries_with_overlapping_blockers_leave_no_cells_solid() -> void:
	var overlapping: Array[RoomPaths.Blocker] = [
		_blocker(_cell(2, 2), CELL),
		_blocker(_cell(2, 2), CELL * 1.5),
		_blocker(_cell(3, 2), CELL),
	]
	var around := paths.next_point(_cell(1, 2), _cell(8, 2), overlapping)
	assert_float(around.distance_to(_cell(2, 2))).is_greater_equal(CELL)
	var single: Array[RoomPaths.Blocker] = [_blocker(_cell(5, 2), CELL)]
	assert_vector(paths.next_point(_cell(1, 2), _cell(8, 2), single)).is_equal(_cell(2, 2))
	assert_vector(paths.next_point(_cell(1, 2), _cell(8, 2), [])).is_equal(_cell(2, 2))


## A circle in each of the floor's six cells down column [param x].
func _wall_of_circles_down_column(x: int) -> Array[RoomPaths.Blocker]:
	var out: Array[RoomPaths.Blocker] = []
	for y in 6:
		out.append(_blocker(_cell(x, y), CELL / 2))
	return out
