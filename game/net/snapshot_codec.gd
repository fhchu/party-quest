extends RefCounted
## Packs snapshots small enough for one datagram, as few bytes as the values
## allow: Godot's own encoding wouldn't fit.
## [codeblock]
## tick u32, layout_number u8, room u8 (door_bits, ROOM_CLEARED),
## graphics_seed u16, run_ticks_left u16, player count u8, unit count u8,
## slain count u8, projectile count u8
## player: id u8, pos 2×u16 (POS_SCALE), facing u8 (FACING_STEP),
##         health u8, bits u8 (PLAYER_CONNECTED, PLAYER_INVULNERABLE),
##         slot count u8, slot ticks u8 × slot count
## unit:   id u16, pos 2×u16 (POS_SCALE), facing u8 (FACING_STEP),
##         unit_type u8, ticks_since_struck u8, charge_windup_ticks_left u8
## slain:  id u16, pos 2×u16 (POS_SCALE), facing u8 (FACING_STEP),
##         unit_type u8, fade_ticks_left u8
## projectile: id u16, pos 2×u16 (POS_SCALE), radius u8 (RADIUS_SCALE)
## [/codeblock]
## tests/net/snapshot_codec_test.gd checks every value the game can produce
## fits its field.

const Frames := preload("res://net/frames.gd")
const Snapshot := preload("res://net/snapshot.gd")

const U8_SIZE := 1
const U16_SIZE := 2
const U32_SIZE := 4
const POS_SIZE := 2 * U16_SIZE

# Sizes in bytes, field by field as above.
const HEADER_SIZE := (U32_SIZE + U8_SIZE + U8_SIZE + U16_SIZE + U16_SIZE
		+ U8_SIZE + U8_SIZE + U8_SIZE + U8_SIZE)
## A player up to its slot ticks.
const PLAYER_SIZE := U8_SIZE + POS_SIZE + U8_SIZE + U8_SIZE + U8_SIZE + U8_SIZE
const SLOT_TICKS_SIZE := U8_SIZE
const UNIT_SIZE := U16_SIZE + POS_SIZE + U8_SIZE + U8_SIZE + U8_SIZE + U8_SIZE
const SLAIN_UNIT_SIZE := U16_SIZE + POS_SIZE + U8_SIZE + U8_SIZE + U8_SIZE
const PROJECTILE_SIZE := U16_SIZE + POS_SIZE + U8_SIZE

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
	var out := PackedByteArray()
	out.resize(_packed_size(snap))
	var offset := _write_header(out, snap)
	for p in snap.players:
		offset = _write_player(out, offset, p)
	for d in snap.units:
		offset = _write_unit(out, offset, d)
	for s in snap.slain:
		offset = _write_slain_unit(out, offset, s)
	for s in snap.projectiles:
		offset = _write_projectile(out, offset, s)
	return out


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
				if fade_ticks_left > 0:
					var s := Snapshot.SlainUnit.new()
					s.id = id
					s.pos = pos
					s.facing = facing
					s.unit_type = unit_type
					s.fade_ticks_left = fade_ticks_left
					snap.slain.append(s)
					return
				var d := Snapshot.Unit.new()
				d.id = id
				d.pos = pos
				d.facing = facing
				d.unit_type = unit_type
				d.ticks_since_struck = ticks_since_struck
				d.charge_windup_ticks_left = charge_windup_ticks_left
				snap.units.append(d),
			_append_projectile.bind(snap))
	return snap if ok else null


## Unpacks [param bytes] into caller-provided callbacks without allocating an
## intermediate Snapshot. Live and slain units both invoke [param on_unit];
## slain units arrive with [constant Snapshot.STRUCK_LONG_AGO], 0 windup, and
## their [code]fade_ticks_left[/code]. Returns false if [param bytes] don't
## hold a whole snapshot.
static func unpack_into(bytes: PackedByteArray, on_header: Callable, on_player: Callable,
		on_unit: Callable, on_projectile: Callable) -> bool:
	if bytes.size() < HEADER_SIZE:
		return false
	var offset := _read_header(bytes, on_header)
	var player_count := bytes[offset]
	offset += U8_SIZE
	var unit_count := bytes[offset]
	offset += U8_SIZE
	var slain_count := bytes[offset]
	offset += U8_SIZE
	var projectile_count := bytes[offset]
	offset += U8_SIZE
	for i in player_count:
		offset = _read_player(bytes, offset, on_player)
		if offset < 0:
			return false
	var tail := (unit_count * UNIT_SIZE + slain_count * SLAIN_UNIT_SIZE
			+ projectile_count * PROJECTILE_SIZE)
	if bytes.size() - offset != tail:
		return false
	for i in unit_count:
		offset = _read_unit(bytes, offset, on_unit)
	for i in slain_count:
		offset = _read_slain_unit(bytes, offset, on_unit)
	for i in projectile_count:
		offset = _read_projectile(bytes, offset, on_projectile)
	return true


static func _append_projectile(id: int, pos: Vector2, radius: float, snap: Snapshot) -> void:
	var s := Snapshot.Projectile.new()
	s.id = id
	s.pos = pos
	s.radius = radius
	snap.projectiles.append(s)


static func _packed_size(snap: Snapshot) -> int:
	var total := (HEADER_SIZE + snap.units.size() * UNIT_SIZE
			+ snap.slain.size() * SLAIN_UNIT_SIZE
			+ snap.projectiles.size() * PROJECTILE_SIZE)
	for p in snap.players:
		total += PLAYER_SIZE + p.slot_ticks.size() * SLOT_TICKS_SIZE
	return total


static func _write_header(out: PackedByteArray, snap: Snapshot) -> int:
	var offset := 0
	out.encode_u32(offset, snap.tick)
	offset += U32_SIZE
	# Clients only compare it with the last one, so wrapping is harmless.
	out[offset] = snap.layout_number & 0xff
	offset += U8_SIZE
	out[offset] = snap.door_bits | (ROOM_CLEARED if snap.room_cleared else 0)
	offset += U8_SIZE
	out.encode_u16(offset, snap.graphics_seed)
	offset += U16_SIZE
	out.encode_u16(offset, snap.run_ticks_left)
	offset += U16_SIZE
	out[offset] = snap.players.size()
	offset += U8_SIZE
	out[offset] = snap.units.size()
	offset += U8_SIZE
	out[offset] = snap.slain.size()
	offset += U8_SIZE
	out[offset] = snap.projectiles.size()
	offset += U8_SIZE
	return offset


static func _write_player(out: PackedByteArray, offset: int, p: Snapshot.Player) -> int:
	out[offset] = p.id
	offset += U8_SIZE
	offset = _encode_pos(out, offset, p.pos)
	out[offset] = _encode_facing(p.facing)
	offset += U8_SIZE
	out[offset] = p.health
	offset += U8_SIZE
	out[offset] = ((PLAYER_CONNECTED if p.connected else 0)
			| (PLAYER_INVULNERABLE if p.invulnerable else 0))
	offset += U8_SIZE
	var slot_count := p.slot_ticks.size()
	out[offset] = slot_count
	offset += U8_SIZE
	for i in slot_count:
		out[offset + i] = p.slot_ticks[i]
	return offset + slot_count * SLOT_TICKS_SIZE


static func _write_unit(out: PackedByteArray, offset: int, d: Snapshot.Unit) -> int:
	out.encode_u16(offset, d.id)
	offset += U16_SIZE
	offset = _encode_pos(out, offset, d.pos)
	out[offset] = _encode_facing(d.facing)
	offset += U8_SIZE
	out[offset] = d.unit_type
	offset += U8_SIZE
	out[offset] = d.ticks_since_struck
	offset += U8_SIZE
	out[offset] = roundi(d.charge_windup_ticks_left)
	offset += U8_SIZE
	return offset


static func _write_slain_unit(out: PackedByteArray, offset: int, s: Snapshot.SlainUnit) -> int:
	out.encode_u16(offset, s.id)
	offset += U16_SIZE
	offset = _encode_pos(out, offset, s.pos)
	out[offset] = _encode_facing(s.facing)
	offset += U8_SIZE
	out[offset] = s.unit_type
	offset += U8_SIZE
	out[offset] = roundi(s.fade_ticks_left)
	offset += U8_SIZE
	return offset


static func _write_projectile(out: PackedByteArray, offset: int, s: Snapshot.Projectile) -> int:
	out.encode_u16(offset, s.id)
	offset += U16_SIZE
	offset = _encode_pos(out, offset, s.pos)
	out[offset] = roundi(s.radius * RADIUS_SCALE)
	offset += U8_SIZE
	return offset


static func _read_header(bytes: PackedByteArray, on_header: Callable) -> int:
	var offset := 0
	var tick := bytes.decode_u32(offset)
	offset += U32_SIZE
	var layout_number := bytes[offset]
	offset += U8_SIZE
	var room_bits := bytes[offset]
	offset += U8_SIZE
	var room_cleared := room_bits & ROOM_CLEARED != 0
	var door_bits := room_bits & DOOR_BITS_MASK
	var graphics_seed := bytes.decode_u16(offset)
	offset += U16_SIZE
	var run_ticks_left := bytes.decode_u16(offset)
	offset += U16_SIZE
	on_header.call(tick, layout_number, door_bits, room_cleared, graphics_seed, run_ticks_left)
	return offset


## Returns the offset past this player, or -1 if [param bytes] runs out first.
static func _read_player(bytes: PackedByteArray, offset: int, on_player: Callable) -> int:
	if bytes.size() - offset < PLAYER_SIZE:
		return -1
	var id := bytes[offset]
	offset += U8_SIZE
	var pos := _decode_pos(bytes, offset)
	offset += POS_SIZE
	var facing := _decode_facing(bytes[offset])
	offset += U8_SIZE
	var health := bytes[offset]
	offset += U8_SIZE
	var bits := bytes[offset]
	offset += U8_SIZE
	var slot_count := bytes[offset]
	offset += U8_SIZE
	var slot_bytes := slot_count * SLOT_TICKS_SIZE
	if bytes.size() - offset < slot_bytes:
		return -1
	var slot_ticks := bytes.slice(offset, offset + slot_bytes)
	on_player.call(id, pos, facing, health,
			bits & PLAYER_CONNECTED != 0, bits & PLAYER_INVULNERABLE != 0, slot_ticks)
	return offset + slot_bytes


static func _read_unit(bytes: PackedByteArray, offset: int, on_unit: Callable) -> int:
	var id := bytes.decode_u16(offset)
	offset += U16_SIZE
	var pos := _decode_pos(bytes, offset)
	offset += POS_SIZE
	var facing := _decode_facing(bytes[offset])
	offset += U8_SIZE
	var unit_type := bytes[offset]
	offset += U8_SIZE
	var ticks_since_struck := bytes[offset]
	offset += U8_SIZE
	var charge_windup := bytes[offset]
	offset += U8_SIZE
	on_unit.call(id, pos, facing, unit_type, ticks_since_struck, charge_windup, 0)
	return offset


static func _read_slain_unit(bytes: PackedByteArray, offset: int, on_unit: Callable) -> int:
	var id := bytes.decode_u16(offset)
	offset += U16_SIZE
	var pos := _decode_pos(bytes, offset)
	offset += POS_SIZE
	var facing := _decode_facing(bytes[offset])
	offset += U8_SIZE
	var unit_type := bytes[offset]
	offset += U8_SIZE
	var fade_left := bytes[offset]
	offset += U8_SIZE
	on_unit.call(id, pos, facing, unit_type, Snapshot.STRUCK_LONG_AGO, 0, fade_left)
	return offset


static func _read_projectile(bytes: PackedByteArray, offset: int, on_projectile: Callable) -> int:
	var id := bytes.decode_u16(offset)
	offset += U16_SIZE
	var pos := _decode_pos(bytes, offset)
	offset += POS_SIZE
	var radius := bytes[offset] / RADIUS_SCALE
	offset += U8_SIZE
	on_projectile.call(id, pos, radius)
	return offset


static func _encode_pos(out: PackedByteArray, offset: int, pos: Vector2) -> int:
	out.encode_u16(offset, roundi(pos.x * POS_SCALE))
	out.encode_u16(offset + U16_SIZE, roundi(pos.y * POS_SCALE))
	return offset + POS_SIZE


static func _decode_pos(bytes: PackedByteArray, offset: int) -> Vector2:
	var x := bytes.decode_u16(offset) / POS_SCALE
	return Vector2(x, bytes.decode_u16(offset + U16_SIZE) / POS_SCALE)


static func _encode_facing(facing: Vector2) -> int:
	return posmod(roundi(facing.angle() / FACING_STEP), 0x100)


static func _decode_facing(encoded: int) -> Vector2:
	return Vector2.from_angle(encoded * FACING_STEP)
