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
