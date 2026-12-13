# Wrist-flick detector for one motion controller (docs/TV_MODE_PLAN.md §2.3). GDScript port of
# tools/flick_lab/flick_lab.py (FlickDetector), which set the baselines on the Joy-Con fixtures.
# Reads the hand's AttitudeFilter (so recentering helps gestures too) but never writes to it: its
# yaw self-correction is private (yaw_corr). Writing it into the shared filter swung the visible
# saber/pointer by up to 180 deg over a song (H4, 13 Dec 2026).
#   - Flick: |w| rises above ON and falls below OFF, or is split at a |w| valley when the swipe
#     reverses (fast down/up streams).
#   - Direction: tip velocity of a saber pointing at the screen, w_world x (0,0,-1) = (-w.y, w.x),
#     |w|-weighted over the samples at or above half the peak. (+x right, +y up on screen.)
#   - Yaw self-correction after each mostly-vertical-plane flick: its rotation axis should be
#     horizontal-right (world X); the mod-180 error is fed back into yaw_corr with yaw_gain.
#     Reset on recenter and at the start of each song.
extends RefCounted
class_name FlickDetector

var on_threshold := 6.0        # rad/s
var off_threshold := 3.0
var refractory_usec := 60_000
var yaw_gain := 0.3
var min_horizontal := 0.6
var valley_frac := 0.7

## Detected flicks not yet taken by the game: {t_usec, peak, dir: Vector2, dur_usec}
var pending: Array[Dictionary] = []
var total := 0
## Extra yaw (rad, about world up) applied on top of the filter, for gesture directions only.
var yaw_corr := 0.0

var _cur: Array = []            # samples [t, m, swipe: Vector2, w: Vector3]
var _active := false
var _last_end := -1_000_000_000


## Feed one distinct sensor sample, after filter.step() has integrated it.
func feed(t_usec: int, gyro: Vector3, filter: AttitudeFilter) -> void:
	var w := Quaternion(Vector3.UP, yaw_corr) * filter.world_rate(gyro)
	var m := (gyro - filter.gyro_bias).length()
	var s := [t_usec, m, Vector2(-w.y, w.x), w]
	if not _active:
		if m > on_threshold and t_usec - _last_end > refractory_usec:
			_cur = [s]
			_active = true
		return
	_cur.append(s)
	if m < off_threshold:
		_emit(filter)
		_last_end = t_usec
		_cur = []
		_active = false
	elif valley_frac > 0.0:
		_split_on_valley(filter)


func _split_on_valley(filter: AttitudeFilter) -> void:
	if _cur.size() < 4 or float((_cur[-1] as Array)[1]) <= on_threshold:
		return
	var pk := 0
	for i in _cur.size():
		if float((_cur[i] as Array)[1]) > float((_cur[pk] as Array)[1]):
			pk = i
	var v := pk
	for i in range(pk, _cur.size()):
		if float((_cur[i] as Array)[1]) < float((_cur[v] as Array)[1]):
			v = i
	if v == pk or v == _cur.size() - 1:
		return
	var valley := float((_cur[v] as Array)[1])
	if valley >= valley_frac * float((_cur[pk] as Array)[1]) or float((_cur[-1] as Array)[1]) <= valley / valley_frac:
		return
	var seg := _cur.slice(0, v + 1)
	var rest := _cur.slice(v + 1)
	if _weighted_swipe(seg).dot(_weighted_swipe(rest)) < 0.0:
		_cur = seg
		_emit(filter)
		_cur = rest


static func _weighted_swipe(samples: Array) -> Vector2:
	var acc := Vector2.ZERO
	for x: Array in samples:
		acc += (x[2] as Vector2) * float(x[1])
	return acc


func _emit(filter: AttitudeFilter) -> void:
	if _cur.is_empty():
		return
	var pk := _cur[0] as Array
	for x: Array in _cur:
		if float(x[1]) > float(pk[1]):
			pk = x
	var dir := Vector2.ZERO
	var h := Vector3.ZERO
	for x: Array in _cur:
		if float(x[1]) >= 0.5 * float(pk[1]):
			dir += (x[2] as Vector2) * float(x[1])
			h += (x[3] as Vector3) * float(x[1])
	pending.append({"t_usec": int(pk[0]), "peak": float(pk[1]), "dir": dir,
		"dur_usec": int((_cur[-1] as Array)[0]) - int((_cur[0] as Array)[0])})
	total += 1
	var tot := h.length()
	if yaw_gain > 0.0 and tot > 0.0 and Vector2(h.x, h.z).length() / tot > min_horizontal:
		var alpha := atan2(h.z, h.x)
		var delta := 0.5 * atan2(sin(2.0 * alpha), cos(2.0 * alpha))
		yaw_corr = wrapf(yaw_corr + delta * yaw_gain, -PI, PI)


func take() -> Array[Dictionary]:
	var out := pending
	pending = []
	return out


## The judge found this hand's gestures mirrored up/down: turn the gesture frame 180 deg.
func flip() -> void:
	yaw_corr = wrapf(yaw_corr + PI, -PI, PI)


func reset_yaw() -> void:
	yaw_corr = 0.0


func reset() -> void:
	pending.clear()
	_cur.clear()
	_active = false
