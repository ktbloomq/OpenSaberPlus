# Regression test for CLAUDE.md finding #1: every [connection] in every scene must point at a method
# that exists on its target node. A dangling connection only fails at runtime, when the signal fires.
extends GdUnitTestSuite

const SCAN_DIRS: PackedStringArray = ["res://game", "res://OQ_Toolkit"]


func _collect_scenes(dir_path: String, out: PackedStringArray) -> void:
	for f in DirAccess.get_files_at(dir_path):
		if f.ends_with(".tscn"):
			out.append(dir_path.path_join(f))
	for d in DirAccess.get_directories_at(dir_path):
		_collect_scenes(dir_path.path_join(d), out)


func test_all_scene_connections_resolve() -> void:
	var scenes: PackedStringArray = []
	for d in SCAN_DIRS:
		_collect_scenes(d, scenes)
	assert_int(scenes.size()).is_greater(10)
	var problems: PackedStringArray = []
	var checked := 0
	for path in scenes:
		var packed := load(path) as PackedScene
		if packed == null:
			problems.append("%s: failed to load" % path)
			continue
		var state := packed.get_state()
		if state.get_connection_count() == 0:
			continue
		var root := packed.instantiate(PackedScene.GEN_EDIT_STATE_DISABLED)
		for i in state.get_connection_count():
			var target_path := state.get_connection_target(i)
			var method := state.get_connection_method(i)
			var target := root.get_node_or_null(target_path)
			checked += 1
			if target == null:
				problems.append("%s: connection %s -> missing node %s" % [path, state.get_connection_signal(i), target_path])
			elif not target.has_method(method):
				problems.append("%s: %s -> %s.%s() does not exist" % [path, state.get_connection_signal(i), target_path, method])
		root.free()
	assert_int(checked).is_greater(0)
	assert_array(problems).override_failure_message("Dangling scene connections:\n" + "\n".join(problems)).is_empty()
