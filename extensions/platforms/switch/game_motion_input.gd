extends Node
## NXMotion adapter; validated mapping and experimental relative gyro pose.
## L/R manually recenter one hand. Entering/resuming gameplay recenters both.
## No synthetic sensor inputs, positional tracking or three-action fitting.
## Detailed motion capture is default-off, opt-in and limited to 120 seconds.
## Configure custom_user_dir_name="GodotNXProbe" to reuse v0.4 profiles.
## Consumers MUST drop sweep history when side_status(side).revision changes,
## or on pose_reset. A newly ready pose starts a new sweep, never joins the old one.

signal pose_reset(side: String, revision: int, reason: String)

const MotionState = preload("res://motion_state.gd")
const MotionRuntime = preload("res://switch_adapter/immediate_motion_runtime.gd")
const ProfileStore = preload("res://motion_profile_store.gd")
const Mapper = preload("res://orientation_mapper.gd")
const Diagnostics = preload("res://switch_adapter/motion_diagnostics.gd")
const PoseTracker = preload("res://switch_adapter/gyro_pose_tracker.gd")
const AutoTiltCenter = preload("res://switch_adapter/auto_tilt_center.gd")
const SIDES := ["left", "right"]
const INVALID_POSE := Basis(Vector3.ZERO, Vector3.ZERO, Vector3.ZERO)
const MAX_PENDING_EVENTS := 256

## Global discontinuity counter. Prefer the independent per-side revision for cuts.
var pose_epoch: int = 0

var _motion_state = MotionState.new()
var _runtime = MotionRuntime.new()
var _backend: Object
var _initialized: bool = false
var _snapshot_observed_msec: int = -1
var _pause_reasons: Dictionary = {}
var _revisions: Dictionary = {"left": 0, "right": 0}
var _continuity: Dictionary = {}
var _events: Array[String] = []
var _diagnostics = Diagnostics.new()
var _diagnostic_has_stream := false
var _diagnostic_dirty := false
var _last_diagnostic_save: Dictionary = {}
var _native_snapshot_ms: Variant = null
var _poll_interval_ms: Variant = null
var _last_polled_frame := -1
var gyro_pose_enabled := true
var _pose_tracker = PoseTracker.new()
var _auto_tilt = AutoTiltCenter.new()
var auto_tilt_enabled := false
var _tracked_poses: Dictionary = {}
var _perf_polls := 0
var _perf_total_us := 0
var _perf_max_us := 0
var _perf_reused_physics := 0
var _perf_integrated := {"left":0,"right":0}
var _perf_gaps := {"left":0,"right":0}


func _ready() -> void:
	# NXMotion refreshes before Main::iteration; physics precedes idle callbacks.
	# Consume it before the bridge (-90), then the saber/sweep (0). Idle-only
	# polling leaves every physics update one native frame behind.
	process_priority = -100
	process_physics_priority = -100
	_initialize_adapter()
	_poll_motion()


func _process(_delta: float) -> void:
	_poll_frame()


func _physics_process(_delta: float) -> void:
	if _last_polled_frame == Engine.get_process_frames(): _perf_reused_physics+=1
	_poll_frame()


func _poll_frame() -> void:
	# Keep idle polling for frames without a physics tick. Catch-up physics
	# ticks reuse one native snapshot; never integrate or serialize it twice.
	if _pause_reasons.is_empty() and _last_polled_frame != Engine.get_process_frames():
		_poll_motion()


func _initialize_adapter() -> void:
	if _initialized:
		return
	_initialized = true
	if Engine.has_singleton("NXMotion"):
		_backend = Engine.get_singleton("NXMotion")
	# Profiles are read-only at startup. Diagnostic neutrals are never restored.
	var loaded: Dictionary = ProfileStore.load_profiles()
	_runtime.set_profiles(loaded)
	_runtime.experimental_enabled = true
	_append_event("PROFILE_LOAD ok=%s count=%d error=%s; no session neutral restored" % [
		loaded.get("ok", false), loaded.get("profiles", {}).size(), loaded.get("error", "")])
	_collect_events()
	for side: String in SIDES:
		_continuity[side] = _continuity_for(side)


func _notification(what: int) -> void:
	if not _initialized:
		return
	match what:
		NOTIFICATION_PAUSED:
			_set_pause_reason("tree", true, "TREE_PAUSED")
		NOTIFICATION_UNPAUSED:
			_set_pause_reason("tree", false, "TREE_RESUMED")
		NOTIFICATION_APPLICATION_FOCUS_OUT:
			_set_pause_reason("focus", true, "FOCUS_LOST")
		NOTIFICATION_APPLICATION_FOCUS_IN:
			_set_pause_reason("focus", false, "FOCUS_REGAINED")
		NOTIFICATION_APPLICATION_PAUSED:
			_set_pause_reason("application", true, "APPLICATION_PAUSED")
		NOTIFICATION_APPLICATION_RESUMED:
			_set_pause_reason("application", false, "APPLICATION_RESUMED")


## Call this for gameplay pause when the main scene does not pause SceneTree.
## Resume uses the next valid orientation immediately, without a stillness gate.
func set_motion_paused(paused: bool) -> void:
	_initialize_adapter()
	_set_pause_reason("game", paused, "GAME_PAUSED" if paused else "GAME_RESUMED")


func _set_pause_reason(source: String, paused: bool, reason: String) -> void:
	if _pause_reasons.has(source) == paused:
		return
	if paused:
		_pause_reasons[source] = true
	else:
		_pause_reasons.erase(source)
	invalidate_session(reason)
	if paused: save_motion_diagnostics(reason)


## Useful for a song restart or scene transition. Coordinate profiles survive.
func invalidate_session(reason: String = "GAME_RESET") -> void:
	_initialize_adapter()
	_record_motion_snapshot("before_invalidation")
	_runtime.reset_session(reason)
	_update_pose_tracker()
	_collect_events()
	for side: String in SIDES:
		_continuity[side] = _continuity_for(side)
		_bump_revision(side, reason)
	_record_motion_snapshot("after_invalidation")


var _haptics_paused := false

func set_haptics_paused(paused: bool) -> void:
	_haptics_paused = paused
	if paused: stop_rumble()


## Original gameplay haptics use the exact selected per-hand IMU stream.
## Never guess npad 0, mirror a pulse, or call an XR backend on Switch.
func request_rumble(side: String, intensity: float, duration: float) -> bool:
	_initialize_adapter()
	if not side in SIDES or not is_instance_valid(_backend): return false
	if not is_finite(intensity) or not is_finite(duration):
		stop_rumble(side)
		return false
	if intensity <= 0.0 or duration <= 0.0:
		stop_rumble(side)
		return true
	if _haptics_paused or not is_ready(side) or not _backend.has_method("request_rumble"): return false
	var record: Dictionary = _motion_state.selected(side)
	var sample: Dictionary = record.get("sample", {})
	return bool(_backend.call("request_rumble", int(sample.get("npad_id", -1)), side,
		int(record.get("generation", -1)), clampf(intensity, 0.0, 1.0), minf(duration, 0.25)))


func is_rumbling(side: String) -> bool:
	if not side in SIDES or not is_ready(side) or not is_instance_valid(_backend) or not _backend.has_method("is_rumbling"): return false
	var record: Dictionary = _motion_state.selected(side)
	var sample: Dictionary = record.get("sample", {})
	return bool(_backend.call("is_rumbling", int(sample.get("npad_id", -1)), side, int(record.get("generation", -1))))


func stop_rumble(side: String = "") -> void:
	if not side in ["", "left", "right"]: return
	if is_instance_valid(_backend) and _backend.has_method("stop_rumble"):
		_backend.call("stop_rumble", side)


func _exit_tree() -> void:
	stop_rumble()
	save_motion_diagnostics("exit")


func request_recenter(side: String = "") -> Dictionary:
	if not side in ["", "left", "right"]: return {"started": [], "blocked": {side: "INVALID_SIDE"}}
	_initialize_adapter()
	if not _pause_reasons.is_empty():
		return {"started": [], "blocked": {"left": "PAUSED", "right": "PAUSED"}}
	_append_event("RECENTER_REQUEST side=%s" % (side if not side.is_empty() else "both"))
	_poll_motion()
	_record_motion_snapshot("before_recenter")
	stop_rumble(side)
	var result: Dictionary = _runtime.request_recenter(side)
	_update_pose_tracker()
	_collect_events()
	_publish_discontinuities()
	_record_motion_snapshot("after_recenter")
	return result


## Refresh connection and tracking state without changing either hand's neutral.
func refresh_controller_status() -> void:
	_initialize_adapter()
	_poll_motion()


## Small, bounded connection-only record for diagnosing a failed or degraded
## song start. It never contains motion samples, positions, songs or settings.
func record_start_diagnostic(outcome: String) -> bool:
	var pads: Array[Dictionary] = []
	for value: Variant in _motion_state.npads:
		if not value is Dictionary: continue
		var pad: Dictionary = value
		pads.append({"npad_id":pad.get("npad_id",-1), "style":pad.get("style",""),
			"connected":bool(pad.get("connected",false)),
			"left_connected":bool(pad.get("left_connected",false)),
			"right_connected":bool(pad.get("right_connected",false))})
	var hands := {}
	for side: String in SIDES:
		var status := side_status(side)
		hands[side] = {"ready":status.get("ready",false), "status":status.get("status",""),
			"reason":status.get("reason",""), "stream_status":status.get("stream_status",""),
			"tracking_state":_pose_tracker.status(side).get("state","")}
	var directory := "user://OpenSaber/Diagnostics"
	if DirAccess.make_dir_recursive_absolute(directory) != OK: return false
	var file := FileAccess.open(directory.path_join("start-latest.json"), FileAccess.WRITE)
	if file == null: return false
	file.store_string(JSON.stringify({"schema":1, "game_version":ProjectSettings.get_setting("application/config/version","unknown"),
		"saved_utc":Time.get_datetime_string_from_system(true), "outcome":outcome,
		"backend_status":_motion_state.backend_status, "pause_reasons":_pause_reasons.keys(),
		"npads":pads, "hands":hands}) + "\n")
	file.flush()
	var ok := file.get_error() == OK
	file.close()
	return ok


func get_pose(side: String) -> Basis:
	if not _initialized or not side in SIDES or not _pause_reasons.is_empty():
		return INVALID_POSE
	var pose: Basis = _tracked_poses.get(side,INVALID_POSE)
	return pose if Mapper.is_valid_basis(pose) else INVALID_POSE


func set_gyro_pose_enabled(enabled: bool) -> void:
	if gyro_pose_enabled==enabled: return
	_record_motion_snapshot("before_pose_source_change")
	gyro_pose_enabled=enabled
	_diagnostics.pose_source="gyro" if enabled else "native"
	_pose_tracker.reset()
	_update_pose_tracker()
	_append_event("POSE_SOURCE %s; integration reset" % ("gyro" if enabled else "native"))
	_publish_discontinuities()
	_record_motion_snapshot("after_pose_source_change")
	if _diagnostics.phase=="paused": save_motion_diagnostics("pose_source_change")


func set_auto_tilt_enabled(enabled: bool) -> void:
	if auto_tilt_enabled == enabled: return
	auto_tilt_enabled = enabled
	_initialize_adapter()
	_publish_discontinuities()

func get_auto_tilt_frame(side: String) -> Basis:
	return _auto_tilt.frame(side)

func auto_tilt_status(side: String) -> String:
	return _auto_tilt.status(side)

func auto_tilt_details(side: String) -> Dictionary:
	return _auto_tilt.details(side)

func _update_pose_tracker() -> void:
	for side: String in SIDES:
		var raw_pose: Basis = _runtime.mapped_pose(side)
		var record: Dictionary = _motion_state.selected(side)
		var session: Dictionary = _runtime.sessions[side]
		_tracked_poses[side]=_pose_tracker.sample(side,raw_pose,session.neutral,session.solution,int(_runtime.status_for(side).neutral_revision),
			Mapper.is_valid_basis(raw_pose) and _pause_reasons.is_empty(),record.get("sample",{}),_snapshot_observed_msec,gyro_pose_enabled)
		_auto_tilt.observe(side,{"sample":record.get("sample",{}),"solution":session.solution,
			"pose":_tracked_poses[side],"ready":Mapper.is_valid_basis(_tracked_poses[side]) and _pause_reasons.is_empty(),
			"stream":str(record.get("id",""))+"|"+str(record.get("generation",-1)),
			"neutral_revision":_runtime.status_for(side).neutral_revision,"observed_ms":_snapshot_observed_msec})


func is_ready(side: String) -> bool:
	return Mapper.is_valid_basis(get_pose(side))


func side_status(side: String) -> Dictionary:
	var result: Dictionary = _runtime.status_for(side)
	var record: Dictionary = _motion_state.selected(side)
	var sample: Dictionary = record.get("sample", {})
	result["ready"] = is_ready(side)
	result["revision"] = int(_revisions.get(side, -1))
	result["pose_epoch"] = pose_epoch
	result["backend_status"] = _motion_state.backend_status
	result["stream_status"] = record.get("status", "NO_STREAM")
	result["stream_id"] = record.get("id", "")
	result["generation"] = record.get("generation", -1)
	result["sampling_number"] = sample.get("sampling_number", 0)
	result["age_ms"] = sample.get("age_ms", -1)
	result["paused"] = not _pause_reasons.is_empty()
	result["physical_axes_verified"] = false
	if result["paused"] and side in SIDES:
		result["status"] = "BLOCKED"
		result["reason"] = "PAUSED"
	return result


## Raw acceleration for the bounded experimental assist. This is the same
## selected cached sample used by the orientation pipeline, never mapped or
## recentered. Units and absolute world axes are not silently reclassified.
func get_acceleration_sample(side: String) -> Dictionary:
	if not _initialized or not side in SIDES or not _pause_reasons.is_empty():
		return {"valid":false}
	var record: Dictionary = _motion_state.selected(side)
	var sample: Dictionary = record.get("sample", {})
	return {"valid":is_ready(side) and record.get("status", "") == "LIVE" and sample.get("valid", false),
		"accel_native":sample.get("accel_native", Vector3.ZERO),
		"direction":sample.get("direction", INVALID_POSE),
		"sampling_number":int(sample.get("sampling_number", 0)),
		"generation":int(record.get("generation", -1)),
		"age_ms":int(sample.get("age_ms", -1)),
		"delta_time_native":sample.get("delta_time_native", 0),
		"snapshot_observed_msec":_snapshot_observed_msec,
		"id":record.get("id", ""), "side_revision":int(_revisions.get(side, -1))}


## Reserved for a separately labeled explicit save action; no game key invokes it.
## A/B/L/R never call this. Each side reports SAVED, FAILED, or SKIPPED independently.
## A failed write retains its previous file; the other side may still succeed.
func save_current_profiles() -> Dictionary:
	_initialize_adapter()
	if _pause_reasons.is_empty():
		_poll_motion()
	var results: Dictionary = {}
	for side: String in SIDES:
		var profile: Dictionary = _runtime.profile_for_explicit_confirmation(side) if is_ready(side) else {}
		if profile.is_empty():
			results[side] = {"ok": false, "status": "SKIPPED", "error": "NO_LIVE_RECENTERED_POSE"}
			_append_event("PROFILE_SAVE %s SKIPPED no LIVE recentered pose" % side)
			continue
		var saved: Dictionary = ProfileStore.save_confirmed_profile(profile, true)
		if saved.get("ok", false):
			var installed: bool = _runtime.install_saved_profile(profile)
			results[side] = {"ok": installed, "status": "SAVED" if installed else "FAILED",
				"error": "" if installed else "SAVED_BUT_RUNTIME_INSTALL_FAILED", "persisted": true}
		else:
			results[side] = {"ok": false, "status": "FAILED", "error": saved.get("error", "UNKNOWN"), "persisted": false}
		_append_event("PROFILE_SAVE %s %s error=%s; coordinate convention only" % [side, results[side]["status"], results[side]["error"]])
	_collect_events()
	_update_pose_tracker()
	_publish_discontinuities()
	return results


func drain_events() -> Array[String]:
	var result: Array[String] = _events.duplicate()
	_events.clear()
	return result


func _poll_motion() -> void:
	var started := Time.get_ticks_usec()
	if not _initialized or not _pause_reasons.is_empty():
		return
	var now: int = _now_ms()
	var snapshot: Dictionary = _read_backend_snapshot()
	_last_polled_frame = Engine.get_process_frames()
	_native_snapshot_ms=snapshot.get("host_ticks_ms")
	_poll_interval_ms=now-_snapshot_observed_msec if _snapshot_observed_msec>=0 else null
	_motion_state.ingest(snapshot, now)
	_diagnostic_has_stream = _diagnostic_has_stream or not _motion_state.records.is_empty()
	_snapshot_observed_msec = now
	_runtime.update({"left": _motion_state.selected("left"), "right": _motion_state.selected("right")}, now)
	_update_pose_tracker()
	_collect_events()
	_publish_discontinuities()
	_record_motion_snapshot()
	var elapsed := Time.get_ticks_usec()-started
	_perf_polls+=1
	_perf_total_us+=elapsed
	_perf_max_us=maxi(_perf_max_us,elapsed)
	for side: String in SIDES:
		var tracking: Dictionary = _pose_tracker.status(side)
		_perf_integrated[side]+=int(tracking.get("processed_samples",0))
		_perf_gaps[side]+=int(tracking.get("history_gaps",0)) if int(tracking.get("processed_samples",0))>0 else 0


func start_detailed_motion_capture(duration_ms: int = 60000) -> void:
	_diagnostics.begin_capture(_now_ms(),duration_ms)
	_diagnostic_dirty=true


func take_performance_status() -> Dictionary:
	var hands := {}
	for side: String in SIDES:
		var sensor: Dictionary = _motion_state.selected(side).get("sample",{})
		var hand := {"integrated":_perf_integrated[side],"history_resyncs":_perf_gaps[side],
			"neutral_revision":int(_runtime.status_for(side).get("neutral_revision",0)),
			"history_version":sensor.get("history_version",0),"generation":sensor.get("generation",0),
			"sampling_number":sensor.get("sampling_number",0)}
		for key: String in ["received_samples","accepted_samples","duplicate_samples","missing_samples","invalid_samples"]:
			hand[key]=sensor.get(key,0)
		hands[side]=hand
		_perf_integrated[side]=0
		_perf_gaps[side]=0
	var result := {"polls":_perf_polls,"total_us":_perf_total_us,"max_us":_perf_max_us,
		"reused_physics_callbacks":_perf_reused_physics,"detailed_capture":_diagnostics.capture_active(_now_ms()),"hands":hands}
	_perf_polls=0;_perf_total_us=0;_perf_max_us=0;_perf_reused_physics=0
	return result


func set_diagnostic_context(mode: String, phase: String) -> void:
	var was_playing: bool = _diagnostics.phase == "playing"
	if not _diagnostics.set_context(_now_ms(),mode,phase): return
	_record_motion_snapshot("context_change")
	if was_playing and phase != "playing": save_motion_diagnostics(phase)


func save_motion_diagnostics(reason: String = "manual") -> Dictionary:
	if not _diagnostic_has_stream: return {"ok":true,"skipped":true}
	var result: Dictionary = _diagnostics.save(reason)
	if not result.get("skipped",false): _last_diagnostic_save=result
	return result

func diagnostic_save_status() -> Dictionary:
	return _last_diagnostic_save.duplicate()


func _record_motion_snapshot(label: String = "sample") -> void:
	if not _diagnostic_has_stream: return
	var force: bool = label != "sample" or _diagnostic_dirty
	# Paused/menu idle samples must not evict the preceding gameplay evidence.
	if not force and _diagnostics.phase not in ["playing","unknown"]: return
	var now: int = _now_ms()
	if not _diagnostics.sample_due(now,force): return
	var hands := {}
	for side: String in SIDES:
		var record: Dictionary = _motion_state.selected(side)
		var sample: Dictionary = record.get("sample",{})
		var session: Dictionary = _runtime.sessions[side]
		var status: Dictionary = side_status(side)
		var hand := {"raw_direction":Diagnostics.matrix(sample.get("direction")),
			"native_direction_raw9":Diagnostics.raw_matrix(sample.get("direction_raw9")),
			"mapped_direction":Diagnostics.matrix(get_pose(side)) if is_ready(side) else null,
			"unconstrained_direction":Diagnostics.matrix(_runtime.mapped_pose(side)) if is_ready(side) else null,
			"pose_tracking":_pose_tracker.status(side),
			"auto_tilt_status":_auto_tilt.status(side),"auto_tilt_frame":Diagnostics.matrix(_auto_tilt.frame(side)) if auto_tilt_enabled else null,
			"neutral_direction":Diagnostics.matrix(session.neutral) if session.neutral_valid else null,
			"gyro_native":Diagnostics.vector(sample.get("gyro_native")),
			"accel_native":Diagnostics.vector(sample.get("accel_native")),
			"angle_native":Diagnostics.vector(sample.get("angle_native")),
			"mapping_transpose":session.solution.get("transpose"),
			"mapping_transform":Diagnostics.matrix(session.solution.get("transform")),
			"snapshot_observed_ms":_snapshot_observed_msec,"backend_status":_motion_state.backend_status,
			"native_snapshot_ms":_native_snapshot_ms,"poll_interval_ms":_poll_interval_ms,"native_status":sample.get("status")}
		# Deliberate whitelist: no account, song, path, profile evidence or network payloads.
		for key: String in ["status","reason","ready","revision","neutral_revision","stream_status","generation","sampling_number","age_ms","mapping_source","candidate_id","paused"]:
			hand[key]=status.get(key)
		for key: String in ["npad_id","style","connected","started","valid","fresh","new_sample","read_count","accepted_samples","delta_time_native","interpolated","raw_finite","raw_direction_valid","raw_zero_signal","raw_attributes","raw_delta_time","sample_connected","at_rest_known","at_rest","at_rest_result","fusion_known","fusion_enabled","fusion_result"]:
			hand[key]=sample.get(key)
		hands[side]=hand
	_diagnostics.capture(now,hands,label)
	_diagnostic_dirty=false


## Override only in isolated host tests. Production reads the real singleton.
func _read_backend_snapshot() -> Dictionary:
	if not is_instance_valid(_backend):
		return {"available": false, "status": "NO_BACKEND"}
	if not _backend.has_method("get_status"):
		return {"available": false, "status": "API_MISMATCH"}
	var result: Variant = _backend.call("get_status")
	if not result is Dictionary:
		return {"available": false, "status": "MALFORMED_BACKEND"}
	# Reject malformed containers before the frozen state's typed assignments.
	# Otherwise a failed assignment could leave a previous live record cached.
	for field: String in ["environment", "units"]:
		if result.has(field) and not result[field] is Dictionary:
			return {"available": false, "status": "MALFORMED_BACKEND"}
	for field: String in ["npads", "sensors"]:
		if result.has(field) and not result[field] is Array:
			return {"available": false, "status": "MALFORMED_BACKEND"}
	return result


func _now_ms() -> int:
	return Time.get_ticks_msec()


func _continuity_for(side: String) -> Dictionary:
	var record: Dictionary = _motion_state.selected(side)
	var sample: Dictionary = record.get("sample", {})
	var signature: String = "" if record.is_empty() else "%s|%s|%s" % [record.get("id", ""), record.get("generation", -1), sample.get("style", "")]
	return {"stream": signature, "ready": is_ready(side), "neutral_revision": _runtime.status_for(side).get("neutral_revision", 0),"tracker_generation":_pose_tracker.generation(side),"auto_tilt_revision":_auto_tilt.revision(side) if auto_tilt_enabled else -1}


func _publish_discontinuities() -> void:
	for side: String in SIDES:
		var current: Dictionary = _continuity_for(side)
		if current != _continuity.get(side, {}):
			_continuity[side] = current
			_bump_revision(side, str(_runtime.status_for(side).get("reason", "POSE_STATE_CHANGED")))


func _bump_revision(side: String, reason: String) -> void:
	stop_rumble(side)
	_revisions[side] = int(_revisions[side]) + 1
	pose_epoch += 1
	_append_event("POSE_RESET %s revision=%d epoch=%d reason=%s" % [side, _revisions[side], pose_epoch, reason])
	pose_reset.emit(side, int(_revisions[side]), reason)


func _collect_events() -> void:
	for event: String in _motion_state.drain_events():
		_append_event("MOTION " + event)
	for event: String in _runtime.drain_events():
		_append_event("RECENTER " + event)


func _append_event(event: String) -> void:
	if _events.size() >= MAX_PENDING_EVENTS:
		_events.pop_front()
	_events.append(event)
	_diagnostics.event(_now_ms(),event)
	_diagnostic_dirty=true
