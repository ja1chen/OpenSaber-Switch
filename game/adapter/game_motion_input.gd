extends Node
## NXMotion adapter; frozen validation/mapping with immediate session recenter.
## L/R manually recenter one hand. Entering/resuming gameplay recenters both.
## No synthetic poses, positional tracking, three-action fitting, or disk logging.
## Configure custom_user_dir_name="GodotNXProbe" to reuse v0.4 profiles.
## Consumers MUST drop sweep history when side_status(side).revision changes,
## or on pose_reset. A newly ready pose starts a new sweep, never joins the old one.

signal pose_reset(side: String, revision: int, reason: String)

const MotionState = preload("res://motion_state.gd")
const MotionRuntime = preload("res://switch_adapter/immediate_motion_runtime.gd")
const ProfileStore = preload("res://motion_profile_store.gd")
const Mapper = preload("res://orientation_mapper.gd")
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


func _ready() -> void:
	# Poll before ordinary scene updates without changing the parent's pause mode.
	process_priority = -100
	_initialize_adapter()
	_poll_motion()


func _process(_delta: float) -> void:
	if _pause_reasons.is_empty():
		_poll_motion()


func _initialize_adapter() -> void:
	if _initialized:
		return
	_initialized = true
	if Engine.has_singleton("NXMotion"):
		_backend = Engine.get_singleton("NXMotion")
	# Startup is strictly read-only. No neutral is ever loaded or persisted.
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


## Useful for a song restart or scene transition. Coordinate profiles survive.
func invalidate_session(reason: String = "GAME_RESET") -> void:
	_initialize_adapter()
	_runtime.reset_session(reason)
	_collect_events()
	for side: String in SIDES:
		_continuity[side] = _continuity_for(side)
		_bump_revision(side, reason)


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


func request_recenter(side: String = "") -> Dictionary:
	if not side in ["", "left", "right"]: return {"started": [], "blocked": {side: "INVALID_SIDE"}}
	_initialize_adapter()
	if not _pause_reasons.is_empty():
		return {"started": [], "blocked": {"left": "PAUSED", "right": "PAUSED"}}
	_poll_motion()
	stop_rumble(side)
	var result: Dictionary = _runtime.request_recenter(side)
	_collect_events()
	_publish_discontinuities()
	return result


func get_pose(side: String) -> Basis:
	if not _initialized or not side in SIDES or not _pause_reasons.is_empty():
		return INVALID_POSE
	var pose: Basis = _runtime.mapped_pose(side)
	return pose if Mapper.is_valid_basis(pose) else INVALID_POSE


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
	_publish_discontinuities()
	return results


func drain_events() -> Array[String]:
	var result: Array[String] = _events.duplicate()
	_events.clear()
	return result


func _poll_motion() -> void:
	if not _initialized or not _pause_reasons.is_empty():
		return
	var now: int = _now_ms()
	_motion_state.ingest(_read_backend_snapshot(), now)
	_snapshot_observed_msec = now
	_runtime.update({"left": _motion_state.selected("left"), "right": _motion_state.selected("right")}, now)
	_collect_events()
	_publish_discontinuities()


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
	return {"stream": signature, "ready": is_ready(side), "neutral_revision": _runtime.status_for(side).get("neutral_revision", 0)}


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
