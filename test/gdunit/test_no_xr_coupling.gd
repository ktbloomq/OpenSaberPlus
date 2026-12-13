# Phase 2 guard: gameplay and UI code must talk to SaberInput, never to the XR node type directly.
# XRController3D is allowed only in the XR provider and the scene/game wiring that creates it.
extends GdUnitTestSuite

const ALLOWED_XR := [
	"res://game/scripts/input/XRSaberInput.gd",
	"res://game/BeepSaber_Game.gd",
	"res://game/BeepSaber_Game.tscn",
]


func _files(dir_path: String, out: PackedStringArray) -> void:
	for f in DirAccess.get_files_at(dir_path):
		if f.ends_with(".gd") or f.ends_with(".tscn"):
			out.append(dir_path.path_join(f))
	for d in DirAccess.get_directories_at(dir_path):
		_files(dir_path.path_join(d), out)


func test_nothing_references_beep_saber_controller() -> void:
	var files: PackedStringArray = []
	_files("res://game", files)
	_files("res://OQ_Toolkit", files)
	var hits: PackedStringArray = []
	for f in files:
		var text := FileAccess.get_file_as_string(f)
		if text.contains("BeepSaberController"):
			hits.append(f)
		if text.contains("XRController3D") and not f in ALLOWED_XR:
			hits.append(f + " (XRController3D)")
	assert_array(hits).is_empty()
