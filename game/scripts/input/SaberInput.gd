# One per hand. The device-independent input that all gameplay and UI code talks to: pose (this
# node's transform), buttons with edge detection, the saber's movement volume and rumble.
# Replaces the old XR-node controller script (CLAUDE.md finding #6).
#
# Button roles (mapping per device lives in the providers):
#   trigger  select / click in menus        (XR trigger, simulator left-click / 0)
#   ax       primary face button            (XR A/X, simulator 1)
#   by       secondary face button          (XR B/Y, simulator 7)
#   menu     system/menu button             (XR menu)
# Pause is pause_just_pressed() on the left hand, or the "pause" InputMap action (Escape, Start/+, Back/-).
extends Node3D
class_name SaberInput

## Providers in priority order. The first one whose is_active() is true drives this hand.
var providers: Array[SaberInputProvider] = []
var active_provider: SaberInputProvider = null

var ax := false
var ax_last_frame := false
var by := false
var by_last_frame := false
var trigger := false
var trigger_last_frame := false
var menu := false
var menu_last_frame := false

var movement_aabb := AABB()

## True while a song is playing. Motion providers then report only pause (docs/TV_MODE_PLAN.md).
var in_song := false

var _is_simple_rumbling := false
var _rumble_duration_remaining := 0.0


func _ready() -> void:
	# Update before the game and UI read the buttons in the same physics tick.
	process_physics_priority = -10
	process_priority = -10


## Adds a provider. Lower index = higher priority; by default it goes last.
func add_provider(p: SaberInputProvider, at_front := false) -> void:
	if p in providers:
		return
	if at_front:
		providers.push_front(p)
	else:
		providers.append(p)


func remove_provider(p: SaberInputProvider) -> void:
	providers.erase(p)
	if active_provider == p:
		active_provider = null


func _select_provider() -> SaberInputProvider:
	for p in providers:
		if p.is_active():
			return p
	return null


## Called by providers from read_buttons().
func set_raw_buttons(trigger_down: bool, ax_down: bool, by_down: bool, menu_down: bool) -> void:
	trigger = trigger_down
	ax = ax_down
	by = by_down
	menu = menu_down


func ax_pressed() -> bool:
	return ax

func ax_just_pressed() -> bool:
	return ax and not ax_last_frame

func ax_just_released() -> bool:
	return ax_last_frame and not ax

func by_pressed() -> bool:
	return by

func by_just_pressed() -> bool:
	return by and not by_last_frame

func by_just_released() -> bool:
	return by_last_frame and not by

func menu_pressed() -> bool:
	return menu

func menu_just_pressed() -> bool:
	return menu and not menu_last_frame

func menu_just_released() -> bool:
	return menu_last_frame and not menu

func trigger_pressed() -> bool:
	return trigger

func trigger_just_pressed() -> bool:
	return trigger and not trigger_last_frame

func trigger_just_released() -> bool:
	return trigger_last_frame and not trigger

func pause_just_pressed() -> bool:
	return by_just_pressed() or menu_just_pressed()


## Direction the saber (and its menu laser) points, in this node's local frame. The LightSaber
## child is tilted (-48 deg about X for VR grips), so this is not simply -Z.
func pointing_axis() -> Vector3:
	for c in get_children():
		if c is LightSaber:
			return ((c as Node3D).transform.basis * Vector3.UP).normalized()
	return Vector3.FORWARD


func get_thumbstick() -> Vector2:
	return active_provider.get_thumbstick() if active_provider else Vector2.ZERO


func reset_movement_aabb() -> void:
	movement_aabb = AABB(global_transform.origin, Vector3.ZERO)


func simple_rumble(intensity: float, duration: float) -> void:
	_rumble_duration_remaining = duration
	_is_simple_rumbling = true
	if active_provider:
		active_provider.rumble(intensity, duration)

func is_simple_rumbling() -> bool:
	return _is_simple_rumbling


func _update_rumble(dt: float) -> void:
	if _rumble_duration_remaining > 0.0:
		_rumble_duration_remaining -= dt
	if _rumble_duration_remaining <= 0.0:
		_rumble_duration_remaining = 0.0
		_is_simple_rumbling = false


func _process(_dt: float) -> void:
	if active_provider:
		active_provider.update_pose(self)


func _physics_process(dt: float) -> void:
	tick(dt, not Scoreboard.paused)


## One physics step. Public so tests can drive it without the scene tree.
func tick(dt: float, track_movement := true) -> void:
	var p := _select_provider()
	var switched := p != active_provider
	active_provider = p
	if p:
		p.update_pose(self)
	if track_movement:
		movement_aabb = movement_aabb.expand(global_transform.origin)
	if p == null:
		return
	_update_rumble(dt)
	ax_last_frame = ax
	by_last_frame = by
	menu_last_frame = menu
	trigger_last_frame = trigger
	p.read_buttons(self)
	if switched:
		# A button already held when a provider takes over is not a fresh press
		# (the old controller script's "first_time" logic, generalised).
		ax_last_frame = ax
		by_last_frame = by
		menu_last_frame = menu
		trigger_last_frame = trigger
