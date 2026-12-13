# T3: TV-mode gameplay headless. Fake Joy-Cons make the game pick TV mode; scripted "bots" inject
# gestures into TvPlay at the right song times (docs/TV_MODE_PLAN.md Phase 4).
extends GdUnitTestSuite

const MAIN_SCENE := "res://game/BeepSaber_Game.tscn"
const BUNDLED_MAP := "res://game/data/maps/Songs/TheFatRat_Timelapse/"  # 127 BPM, Easy, 33 walls
const PLAY_S := 20.0  # first 13 swings: down cuts, then left/right/down mixes

var src: FakeJoypadSource
var _saved_path: String


func before_test() -> void:
	_saved_path = Controllers.config_path
	Controllers.config_path = create_temp_dir("controllers_tv").path_join("controllers.cfg")
	if FileAccess.file_exists(Controllers.config_path):
		DirAccess.remove_absolute(Controllers.config_path)
	src = FakeJoypadSource.new()
	Controllers.use_source(src)
	src.connect_device(0, FakeJoypadSource.joycon("L", "l1"))
	src.connect_device(1, FakeJoypadSource.joycon("R", "r1"))


func after_test() -> void:
	Controllers.config_path = _saved_path
	Controllers.use_source(JoypadSource.new())


func _start(runner: GdUnitSceneRunner) -> BeepSaber_Game:
	await runner.simulate_frames(20)
	var game := runner.scene() as BeepSaber_Game
	var info := Map.load_map_info(BUNDLED_MAP)
	game.start_map(info, info.difficulty_beatmaps[0])
	return game


## Plays PLAY_S seconds; bot(swing) -> Array of [dt, dir] gestures relative to the swing time.
func _play(runner: GdUnitSceneRunner, game: BeepSaber_Game, bot: Callable) -> Dictionary:
	var tv := game.tv_play
	var done := {}
	var t_end := Time.get_ticks_msec() + int(PLAY_S * 1000)
	var queued: Array[Dictionary] = []
	while Time.get_ticks_msec() < t_end:
		var now := game.song_time()
		for s in tv.judge.swings:
			if float(s["time"]) - 0.35 > now:
				break
			if not done.has(s["id"]):
				done[s["id"]] = true
				var hand := "L" if int(s["color"]) == 0 else "R"
				for g: Array in bot.call(s):
					queued.append({"hand": hand, "t": float(s["time"]) + float(g[0]), "dir": g[1], "peak": 12.0})
		var still: Array[Dictionary] = []
		for q in queued:
			if float(q["t"]) <= now:
				tv.injected.append(q)
			else:
				still.append(q)
		queued = still
		await runner.simulate_frames(1)
	var judged := tv.judge.swings.filter(func(s: Dictionary) -> bool: return int(s["state"]) != FlickJudge.LIVE)
	return {"judged": judged.size(), "hits": tv.hits, "misses": tv.misses}


static func _dir_or_down(s: Dictionary) -> Vector2:
	var d := s["dir"] as Vector2
	return Vector2(0, -1) if d == Vector2.ZERO else d  # screen y-up


func test_tv_mode_starts_without_sabers_bombs_or_walls() -> void:
	var runner := scene_runner(MAIN_SCENE)
	var game: BeepSaber_Game = await _start(runner)
	await runner.simulate_frames(10)
	assert_bool(TvPlay.active).is_true()
	assert_bool(game.is_tv_mode()).is_true()
	assert_array(Map.obstacle_stack).is_empty()
	assert_bool(game.left_saber.is_visible_in_tree() or game.right_saber.is_visible_in_tree()).override_failure_message("no saber (not even a hilt) in TV songs").is_false()
	assert_array(Map.bomb_stack).is_empty()
	assert_int(Highscores.get_rank_key(1) & Constants.DIFFICULTY_TV_GESTURES).is_not_equal(0)
	# Global audio offset shifts the song clock used for notes and judging.
	var before := game.song_time() - game.song_player.get_playback_position()
	Settings.audio_offset_ms = 100
	var after := game.song_time() - game.song_player.get_playback_position()
	Settings.audio_offset_ms = 0
	assert_float(before - after).is_equal_approx(0.1, 0.02)
	assert_int(Highscores.get_rank_key(1) & Constants.DIFFICULTY_BOMBS).is_equal(0)


func test_perfect_bot_cuts_every_note() -> void:
	var runner := scene_runner(MAIN_SCENE)
	var game: BeepSaber_Game = await _start(runner)
	var r := await _play(runner, game, func(s: Dictionary) -> Array: return [[0.02, _dir_or_down(s)]])
	prints("perfect bot", r)
	var targeted := game.tv_play._targeted.filter(func(n: BeepCube) -> bool: return is_instance_valid(n) and n.mi.scale.x > 1.1)
	assert_int(targeted.size()).override_failure_message("upcoming notes should be highlighted").is_greater(0)
	assert_int(int(r["judged"])).is_greater_equal(10)
	assert_int(int(r["misses"])).is_equal(0)
	assert_int(int(r["hits"])).is_equal(int(r["judged"]))
	assert_int(Scoreboard.points).is_greater(0)
	assert_int(Scoreboard.combo).is_greater(5)


func test_wrong_direction_bot_cuts_nothing() -> void:
	var runner := scene_runner(MAIN_SCENE)
	var game: BeepSaber_Game = await _start(runner)
	# 90 degrees off. (Exactly opposite would look like an upside-down controller, which the
	# judge's sign recovery is designed to fix after 3 flicks.) Dots accept anything: skip them.
	var r := await _play(runner, game, func(s: Dictionary) -> Array:
		return [] if (s["dir"] as Vector2) == Vector2.ZERO else [[0.0, (s["dir"] as Vector2).rotated(PI / 2)]])
	prints("wrong-direction bot", r)
	assert_int(int(r["hits"])).is_equal(0)
	assert_int(int(r["misses"])).is_equal(int(r["judged"]))
	assert_int(Scoreboard.combo).is_equal(0)


func test_upside_down_controller_is_recovered_after_three_flicks() -> void:
	var runner := scene_runner(MAIN_SCENE)
	var game: BeepSaber_Game = await _start(runner)
	var r := await _play(runner, game, func(s: Dictionary) -> Array:
		var d := _dir_or_down(s)
		return [[0.0, Vector2(d.x, -d.y)]])  # every gesture mirrored up/down
	prints("mirrored bot", r, game.tv_play.judge.flips)
	assert_int(int(game.tv_play.judge.flips["L"]) + int(game.tv_play.judge.flips["R"])).is_greater(0)


func test_late_and_recoiling_bot_is_never_penalised() -> void:
	var runner := scene_runner(MAIN_SCENE)
	var game: BeepSaber_Game = await _start(runner)
	# Wind-up the wrong way, slash 200 ms late, then recoil the other way.
	var r := await _play(runner, game, func(s: Dictionary) -> Array:
		var d := _dir_or_down(s)
		return [[-0.15, -d], [0.20, d], [0.32, -d]])
	prints("late recoil bot", r)
	assert_int(int(r["misses"])).is_equal(0)
	assert_int(int(r["hits"])).is_equal(int(r["judged"]))


func test_keyboard_mode_keeps_sabers() -> void:
	Settings.input_mode = "sim"
	var runner := scene_runner(MAIN_SCENE)
	var game: BeepSaber_Game = await _start(runner)
	await runner.simulate_frames(10)
	var tv_active := TvPlay.active
	var tv_mode := game.is_tv_mode()
	var sabers_shown := game.left_saber.is_visible_in_tree() and game.right_saber.is_visible_in_tree()
	Settings.input_mode = "auto"
	assert_bool(tv_active).is_false()
	assert_bool(tv_mode).is_false()
	assert_bool(sabers_shown).is_true()
