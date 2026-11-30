extends RefCounted
## Decides how far in the past to draw, and blends two snapshots for that
## moment. Nothing is predicted: everything, your own player included, is
## drawn between snapshots that have already arrived.

## NONE before the first snapshot; PROVISIONAL when seeded from a stalled frame
## before any unstalled arrival; SYNCED once an unstalled arrival is timed.
enum Clock {
	NONE,
	PROVISIONAL,
	SYNCED,
}

const WorldView := preload("res://client/world_view.gd")

## How far back arrival times count when sizing the delay. Longer
## remembers hiccups that are further apart; shorter recovers sooner once the
## link steadies.
const TRANSIT_WINDOW_SEC := 3.0
# How fast the delay grows and shrinks, in seconds per second: growing plays
# at 96% speed, shrinking at 102%, both meant to be too little to notice.
# A late snapshot grows the delay by pausing instead (see update()).
const RISE := 0.04
const FALL := 0.02
## A target this close to the delay is left alone, so the wobble of frames
## and server sends (up to about a tick, even on localhost) doesn't keep
## nudging the playback speed.
const DEAD_ZONE_SEC := GameTime.TICK_SEC
## One long frame (a hidden tab, a stall) mustn't move the delay all at
## once. This is a few normal frames.
const MAX_STEP_SEC := 0.1
## The least the drawing lags the newest snapshots when adapting, and where
## it starts before snapshots have sized it. On a good link the target sits
## below it, so the delay stays put instead of following the wobble of frames
## and server sends; that also covers frame timing.
const MIN_DELAY_SEC := 0.06
## A gap between frames this long means the game loop stalled, as in a hidden
## tab, an unfocused window or a slow startup frame. Snapshots handed over
## after it may have waited in a queue, so their arrival times say nothing
## about the link.
const STALL_SEC := MIN_DELAY_SEC
## The most the drawing lags the newest snapshots when adapting. Past it, a
## worse link shows as freezes instead of more delay.
const MAX_DELAY_SEC := 0.25
## How far each snapshot moves the clock toward its own reading: a small step,
## so jitter averages out.
const CLOCK_SMOOTHING := 0.05
## A reading this far off resets the clock, since smoothing would need seconds
## to get there.
const CLOCK_RESET_SEC := 0.25
## How much each snapshot moves the jitter estimate: 1/16, as RTP's
## interarrival jitter does (RFC 3550, section 6.4.1).
const JITTER_GAIN := 1.0 / 16

## Keep the delay at [member delay_sec] instead of adapting it.
var fixed := false
## The fixed delay, and the starting one when adapting.
var delay_sec := MIN_DELAY_SEC

## Oldest first.
var _snaps: Array[WorldView] = []
## Oldest first.
var _transits: Array[Transit] = []
## Server time minus local time, smoothed.
var _clock_offset := 0.0
var _clock := Clock.NONE
## Added to local time to get the time drawn.
var _render_offset := 0.0
## Moving toward the target, which continues until it's reached even
## inside [constant DEAD_ZONE_SEC].
var _correcting := false
## When [method update] last ran, to spot a stalled game loop.
var _last_update_at := -INF
## The smoothed change in transit time from one snapshot to the next, in
## seconds: how unevenly snapshots arrive.
var _jitter := 0.0


static func time_of(snap: WorldView) -> float:
	return GameTime.seconds(snap.tick)


## [param a] and [param b] blended [param t] of the way from a to b. What
## changes smoothly blends: positions, a unit's facing, and a charge's
## wind-up or slain fade held in both. Everything else comes from b, since
## the blended positions are already moving toward b's; an event in b (a hit,
## a swing) then shows as the motion it causes starts.
static func _blend(a: WorldView, b: WorldView, t: float) -> WorldView:
	var blended := WorldView.new()
	blended.tick = b.tick
	blended.run_ticks_left = b.run_ticks_left
	# The room comes with the layout, from the same snapshot.
	blended.layout_number = b.layout_number
	blended.door_bits = b.door_bits
	blended.room_cleared = b.room_cleared
	blended.graphics_seed = b.graphics_seed
	for pb in b.players:
		var pa := a.find_player(pb.id)
		if not pa:
			pa = pb
		var p := pb.copy()
		p.pos = pa.pos.lerp(pb.pos, t)
		blended.players.append(p)
	for db in b.units:
		var da := a.find_unit(db.id)
		if not da:
			da = db
		var d := db.copy()
		d.pos = da.pos.lerp(db.pos, t)
		d.facing = Vector2.from_angle(lerp_angle(da.facing.angle(), db.facing.angle(), t))
		if da.charge_windup_ticks_left > 0 and db.charge_windup_ticks_left > 0:
			d.charge_windup_ticks_left = lerpf(
					da.charge_windup_ticks_left, db.charge_windup_ticks_left, t)
		if da.fade_ticks_left > 0 and db.fade_ticks_left > 0:
			d.fade_ticks_left = lerpf(da.fade_ticks_left, db.fade_ticks_left, t)
		blended.units.append(d)
	for sb in b.projectiles:
		var sa := a.find_projectile(sb.id)
		var s := sb.copy()
		if sa:
			s.pos = sa.pos.lerp(sb.pos, t)
		blended.projectiles.append(s)
	return blended


## Returns false for a snapshot no newer than one already held, though a
## late one still sizes the delay. The first snapshot of a new world replaces
## the old world's, so nothing from it (a swing, a flash) is drawn after the
## world moves on. A snapshot handed over after a stall is drawn but doesn't
## size the delay or the clock.
func add(snap: WorldView, now: float) -> bool:
	if _snaps.any(func(held: WorldView) -> bool: return held.tick == snap.tick):
		return false
	var stalled := _last_update_at > -INF and now - _last_update_at > STALL_SEC
	# A late snapshot is no use to draw, but its arrival is exactly what the
	# delay has to cover, so it's timed first.
	if not stalled:
		_time_arrival(snap, now)
	elif _clock == Clock.NONE or (
			_clock == Clock.PROVISIONAL and (_snaps.is_empty() or snap.tick > _snaps[-1].tick)):
		# Re-anchor to the newest snapshot in a stalled startup batch without
		# polluting the transit window or jitter estimate.
		_clock_offset = time_of(snap) - now
		_render_offset = _clock_offset - delay_sec
		_clock = Clock.PROVISIONAL
	if not _snaps.is_empty() and snap.tick < _snaps[-1].tick:
		return false
	if not _snaps.is_empty() and snap.layout_number != _snaps[-1].layout_number:
		_snaps.clear()
	_snaps.append(snap)
	return true


func _time_arrival(snap: WorldView, now: float) -> void:
	var offset := time_of(snap) - now
	if _clock != Clock.SYNCED or absf(offset - _clock_offset) > CLOCK_RESET_SEC:
		_clock_offset = offset
		_render_offset = _clock_offset - delay_sec
		_clock = Clock.SYNCED
		_correcting = false
		_transits.clear()
		_transits.append(Transit.new(now, offset))
		return
	if not _transits.is_empty():
		var change := absf(offset - _transits[-1].offset)
		_jitter += (change - _jitter) * JITTER_GAIN
	_transits.append(Transit.new(now, offset))
	_clock_offset = lerpf(_clock_offset, offset, CLOCK_SMOOTHING)


## Moves the delay toward one snapshot interval behind the latest-arriving
## snapshot of the last few seconds, so the next snapshot is there when
## needed. It drifts rather than jumps, so motion only speeds up or slows
## down a little, and keeps between [constant MIN_DELAY_SEC] and
## [constant MAX_DELAY_SEC]. When
## drawing reaches the newest snapshot, it pauses there until the next one
## arrives, so a late snapshot shows as a freeze that resumes where it
## stopped; at the max delay it can't pause, and drawing jumps ahead instead.
## After a stalled frame it doesn't pause: no snapshots arrived because the
## game loop wasn't running (a hidden tab), not because they were late.
func update(now: float, delta: float) -> void:
	var stalled := _last_update_at > -INF and now - _last_update_at > STALL_SEC
	_last_update_at = now
	while not _transits.is_empty() and _transits[0].arrival < now - TRANSIT_WINDOW_SEC:
		_transits.pop_front()
	if _clock == Clock.NONE:
		return
	if fixed:
		_render_offset = _clock_offset - delay_sec
		return
	# Nothing timed lately, as after a hidden tab: keep the delay it had.
	if _transits.is_empty():
		return
	var latest: float = _transits.reduce(
			func(m: float, t: Transit) -> float: return minf(m, t.offset), INF)
	var deepest := _clock_offset - MAX_DELAY_SEC
	var shallowest := _clock_offset - MIN_DELAY_SEC
	var target := clampf(latest - GameTime.TICK_SEC, deepest, shallowest)
	if absf(target - _render_offset) > DEAD_ZONE_SEC:
		_correcting = true
	if _correcting:
		var step := minf(delta, MAX_STEP_SEC)
		if target < _render_offset:
			_render_offset = maxf(target, _render_offset - RISE * step)
		else:
			_render_offset = minf(target, _render_offset + FALL * step)
		_correcting = not is_equal_approx(_render_offset, target)
	var newest := time_of(_snaps[-1])
	if now + _render_offset > newest and not stalled:
		_render_offset = newest - now
	_render_offset = maxf(_render_offset, deepest)


## How unevenly snapshots arrive: the smoothed difference in delay between
## one snapshot and the next. 0 for a perfectly steady link.
func jitter_ms() -> int:
	return roundi(_jitter * 1000.0)


## How far behind the newest snapshots the drawing is.
func delay_ms() -> int:
	return roundi((_clock_offset - _render_offset) * 1000.0)


## What to draw at [param now]; null before the first snapshot.
func view(now: float) -> WorldView:
	if _snaps.is_empty():
		return null
	var render_time := now + _render_offset
	# Keep two to blend between.
	while _snaps.size() > 2 and time_of(_snaps[1]) <= render_time:
		_snaps.pop_front()
	var a := _snaps[0]
	if _snaps.size() == 1 or render_time <= time_of(a):
		return a
	var b := _snaps[1]
	var t := clampf(inverse_lerp(time_of(a), time_of(b), render_time), 0.0, 1.0)
	return _blend(a, b, t)


## For a new connection: its clock and snapshots start over.
func reset() -> void:
	_snaps.clear()
	_transits.clear()
	_clock = Clock.NONE
	_correcting = false
	_jitter = 0.0


## When a snapshot arrived, and how far its server time was ahead of then.
class Transit:
	var arrival: float
	var offset: float

	func _init(at: float, ahead: float) -> void:
		arrival = at
		offset = ahead
