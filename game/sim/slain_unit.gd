extends "res://sim/actor.gd"
## A slain unit's visual remains: out of combat and steering, moving only with
## any remaining knockback while it fades out.

const SlainUnit := preload("res://sim/slain_unit.gd")
const Unit := preload("res://sim/unit.gd")

## Unique within its world, kept from the unit it came from so clients blend
## across the death tick.
var id := 0
## Its number in shared/data/units.tres.
var unit_type := 0
var facing := Vector2.DOWN
## Ticks left until it disappears.
var fade_ticks_left := 0


## Visual remains of [param unit], fading over [param fade_ticks].
static func from_unit(unit: Unit, fade_ticks: int) -> SlainUnit:
	var out := SlainUnit.new()
	out.id = unit.id
	out.unit_type = unit.unit_type
	out.pos = unit.pos
	out.facing = unit.facing
	out.collider = unit.collider
	out.knockback.step = unit.knockback.step
	out.knockback.ticks = unit.knockback.ticks
	out.fade_ticks_left = fade_ticks
	return out


## One tick: counts down any push and its fade. Returns whether its fade has
## ended.
func step() -> bool:
	if is_pushed():
		_count_down_push()
	fade_ticks_left -= 1
	return fade_ticks_left <= 0


## Turned with its facing, matching [method Unit.collider_transform].
func collider_transform() -> Transform2D:
	return Transform2D(facing.angle(), pos)
