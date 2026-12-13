# T3: the main scene with (fake) Joy-Cons connected: hands switch to the motion provider, minus
# pauses a song, the setup screen lists devices and assigns by button press.
extends GdUnitTestSuite

const MAIN_SCENE := "res://game/BeepSaber_Game.tscn"
const BUNDLED_MAP := "res://game/data/maps/Songs/TheFatRat_Timelapse/"

var src: FakeJoypadSource
var _saved_path: String


func before_test() -> void:
	_saved_path = Controllers.config_path
	Controllers.config_path = create_temp_dir("controllers_boot").path_join("controllers.cfg")
	if FileAccess.file_exists(Controllers.config_path):
		DirAccess.remove_absolute(Controllers.config_path)
	src = FakeJoypadSource.new()
	Controllers.use_source(src)


func after_test() -> void:
	Controllers.config_path = _saved_path
	Controllers.use_source(JoypadSource.new())


func _game(runner: GdUnitSceneRunner) -> BeepSaber_Game:
	await runner.simulate_frames(20)
	return runner.scene() as BeepSaber_Game


func test_joycons_drive_both_hands() -> void:
	src.connect_device(0, FakeJoypadSource.joycon("L", "l1"))
	src.connect_device(1, FakeJoypadSource.joycon("R", "r1"))
	var runner := scene_runner(MAIN_SCENE)
	var game: BeepSaber_Game = await _game(runner)
	assert_object(game.left_controller.active_provider).is_same(game.left_motion)
	assert_object(game.right_controller.active_provider).is_same(game.right_motion)
	assert_bool(is_instance_valid(game.controller_setup)).override_failure_message("setup should not auto-open when both hands are assigned").is_false()


func test_minus_pauses_song_and_grip_buttons_do_not() -> void:
	src.connect_device(0, FakeJoypadSource.joycon("L", "l1"))
	src.connect_device(1, FakeJoypadSource.joycon("R", "r1"))
	var runner := scene_runner(MAIN_SCENE)
	var game: BeepSaber_Game = await _game(runner)
	var info := Map.load_map_info(BUNDLED_MAP)
	game.start_map(info, info.difficulty_beatmaps[0])
	await await_millis(800)
	assert_bool(game.left_controller.in_song).is_true()
	for b in [JOY_BUTTON_LEFT_SHOULDER, JOY_BUTTON_PADDLE2, JOY_BUTTON_PADDLE4, JOY_BUTTON_DPAD_UP]:
		src.set_button(0, b, true)
	await runner.simulate_frames(10)
	assert_object(game.gamestate).is_same(game.gamestate_playing)
	src.set_button(0, JOY_BUTTON_BACK, true)  # minus
	await runner.simulate_frames(5)
	assert_object(game.gamestate).is_same(game.gamestate_paused)
	assert_bool(game.left_controller.in_song).is_false()


func test_setup_opens_when_a_hand_is_missing_and_assigns_by_button() -> void:
	src.connect_device(0, FakeJoypadSource.keyboard())
	src.connect_device(3, FakeJoypadSource.dualsense("ds"))
	var runner := scene_runner(MAIN_SCENE)
	var game: BeepSaber_Game = await _game(runner)
	assert_bool(is_instance_valid(game.controller_setup)).is_true()
	var setup := game.controller_setup
	assert_int(setup._rows.size()).is_equal(2)
	setup._start_capture("R")
	var ev := InputEventJoypadButton.new()
	ev.device = 3
	ev.button_index = JOY_BUTTON_A
	ev.pressed = true
	Input.parse_input_event(ev)
	await runner.simulate_frames(5)
	assert_int(Controllers.device_for_hand("R")).is_equal(3)
	assert_object(game.right_controller.active_provider).is_same(game.right_motion)
	# The keyboard can't be a saber.
	setup._start_capture("L")
	ev = InputEventJoypadButton.new()
	ev.device = 0
	ev.button_index = JOY_BUTTON_A
	ev.pressed = true
	Input.parse_input_event(ev)
	await runner.simulate_frames(5)
	assert_int(Controllers.device_for_hand("L")).is_equal(-1)
	setup.close()
	await runner.simulate_frames(2)
	assert_bool(is_instance_valid(game.controller_setup)).is_false()


func test_no_controllers_keeps_keyboard_and_no_popup() -> void:
	var runner := scene_runner(MAIN_SCENE)
	var game: BeepSaber_Game = await _game(runner)
	assert_object(game.right_controller.active_provider).is_instanceof(SimSaberInput)
	assert_bool(is_instance_valid(game.controller_setup)).is_false()
	runner.simulate_key_pressed(KEY_F2)
	await runner.simulate_frames(3)
	assert_bool(is_instance_valid(game.controller_setup)).is_true()
