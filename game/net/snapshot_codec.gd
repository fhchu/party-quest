extends RefCounted
## Packs snapshots small enough for one datagram, as few bytes as the values
## allow: Godot's own encoding wouldn't fit.
## [codeblock]
## tick u32, layout_number u8, room u8 (door_bits, ROOM_CLEARED),
## graphics_seed u16, run_ticks_left u16, player count u8, unit count u8,
## projectile count u8
## player: id u8, pos 2×u16 (POS_SCALE), facing u8 (FACING_STEP),
##         health u8, bits u8 (PLAYER_CONNECTED, PLAYER_INVULNERABLE),
##         slot count u8, slot ticks u8 × slot count
## unit:  id u16, pos 2×u16 (POS_SCALE), facing u8 (FACING_STEP),
##         unit_type u8, ticks_since_struck u8, charge_windup_ticks_left u8,
##         fade_ticks_left u8
## projectile: id u16, pos 2×u16 (POS_SCALE), radius u8 (RADIUS_SCALE)
## [/codeblock]
## tests/net/snapshot_codec_test.gd checks every value the game can produce
## fits its field.

const Frames := preload("res://net/frames.gd")
const Snapshot := preload("res://net/snapshot.gd")

# Sizes in bytes, field by field as above.
const HEADER_SIZE := 4 + 1 + 1 + 2 + 2 + 1 + 1 + 1
## A player up to its slot ticks.
const PLAYER_SIZE := 1 + 2 * 2 + 1 + 1 + 1 + 1
const SLOT_TICKS_SIZE := 1
const UNIT_SIZE := 2 + 2 * 2 + 1 + 1 + 1 + 1 + 1
const PROJECTILE_SIZE := 2 + 2 * 2 + 1

## Positions are sent in 1/POS_SCALE px, as unsigned 16-bit numbers: far
## finer than a pixel, for an arena up to 0xffff / POS_SCALE px across.
const POS_SCALE := 32.0
## A projectile's radius is sent in 1/RADIUS_SCALE px, up to 0xff /
## RADIUS_SCALE px.
const RADIUS_SCALE := 4.0
## Above the door bits.
const ROOM_CLEARED := 1 << Snapshot.DOOR_BIT_COUNT
const DOOR_BITS_MASK := ROOM_CLEARED - 1
const PLAYER_CONNECTED := 1
const PLAYER_INVULNERABLE := 2
## Facing is sent as a byte: steps of about 1.4 degrees.
const FACING_STEP := TAU / 0x100
## Godot's RPC header in front of a lone PackedByteArray argument, at most:
## flags u8, node ID u32 (u8 once cached), method ID u8.
const RPC_HEADER_MAX := 6
## The largest packed snapshot that still fits the datagram budget.
const MAX_SIZE := Frames.DATAGRAM_BUDGET - Frames.HEADER_MAX - RPC_HEADER_MAX


## Little-endian like Frames.
static func pack(snap: Snapshot) -> PackedByteArray:
	var out := StreamPeerBuffer.new()
	out.put_u32(snap.tick)
	# Clients only compare it with the last one, so wrapping is harmless.
	out.put_u8(snap.layout_number & 0xff)
	out.put_u8(snap.door_bits | (ROOM_CLEARED if snap.room_cleared else 0))
	out.put_u16(snap.graphics_seed)
	out.put_u16(snap.run_ticks_left)
	out.put_u8(snap.players.size())
	out.put_u8(snap.units.size())
	out.put_u8(snap.projectiles.size())
	for p in snap.players:
		out.put_u8(p.id)
		_put_pos(out, p.pos)
		_put_facing(out, p.facing)
		out.put_u8(p.health)
		out.put_u8((PLAYER_CONNECTED if p.connected else 0)
				| (PLAYER_INVULNERABLE if p.invulnerable else 0))
		out.put_u8(p.slot_ticks.size())
		out.put_data(p.slot_ticks)
	for d in snap.units:
		out.put_u16(d.id)
		_put_pos(out, d.pos)
		_put_facing(out, d.facing)
		out.put_u8(d.unit_type)
		out.put_u8(d.ticks_since_struck)
		out.put_u8(roundi(d.charge_windup_ticks_left))
		out.put_u8(roundi(d.fade_ticks_left))
	for s in snap.projectiles:
		out.put_u16(s.id)
		_put_pos(out, s.pos)
		out.put_u8(roundi(s.radius * RADIUS_SCALE))
	return out.data_array


## Null for bytes that don't hold a whole snapshot.
static func unpack(bytes: PackedByteArray) -> Snapshot:
	var snap := Snapshot.new()
	snap.packed_size = bytes.size()
	var ok := unpack_into(
			bytes,
			func(tick: int, layout_number: int, door_bits: int, room_cleared: bool,
					graphics_seed: int, run_ticks_left: int) -> void:
				snap.tick = tick
				snap.layout_number = layout_number
				snap.door_bits = door_bits
				snap.room_cleared = room_cleared
				snap.graphics_seed = graphics_seed
				snap.run_ticks_left = run_ticks_left,
			func(id: int, pos: Vector2, facing: Vector2, health: int, connected: bool,
					invulnerable: bool, slot_ticks: PackedByteArray) -> void:
				var p := Snapshot.Player.new()
				p.id = id
				p.pos = pos
				p.facing = facing
				p.health = health
				p.connected = connected
				p.invulnerable = invulnerable
				p.slot_ticks = slot_ticks
				snap.players.append(p),
			func(id: int, pos: Vector2, facing: Vector2, unit_type: int,
					ticks_since_struck: int, charge_windup_ticks_left: int,
					fade_ticks_left: int) -> void:
				var d := Snapshot.Unit.new()
				d.id = id
				d.pos = pos
				d.facing = facing
				d.unit_type = unit_type
				d.ticks_since_struck = ticks_since_struck
				d.charge_windup_ticks_left = charge_windup_ticks_left
				d.fade_ticks_left = fade_ticks_left
				snap.units.append(d),
			func(id: int, pos: Vector2, radius: float) -> void:
				var s := Snapshot.Projectile.new()
				s.id = id
				s.pos = pos
				s.radius = radius
				snap.projectiles.append(s))
	return snap if ok else null


## Unpacks [param bytes] into caller-provided callbacks without allocating an
## intermediate Snapshot. Returns false if [param bytes] don't hold a whole
## snapshot.
static func unpack_into(bytes: PackedByteArray, on_header: Callable, on_player: Callable,
		on_unit: Callable, on_projectile: Callable) -> bool:
	if bytes.size() < HEADER_SIZE:
		return false
	var buf := StreamPeerBuffer.new()
	buf.data_array = bytes
	_read_header(buf, on_header)
	var player_count := buf.get_u8()
	var unit_count := buf.get_u8()
	var projectile_count := buf.get_u8()
	for i in player_count:
		if not _read_player(buf, on_player):
			return false
	if buf.get_available_bytes() != unit_count * UNIT_SIZE + projectile_count * PROJECTILE_SIZE:
		return false
	for i in unit_count:
		_read_unit(buf, on_unit)
	for i in projectile_count:
		_read_projectile(buf, on_projectile)
	return true


static func _read_header(buf: StreamPeerBuffer, on_header: Callable) -> void:
	var tick := buf.get_u32()
	var layout_number := buf.get_u8()
	var room_bits := buf.get_u8()
	var room_cleared := room_bits & ROOM_CLEARED != 0
	var door_bits := room_bits & DOOR_BITS_MASK
	var graphics_seed := buf.get_u16()
	var run_ticks_left := buf.get_u16()
	on_header.call(tick, layout_number, door_bits, room_cleared, graphics_seed, run_ticks_left)


## False if [param buf] runs out first.
static func _read_player(buf: StreamPeerBuffer, on_player: Callable) -> bool:
	if buf.get_available_bytes() < PLAYER_SIZE:
		return false
	var id := buf.get_u8()
	var pos := _get_pos(buf)
	var facing := _get_facing(buf)
	var health := buf.get_u8()
	var bits := buf.get_u8()
	var slot_count := buf.get_u8()
	if buf.get_available_bytes() < slot_count * SLOT_TICKS_SIZE:
		return false
	# [error, bytes].
	var slot_ticks: PackedByteArray = buf.get_data(slot_count)[1]
	on_player.call(id, pos, facing, health,
			bits & PLAYER_CONNECTED != 0, bits & PLAYER_INVULNERABLE != 0, slot_ticks)
	return true


static func _read_unit(buf: StreamPeerBuffer, on_unit: Callable) -> void:
	var id := buf.get_u16()
	var pos := _get_pos(buf)
	var facing := _get_facing(buf)
	var unit_type := buf.get_u8()
	var ticks_since_struck := buf.get_u8()
	var charge_windup := buf.get_u8()
	var fade_left := buf.get_u8()
	on_unit.call(id, pos, facing, unit_type, ticks_since_struck, charge_windup, fade_left)


static func _read_projectile(buf: StreamPeerBuffer, on_projectile: Callable) -> void:
	var id := buf.get_u16()
	var pos := _get_pos(buf)
	var radius := buf.get_u8() / RADIUS_SCALE
	on_projectile.call(id, pos, radius)


static func _put_pos(out: StreamPeerBuffer, pos: Vector2) -> void:
	out.put_u16(roundi(pos.x * POS_SCALE))
	out.put_u16(roundi(pos.y * POS_SCALE))


static func _get_pos(buf: StreamPeerBuffer) -> Vector2:
	var x := buf.get_u16() / POS_SCALE
	return Vector2(x, buf.get_u16() / POS_SCALE)


static func _put_facing(out: StreamPeerBuffer, facing: Vector2) -> void:
	out.put_u8(posmod(roundi(facing.angle() / FACING_STEP), 0x100))


static func _get_facing(buf: StreamPeerBuffer) -> Vector2:
	return Vector2.from_angle(buf.get_u8() * FACING_STEP)
