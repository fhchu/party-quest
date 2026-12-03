extends RefCounted
## Reads the game's data in shared/ and hands the client plain values. Tick
## math isn't data: scripts that need it use GameTime themselves.
## Everything is read once, when this script loads.

const Balance := preload("res://shared/data/balance.gd")
const ItemShield := preload("res://shared/data/items/item_shield.gd")
const ItemSword := preload("res://shared/data/items/item_sword.gd")
const UnitType := preload("res://shared/data/unit_type.gd")
const Units := preload("res://shared/data/units.gd")
const Item := preload("res://shared/data/item.gd")
const Items := preload("res://shared/data/items.gd")
const Levels := preload("res://shared/data/levels.gd")
const RoomShape := preload("res://shared/room_shape.gd")
const SwingShape := preload("res://shared/swing_shape.gd")

const BALANCE: Balance = preload("res://shared/data/balance.tres")
const UNITS: Units = preload("res://shared/data/units.tres")
const ITEMS: Items = preload("res://shared/data/items.tres")
const GOLD: Item = preload("res://shared/data/items/item_gold.tres")
const LEVELS: Levels = preload("res://shared/data/levels.tres")
## Where each [member Item.icon_file], [constant CURSOR_FILE] and
## [constant PLAYER_SPRITE_FILE] are.
const TEXTURE_DIR := "res://client/assets/textures/"
## The level select's cursor, pointing right.
const CURSOR_FILE := "ui_cursor.png"
## The player sprite, anchored to the hitbox by its bottom edge.
const PLAYER_SPRITE_FILE := "sprite_player.png"

## Radius of a player's round body, in px.
static var player_radius: float = BALANCE.player_radius
static var player_max_health: int = BALANCE.player_max_health
## How long a slain unit fades out visually, in ticks.
static var slain_fade_ticks := GameTime.ticks(BALANCE.slain_fade_sec)
## Gold's number in the lobby state's inventories.
static var gold_index: int = ITEMS.index_of_id(GOLD.id)
## How to show each item, by its number in lobby states.
static var item_looks: Array[ItemLook] = _make_item_looks()
## How many squares the level select shows.
static var level_count: int = LEVELS.runs.size()
## Null where the art isn't checked out.
static var cursor_texture: Texture2D = _load_texture(CURSOR_FILE)
## Null where the art isn't checked out.
static var player_texture: Texture2D = _load_texture(PLAYER_SPRITE_FILE)
## Inside the walls, in px.
static var floor_area := RoomShape.floor_area()
## How to draw each unit type, by its number in snapshots.
static var unit_appearances: Array[UnitAppearance] = _make_unit_appearances()
## Walls and doors for each set of door bits a snapshot can send.
static var _walls: Array[Array] = _by_door_bits(RoomShape.walls)
static var _doors: Array[Array] = _by_door_bits(_doors_on)


## The walls of a room whose doors are [param door_bits].
static func walls(door_bits: int) -> Array[Rect2]:
	return _walls[door_bits]


## The doors of a room whose doors are [param door_bits].
static func doors(door_bits: int) -> Array[Rect2]:
	return _doors[door_bits]


static func _make_item_looks() -> Array[ItemLook]:
	var out: Array[ItemLook] = []
	for item: Item in ITEMS.items:
		var look := ItemLook.new()
		look.display_name = item.display_name
		look.icon = _load_texture(item.icon_file)
		var sword := item as ItemSword
		if sword:
			look.swing = SwingLook.new(sword)
		var shield := item as ItemShield
		if shield:
			look.shield = ShieldLook.new(shield)
		out.append(look)
	return out


## Null for no icon: none named, or a clone without the art.
static func _load_texture(file: String) -> Texture2D:
	var path := TEXTURE_DIR + file
	if file.is_empty() or not ResourceLoader.exists(path):
		return null
	return load(path)


static func _make_unit_appearances() -> Array[UnitAppearance]:
	var out: Array[UnitAppearance] = []
	for unit_type: UnitType in UNITS.types:
		var appearance := UnitAppearance.new()
		appearance.radius = unit_type.hurtbox_radius
		appearance.color = unit_type.appearance.color
		appearance.label = unit_type.label
		appearance.ready_label = unit_type.ready_label
		appearance.nose_size = unit_type.appearance.nose_size
		var charge := unit_type.charge()
		if charge:
			appearance.charge_length = charge.length
			# Rounded to whole ticks, as the server times it.
			appearance.charge_lock_sec = GameTime.seconds(GameTime.ticks(charge.aim_lock_sec))
		out.append(appearance)
	return out


## [param make] called with each set of door sides, indexed by their bits.
static func _by_door_bits(make: Callable) -> Array[Array]:
	var out: Array[Array] = []
	for bits in 1 << Direction.Cardinal.size():
		out.append(make.call(RoomShape.sides_in(bits)))
	return out


static func _doors_on(sides: Array[Direction.Cardinal]) -> Array[Rect2]:
	var out: Array[Rect2] = []
	for side in sides:
		out.append(RoomShape.door(side))
	return out


## What the client needs to show one item.
class ItemLook:
	var display_name: String
	## Null for none.
	var icon: Texture2D
	## Null for an item that doesn't swing.
	var swing: SwingLook
	## Null for an item that isn't a shield.
	var shield: ShieldLook


## How to draw a sword's swing.
class SwingLook:
	## How far ahead of a player the swing starts, in px.
	var offset: float
	var ticks: int
	## The active slice, as a pie slice pointing along +x.
	var pieces: Array[PackedVector2Array]
	var _arc: float
	var _slices: int

	func _init(sword: ItemSword) -> void:
		offset = sword.swing_offset
		ticks = GameTime.ticks(sword.swing_active_sec)
		_arc = sword.swing_arc()
		_slices = sword.swing_slices
		pieces = SwingShape.pieces(sword.swing_radius, _arc / _slices)

	## The slice's turn from the facing, in radians, on tick [param tick] of
	## the swing, counting the first as 1.
	func turn(tick: int) -> float:
		return SwingShape.slice_turn(_arc, _slices, tick - 1, ticks)


## How to draw a raised shield.
class ShieldLook:
	## Thickness, then length along the holder's side, in px.
	var size: Vector2

	func _init(shield: ItemShield) -> void:
		size = Vector2(shield.thickness_px, shield.length_px)


## What the client needs to draw one unit type.
class UnitAppearance:
	## Radius of its round body, in px.
	var radius: float
	var color: Color
	## Empty for none.
	var label: String
	## Shown instead of [member label] while your own seat is ready; empty
	## for always [member label].
	var ready_label: String
	## 0 for none.
	var nose_size: float
	## 0 for a unit type that doesn't charge.
	var charge_length := 0.0
	var charge_lock_sec := 0.0
