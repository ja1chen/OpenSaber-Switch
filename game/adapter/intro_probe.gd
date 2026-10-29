extends RefCounted
## Opt-in, bounded startup-video timing. No images, audio or controller data.
## Draw callbacks and native counters are CPU-side; they do not measure scanout
## or acoustic output. Disk writing occurs only after playback has ended.

const LIMIT := 1200
const OUTPUT := "user://OpenSaber/Diagnostics/intro-latest.json"
var start_usec := 0
var start_native := {}
var start_audio := {}
var start_render := {}
var workload_before := {}
var render_rows: Array = []
var update_rows: Array = []
var decode_rows: Array = []
var dropped := {"render":0, "update":0, "decode":0}

func begin(workload: Dictionary = {}) -> void:
	start_native = _native_status()
	start_audio = _aux_status("get_audio_status")
	start_render = _aux_status("get_render_status")
	workload_before = workload.duplicate()
	start_usec = Time.get_ticks_usec()

func add_decode(index: int, begin_usec: int, end_usec: int, bytes: int, ok: bool) -> void:
	if decode_rows.size() >= LIMIT:
		dropped.decode += 1
		return
	decode_rows.append([index,begin_usec,end_usec,bytes,ok])

func add_draw(index: int) -> void:
	if start_usec <= 0: return
	if render_rows.size() >= LIMIT:
		dropped.render += 1
		return
	render_rows.append([Time.get_ticks_usec()-start_usec,index])

func add_update(index: int, target: int, position_s: float, elapsed_s: float, upload_usec: int, mix_s: float, output_latency_s: float, audio_playing: bool, playback_s: float) -> void:
	if start_usec <= 0: return
	if update_rows.size() >= LIMIT:
		dropped.update += 1
		return
	update_rows.append([Time.get_ticks_usec()-start_usec,index,target,position_s,elapsed_s,upload_usec,mix_s,output_latency_s,audio_playing,playback_s])

func _native_status() -> Dictionary:
	return _aux_status("get_performance_status")

func _aux_status(method: String) -> Dictionary:
	if Engine.has_singleton("NXMotion"):
		var backend := Engine.get_singleton("NXMotion")
		if backend.has_method(method): return backend.call(method)
	return {}

func save(width: int, height: int, fps: float, duration: float, success: bool, displayed_frames: int, workload: Dictionary = {}) -> bool:
	var finished_usec := Time.get_ticks_usec()
	var result := {"schema":1, "version":ProjectSettings.get_setting("application/config/version","unknown"),
		"saved_utc":Time.get_datetime_string_from_system(true), "source":"NXMotion" if Engine.has_singleton("NXMotion") else "host_fixture",
		"success":success, "clip":{"width":width,"height":height,"fps":fps,"duration_s":duration,"frames_displayed":displayed_frames},
		"start_usec":start_usec, "finish_usec":finished_usec, "vsync_mode":DisplayServer.window_get_vsync_mode(),
		"max_fps":Engine.max_fps, "native_before":start_native, "native_after":_native_status(),
		"audio_before":start_audio, "audio_after":_aux_status("get_audio_status"),
		"render_before":start_render, "render_after":_aux_status("get_render_status"),
		"workload_before":workload_before, "workload_after":workload,
		"render_columns":["relative_us","submitted_frame_index"], "render":render_rows,
		"update_columns":["relative_us","submitted_index","target_index","position_s","elapsed_s","texture_update_us","since_mix_s","reported_output_latency_s","audio_playing","playback_s"], "update":update_rows,
		"decode_columns":["frame_index","begin_us","end_us","jpeg_bytes","ok"], "decode":decode_rows, "dropped":dropped,
		"limits":"CPU timing only; frame_post_draw is not physical scanout and reported audio latency may be unavailable."}
	if DirAccess.make_dir_recursive_absolute(OUTPUT.get_base_dir()) != OK: return false
	var file := FileAccess.open(OUTPUT,FileAccess.WRITE)
	if file == null: return false
	file.store_string(JSON.stringify(result)+"\n")
	file.flush()
	var ok := file.get_error() == OK
	file.close()
	return ok
