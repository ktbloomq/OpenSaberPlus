# Replays a tools/joycon_probe recording through the real motion pipeline (registry defaults,
# AttitudeFilter, profile buttons). For tests and offline tuning; docs/TV_MODE_PLAN.md §2.1.
extends MotionSaberInput
class_name ReplaySaberInput

var trace: TraceJoypadSource


static func from_trace(path: String, which_hand: String, realtime := false) -> ReplaySaberInput:
	var src := TraceJoypadSource.load_file(path)
	var reg := ControllerRegistry.new()
	reg.config_path = ""  # never read or write the player's controllers.cfg
	reg.use_source(src)
	var r := ReplaySaberInput.new(which_hand, reg)
	r.trace = src
	if realtime:
		src.start_realtime()
	return r


func _notification(what: int) -> void:
	if what == NOTIFICATION_PREDELETE and is_instance_valid(registry):
		registry.free()


func is_active() -> bool:
	return device() >= 0


## Advance the trace and integrate every distinct sample on the way (for non-realtime use).
func run_until(t_usec: int) -> void:
	while trace.t < t_usec:
		var nxt := _next_sample_time()
		if nxt < 0 or nxt > t_usec:
			trace.seek(t_usec)
			sample()
			return
		trace.seek(nxt)
		sample()


func _next_sample_time() -> int:
	var dev := device()
	if dev < 0 or not trace._rows.has(dev):
		return -1
	var rows := trace._rows[dev] as Array
	var i := int(trace._cursor[dev])
	while i < rows.size() and int((rows[i] as Array)[0]) <= trace.t:
		i += 1
	return int((rows[i] as Array)[0]) if i < rows.size() else -1
