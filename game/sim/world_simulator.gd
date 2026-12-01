extends RefCounted
## Builds worlds and turns a world and its players' input into the next tick:
## units think and move, players move and use their items, what they hit
## with and shots land, and contact hurts. Also adds, removes and steers
## players, moves the party from room to room, opens doors, shows results
## and hands out IDs.

const WorldState := preload("res://sim/world_state.gd")
const Body := preload("res://sim/body.gd")
const Actor := preload("res://sim/actor.gd")
const Player := preload("res://sim/player.gd")
const Action := preload("res://sim/action.gd")
const HitArea := preload("res://sim/hit_area.gd")
const Unit := preload("res://sim/unit.gd")
const SlainUnit := preload("res://sim/slain_unit.gd")
const Charge := preload("res://sim/charge.gd")
const Projectile := preload("res://sim/projectile.gd")
const PartySquare := preload("res://sim/party_square.gd")
const RoomPlan := preload("res://sim/room_plan.gd")
const RunPlan := preload("res://sim/run_plan.gd")
const Goal := preload("res://sim/goal.gd")
const RoomState := preload("res://sim/room_state.gd")
const WorldLoader := preload("res://sim/world_loader.gd")
const EquipItem := preload("res://shared/data/items/equip_item.gd")


## A check for [param goal]: it is passed the world and returns whether the
## goal is met. A TIME_UP goal also limits [param world]'s time.
static func goal_check(goal: Goal, world: WorldState) -> Callable:
	var check := Callable()
	match goal.type:
		Goal.Type.DEFEAT_ALL:
			if goal.unit_type == Goal.EVERY_UNIT:
				check = func(w: WorldState) -> bool: return w.units.is_empty()
			else:
				var unit_type := goal.unit_type
				check = func(w: WorldState) -> bool:
					return w.units.all(func(d: Unit) -> bool: return d.unit_type != unit_type)
		Goal.Type.PARTY_DOWNED:
			check = func(w: WorldState) -> bool: return w.players_alive() == 0
		Goal.Type.CLEAR_ROOM:
			var to_clear: RoomPlan = goal.room
			check = func(w: WorldState) -> bool: return w.is_room_cleared(to_clear)
		Goal.Type.TIME_UP:
			world.time_up_tick = world.tick + goal.ticks
			check = func(w: WorldState) -> bool: return w.is_time_up()
		Goal.Type.ENTERED:
			# Only the current room's clear checks run.
			check = func(_w: WorldState) -> bool: return true
		Goal.Type.LEVEL_SELECTED:
			check = func(w: WorldState) -> bool: return w.selected_level != WorldState.NO_LEVEL
	return check


## Town, replacing [param previous] if any.
static func town(previous: WorldState = null) -> WorldState:
	return start(WorldLoader.town(), previous)


## Level [param level]'s run, from 0, replacing [param previous], its random
## choices seeded.
static func run(previous: WorldState, level: int) -> WorldState:
	var plan := WorldLoader.run_of(level)
	var out := start(plan, previous)
	out.rng.seed = run_seed(plan.rng_seed)
	return out


## How many levels [method run] can start; it hides the loader from the
## lobby, like [method run].
static func level_count() -> int:
	return WorldLoader.level_count()


## [param rng_seed] if it's set, else a new random seed.
static func run_seed(rng_seed: int) -> int:
	return rng_seed if rng_seed >= 0 else randi()


## Plays [param plan]; with none, an empty room with no doors that never ends.
## [param previous] is the world this one replaces: its tick carries over.
static func start(plan: RunPlan = null, previous: WorldState = null) -> WorldState:
	var world := WorldState.new()
	if previous:
		# Clients drop snapshots whose tick goes backwards.
		world.tick = previous.tick
		world.layout_number = previous.layout_number + 1
	world.run_plan = plan
	if plan and plan.start:
		_build_room(world, plan.start)
		world.spawn = plan.start.spawn
		world.spawn_facing = plan.start.spawn_facing
	_place_walls(world)
	if not plan:
		return world
	# After the tick carries over: a time limit counts from it.
	for goal in plan.win:
		world.win_checks.append(goal_check(goal, world))
	for goal in plan.lose:
		world.lose_checks.append(goal_check(goal, world))
	return world


## Moves the party into [param next]: as they left it if they've been
## there, else as its data lays it out. Shots in flight, fading slain units
## and what players hit with are gone, and every player arrives in a neutral
## stance (see [method Player.reset_stance]).
static func enter_room(world: WorldState, next: RoomPlan) -> void:
	if world.rooms.has(next):
		world.room = world.rooms[next]
	else:
		_build_room(world, next)
	world.projectiles.clear()
	world.slain.clear()
	world.hit_areas.clear()
	for p: Player in world.players.values():
		p.reset_stance()
	world.layout_number += 1
	_place_walls(world)


## Opens or shuts the current room's doors, with no heal: town's door opens
## only while everyone is ready.
static func set_room_cleared(world: WorldState, cleared: bool) -> void:
	if world.room.cleared == cleared:
		return
	world.room.cleared = cleared
	_place_walls(world)


static func _place_walls(world: WorldState) -> void:
	var data := WorldState.data
	world.walls.place(world.room, data.walls, data.floor_area, data.arena, _player_size())


## Freezes it with its outcome showing, until its time runs out
## [member WorldData.result_ticks] from now. A frozen world's tick still counts.
static func show_result(world: WorldState) -> void:
	world.frozen = true
	world.time_up_tick = world.tick + WorldState.data.result_ticks


## A new ID, unique within this world.
static func new_id(world: WorldState) -> int:
	world.last_id += 1
	return world.last_id


## Makes [param next] the current room, with its units placed.
static func _build_room(world: WorldState, next: RoomPlan) -> void:
	world.room = RoomState.new(WorldState.data.floor_area, WorldState.data.tile_size)
	world.rooms[next] = world.room
	world.room.doors = next.doors
	for goal in next.clear_goals:
		world.room.clear_checks.append(goal_check(goal, world))
	world.room.cleared = world.room.clear_checks.is_empty()
	for spot in next.spots:
		_add_unit(world, spot.unit_type, spot.offset, spot.on_hit)


## A unit of [param unit_type] at [param offset] from the arena's center, with
## that unit type's attributes and [param on_hit] passed on.
static func _add_unit(world: WorldState, unit_type: int, offset: Vector2, on_hit: String) -> Unit:
	var d := WorldLoader.new_unit(unit_type)
	d.id = new_id(world)
	d.on_hit = on_hit
	d.pos = WorldState.data.arena.get_center() + offset
	d.personal_space = WorldState.data.personal_space
	world.units.append(d)
	return d


## Advances [param world] one tick.
static func step(world: WorldState) -> void:
	world.tick += 1
	world.swing_contacts.clear()
	_step_slain(world)
	if world.frozen:
		return
	# Each offset is read before the step counts its push down, and applied
	# after, so a unit's turn that swings a corner into a wall is caught too.
	# Every unit steps before any moves, so each sees the others where they
	# were at the start of the tick, whatever their order.
	var living: Array[Player] = []
	if not world.units.is_empty():
		living = _living_players(world)
	var offsets: Array[Vector2] = []
	var pushed: Array[bool] = []
	var firing: Array[bool] = []
	for d in world.units:
		offsets.append(d.offset_this_tick())
		pushed.append(d.is_pushed())
		var target := _nearest_living_player(living, d.pos)
		firing.append(d.step(target, world.units, world.room.paths, world.rng))
	for i in world.units.size():
		var d := world.units[i]
		if world.walls.move(d, offsets[i], pushed[i]) and d.state == Unit.State.CHARGING:
			d.end_charge()
		if firing[i]:
			_fire(world, d)
	for p: Player in world.players.values():
		var offset := p.offset_this_tick()
		var player_pushed := p.is_pushed()
		var started := p.step()
		world.walls.move(p, offset, player_pushed)
		if started:
			world.hit_areas.append(started)
	_resolve_hit_areas(world)
	_step_projectiles(world)
	var surviving: Array[Unit] = []
	for d in world.units:
		if d.is_destroyed():
			if WorldState.data.slain_fade_ticks > 0:
				world.slain.append(SlainUnit.from_unit(d, WorldState.data.slain_fade_ticks))
		else:
			surviving.append(d)
	world.units = surviving
	_contact_damage(world)
	_check_cleared(world)
	_check_doorways(world)
	_check_outcome(world)


## Advances fading slain units: applies any remaining knockback against the
## walls and drops each once its fade ends.
static func _step_slain(world: WorldState) -> void:
	var fading: Array[SlainUnit] = []
	for s in world.slain:
		var offset := s.offset_this_tick()
		var pushed := s.is_pushed()
		var ended := s.step()
		if pushed:
			world.walls.move(s, offset, true)
		if not ended:
			fading.append(s)
	world.slain = fading


## Drops every hit area its action has ended, or whose action or holder is
## gone. Each other one hits every unit it touches that it hasn't hit yet
## (see [method Unit.receive_hit]), and lists it in
## [member WorldState.swing_contacts].
static func _resolve_hit_areas(world: WorldState) -> void:
	world.hit_areas = world.hit_areas.filter(_is_hitting)
	for area in world.hit_areas:
		var p: Player = area.holder.get_ref()
		var facing := Direction.to_vector(p.facing)
		var at := Transform2D(facing.angle(), p.pos) * area.local
		for d in world.units:
			if d.is_destroyed() or d.id in area.struck_ids:
				continue
			var touched := func(piece: ConvexPolygonShape2D) -> bool: return d.touches(piece, at)
			if not area.pieces.any(touched):
				continue
			area.struck_ids.append(d.id)
			var contact := WorldState.SwingContact.new()
			contact.attacker_id = p.id
			contact.on_hit = d.on_hit
			world.swing_contacts.append(contact)
			d.receive_hit(WorldState.data.swing_damage, world.tick)
			if d.is_destroyed() and d.state == Unit.State.CHARGING:
				d.end_charge()
			if d.pushed_by_swings:
				var away := Body.direction_away(d.pos, p.pos, facing) * WorldState.data.knockback_px
				_push(world, d, away, WorldState.data.knockback_ticks)


static func _is_hitting(area: HitArea) -> bool:
	if not area.action:
		return false
	var action: Action = area.action.get_ref()
	return action and action.is_busy() and area.holder.get_ref()


## A shot from [param d] toward its locked aim.
static func _fire(world: WorldState, d: Unit) -> void:
	var s := Projectile.new()
	s.id = new_id(world)
	s.pos = d.pos
	s.step = d.shot_direction() * d.fire.step
	s.radius = d.fire.radius
	s.damage = d.fire.damage
	s.push_px = d.fire.push_px
	s.push_ticks = d.fire.push_ticks
	world.projectiles.append(s)


## Moves every shot. One touching a raised shield is gone, harmlessly. One
## touching a living player hurts them (unless they're invulnerable) and
## pushes them straight away from it; it's gone either way, as is one
## touching a wall. Shots pass through units and downed players.
static func _step_projectiles(world: WorldState) -> void:
	var flying: Array[Projectile] = []
	for s in world.projectiles:
		var at_wall := world.walls.move(s, s.offset_this_tick())
		if _touches_a_shield(world, s):
			continue
		var struck := _living_player_touching(world, s)
		if struck:
			if struck.lose_health(s.damage):
				var dir := Body.direction_away(struck.pos, s.pos, Vector2.RIGHT)
				_push(world, struck, dir * s.push_px, s.push_ticks)
		elif not at_wall:
			flying.append(s)
	world.projectiles = flying


static func _touches_a_shield(world: WorldState, body: Body) -> bool:
	return world.players.values().any(func(p: Player) -> bool: return _blocks(p, body))


## Whether something [param p]'s actions block with, such as a raised
## shield, touches [param body].
static func _blocks(p: Player, body: Body) -> bool:
	for action in p.slot_actions:
		var blocker: Body = action.blocker() if action else null
		if blocker and body.touches_body(blocker):
			return true
	return false


## Null if no living player touches [param s].
static func _living_player_touching(world: WorldState, s: Projectile) -> Player:
	for p: Player in world.players.values():
		if not p.is_downed() and s.touches_body(p):
			return p
	return null


## Each unit with contact damage hurts every player touching it who isn't
## invulnerable, and pushes them away (see [method Unit.contact_push_direction]).
## One touching a player's raised shield pushes them without hurting them.
## A charge touches each player once: after that, hurt, blocked or
## invulnerable, it passes through them.
static func _contact_damage(world: WorldState) -> void:
	for d in world.units:
		if d.contact_damage == 0:
			continue
		var charge: Charge = d.charge if d.state == Unit.State.CHARGING else null
		for p: Player in world.players.values():
			if not charge or p.id not in charge.struck_ids:
				_contact(world, d, p, charge)


## [param d]'s contact with [param p], if they touch: it hurts and pushes
## them, or only pushes if their shield blocks it. [param charge] is d's
## charge in progress, if any, which counts the touch.
static func _contact(world: WorldState, d: Unit, p: Player, charge: Charge) -> void:
	var blocked := _blocks(p, d)
	if not blocked and not d.touches_body(p):
		return
	if charge:
		charge.struck_ids.append(p.id)
	if blocked or p.lose_health(d.contact_damage):
		_push(world, p, d.contact_push_direction(p.pos) * d.contact_push_px,
				d.contact_push_ticks)


## Starts a push on [param actor]; a 0-tick push moves it at once.
static func _push(world: WorldState, actor: Actor, offset: Vector2, ticks: int) -> void:
	if actor.push(offset, ticks) and ticks == 0:
		world.walls.move(actor, offset, true)


## Every living player in [param world], ordered by ascending seat ID.
## Dropped players count.
static func _living_players(world: WorldState) -> Array[Player]:
	var ids := world.players.keys()
	ids.sort()
	var out: Array[Player] = []
	for id: int in ids:
		var p: Player = world.players[id]
		if not p.is_downed():
			out.append(p)
	return out


## The living player in [param living] nearest [param pos], by distance
## rounded down to [member WorldData.target_distance_step], ties going to
## the earlier entry (lower seat); null if [param living] is empty.
static func _nearest_living_player(living: Array[Player], pos: Vector2) -> Player:
	if living.is_empty():
		return null
	if living.size() == 1:
		return living[0]
	var nearest: Player = null
	var nearest_steps := 0
	for p in living:
		var steps := floori(pos.distance_to(p.pos) / WorldState.data.target_distance_step)
		if not nearest or steps < nearest_steps:
			nearest = p
			nearest_steps = steps
	return nearest


## Runs after this step's damage and before the outcome, so a clear that
## revives the party saves a run lost on the same step.
static func _check_cleared(world: WorldState) -> void:
	if world.room.cleared:
		return
	var met := func(check: Callable) -> bool: return check.call(world)
	if not world.room.clear_checks.any(met):
		return
	set_room_cleared(world, true)
	if WorldState.data.clear_heal:
		for p: Player in world.players.values():
			p.heal(WorldState.data.clear_heal_amount, WorldState.data.clear_heal_invulnerable)


## Wins are checked first, so a kill on the timer's last tick still wins.
static func _check_outcome(world: WorldState) -> void:
	var met := func(check: Callable) -> bool: return check.call(world)
	if world.win_checks.any(met):
		world.outcome = WorldState.Outcome.WON
	elif world.lose_checks.any(met):
		world.outcome = WorldState.Outcome.LOST


static func add_player(world: WorldState, id: int, connected := true) -> void:
	var p := Player.new()
	p.id = id
	# Its spot in the square the party would make now; the others stay where
	# they are. A new world's lobby places the whole party once it's in.
	var ids := world.players.keys()
	ids.append(id)
	p.pos = PartySquare.spots(ids, world.spawn, _player_size(), WorldState.data.floor_area)[id]
	p.facing = world.spawn_facing
	# Shared by every player: nothing changes a hurtbox.
	p.collider = WorldState.data.player_hurtbox
	p.max_health = WorldState.data.player_max_health
	p.health = WorldState.data.player_max_health
	p.walk_step = WorldState.data.walk_step
	p.invulnerable_duration_ticks = WorldState.data.invulnerable_duration_ticks
	p.connected = connected
	world.players[id] = p


static func remove_player(world: WorldState, id: int) -> void:
	world.players.erase(id)


## Gives player [param from] the ID [param to], which must be free. The
## character stays where it is.
static func renumber_player(world: WorldState, from: int, to: int) -> void:
	var p: Player = world.players.get(from)
	if p:
		world.players.erase(from)
		p.id = to
		world.players[to] = p


## A new connection starts with no move, nothing held and no press waiting.
static func set_connected(world: WorldState, id: int, connected: bool) -> void:
	var p: Player = world.players.get(id)
	if p:
		p.connected = connected
		p.reset_presses()


## Puts [param item] in player [param id]'s item slot [param slot]; null
## empties it. See [method Player.set_slot_action].
static func set_slot_item(world: WorldState, id: int, slot: int, item: EquipItem) -> void:
	var p: Player = world.players[id]
	p.set_slot_action(slot, WorldLoader.new_action(item))


## It stops moving and lets go of every input action until its next input.
static func stop_player(world: WorldState, id: int) -> void:
	var p: Player = world.players.get(id)
	if p:
		p.move = Vector2.ZERO
		p.release_input_actions()


## [param presses] counts each input action's presses since the last input;
## [param held_bits] has a bit per input action held. A frozen world ignores
## it, so presses made while the result shows are dropped.
static func set_input(world: WorldState, id: int, move: Vector2, presses: PackedByteArray,
		held_bits: int) -> void:
	var p: Player = world.players.get(id)
	if p and not world.frozen:
		p.set_input(move, presses, held_bits)


## The first living player whose center is past the face of an open door's
## wall brings the party through it, or opens the level select if the door
## does.
static func _check_doorways(world: WorldState) -> void:
	if not world.room.cleared:
		return
	for door in world.room.doors:
		var gap := door.wall.gap
		for p: Player in world.players.values():
			if not p.is_downed() and gap.has_point(p.pos):
				if door.opens_level_select():
					_open_level_select(world)
				else:
					_go_through(world, door)
				return


## Freezes [param world] with everyone where they are, for the lobby to show
## the level select over it. Everyone stops, so nobody walks on with the
## input they had when it opened once it shuts.
static func _open_level_select(world: WorldState) -> void:
	world.level_select_requested = true
	world.frozen = true
	for id: int in world.players:
		stop_player(world, id)


## Unfreezes [param world] with everyone where they were when the level
## select opened. [param level], from 0, is the level chosen, which meets a
## LEVEL_SELECTED goal on the next step; [constant WorldState.NO_LEVEL] when
## the party backed out.
static func close_level_select(world: WorldState, level: int) -> void:
	world.level_select_requested = false
	world.frozen = false
	world.selected_level = level


## Puts the whole party in its square at the world's spawn, facing the
## spawn's way.
static func place_party(world: WorldState) -> void:
	var spots := PartySquare.spots(
			world.players.keys(), world.spawn, _player_size(), WorldState.data.floor_area)
	for id: int in spots:
		world.players[id].pos = spots[id]
		world.players[id].facing = world.spawn_facing


## Moves the party into the room [param door] leads to, in its square just
## inside the door they arrive by (see [method PartySquare.inside_door]),
## facing away from it.
static func _go_through(world: WorldState, door: RoomPlan.DoorPlan) -> void:
	enter_room(world, world.run_plan.rooms[door.leads_to])
	var spots := PartySquare.inside_door(
			world.players.keys(), door, _player_size(), WorldState.data.floor_area)
	for id: int in spots:
		world.players[id].pos = spots[id]
		world.players[id].facing = door.arrive_by.inward


## How big a player is, in px.
static func _player_size() -> Vector2:
	return WorldState.data.player_hurtbox.get_rect().size
