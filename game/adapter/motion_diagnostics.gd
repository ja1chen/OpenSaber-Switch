extends RefCounted
## Bounded observation only. No input filtering, calibration or scoring changes.
## JSON is buffered in RAM; consumers save only outside active gameplay.
const DIRECTORY := "user://OpenSaber/Diagnostics"
const SAMPLE_INTERVAL_MS := 50
const WINDOW_MS := 120000
const MAX_ROWS := 2600
const MAX_BUFFER_BYTES := 4 * 1024 * 1024
var enabled := false
var _capture_until_ms := -1
var mode := "dynamic"
var phase := "unknown"
var pose_source := "gyro"
var _lines: Array[String] = []
var _times: Array[int] = []
var _head := 0
var _count := 0
var _bytes := 0
var _sequence := 0
var _dropped := 0
var _last_sample_ms := -1
var _saved_sequence := -1
var _session := "%d-%d" % [int(Time.get_unix_time_from_system()), Time.get_ticks_usec()]

func _init() -> void:
	_lines.resize(MAX_ROWS)
	_times.resize(MAX_ROWS)

func begin_capture(now_ms: int, duration_ms: int = 60000) -> void:
	enabled = true
	_capture_until_ms = now_ms + clampi(duration_ms,1000,120000)

func capture_active(now_ms: int) -> bool:
	if enabled and _capture_until_ms>=0 and now_ms>=_capture_until_ms: enabled=false
	return enabled

func sample_due(now_ms: int, force: bool = false) -> bool:
	if not capture_active(now_ms): return false
	return force or _last_sample_ms < 0 or now_ms < _last_sample_ms or now_ms - _last_sample_ms >= SAMPLE_INTERVAL_MS

func capture(now_ms: int, hands: Dictionary, label: String = "sample") -> void:
	if not capture_active(now_ms): return
	_last_sample_ms = now_ms
	_append({"kind":"sample","t_ms":now_ms,"label":label,"mode":mode,"phase":phase,"hands":hands})

func event(now_ms: int, message: String) -> void:
	if not capture_active(now_ms): return
	_append({"kind":"event","t_ms":now_ms,"message":message.left(512),"mode":mode,"phase":phase})

func set_context(now_ms: int, next_mode: String, next_phase: String) -> bool:
	if next_mode not in ["dynamic","accel","shoulder"] or next_phase not in ["playing","paused","results","menu","settings","unknown"]:
		return false
	if mode == next_mode and phase == next_phase: return false
	var before := "%s/%s" % [phase,mode]
	mode=next_mode; phase=next_phase
	event(now_ms,"CONTEXT %s -> %s/%s" % [before,phase,mode])
	return true

func _append(row: Dictionary) -> void:
	_sequence += 1
	row["seq"] = _sequence
	row["pose_source"] = pose_source
	var line := JSON.stringify(row)+"\n"
	var size := line.to_utf8_buffer().size()
	if size > MAX_BUFFER_BYTES:
		_dropped += 1
		return
	var trim_time: bool = row.kind == "sample" and phase in ["playing","unknown"]
	while _count > 0 and (_count >= MAX_ROWS or _bytes + size > MAX_BUFFER_BYTES or (trim_time and int(row.t_ms) - _times[_head] > WINDOW_MS)):
		_bytes -= _lines[_head].to_utf8_buffer().size()
		_lines[_head] = ""
		_head = (_head + 1) % MAX_ROWS
		_count -= 1
		_dropped += 1
	var slot := (_head + _count) % MAX_ROWS
	_lines[slot] = line
	_times[slot] = int(row.t_ms)
	_bytes += size
	_count += 1

func save(reason: String, directory: String = DIRECTORY) -> Dictionary:
	if _count == 0 or _saved_sequence == _sequence: return {"ok":true,"skipped":true}
	var error := DirAccess.make_dir_recursive_absolute(directory)
	if error != OK: return _failure("mkdir",error)
	var latest := directory.path_join("motion-latest.jsonl")
	var previous := directory.path_join("motion-previous.jsonl")
	var temporary := directory.path_join("motion-pending.tmp")
	# A forced HOME close can leave a useful prefix. Preserve it before retrying.
	if FileAccess.file_exists(temporary):
		var interrupted := directory.path_join("motion-interrupted.tmp")
		if FileAccess.file_exists(interrupted):
			error=DirAccess.remove_absolute(interrupted)
			if error != OK: return _failure("preserve_interrupted",error)
		error=DirAccess.rename_absolute(temporary,interrupted)
		if error != OK: return _failure("preserve_pending",error)
	var metadata := {"kind":"header","schema":4,"session":_session,"pose_source":pose_source,
		"game_version":ProjectSettings.get_setting("application/config/version","unknown"),
		"source":"NXMotion" if Engine.has_singleton("NXMotion") else "host_fixture",
		"saved_utc":Time.get_datetime_string_from_system(true),"save_reason":reason,
		"sample_interval_ms":SAMPLE_INTERVAL_MS,"window_ms":WINDOW_MS,"rows":_count,
		"buffer_bytes":_bytes,"dropped_rows":_dropped,"first_t_ms":_times[_head],
		"last_t_ms":_times[(_head+_count-1)%MAX_ROWS],
		"matrix_layout":"row-major; raw/neutral native, unconstrained original relative, mapped displayed relative",
		"sensor_units":"native, not physically verified; null means unavailable/nonfinite",
		"gyro_zero_drift_mode":null,"note":"No automatic drift diagnosis; records are never loaded as calibration."}
	# One bulk write instead of hundreds of small fwrite calls on the NX backend.
	var parts := PackedStringArray()
	parts.append(JSON.stringify(metadata)+"\n")
	for offset in range(_count): parts.append(_lines[(_head+offset)%MAX_ROWS])
	var payload := "".join(parts).to_utf8_buffer()
	var started := Time.get_ticks_msec()
	error = _write_capture(temporary,payload)
	if error != OK: return _failure("write",error)
	# NX flush() does not refresh last_error. Reopen and compare the exact bytes
	# before claiming success or rotating the last complete capture.
	if not _verify_capture(temporary,payload): return _failure("verify",ERR_FILE_CORRUPT)
	# Finish the new file before rotating either existing capture.
	var had_latest := FileAccess.file_exists(latest)
	if had_latest:
		if FileAccess.file_exists(previous):
			error=DirAccess.remove_absolute(previous)
			if error != OK: return _failure("remove_previous",error)
		error=DirAccess.rename_absolute(latest,previous)
		if error != OK: return _failure("rotate",error)
	error=DirAccess.rename_absolute(temporary,latest)
	if error != OK:
		if had_latest: DirAccess.rename_absolute(previous,latest)
		return _failure("publish",error)
	_saved_sequence=_sequence
	var result := {"ok":true,"verified":true,"path":latest,"reason":reason,"rows":_count,
		"buffer_bytes":_bytes,"file_bytes":payload.size(),"dropped_rows":_dropped,"save_ms":Time.get_ticks_msec()-started}
	print("MOTION_DIAGNOSTICS_SAVED ",JSON.stringify(result))
	return result

func _write_capture(path: String, payload: PackedByteArray) -> Error:
	var file := FileAccess.open(path,FileAccess.WRITE)
	if file == null: return FileAccess.get_open_error()
	var written := file.store_buffer(payload)
	file.flush()
	var error := file.get_error()
	file.close()
	return error if error != OK else (OK if written else ERR_FILE_CANT_WRITE)

func _verify_capture(path: String, payload: PackedByteArray) -> bool:
	var file := FileAccess.open(path,FileAccess.READ)
	if file == null: return false
	var matches: bool = file.get_length() == payload.size() and file.get_buffer(payload.size()) == payload
	file.close()
	return matches

static func _failure(stage: String, error: int) -> Dictionary:
	# A failed capture must not disable tracking or rewrite a valid previous file.
	push_warning("Motion diagnostics could not save: %s (%d)" % [stage,error])
	return {"ok":false,"stage":stage,"error":error}

static func matrix(value: Variant) -> Variant:
	if not value is Basis: return null
	return [_number(value.x.x),_number(value.y.x),_number(value.z.x),
		_number(value.x.y),_number(value.y.y),_number(value.z.y),
		_number(value.x.z),_number(value.y.z),_number(value.z.z)]

static func vector(value: Variant) -> Variant:
	if not value is Vector3: return null
	return [_number(value.x),_number(value.y),_number(value.z)]

static func raw_matrix(value: Variant) -> Variant:
	if not (value is Array or value is PackedFloat32Array or value is PackedFloat64Array) or value.size()!=9: return null
	var result := []
	for entry: Variant in value:
		result.append(_number(float(entry)) if entry is float or entry is int else null)
	return result

static func _number(value: float) -> Variant:
	return value if is_finite(value) else null
