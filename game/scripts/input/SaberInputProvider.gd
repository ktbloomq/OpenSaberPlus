# Base class for everything that can drive a SaberInput hand: XR controllers, the desktop
# simulator, and later Joy-Cons, trace replay and test bots (docs/TV_MODE_PLAN.md §2.1).
# A provider only reports raw state. Edge detection (just_pressed/released), rumble bookkeeping and
# the movement volume live in SaberInput, so every provider behaves the same to gameplay code.
extends RefCounted
class_name SaberInputProvider


## True while this provider has live data. SaberInput uses the first active provider in its list.
func is_active() -> bool:
	return true


## Move/rotate the hand. Called from SaberInput._process and _physics_process.
@warning_ignore("unused_parameter")
func update_pose(hand: SaberInput) -> void:
	pass


## Write the current raw button state with hand.set_raw_buttons(). Called once per physics tick.
@warning_ignore("unused_parameter")
func read_buttons(hand: SaberInput) -> void:
	pass


## Thumbstick/scroll axis, or Vector2.ZERO if the device has none.
func get_thumbstick() -> Vector2:
	return Vector2.ZERO


## Start a haptic pulse. SaberInput tracks the duration itself.
@warning_ignore("unused_parameter")
func rumble(intensity: float, duration: float) -> void:
	pass
