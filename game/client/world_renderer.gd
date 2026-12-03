extends Node2D
## Draws the arena from one snapshot: the floor, walls, doors and the label
## under a shut town door, units with their labels, swings, players with
## their raised shields, and shots.
## Your own character is drawn last, so it's on top.
## Holds no game state; GameRenderer hands it what to draw.

const ClientLoader := preload("res://client/client_loader.gd")
const WorldView := preload("res://client/world_view.gd")
const Palette := preload("res://client/palette.gd")
const LABEL_FONT: Font = preload("res://client/assets/fonts/n0thumqn.ttf")

## The custom data layer on each floor tile: its density level, 0 for bare
## ground and higher for denser.
const DENSITY_LEVEL_DATA := "density_level"
## How often each density level is picked, relative to the others, sparsest
## first: one per level in client/assets/textures/grass.tres, which must have a
## tile at each.
const DENSITY_WEIGHTS: Array[float] = [8.0, 4.0, 2.0, 1.0]
## The whole floor when there's no tile set. Fresh clones can't load the tile
## set: its image is ignored, keeping the art out of the public repo.
const FLAT_FLOOR_COLOR := Color("73c5a4")

# Players and units are drawn as circles of their radii. Player colors are in
# palette.gd, unit colors on each unit type.
## The strip over the floor where a unit is about to charge.
const CHARGE_CUE_COLOR := Color(1, 0.55, 0, 0.5)
## How long the strip stays at the charge's full length before the charge.
## It grows to that length over the rest of the aim lock.
const CHARGE_CUE_HOLD_SEC := 0.1
## A struck unit's flash.
const FLASH_COLOR := Color.WHITE
## Laid over the whole of an invulnerable player, outline and facing line
## included, for as long as they can't be hurt.
const INVULNERABLE_COLOR := Color(1, 1, 1, 0.5)
## How long a struck unit shows white.
const UNIT_FLASH_SEC := 0.15
const SWING_COLOR := Color.WHITE
const SHIELD_COLOR := Color(1, 0.55, 0)
const PROJECTILE_COLOR := Color(1, 0.1, 0.1)
## One flat color, so the wall's pieces read as one wall.
const WALL_COLOR := Color(0.15, 0.3, 0.15)
## A shut door, filling its gap in the wall.
const DOOR_COLOR := Color(0.45, 0.3, 0.15)
## Facing marks and your own player's outline.
const MARKING_COLOR := Color.WHITE
const FACING_WIDTH := 1.0
const OUTLINE_WIDTH := 1.0
const LABEL_COLOR := Color.WHITE
const LABEL_FONT_SIZE := 9
## Centered on the unit; wide enough for the longest label.
const LABEL_WIDTH := 112.0
## From the top of the unit to the label's baseline.
const LABEL_GAP := 2.0

static var _player_radius: float = ClientLoader.player_radius
static var _player_texture: Texture2D = ClientLoader.player_texture
static var _circle_textures: Dictionary[float, ImageTexture] = {}

## Under each shut door in town until everyone is ready.
const WAITING_TEXT := "WAITING FOR READY"

var _view: WorldView
## Drawn under everything else; null if [method _ready] finds no tile set.
var _floor: TileMapLayer
## [method tiles_by_density] of the floor's tile set.
var _density_tiles: Array[Array] = []
## The graphics seed the floor was last filled from; -1, which no graphics
## seed is, until the first.
var _floor_seed := -1
var _my_id := 0
## See [member GameView.slot_looks].
var _slot_looks: Dictionary[int, Array] = {}
var _waiting_for_ready := false
var _is_ready := false


## How far ahead of [param d]'s edge its charge cue reaches, in px; 0 when
## there's none to draw. An aim lock no longer than [constant
## CHARGE_CUE_HOLD_SEC] shows the full length at once.
static func charge_cue_length(d: WorldView.Unit) -> float:
	if d.charge_windup_ticks_left <= 0:
		return 0.0
	var appearance := ClientLoader.unit_appearances[d.unit_type]
	var lock_sec := appearance.charge_lock_sec
	var grow_sec := lock_sec - CHARGE_CUE_HOLD_SEC
	if grow_sec <= 0:
		return appearance.charge_length
	var since_lock := lock_sec - GameTime.seconds(d.charge_windup_ticks_left)
	return appearance.charge_length * minf(since_lock / grow_sec, 1.0)


## [param d]'s charge cue in arena px: a strip as wide as the unit, from
## its edge along its facing for [method charge_cue_length], cut off at the
## floor's edge. Empty when there's none to draw.
static func charge_cue_strip(d: WorldView.Unit) -> Array[PackedVector2Array]:
	var length := charge_cue_length(d)
	if length == 0.0:
		return []
	var radius := ClientLoader.unit_appearances[d.unit_type].radius
	var strip := Rect2(radius, -radius, length, radius * 2.0)
	var corners := PackedVector2Array([
		strip.position, Vector2(strip.end.x, strip.position.y),
		strip.end, Vector2(strip.position.x, strip.end.y),
	])
	var floor_area := ClientLoader.floor_area
	var floor_corners := PackedVector2Array([
		floor_area.position, Vector2(floor_area.end.x, floor_area.position.y),
		floor_area.end, Vector2(floor_area.position.x, floor_area.end.y),
	])
	return Geometry2D.intersect_polygons(
			Transform2D(d.facing.angle(), d.pos) * corners, floor_corners)


## The corners of [param shield] raised by a player facing [param facing],
## around the player's center: its outer side lies along the tangent to
## their circle at the facing point.
static func shield_corners(facing: Vector2, shield: ClientLoader.ShieldLook) -> PackedVector2Array:
	var box := Rect2(
			_player_radius - shield.size.x, -shield.size.y / 2, shield.size.x, shield.size.y)
	return Transform2D(facing.angle(), Vector2.ZERO) * PackedVector2Array([
		box.position, Vector2(box.end.x, box.position.y),
		box.end, Vector2(box.position.x, box.end.y),
	])


## The density level of each cell of a floor [param cells] across, row by
## row: picked by [param weights], the same for the same
## [param graphics_seed].
static func floor_density(graphics_seed: int, cells: Vector2i,
		weights: Array[float]) -> PackedInt32Array:
	var rng := RandomNumberGenerator.new()
	rng.seed = graphics_seed
	var odds := PackedFloat32Array(weights)
	var out := PackedInt32Array()
	out.resize(cells.x * cells.y)
	for i in out.size():
		out[i] = rng.rand_weighted(odds)
	return out


## The atlas coords of [param tile_set]'s tiles at each density level, from
## its first source, sparsest level first.
static func tiles_by_density(tile_set: TileSet) -> Array[Array]:
	var source: TileSetAtlasSource = tile_set.get_source(tile_set.get_source_id(0))
	var out: Array[Array] = []
	for i in source.get_tiles_count():
		var coords := source.get_tile_id(i)
		var level: int = source.get_tile_data(coords, 0).get_custom_data(
				DENSITY_LEVEL_DATA)
		while out.size() <= level:
			out.append([])
		out[level].append(coords)
	return out


## A white pixel-art circle of [param radius] px, cached so a circle keeps
## one pixel silhouette at every sub-pixel position.
static func circle_texture(radius: float) -> ImageTexture:
	if _circle_textures.has(radius):
		return _circle_textures[radius]
	var diameter := ceili(radius * 2.0)
	var center := Vector2(diameter, diameter) / 2.0
	var limit_sq := radius * radius
	var image := Image.create_empty(diameter, diameter, false, Image.FORMAT_RGBA8)
	for y in diameter:
		for x in diameter:
			if (Vector2(x + 0.5, y + 0.5) - center).length_squared() <= limit_sq:
				image.set_pixel(x, y, Color.WHITE)
	var texture := ImageTexture.create_from_image(image)
	_circle_textures[radius] = texture
	return texture


## Opacity of [param u]: 1 while alive, fading linearly to 0 over
## [member ClientLoader.slain_fade_ticks] once slain.
static func unit_alpha(u: WorldView.Unit) -> float:
	if u.fade_ticks_left <= 0:
		return 1.0
	return clampf(u.fade_ticks_left / ClientLoader.slain_fade_ticks, 0.0, 1.0)


func _ready() -> void:
	texture_filter = TEXTURE_FILTER_NEAREST
	var tile_set: TileSet = load("res://client/assets/textures/grass.tres")
	if not tile_set:
		push_error("No floor tiles; drawing the floor flat.")
		return
	_floor = TileMapLayer.new()
	_floor.tile_set = tile_set
	_density_tiles = tiles_by_density(_floor.tile_set)
	# Whole tile pixels, not blurred.
	_floor.texture_filter = TEXTURE_FILTER_NEAREST
	# Under the walls and everything else this node draws.
	_floor.z_index = -1
	add_child(_floor)


## Draws [param view] (null draws only the walls). [param my_id] is your
## seat; [param waiting_for_ready] whether this is town and someone isn't
## ready; [param is_ready] whether your own seat is ready; [param slot_looks]
## what each seat holds in each slot (see [member GameView.slot_looks]).
func show_view(view: WorldView, my_id: int, waiting_for_ready: bool, is_ready: bool,
		slot_looks: Dictionary[int, Array]) -> void:
	_view = view
	_slot_looks = slot_looks
	if view and _floor and view.graphics_seed != _floor_seed:
		_floor_seed = view.graphics_seed
		_fill_floor()
	_my_id = my_id
	_waiting_for_ready = waiting_for_ready
	_is_ready = is_ready
	queue_redraw()


func _draw() -> void:
	if not _view:
		for wall in ClientLoader.walls(0):
			draw_rect(wall, WALL_COLOR)
		return
	if not _floor:
		draw_rect(get_viewport_rect(), FLAT_FLOOR_COLOR)
	for wall in ClientLoader.walls(_view.door_bits):
		draw_rect(wall, WALL_COLOR)
	if not _view.room_cleared:
		for door in ClientLoader.doors(_view.door_bits):
			draw_rect(door, DOOR_COLOR)
			if _waiting_for_ready:
				_draw_label_below(door, WAITING_TEXT)
	# Over the floor, under every body.
	for d in _view.units:
		_draw_charge_cue(d)
	# Fading units first, then live units, so fading remains stay under live units.
	for d in _view.units:
		if d.fade_ticks_left > 0:
			_draw_unit(d)
	for d in _view.units:
		if d.fade_ticks_left <= 0:
			_draw_unit(d)
	# Teammates first, then your own character last so it draws on top.
	var own: WorldView.Player = null
	for p in _view.players:
		if p.id == _my_id:
			own = p
		else:
			_draw_player(p)
	if own:
		_draw_player(own)
	# On top, so a shot is seen up to the moment it hits.
	for s in _view.projectiles:
		_draw_circle_sprite(s.pos, s.radius, PROJECTILE_COLOR)


## Covers the whole viewport, walls included: they're drawn over it, so the
## last row may be cut off at its bottom edge. Each density level's tiles are
## picked from evenly.
func _fill_floor() -> void:
	var cell := Vector2(_floor.tile_set.tile_size)
	var cells := Vector2i((get_viewport_rect().size / cell).ceil())
	var levels := floor_density(_floor_seed, cells, DENSITY_WEIGHTS)
	var rng := RandomNumberGenerator.new()
	# Apart from floor_density's numbers, so the pick within a level doesn't
	# follow the level.
	rng.seed = hash([_floor_seed, "tiles"])
	var source := _floor.tile_set.get_source_id(0)
	_floor.clear()
	for y in cells.y:
		for x in cells.x:
			var choices: Array = _density_tiles[levels[y * cells.x + x]]
			var tile: Vector2i = choices[rng.randi_range(0, choices.size() - 1)]
			_floor.set_cell(Vector2i(x, y), source, tile)


## A circle of its radius, with its nose turned along its facing; the label
## stays upright.
func _draw_unit(d: WorldView.Unit) -> void:
	var alpha := unit_alpha(d)
	var flashing := (d.fade_ticks_left <= 0
			and GameTime.seconds(d.ticks_since_struck) < UNIT_FLASH_SEC)
	var appearance := ClientLoader.unit_appearances[d.unit_type]
	var radius := appearance.radius
	var body_color := FLASH_COLOR if flashing else appearance.color
	_draw_circle_sprite(d.pos, radius, Color(body_color, body_color.a * alpha))
	if appearance.nose_size > 0:
		# Drawn around the unit's center, with +x along its facing.
		draw_set_transform(d.pos, d.facing.angle())
		_draw_nose(radius, appearance.nose_size, alpha)
		draw_set_transform(Vector2.ZERO)
	var label := (appearance.ready_label if _is_ready and appearance.ready_label
			else appearance.label)
	if label:
		_draw_label(Vector2(d.pos.x, d.pos.y - radius - LABEL_GAP), label, alpha)


## Centered under [param rect], [constant LABEL_GAP] below it. Town's only
## door is in the north wall, so below is into the room.
func _draw_label_below(rect: Rect2, text: String) -> void:
	_draw_label(Vector2(rect.get_center().x, rect.end.y + LABEL_GAP + LABEL_FONT_SIZE), text)


## Centered on [param baseline_center].
func _draw_label(baseline_center: Vector2, text: String, alpha := 1.0) -> void:
	draw_string(LABEL_FONT, baseline_center - Vector2(LABEL_WIDTH / 2, 0), text,
			HORIZONTAL_ALIGNMENT_CENTER, LABEL_WIDTH, LABEL_FONT_SIZE,
			Color(LABEL_COLOR, LABEL_COLOR.a * alpha))


## As wide as the unit, from its edge along its facing.
func _draw_charge_cue(d: WorldView.Unit) -> void:
	for piece in charge_cue_strip(d):
		draw_colored_polygon(piece, CHARGE_CUE_COLOR)


func _draw_player(p: WorldView.Player) -> void:
	var active := _active_looks(p)
	for i: int in active:
		if active[i].swing:
			_draw_swing(p.pos, p.facing, active[i].swing, p.slot_ticks[i])
	draw_set_transform(p.pos)
	if _player_texture:
		var sprite_size := _player_texture.get_size()
		var sprite_pos := Vector2(-sprite_size.x / 2.0, _player_radius - sprite_size.y)
		var tint := Color.WHITE.darkened(Palette.DOWNED_DARKEN) if p.is_downed() else Color.WHITE
		if p.invulnerable:
			tint.a = INVULNERABLE_COLOR.a
		draw_texture(_player_texture, sprite_pos, tint)
	else:
		var color := Palette.player_color(p.id)
		var fill := color.darkened(Palette.DOWNED_DARKEN) if p.is_downed() else color
		if p.id == _my_id:
			_draw_circle_sprite(Vector2.ZERO, _player_radius, MARKING_COLOR)
			_draw_circle_sprite(Vector2.ZERO, _player_radius - OUTLINE_WIDTH, fill)
		else:
			_draw_circle_sprite(Vector2.ZERO, _player_radius, fill)
		draw_line(Vector2.ZERO, p.facing * _player_radius, MARKING_COLOR, FACING_WIDTH)
		if p.invulnerable:
			_draw_circle_sprite(Vector2.ZERO, _player_radius, INVULNERABLE_COLOR)
	for look: ClientLoader.ItemLook in active.values():
		if look.shield:
			draw_colored_polygon(shield_corners(p.facing, look.shield), SHIELD_COLOR)
	draw_set_transform(Vector2.ZERO)


func _draw_circle_sprite(center: Vector2, radius: float, color: Color) -> void:
	var texture := circle_texture(radius)
	draw_texture(texture, center - texture.get_size() / 2.0, color)


## How to draw what [param p] is using, by slot: each slot whose action is
## active and whose item [member _slot_looks] knows.
func _active_looks(p: WorldView.Player) -> Dictionary[int, ClientLoader.ItemLook]:
	var looks: Array = _slot_looks.get(p.id, [])
	var out: Dictionary[int, ClientLoader.ItemLook] = {}
	for i in mini(p.slot_ticks.size(), looks.size()):
		if p.slot_ticks[i] > 0 and looks[i]:
			out[i] = looks[i]
	return out


## An equilateral triangle on the front edge, [param front] px ahead of the
## center, pointing along +x.
func _draw_nose(front: float, size: float, alpha := 1.0) -> void:
	var height := size * sqrt(3.0) / 2
	draw_colored_polygon(PackedVector2Array([
		Vector2(front + height, 0),
		Vector2(front, -size / 2),
		Vector2(front, size / 2),
	]), Color(MARKING_COLOR, MARKING_COLOR.a * alpha))


## The slice of [param swing] active on its tick [param tick], from its
## offset ahead of [param pos], where it starts.
func _draw_swing(pos: Vector2, facing: Vector2, swing: ClientLoader.SwingLook, tick: int) -> void:
	var at := Transform2D(facing.angle() + swing.turn(tick), pos + facing * swing.offset)
	for piece in swing.pieces:
		draw_colored_polygon(at * piece, SWING_COLOR)
