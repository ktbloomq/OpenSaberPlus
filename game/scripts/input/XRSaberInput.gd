# Drives a SaberInput from an OpenXR controller. Unmaintained: XR is treated as abandoned
# (docs/TV_MODE_PLAN.md §0); kept so VR builds still boot.
extends SaberInputProvider
class_name XRSaberInput

var xr: XRController3D


func _init(controller: XRController3D) -> void:
	xr = controller


func is_active() -> bool:
	return is_instance_valid(xr) and xr.get_is_active()


func update_pose(hand: SaberInput) -> void:
	hand.global_transform = xr.global_transform
	hand.visible = xr.visible  # follows XRController3D.show_when_tracked


func read_buttons(hand: SaberInput) -> void:
	hand.set_raw_buttons(
		xr.is_button_pressed(&"trigger") or xr.is_button_pressed(&"select_button"),
		xr.is_button_pressed(&"ax_button"),
		xr.is_button_pressed(&"by_button"),
		xr.is_button_pressed(&"menu_button"))


func get_thumbstick() -> Vector2:
	return xr.get_vector2(&"primary")


func rumble(intensity: float, duration: float) -> void:
	xr.trigger_haptic_pulse(&"haptic", 20, intensity, duration, 0)
