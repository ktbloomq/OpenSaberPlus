# Device-to-world orientation of one motion controller (docs/TV_MODE_PLAN.md §2.2).
# GDScript port of the attitude part of tools/flick_lab/flick_lab.py (FlickDetector.step), which
# was validated on the 12 Dec 2026 Joy-Con recordings. World axes are Godot's: +Y up, +Z toward the
# player, -Z toward the screen.
#   - Integrates the gyro (rad/s, device frame) into a quaternion.
#   - While nearly still, nudges tilt toward the accelerometer's gravity (no yaw reference).
#   - Yaw has no reference: recenter() turns the world so a given device axis points at the screen.
extends RefCounted
class_name AttitudeFilter

const GRAVITY := 9.81

## Fraction of the tilt error removed per still sample (flick_lab: 0.2).
var tilt_gain := 0.2
## Still = |accel| within this of 1 g and |gyro| below still_gyro.
var still_accel_tolerance := 1.5
var still_gyro := 3.0
## Subtracted from every gyro sample (rad/s). Set by calibration or estimate_bias().
var gyro_bias := Vector3.ZERO

## Raw device->world rotation before the recenter yaw.
var q := Quaternion.IDENTITY
## Extra rotation about world +Y, set by recenter().
var yaw_offset := 0.0
var initialized := false


## Start from a still accelerometer reading: tilt from gravity (Godot's accel points down at
## rest); the initial yaw puts device +Z (SDL: toward the player) on world +Z.
func init_from_accel(accel: Vector3) -> void:
	if accel.length() < 1e-6:
		q = Quaternion.IDENTITY
	else:
		var q1 := _arc(-accel.normalized(), Vector3.UP)
		var f := q1 * Vector3.BACK
		var yaw := atan2(f.x, f.z) if Vector2(f.x, f.z).length() > 1e-3 else 0.0
		q = (Quaternion(Vector3.UP, -yaw) * q1).normalized()
	initialized = true


## One sensor sample. dt is the time since the previous distinct sample, in seconds.
func step(dt: float, gyro: Vector3, accel: Vector3) -> void:
	if not initialized:
		init_from_accel(accel)
		return
	var g := gyro - gyro_bias
	var m := g.length()
	if dt > 0.0 and m > 1e-9:
		q = (q * Quaternion(g / m, m * dt)).normalized()
	var an := accel.length()
	if absf(an - GRAVITY) < still_accel_tolerance and m < still_gyro:
		var c := _arc(q * (accel / an), Vector3.DOWN)
		q = (Quaternion.IDENTITY.slerp(c, tilt_gain) * q).normalized()


## Device->world rotation including the recenter yaw.
func world_q() -> Quaternion:
	return Quaternion(Vector3.UP, yaw_offset) * q


## World direction of a device-frame axis.
func world_axis(device_axis: Vector3) -> Vector3:
	return world_q() * device_axis


## World angular velocity (rad/s) for a device-frame gyro sample.
func world_rate(gyro: Vector3) -> Vector3:
	return world_q() * (gyro - gyro_bias)


## Turn the world about +Y so that device_axis points at the screen (-Z) horizontally.
## Returns false (and changes nothing) if the axis is too close to vertical to have a heading.
func recenter(device_axis: Vector3) -> bool:
	var b := world_axis(device_axis)
	if Vector2(b.x, b.z).length() < 0.3:
		return false
	yaw_offset = wrapf(yaw_offset + atan2(b.x, -b.z), -PI, PI)
	return true


## Mean of gyro samples taken while the controller lies still.
static func estimate_bias(gyro_samples: Array[Vector3]) -> Vector3:
	if gyro_samples.is_empty():
		return Vector3.ZERO
	var s := Vector3.ZERO
	for g in gyro_samples:
		s += g
	return s / gyro_samples.size()


## Shortest rotation taking unit vector a onto unit vector b (handles opposite vectors).
static func _arc(a: Vector3, b: Vector3) -> Quaternion:
	var d := a.dot(b)
	if d > 0.999999:
		return Quaternion.IDENTITY
	if d < -0.999999:
		var axis := a.cross(Vector3.RIGHT)
		if axis.length() < 1e-3:
			axis = a.cross(Vector3.UP)
		return Quaternion(axis.normalized(), PI)
	return Quaternion(a, b)


## Rotation taking the hand-local pointing axis (where the saber/laser points in the hand node's
## frame) onto device_axis.
static func hand_to_device(device_axis: Vector3, hand_axis := Vector3.FORWARD) -> Quaternion:
	return _arc(hand_axis.normalized(), device_axis.normalized())


## True when the last sample looked still enough to trust the accelerometer for tilt.
static func is_still(gyro: Vector3, accel: Vector3) -> bool:
	return gyro.length() < 0.5 and absf(accel.length() - GRAVITY) < 1.0
