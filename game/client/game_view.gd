extends RefCounted
## Everything the screen shows: the world to draw, and what the lobby UI and
## the center notice say, already worked out. ClientState updates it each
## frame; GameRenderer only reads it, so the gallery and tests can build one
## by hand without a network.

enum ActionPrompt {
	NONE,
	KEYS,
	BUTTONS,
}

const WorldView := preload("res://client/world_view.gd")
const GameView := preload("res://client/game_view.gd")

const CONNECTING_TEXT := "Connecting..."
const RECONNECTING_TEXT := "Attempting to reconnect..."
const WON_TEXT := "Victory"
const LOST_TEXT := "Defeat"
const READY_TEXT := "Ready"
const NOT_READY_TEXT := "Not ready"
const SPECTATING_TEXT := "Spectating"
# The action keys' captions while the level select shows.
const SELECT_TEXT := "Select"
const BACK_TEXT := "Back"
## Filled in with your gold.
const GOLD_TEXT := "Gold %d"
## Filled in with frames drawn per second.
const FPS_TEXT := "%d fps"
## Filled in with your ping, in ms.
const PING_TEXT := "%d ms"

## The world to draw; null before the first snapshot.
var world: WorldView
## Your seat; 0 before the server names it.
var my_id := 0
## In town with someone not ready, so its door is shut and says why.
var waiting_for_ready := false
## Whether your own seat is ready.
var is_ready := false
## Whether the lobby UI shows: from the first lobby state until turned away.
var in_lobby := false
## Whether town shows the level select over its world.
var level_select_open := false
## The level the level select's cursor points at, from 0.
var level_cursor := 0
## The line in the middle of the screen; empty for none.
var notice := ""
## Which keys or touch buttons show; none while you can't act.
var prompts := Prompts.new()
## Your gold, top left; empty before the server names your seat.
var gold_text := ""
## The run's time left; empty outside a run.
var timer_text := ""
## Frames drawn per second, under the timer.
var fps_text := ""
## Your ping, right of [member fps_text]; empty without a live connection.
var ping_text := ""
## Your item slots in order, null for an empty one. None before the server
## names your seat.
var item_slots: Array[ItemSlot] = []
## One per occupied seat.
var cards: Array[Card] = []
## By seat ID, how to draw what is in each of its item slots: a
## ClientLoader.ItemLook, or null for an empty slot.
var slot_looks: Dictionary[int, Array] = {}
## The debug overlay's lines; empty while it's off.
var debug_text := ""


## A screen that shows only [param text], in the middle.
static func only_notice(text: String) -> GameView:
	var out := GameView.new()
	out.notice = text
	return out


## Seat [param id]'s card, or null for an empty seat.
func card(id: int) -> Card:
	for c in cards:
		if c.id == id:
			return c
	return null


## What your slot [param index], from 0, holds; null for nothing, or for a
## slot you don't have.
func item_slot(index: int) -> ItemSlot:
	return item_slots[index] if index < item_slots.size() else null


## The prompts for how to play.
class Prompts:
	## The movement keys, after a while without moving, if you last moved
	## with the keyboard.
	var show_move_keys := false
	## What shows for the actions: their keys, or the touch buttons once
	## you've last acted by touch.
	var action_prompt := ActionPrompt.NONE


## The item in one of your slots.
class ItemSlot:
	var display_name := ""
	## Null for none.
	var icon: Texture2D


## One seat in the party bar.
class Card:
	var id := 0
	## Under the name: ready or not, spectating, or empty.
	var status_text := ""
	var health := 0
	var max_health := 0
	## Its bar is green (ready in town, or active during a run).
	var bar_green := false
	## Its icon is dimmed under "D/C".
	var disconnected := false
