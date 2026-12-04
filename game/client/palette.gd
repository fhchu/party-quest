extends RefCounted
## Client colors from the Endesga 64 palette (endesga64.tres), named by role.

const PALETTE: ColorPalette = preload("res://client/endesga64.tres")

## How much darker a downed player is drawn, 0 to 1.
const DOWNED_DARKEN := 0.5

static var white: Color = PALETTE.colors[8]
static var black: Color = PALETTE.colors[1]

## One per seat, red, blue, yellow, green: player IDs are seat numbers,
## from 1.
static var player_colors: Array[Color] = [
	PALETTE.colors[60],
	PALETTE.colors[42],
	PALETTE.colors[31],
	PALETTE.colors[35],
]

## The whole floor when there's no tile set, and the empty arena before
## connecting.
static var flat_floor: Color = PALETTE.colors[35]
## One flat color, so the wall's pieces read as one wall.
static var wall: Color = PALETTE.colors[37]
## A shut door, filling its gap in the wall.
static var door: Color = PALETTE.colors[19]
## The strip over the floor where a unit is about to charge.
static var charge_cue: Color = Color(PALETTE.colors[29], 0.5)
static var shield: Color = PALETTE.colors[30]
static var projectile: Color = PALETTE.colors[60]
## Laid over the whole of an invulnerable player or struck unit.
static var invulnerable: Color = Color(white, 0.5)

static var hp_bar_bg: Color = PALETTE.colors[3]
static var hp_bar_green_top: Color = PALETTE.colors[34]
static var hp_bar_green_bottom: Color = PALETTE.colors[35]
static var hp_bar_grey_top: Color = PALETTE.colors[7]
static var hp_bar_grey_bottom: Color = PALETTE.colors[6]


## The color of seat [param id], from 1.
static func player_color(id: int) -> Color:
	return player_colors[id - 1]
