# Desktop keyboard/mouse provider, filled in by Feature_VRSimulator (it owns the key handling and
# the camera-relative virtual controller nodes).
extends SaberInputProvider
class_name SimSaberInput

var target: Node3D
var trigger := false
var ax := false
var by := false
var menu := false


func is_active() -> bool:
	return not vr.inVR


func update_pose(hand: SaberInput) -> void:
	if is_instance_valid(target):
		hand.global_transform = target.global_transform


func read_buttons(hand: SaberInput) -> void:
	hand.set_raw_buttons(trigger, ax, by, menu)
