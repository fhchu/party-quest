extends RefCounted
## Reads the game's data in shared/ and hands the sim plain values: the only
## sim script that touches shared/. Durations become ticks and speeds px per
## tick here, so nothing else converts. Each WorldData copies what it needs
## when it's made.

const Balance := preload("res://shared/data/balance.gd")
const ItemSword := preload("res://shared/data/items/item_sword.gd")
const ItemShield := preload("res://shared/data/items/item_shield.gd")
const UnitType := preload("res://shared/data/unit_type.gd")
const Units := preload("res://shared/data/units.gd")
const AttackFire := preload("res://shared/data/attacks/attack_fire.gd")
const AttackCharge := preload("res://shared/data/attacks/attack_charge.gd")
const Push := preload("res://shared/data/push.gd")
const SwingShape := preload("res://shared/swing_shape.gd")
const EquipItem := preload("res://shared/data/items/equip_item.gd")
const Room := preload("res://shared/data/room.gd")
const RunSetup := preload("res://shared/data/run_setup.gd")
const Levels := preload("res://shared/data/levels.gd")
const Passage := preload("res://shared/data/passage.gd")
const Condition := preload("res://shared/data/condition.gd")
const RoomShape := preload("res://shared/room_shape.gd")
const Player := preload("res://sim/player.gd")
const Unit := preload("res://sim/unit.gd")
const Action := preload("res://sim/action.gd")
const ActionSwing := preload("res://sim/action_swing.gd")
const ActionGuard := preload("res://sim/action_guard.gd")
const Fire := preload("res://sim/fire.gd")
const Charge := preload("res://sim/charge.gd")
const AttackChoice := preload("res://sim/attack_choice.gd")
const Goal := preload("res://sim/goal.gd")
const RoomPlan := preload("res://sim/room_plan.gd")
const RunPlan := preload("res://sim/run_plan.gd")
const WallPlan := preload("res://sim/wall_plan.gd")

const BALANCE: Balance = preload("res://shared/data/balance.tres")
const UNITS: Units = preload("res://shared/data/units.tres")
const TOWN: RunSetup = preload("res://shared/data/runs/town.tres")
const LEVELS: Levels = preload("res://shared/data/levels.tres")
## The sim's goal type for each of the data's condition types.
const GOAL_TYPES: Dictionary[Condition.Type, Goal.Type] = {
	Condition.Type.DEFEAT_ALL: Goal.Type.DEFEAT_ALL,
	Condition.Type.PARTY_DOWNED: Goal.Type.PARTY_DOWNED,
	Condition.Type.TIME_UP: Goal.Type.TIME_UP,
	Condition.Type.CLEAR_ROOM: Goal.Type.CLEAR_ROOM,
	Condition.Type.ENTERED: Goal.Type.ENTERED,
	Condition.Type.LEVEL_SELECTED: Goal.Type.LEVEL_SELECTED,
}
## The sim's action for each thing an item can do.
const ACTIONS: Dictionary[EquipItem.Action, GDScript] = {
	EquipItem.Action.SWING: ActionSwing,
	EquipItem.Action.GUARD: ActionGuard,
}
## The sim's rule for each of a unit type's attack choices.
const ATTACK_RULES: Dictionary[UnitType.AttackChoice, AttackChoice.Rule] = {
	UnitType.AttackChoice.WEIGHTED_VALID: AttackChoice.Rule.WEIGHTED_VALID,
	UnitType.AttackChoice.WEIGHTED_RANDOM: AttackChoice.Rule.WEIGHTED_RANDOM,
	UnitType.AttackChoice.CYCLE: AttackChoice.Rule.CYCLE,
}
## The sim's walk style for each of a unit type's.
const WALK_STYLES: Dictionary[UnitType.WalkStyle, Unit.WalkStyle] = {
	UnitType.WalkStyle.STRAIGHT: Unit.WalkStyle.STRAIGHT,
	UnitType.WalkStyle.ALIGN: Unit.WalkStyle.ALIGN,
}

## The levels runs start from: [constant LEVELS], or a test's own, which it
## puts back after.
static var levels := LEVELS

## The four walls by side, made once.
static var _walls: Dictionary[Direction.Cardinal, WallPlan] = _make_walls()
## Shared round hurtboxes by radius, in px: nothing changes a hurtbox.
static var _circles: Dictionary[float, CircleShape2D] = {}

# What WorldData copies.
## The arena, from its top-left corner, in px.
static var arena: Rect2 = BALANCE.arena()
## The side of one square tile, in px.
static var tile_size: float = BALANCE.tile_size
static var player_hurtbox: Shape2D = _circle(BALANCE.player_radius)
static var player_max_health: int = BALANCE.player_max_health
## [member Player.walk_speed] as px a tick.
static var walk_step := Player.walk_speed * GameTime.TICK_SEC
static var invulnerable_duration_ticks := GameTime.ticks(Player.invulnerable_sec)
## Inside the walls, in px.
static var floor_area := RoomShape.floor_area()
## The four walls every room has.
static var walls: Array[WallPlan] = _walls.values()
## How long a run's result shows over its frozen world.
static var result_ticks := GameTime.ticks(BALANCE.result_sec)
## How far a swing pushes what it hits, in px, and over how many ticks.
static var knockback_px := Push.px(Push.DEFAULT_SPEED, Push.DEFAULT_SEC)
static var knockback_ticks := GameTime.ticks(Push.DEFAULT_SEC)
## How long a slain unit fades out visually.
static var slain_fade_ticks := GameTime.ticks(BALANCE.slain_fade_sec)


## Town: walking through its door wins it, which the lobby treats as
## starting the run (see "Tech debt" in the wiki).
static func town() -> RunPlan:
	return _run_plan_of(TOWN)


## Level [param level]'s run, from 0.
static func run_of(level: int) -> RunPlan:
	return _run_plan_of(levels.runs[level])


static func level_count() -> int:
	return levels.runs.size()


## A run starting in [param start], its rooms joined by [param passages],
## ending on [param win] or [param lose]. Its plans are its own: nothing
## else holds them, so they're freed with it.
static func run_plan(start: Room, passages: Array[Passage] = [],
		win: Array[Condition] = [], lose: Array[Condition] = []) -> RunPlan:
	var out := RunPlan.new()
	var plans: Dictionary[Room, RoomPlan] = {}
	out.start = _room_plan(start, out, plans)
	for passage in passages:
		var from := _room_plan(passage.from, out, plans)
		if passage.opens_level_select:
			from.doors.append(_door(passage.side, RoomPlan.DoorPlan.LEVEL_SELECT))
		else:
			join(out, from, passage.side, _room_plan(passage.to, out, plans))
	for condition in win:
		out.win.append(_goal(condition, out, plans))
	for condition in lose:
		out.lose.append(_goal(condition, out, plans))
	return out


## A door in [param from]'s [param side] wall into [param to], and one
## back in the opposite wall. Each room joins [param run]'s rooms if it
## isn't one yet.
static func join(run: RunPlan, from: RoomPlan, side: Direction.Cardinal, to: RoomPlan) -> void:
	for room: RoomPlan in [from, to]:
		if room not in run.rooms:
			run.rooms.append(room)
	from.doors.append(_door(side, run.rooms.find(to)))
	to.doors.append(_door(Direction.opposite(side), run.rooms.find(from)))


## A new unit of unit type number [param type_number] with that unit type's
## attributes, at the origin.
static func new_unit(type_number: int) -> Unit:
	var unit_type := UNITS.types[type_number]
	var d := Unit.new()
	d.unit_type = type_number
	# Shared by every unit of the unit type: nothing changes a hurtbox.
	d.collider = _circle(unit_type.hurtbox_radius)
	d.damageable = unit_type.health > 0
	d.health = unit_type.health
	d.pushed_by_swings = unit_type.pushed_by_swings
	d.contact_damage = unit_type.contact_damage
	d.contact_push_px = Push.px(unit_type.contact_push_speed, unit_type.contact_push_sec)
	d.contact_push_ticks = GameTime.ticks(unit_type.contact_push_sec)
	d.attack_interval_ticks = GameTime.ticks(unit_type.attack_interval_sec)
	d.attack_ticks_left = GameTime.ticks(unit_type.first_attack_delay_sec)
	var charge := unit_type.charge()
	if charge:
		d.charge = _charge(charge)
	for attack in unit_type.attacks:
		# A unit type has one charge; anything else is a shot.
		if attack == charge:
			d.attacks.append(d.charge)
		else:
			d.attacks.append(_fire(attack))
		d.weights.append(attack.weight)
	d.attack_rule = ATTACK_RULES[unit_type.attack_choice]
	d.turn_step = unit_type.turn_rate() * GameTime.TICK_SEC
	d.walk_step = unit_type.walk_speed * GameTime.TICK_SEC
	d.walk_style = WALK_STYLES[unit_type.walk_style]
	return d


## What using [param item] does; null for no item.
static func new_action(item: EquipItem) -> Action:
	if not item:
		return null
	var out: Action = ACTIONS[item.action].new()
	# data_test.gd checks that every item that swings is a sword and every
	# item that guards is a shield.
	var swing := out as ActionSwing
	if swing:
		_fill_swing(swing, item as ItemSword)
	var guard := out as ActionGuard
	if guard:
		var shield := item as ItemShield
		guard.thickness_px = shield.thickness_px
		guard.length_px = shield.length_px
	return out


static func _fill_swing(swing: ActionSwing, sword: ItemSword) -> void:
	swing.active_ticks = GameTime.ticks(sword.swing_active_sec)
	swing.offset = sword.swing_offset
	swing.pieces = _swing_pieces(sword.swing_radius, sword.swing_arc(), sword.swing_slices)
	swing.turns = _swing_turns(sword.swing_arc(), sword.swing_slices, swing.active_ticks)


## One active slice of a swing [param radius] long and [param arc] wide in
## [param slices], pointing along +x, as convex pieces.
static func _swing_pieces(radius: float, arc: float, slices: int) -> Array[ConvexPolygonShape2D]:
	var out: Array[ConvexPolygonShape2D] = []
	for points in SwingShape.pieces(radius, arc / slices):
		var piece := ConvexPolygonShape2D.new()
		piece.points = points
		out.append(piece)
	return out


## How far the active slice is turned from the facing on each tick of a
## swing [param ticks] long, from its first.
static func _swing_turns(arc: float, slices: int, ticks: int) -> PackedFloat32Array:
	var out := PackedFloat32Array()
	for elapsed in ticks:
		out.append(SwingShape.slice_turn(arc, slices, elapsed, ticks))
	return out


static func _run_plan_of(setup: RunSetup) -> RunPlan:
	var out := run_plan(setup.start, setup.passages, setup.win, setup.lose)
	out.rng_seed = setup.rng_seed
	out.win_gold = setup.win_gold
	return out


## [param room]'s plan in [param run], made once per run: [param plans]
## holds the ones made so far.
static func _room_plan(room: Room, run: RunPlan, plans: Dictionary[Room, RoomPlan]) -> RoomPlan:
	if plans.has(room):
		return plans[room]
	var out := RoomPlan.new()
	plans[room] = out
	run.rooms.append(out)
	out.spawn = room.spawn
	out.spawn_facing = room.spawn_facing
	for unit in room.units:
		var spot := RoomPlan.Spot.new()
		spot.unit_type = UNITS.index_of(unit.unit_type)
		spot.offset = unit.offset
		spot.on_hit = unit.on_hit
		out.spots.append(spot)
	for condition in room.clear_when:
		out.clear_goals.append(_goal(condition, run, plans))
	return out


static func _goal(condition: Condition, run: RunPlan, plans: Dictionary[Room, RoomPlan]) -> Goal:
	var out := Goal.new()
	out.type = GOAL_TYPES[condition.type]
	if condition.unit_type:
		out.unit_type = UNITS.index_of(condition.unit_type)
	out.ticks = GameTime.ticks(condition.sec)
	if condition.room:
		out.room = _room_plan(condition.room, run, plans)
	return out


## A door in [param side]'s wall leading to room [param to] of its run.
static func _door(side: Direction.Cardinal, to: int) -> RoomPlan.DoorPlan:
	var out := RoomPlan.DoorPlan.new()
	out.wall = _walls[side]
	out.leads_to = to
	out.arrive_by = _walls[Direction.opposite(side)]
	return out


static func _make_walls() -> Dictionary[Direction.Cardinal, WallPlan]:
	var out: Dictionary[Direction.Cardinal, WallPlan] = {}
	for side: Direction.Cardinal in Direction.Cardinal.values():
		var wall := WallPlan.new()
		wall.inward = Direction.opposite(side)
		wall.gap = RoomShape.door(side)
		wall.pieces_beside_gap = RoomShape.wall(side, true)
		var sides: Array[Direction.Cardinal] = [side]
		wall.door_bit = RoomShape.door_bits(sides)
		out[side] = wall
	return out


static func _circle(radius: float) -> CircleShape2D:
	if not _circles.has(radius):
		var circle := CircleShape2D.new()
		circle.radius = radius
		_circles[radius] = circle
	return _circles[radius]


static func _fire(attack: AttackFire) -> Fire:
	var fire := Fire.new()
	fire.aim_lock_ticks = GameTime.ticks(attack.aim_lock_sec)
	fire.radius = attack.projectile_radius
	fire.step = attack.projectile_speed * GameTime.TICK_SEC
	fire.damage = attack.projectile_damage
	fire.push_px = Push.px(attack.push_speed, attack.push_sec)
	fire.push_ticks = GameTime.ticks(attack.push_sec)
	fire.cardinal_only = attack.directions == AttackFire.Directions.CARDINAL
	return fire


static func _charge(attack: AttackCharge) -> Charge:
	var charge := Charge.new()
	charge.aim_lock_ticks = GameTime.ticks(attack.aim_lock_sec)
	charge.step = attack.speed * GameTime.TICK_SEC
	charge.length = attack.length
	var brake_ticks := GameTime.ticks(attack.brake_sec)
	charge.brake_end_step = attack.brake_end_speed * GameTime.TICK_SEC
	if brake_ticks > 0:
		charge.brake_slowdown = (charge.step - charge.brake_end_step) / brake_ticks
		# What a steady slowdown from step to brake_end_step covers.
		charge.brake_px = (charge.step + charge.brake_end_step) / 2 * brake_ticks
	charge.cooldown_ticks = GameTime.ticks(attack.cooldown_sec)
	charge.cooldown_walk_step = attack.cooldown_walk_speed * GameTime.TICK_SEC
	return charge
