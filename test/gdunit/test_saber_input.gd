# T1: SaberInput edge detection, provider priority and handover, rumble bookkeeping, movement volume.
extends GdUnitTestSuite


class FakeProvider extends SaberInputProvider:
	var active := true
	var trigger := false
	var ax := false
	var by := false
	var menu := false
	var pose := Transform3D.IDENTITY
	var rumbles: Array = []

	func is_active() -> bool:
		return active

	func update_pose(hand: SaberInput) -> void:
		hand.transform = pose

	func read_buttons(hand: SaberInput) -> void:
		hand.set_raw_buttons(trigger, ax, by, menu)

	func get_thumbstick() -> Vector2:
		return Vector2(0, 0.5)

	func rumble(intensity: float, duration: float) -> void:
		rumbles.append([intensity, duration])


const DT := 1.0 / 72.0
var hand: SaberInput
var fake: FakeProvider


func before_test() -> void:
	hand = auto_free(SaberInput.new())
	add_child(hand)
	# Drive ticks by hand only.
	hand.set_physics_process(false)
	hand.set_process(false)
	fake = FakeProvider.new()
	hand.add_provider(fake)
	hand.tick(DT)


func test_press_is_just_pressed_for_exactly_one_tick() -> void:
	fake.trigger = true
	hand.tick(DT)
	assert_bool(hand.trigger_just_pressed()).is_true()
	assert_bool(hand.trigger_pressed()).is_true()
	hand.tick(DT)
	assert_bool(hand.trigger_just_pressed()).is_false()
	assert_bool(hand.trigger_pressed()).is_true()
	fake.trigger = false
	hand.tick(DT)
	assert_bool(hand.trigger_just_released()).is_true()
	hand.tick(DT)
	assert_bool(hand.trigger_just_released()).is_false()


func test_each_button_is_independent() -> void:
	fake.ax = true
	hand.tick(DT)
	assert_bool(hand.ax_just_pressed()).is_true()
	assert_bool(hand.by_just_pressed()).is_false()
	assert_bool(hand.menu_just_pressed()).is_false()
	assert_bool(hand.trigger_just_pressed()).is_false()


func test_pause_is_by_or_menu() -> void:
	fake.by = true
	hand.tick(DT)
	assert_bool(hand.pause_just_pressed()).is_true()
	fake.by = false
	hand.tick(DT)
	fake.menu = true
	hand.tick(DT)
	assert_bool(hand.pause_just_pressed()).is_true()
	hand.tick(DT)
	assert_bool(hand.pause_just_pressed()).is_false()


func test_first_active_provider_wins() -> void:
	var second := FakeProvider.new()
	second.pose = Transform3D(Basis.IDENTITY, Vector3(1, 2, 3))
	hand.add_provider(second)
	hand.tick(DT)
	assert_object(hand.active_provider).is_same(fake)
	fake.active = false
	hand.tick(DT)
	assert_object(hand.active_provider).is_same(second)
	assert_vector(hand.transform.origin).is_equal(Vector3(1, 2, 3))


func test_button_held_during_handover_is_not_a_new_press() -> void:
	var second := FakeProvider.new()
	second.trigger = true
	hand.add_provider(second)
	fake.active = false
	hand.tick(DT)
	assert_bool(hand.trigger_pressed()).is_true()
	assert_bool(hand.trigger_just_pressed()).is_false()


func test_no_active_provider_keeps_state_and_pose() -> void:
	fake.pose = Transform3D(Basis.IDENTITY, Vector3(0, 1, 0))
	fake.ax = true
	hand.tick(DT)
	fake.active = false
	hand.tick(DT)
	assert_object(hand.active_provider).is_null()
	assert_vector(hand.transform.origin).is_equal(Vector3(0, 1, 0))
	assert_bool(hand.ax_pressed()).is_true()


func test_rumble_reaches_provider_and_expires() -> void:
	hand.simple_rumble(0.75, 0.1)
	assert_array(fake.rumbles).is_equal([[0.75, 0.1]])
	assert_bool(hand.is_simple_rumbling()).is_true()
	for i in 8:
		hand.tick(DT)
	assert_bool(hand.is_simple_rumbling()).is_false()


func test_movement_aabb_tracks_pose_and_resets() -> void:
	hand.reset_movement_aabb()
	fake.pose = Transform3D(Basis.IDENTITY, Vector3(1, 0, 0))
	hand.tick(DT)
	fake.pose = Transform3D(Basis.IDENTITY, Vector3(-1, 0.5, 0))
	hand.tick(DT)
	assert_float(hand.movement_aabb.get_longest_axis_size()).is_equal_approx(2.0, 0.0001)
	fake.pose = Transform3D(Basis.IDENTITY, Vector3(5, 0, 0))
	hand.tick(DT, false)  # paused: no tracking
	assert_float(hand.movement_aabb.get_longest_axis_size()).is_equal_approx(2.0, 0.0001)
	hand.reset_movement_aabb()
	assert_float(hand.movement_aabb.get_longest_axis_size()).is_equal(0.0)


func test_thumbstick_comes_from_active_provider() -> void:
	assert_vector(hand.get_thumbstick()).is_equal(Vector2(0, 0.5))
	fake.active = false
	hand.tick(DT)
	assert_vector(hand.get_thumbstick()).is_equal(Vector2.ZERO)
