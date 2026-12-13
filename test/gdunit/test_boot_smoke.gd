# T3 boot smoke test: the main scene boots headless (OpenXR unavailable -> desktop simulator),
# reaches map selection, and plays the bundled song for a few seconds without script errors.
# GdUnit4 reports any script error raised during the test as a failure.
extends GdUnitTestSuite

const MAIN_SCENE := "res://game/BeepSaber_Game.tscn"
const BUNDLED_MAP := "res://game/data/maps/Songs/TheFatRat_Timelapse/"


func test_boots_to_map_selection() -> void:
	var runner := scene_runner(MAIN_SCENE)
	await runner.simulate_frames(30)
	var game := runner.scene() as BeepSaber_Game
	assert_object(game).is_not_null()
	assert_bool(vr.inVR).override_failure_message("headless run must not be in VR").is_false()
	assert_object(game.gamestate).is_same(game.gamestate_mapselection)
	# Desktop: both hands are SaberInputs driven by the simulator, not by XR.
	for hand: SaberInput in [game.left_controller, game.right_controller]:
		assert_object(hand.active_provider).is_instanceof(SimSaberInput)
	assert_object(vr.ui_controller()).is_same(game.right_controller)


func test_plays_bundled_song_for_three_seconds() -> void:
	var runner := scene_runner(MAIN_SCENE)
	await runner.simulate_frames(30)
	var game := runner.scene() as BeepSaber_Game
	var info := Map.load_map_info(BUNDLED_MAP)
	assert_object(info).is_not_null()
	assert_array(info.difficulty_beatmaps).is_not_empty()
	game.start_map(info, info.difficulty_beatmaps[0])
	assert_object(game.gamestate).is_same(game.gamestate_playing)
	# Real time: the song clock follows the audio driver (docs/TV_MODE_PLAN.md §1.5).
	await await_millis(3000)
	assert_bool(game.song_player.playing).is_true()
	assert_float(game.song_player.get_playback_position()).is_greater(1.5)
	assert_object(game.gamestate).is_same(game.gamestate_playing)


func _start_song(runner: GdUnitSceneRunner) -> BeepSaber_Game:
	await runner.simulate_frames(30)
	var game := runner.scene() as BeepSaber_Game
	var info := Map.load_map_info(BUNDLED_MAP)
	game.start_map(info, info.difficulty_beatmaps[0])
	await await_millis(1000)
	assert_object(game.gamestate).is_same(game.gamestate_playing)
	return game


func test_escape_pauses() -> void:
	var runner := scene_runner(MAIN_SCENE)
	var game: BeepSaber_Game = await _start_song(runner)
	runner.simulate_key_pressed(KEY_ESCAPE)
	await runner.simulate_frames(5)
	assert_object(game.gamestate).is_same(game.gamestate_paused)
	assert_bool(game.song_player.playing).is_false()


func test_simulator_by_key_pauses() -> void:
	# Key 7 = simulated B/Y on both hands; the left hand's B/Y pauses, as before Phase 2.
	var runner := scene_runner(MAIN_SCENE)
	var game: BeepSaber_Game = await _start_song(runner)
	runner.simulate_key_press(KEY_7)
	await runner.simulate_frames(5)
	runner.simulate_key_release(KEY_7)
	await runner.simulate_frames(2)
	assert_object(game.gamestate).is_same(game.gamestate_paused)


func test_saber_rides_on_its_hand() -> void:
	var runner := scene_runner(MAIN_SCENE)
	await runner.simulate_frames(10)
	var game := runner.scene() as BeepSaber_Game
	assert_object(game.left_saber.controller).is_same(game.left_controller)
	assert_object(game.right_saber.controller).is_same(game.right_controller)
	assert_object(game.right_ui_raycast.controller).is_same(game.right_controller)
	# The simulator keeps the hands in front of the camera.
	await runner.simulate_frames(5)
	var cam := vr.vrCamera.global_transform
	var local := cam.affine_inverse() * game.right_controller.global_transform.origin
	assert_vector(local).is_equal_approx(Vector3(0.2, -0.1, -0.4), Vector3(0.01, 0.01, 0.01))
