# Port of the old hand-rolled game/scripts/HighscoreTable/HighscoreTableTest scene, which no longer
# parsed: it passed Dictionaries where HighscoreTable now takes MapInfo. Note that add_highscore()
# stores under get_rank_key(rank) (rank + current Settings modifiers), while get_records() takes the
# key as is, so these tests read back with get_rank_key().
extends GdUnitTestSuite

var _hs: HighscoreTable


func _map(song_name: String) -> MapInfo:
	var no_diffs: Array[DifficultyInfo] = []
	return MapInfo.new("2.0.0", song_name, "TestSubName", "TestArtist", "TestLevelAuthor", 120.0,
		0.0, 10.0, "song.egg", "cover.jpg", "DefaultEnvironment", 0.0, {}, "user://nowhere/", no_diffs)


func before_test() -> void:
	_hs = auto_free(HighscoreTable.new())
	# Never touch the player's real highscores file.
	_hs.HIGHSCORES_FILEPATH = create_temp_dir("highscores").path_join("highscores.json")
	_hs.clear_table()


func _records(map: MapInfo, rank: int) -> Array:
	return _hs.get_records(map, HighscoreTable.get_rank_key(rank))


func test_simple_add_orders_highest_first() -> void:
	var m := _map("Song0")
	_hs.add_highscore(m, 1, "Player", 10000)
	_hs.add_highscore(m, 1, "Player", 20000)
	var r := _records(m, 1)
	assert_int(r.size()).is_equal(2)
	assert_int(r[0].score).is_equal(20000)
	assert_int(r[1].score).is_equal(10000)


func test_keeps_only_the_best_ten() -> void:
	var m := _map("Song0")
	for i in 20:
		_hs.add_highscore(m, 1, "Player", i * 100)
	var r := _records(m, 1)
	assert_int(r.size()).is_equal(HighscoreTable.MAX_RECORDS_PER_KEY)
	assert_int(r[0].score).is_equal(1900)
	assert_int(r[9].score).is_equal(1000)


func test_ties_keep_the_older_record_first() -> void:
	var m := _map("Song0")
	_hs.add_highscore(m, 1, "i_was_first", 1000)
	_hs.add_highscore(m, 1, "im_lower", 500)
	_hs.add_highscore(m, 1, "i_was_second", 1000)
	var r := _records(m, 1)
	assert_int(r.size()).is_equal(3)
	assert_str(r[0].player_name).is_equal("i_was_first")
	assert_str(r[1].player_name).is_equal("i_was_second")


func test_player_names_are_unique() -> void:
	var m := _map("Song0")
	_hs.add_highscore(m, 1, "Alice", 1000)
	_hs.add_highscore(m, 1, "Bob", 1000)
	_hs.add_highscore(m, 1, "Alice", 900)
	assert_array(_hs.get_all_player_names()).contains_exactly_in_any_order(["Alice", "Bob"])


func test_maps_and_ranks_are_separate() -> void:
	var m0 := _map("Song0")
	var m1 := _map("Song1")
	_hs.add_highscore(m0, 1, "map0_rank1", 1000)
	_hs.add_highscore(m1, 1, "map1_rank1", 2000)
	_hs.add_highscore(m0, 3, "map0_rank3", 3000)
	assert_str(_records(m0, 1)[0].player_name).is_equal("map0_rank1")
	assert_str(_records(m1, 1)[0].player_name).is_equal("map1_rank1")
	assert_str(_records(m0, 3)[0].player_name).is_equal("map0_rank3")
	assert_int(_records(m0, 1).size()).is_equal(1)
