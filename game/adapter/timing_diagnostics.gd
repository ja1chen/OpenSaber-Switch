extends RefCounted
## Observation only. Playback timestamps are NOT acoustic output timestamps.
## Two bounded JSONL segments; no raw sensor stream or song names/paths.
const DIRECTORY := "user://OpenSaber/Diagnostics"
const MAX_FILE_BYTES := 256 * 1024
const MAX_PENDING_BYTES := 64 * 1024
const MAX_RATE := 64
var directory := DIRECTORY
var active := false
var error := OK
var dropped := 0
var last_flush_us := 0
var max_flush_us := 0
var _file: FileAccess
var _writer: Thread
var _io_run := ""
var last_dispatch_us := 0
var _close_requested := false
var _pending: Array[String] = []
var _pending_bytes := 0
var _bytes := 0
var _last_flush := 0
var _rate_epoch := 0
var _rate := 0
var _note_id := 0
var _run := 0
var _seen: Dictionary = {}
var _header: Dictionary = {}
var _session := "%d-%d" % [int(Time.get_unix_time_from_system()), Time.get_ticks_usec()]

func begin(game: Node, mode: String) -> void:
	finish()
	drain()
	_run += 1
	_seen.clear()
	error = OK
	active = true
	var info = Map.current_info
	_header = {"kind":"header", "schema":1, "session":_session, "run":_run,
		"version":ProjectSettings.get_setting("application/config/version", "unknown"),
		"bpm":info.beats_per_minute, "metadata_song_offset_s":info.song_time_offset,
		"mode":mode, "beat_distance":Constants.BEAT_DISTANCE,
		"hit_z":preload("res://switch_adapter/song_timing.gd").HIT_Z, "writer":"worker",
		"clock":"engine_playback_not_acoustic", "delta_sign":"positive_is_late",
		"nx_output_latency_implemented":false, "max_segment_bytes":MAX_FILE_BYTES}
	_last_flush = Time.get_ticks_msec()
	_rate_epoch = _last_flush
	_rate = 0
	# Opening/writing is deferred to poll; never do SD I/O in a collision hook.
	append({"kind":"begin", "t_ms":_last_flush, "clock":clock(game)})

func identify(note: Node) -> void:
	_note_id += 1
	note.set_meta("timing_note_id", _note_id)

func vector(value: Vector3) -> Array:
	return [snappedf(value.x, 0.0001), snappedf(value.y, 0.0001), snappedf(value.z, 0.0001)]

func clock(game: Node) -> Dictionary:
	return {"playback_s":game.song_player.get_playback_position(),
		"since_mix_s":AudioServer.get_time_since_last_mix(),
		"reported_output_latency_s":AudioServer.get_output_latency(),
		"chart_clock_s":Map.song_time_s,
		"playing":game.song_player.playing, "paused":game.song_player.stream_paused}

func blades(game: Node) -> Array:
	var result: Array = []
	for saber in [game.left_saber, game.right_saber]:
		var controller = saber.controller
		result.append({"hand":vector(controller.global_position),
			"base":vector(saber.global_position),
			"tip":vector(saber.saber_visual.tip.global_position),
			"cast_tip":vector(saber._swing_cast.to_global(saber._swing_cast.target_position)),
			"tip_previous":vector(saber.saber_end_past), "dt_s":saber.last_dt,
			"pose_valid":controller.get_meta("switch_pose_valid", false),
			"input_motion":controller.get_meta("switch_input_motion", false)})
	return result

func note_event(kind: String, game: Node, note: Node, side: int = -1, reason: String = "", mode: String = "", details: Dictionary = {}) -> void:
	if not active or not note is BeepCube or Map.current_info == null: return
	var id: int = note.get_meta("timing_note_id", -1)
	if kind == "rejected":
		var key := "%d:%d:%s" % [id, side, reason]
		if _seen.has(key): return
		if _seen.size() >= 512:
			_seen.erase(_seen.keys()[0])
		_seen[key] = true
	var now := clock(game)
	if kind == "score":
		# The preceding contact already contains this pose. Keep score rows
		# small so component logging does not halve the retained time window.
		append({"kind":"score", "t_ms":Time.get_ticks_msec(), "note_id":id,
			"side":side, "mode":mode, "clock":now, "details":details})
		return
	var target_s: float = note.beat * 60.0 / Map.current_info.beats_per_minute
	var expected_z: float = preload("res://switch_adapter/song_timing.gd").note_z(note.beat, Map.current_info.beats_per_minute, Map.song_time_s)
	append({"kind":kind, "t_ms":Time.get_ticks_msec(), "note_id":id,
		"beat":note.beat, "target_s":target_s,
		"delta_ms":(float(now.playback_s) - target_s) * 1000.0,
		"note_position":vector(note.global_position), "expected_z":expected_z,
		"position_error_z":note.position.z - expected_z, "speed":note.speed,
		"color":note.which_saber, "dot":note.is_dot,
		"side":side, "reason":reason, "mode":mode, "clock":now, "blades":blades(game), "details":details})

func append(row: Dictionary) -> void:
	if not active: return
	var now := Time.get_ticks_msec()
	if now - _rate_epoch >= 1000:
		_rate_epoch = now
		_rate = 0
	_rate += 1
	var line := JSON.stringify(row) + "\n"
	var size := line.to_utf8_buffer().size()
	if _rate > MAX_RATE or size > 4096 or _pending_bytes + size > MAX_PENDING_BYTES:
		dropped += 1
		return
	_pending.append(line)
	_pending_bytes += size

# Only worker code below opens, writes, flushes, rotates or closes files.
func _open_segment(path: String, header: Dictionary) -> Error:
	if _file != null:
		_file.close()
		_file = null
	var result := DirAccess.make_dir_recursive_absolute(path)
	if result != OK: return result
	var latest := path.path_join("timing-latest.jsonl")
	var previous := path.path_join("timing-previous.jsonl")
	if FileAccess.file_exists(latest):
		if FileAccess.file_exists(previous):
			result = DirAccess.remove_absolute(previous)
			if result != OK: return result
		result = DirAccess.rename_absolute(latest, previous)
		if result != OK: return result
	_file = FileAccess.open(latest, FileAccess.WRITE)
	if _file == null: return FileAccess.get_open_error()
	var line := JSON.stringify(header) + "\n"
	_file.store_string(line)
	_bytes = line.to_utf8_buffer().size()
	return _file.get_error()

func _write_batch(lines: Array[String], path: String, header: Dictionary, close_after: bool) -> Dictionary:
	var started := Time.get_ticks_usec()
	var result := OK
	var run_key := "%s:%s:%s" % [path, header.session, header.run]
	if run_key != _io_run and _file != null:
		_file.close()
		_file = null
	_io_run = run_key
	for line in lines:
		var size := line.to_utf8_buffer().size()
		if _file == null or _bytes + size > MAX_FILE_BYTES:
			result = _open_segment(path, header)
			if result != OK: break
		_file.store_string(line)
		_bytes += size
		result = _file.get_error()
		if result != OK: break
	if _file != null:
		_file.flush()
		if result == OK: result = _file.get_error()
		if close_after or result != OK:
			_file.close()
			_file = null
	return {"error":result, "duration_us":Time.get_ticks_usec()-started, "thread_id":OS.get_thread_caller_id()}

var writer_thread_id := 0
func _collect(blocking: bool = false) -> void:
	if _writer == null or (not blocking and _writer.is_alive()): return
	var result: Dictionary = _writer.wait_to_finish()
	_writer = null
	error = result.error
	last_flush_us = result.duration_us
	max_flush_us = maxi(max_flush_us, last_flush_us)
	writer_thread_id = result.thread_id
	if error != OK:
		active = false
		_pending.clear()
		_pending_bytes = 0
		push_warning("Timing diagnostics disabled after worker write error: %d" % error)

func flush() -> void:
	_collect()
	if _writer != null or (_pending.is_empty() and not _close_requested) or error != OK: return
	if dropped > 0:
		_pending.append(JSON.stringify({"kind":"dropped", "count":dropped}) + "\n")
		dropped = 0
	var batch := _pending
	_pending = []
	_pending_bytes = 0
	_writer = Thread.new()
	var started := Time.get_ticks_usec()
	error = _writer.start(_write_batch.bind(batch, ProjectSettings.globalize_path(directory), _header.duplicate(true), not active))
	_close_requested = false
	last_dispatch_us = Time.get_ticks_usec() - started
	if error != OK:
		_writer = null
		active = false
		push_warning("Timing diagnostics worker could not start: %d" % error)

# Waiting is restricted to song-loading/exit/destruction and explicit tests.
# Never called from normal gameplay polling, a cut, or pause.
func drain() -> void:
	_collect(true)
	flush()
	_collect(true)

func poll(game: Node, mode: String, frame_max_s: float) -> void:
	_collect()
	if not active:
		flush()
		return
	if not active or Time.get_ticks_msec() - _last_flush < 1000: return
	_last_flush = Time.get_ticks_msec()
	var native: Dictionary = {}
	if Engine.has_singleton("NXMotion"):
		var backend := Engine.get_singleton("NXMotion")
		if backend.has_method("get_audio_status"): native = backend.get_audio_status()
	append({"kind":"status", "t_ms":_last_flush, "mode":mode,
		"clock":clock(game), "native":native, "frame_window_max_s":frame_max_s,
		"writer_thread_id":writer_thread_id, "last_dispatch_us":last_dispatch_us,
		"previous_flush_us":last_flush_us, "max_flush_us":max_flush_us, "blades":blades(game)})
	flush()

func finish() -> void:
	if active: append({"kind":"end", "t_ms":Time.get_ticks_msec()})
	active = false
	_close_requested = not _header.is_empty() and (_writer != null or _file != null or not _pending.is_empty())
	flush()

func shutdown() -> void:
	finish()
	drain()
