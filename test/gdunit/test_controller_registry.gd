# T1: ControllerRegistry defaults, manual assignment, persistence, hot-plug.
extends GdUnitTestSuite

var src: FakeJoypadSource
var reg: ControllerRegistry
var cfg_path: String


func before_test() -> void:
	cfg_path = create_temp_dir("controllers").path_join("controllers.cfg")
	if FileAccess.file_exists(cfg_path):
		DirAccess.remove_absolute(cfg_path)  # temp dirs are shared within a suite
	src = FakeJoypadSource.new()
	reg = _new_registry()


func _new_registry() -> ControllerRegistry:
	var r: ControllerRegistry = auto_free(ControllerRegistry.new())
	r.config_path = cfg_path
	r.use_source(src)
	return r


func test_joycons_auto_assigned_keyboard_listed_not_assignable() -> void:
	src.connect_device(0, FakeJoypadSource.joycon("L", "84-c0-65-95-24-40"))
	src.connect_device(1, FakeJoypadSource.joycon("R", "84-c0-65-95-15-43"))
	src.connect_device(2, FakeJoypadSource.keyboard())
	assert_int(reg.device_for_hand("L")).is_equal(0)
	assert_int(reg.device_for_hand("R")).is_equal(1)
	assert_array(reg.sorted_devices()).contains_exactly([0, 1, 2])
	assert_bool(reg.assign("L", 2)).is_false()
	assert_int(reg.device_for_hand("L")).is_equal(0)


func test_third_party_pad_listed_and_manually_assignable() -> void:
	src.connect_device(5, FakeJoypadSource.dualsense())
	assert_int(reg.device_for_hand("R")).is_equal(-1)
	assert_bool(reg.assign("R", 5)).is_true()
	assert_int(reg.device_for_hand("R")).is_equal(5)
	var p := reg.profile_of(5)
	assert_vector(p.blade_axis).is_equal(Vector3.FORWARD)


func test_nintendo_sorted_first() -> void:
	src.connect_device(0, FakeJoypadSource.keyboard())
	src.connect_device(1, FakeJoypadSource.dualsense())
	src.connect_device(2, FakeJoypadSource.joycon("R", "aa"))
	assert_array(reg.sorted_devices()).contains_exactly([2, 1, 0])


func test_swap_and_reset() -> void:
	src.connect_device(0, FakeJoypadSource.joycon("L", "l1"))
	src.connect_device(1, FakeJoypadSource.joycon("R", "r1"))
	reg.swap_hands()
	assert_int(reg.device_for_hand("L")).is_equal(1)
	assert_int(reg.device_for_hand("R")).is_equal(0)
	reg.reset_to_defaults()
	assert_int(reg.device_for_hand("L")).is_equal(0)
	assert_int(reg.device_for_hand("R")).is_equal(1)


func test_manual_choice_survives_restart_and_reconnect_with_new_id() -> void:
	src.connect_device(3, FakeJoypadSource.dualsense("ds1"))
	src.connect_device(4, FakeJoypadSource.joycon("R", "r1"))
	reg.assign("R", 3)
	# New session: device ids change on reconnect.
	src.disconnect_device(3)
	src.disconnect_device(4)
	var reg2 := _new_registry()
	assert_int(reg2.device_for_hand("R")).is_equal(-1)  # manual choice not connected: no fallback
	src.connect_device(7, FakeJoypadSource.joycon("R", "r1"))
	assert_int(reg2.device_for_hand("R")).is_equal(-1)
	src.connect_device(8, FakeJoypadSource.dualsense("ds1"))
	assert_int(reg2.device_for_hand("R")).is_equal(8)


func test_same_guid_different_serials_are_distinct() -> void:
	src.connect_device(0, FakeJoypadSource.joycon("R", "serial-A"))
	src.connect_device(1, FakeJoypadSource.joycon("R", "serial-B"))
	assert_str(reg.key_of(0)).is_not_equal(reg.key_of(1))
	reg.assign("L", 1)  # second right Joy-Con as the left saber
	var reg2 := _new_registry()
	assert_int(reg2.device_for_hand("L")).is_equal(1)
	assert_int(reg2.device_for_hand("R")).is_equal(0)


func test_profile_round_trip() -> void:
	src.connect_device(0, FakeJoypadSource.joycon("L", "l1"))
	var p := reg.profile_of(0)
	p.blade_axis = Vector3(0, 0.6, 0.8)
	p.roles["select"] = ["b9"]
	p.gyro_calibration = {"gyroscope_offset": Vector3(0.01, 0.02, 0.03)}
	reg.save_profile(0)
	var reg2 := _new_registry()
	var p2 := reg2.profile_of(0)
	assert_vector(p2.blade_axis).is_equal(Vector3(0, 0.6, 0.8))
	assert_array(p2.specs("select")).is_equal(["b9"])
	assert_vector(p2.gyro_calibration["gyroscope_offset"] as Vector3).is_equal(Vector3(0.01, 0.02, 0.03))
	# The stored calibration is pushed to the device on (re)connect.
	assert_dict(src.calibrations.get(0, {}) as Dictionary).contains_keys(["gyroscope_offset"])


func test_joycon_default_profiles_match_hardware_map() -> void:
	src.connect_device(0, FakeJoypadSource.joycon("L", "l1"))
	src.connect_device(1, FakeJoypadSource.joycon("R", "r1"))
	# Both Joy-Cons point their top (SDL -Z) at the screen.
	assert_vector(reg.profile_of(0).blade_axis).is_equal(Vector3.FORWARD)
	assert_vector(reg.profile_of(1).blade_axis).is_equal(Vector3.FORWARD)
	assert_array(reg.profile_of(0).specs("recenter")).is_equal(["b15"])  # Capture
	assert_array(reg.profile_of(1).specs("recenter")).is_equal(["b5"])   # Home
	assert_array(reg.profile_of(0).specs("pause")).is_equal(["b4"])   # minus
	assert_array(reg.profile_of(1).specs("pause")).is_equal(["b6"])   # plus
	assert_array(reg.profile_of(0).specs("select")).is_equal(["a4"])  # ZL
	assert_array(reg.profile_of(1).specs("select")).is_equal(["a5"])  # ZR


func test_merged_joycons_flagged() -> void:
	src.connect_device(0, {"name": "Nintendo Switch Joy-Con (L/R)", "guid": "g", "serial": "",
		"vendor": 0x057E, "product": 0x2008, "motion": true})
	assert_bool(reg.merged_joycons_detected()).is_true()
	assert_int(reg.device_for_hand("L")).is_equal(-1)


func test_old_config_drops_wrong_blade_axes_and_roles() -> void:
	src.connect_device(0, FakeJoypadSource.joycon("L", "l1"))
	var cfg := ConfigFile.new()
	cfg.set_value("assignment", "L", "")
	cfg.set_value("device:" + reg.key_of(0), "blade_axis", Vector3.LEFT)  # v1 default for L
	cfg.set_value("device:" + reg.key_of(0), "roles", {"select": ["a4"], "pause": ["b4"], "recenter": ["b7"]})
	cfg.set_value("device:" + reg.key_of(0), "gyro_calibration", {"gyroscope_offset": Vector3(0.1, 0, 0)})
	cfg.save(cfg_path)
	var reg2 := _new_registry()
	assert_vector(reg2.profile_of(0).blade_axis).is_equal(Vector3.FORWARD)
	assert_array(reg2.profile_of(0).specs("recenter")).is_equal(["b15"])
	assert_dict(reg2.profile_of(0).gyro_calibration).contains_keys(["gyroscope_offset"])
