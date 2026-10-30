extends RefCounted
## Session-only recenter state machine. Inject validated MotionState records and time.
## Coordinate profiles may persist elsewhere; raw neutral, poses and counters NEVER do.
## No HID, clocks, disk writes, generated data, fitting, or automatic guide transitions.
const Mapper = preload("res://orientation_mapper.gd")
const ProfileStore = preload("res://motion_profile_store.gd")
const Experimental = preload("res://experimental_motion_convention.gd")
const SIDES := ["left", "right"]
const HOLD_MS := 400
const HOLD_SAMPLES := 12
const MAX_SAMPLE_GAP_MS := 250
const STALE_MS := 500
const RESUME_GAP_MS := 1000
const STABILITY_DEG := 5.0
const INVALID_POSE := Basis(Vector3.ZERO, Vector3.ZERO, Vector3.ZERO)
var experimental_enabled: bool = true
var profiles: Dictionary = {}
var profile_error: String = ""
var current_records: Dictionary = {}
var sessions: Dictionary = {}
var now_ms: int = 0
var last_update_ms: int = -1
var events: Array[String] = []

func _init(enable_experimental: bool = true) -> void:
	experimental_enabled = enable_experimental
	for hand: String in SIDES:
		sessions[hand] = _new_session()

func _new_session() -> Dictionary:
	return {"status": "BLOCKED", "reason": "NO_STREAM", "profile_key": "", "solution": {},
		"mapping_source": "NONE", "candidate_id": "",
		"signature": "", "counter": -1, "last_unique_ms": -1, "stream_ok": false,
		"neutral_valid": false, "neutral": INVALID_POSE, "collecting": false,
		"hold_start": -1, "hold_last": -1, "hold_count": 0, "hold_first": INVALID_POSE,
		"hold_mean": Quaternion.IDENTITY, "last_counted": -1}

func set_profiles(load_result: Dictionary) -> void:
	# The caller loads once. Replacing configuration never restores an old neutral.
	profiles.clear()
	profile_error = str(load_result.get("error", ""))
	if load_result.get("ok", false) == true and load_result.get("profiles") is Dictionary:
		for key: Variant in load_result["profiles"]:
			var incoming: Variant = load_result["profiles"][key]
			if not key is String or not incoming is Dictionary:
				profile_error = "INVALID_PROFILE_SET"
				break
			var style: String = str(incoming.get("controller_style", ""))
			var hand: String = str(incoming.get("side", ""))
			var checked: Dictionary = ProfileStore.validate_profile(incoming, style, hand)
			if not checked.get("ok", false) or key != style + ":" + hand:
				profile_error = "INVALID_PROFILE_SET"
				break
			profiles[key] = checked["profile"]
	else:
		profile_error = profile_error if not profile_error.is_empty() else "PROFILE_LOAD_FAILED"
	if not profile_error.is_empty():
		profiles.clear()
	reset_session("PROFILE_RELOADED")
	for hand: String in SIDES:
		sessions[hand]["solution"] = {}
		sessions[hand]["status"] = "BLOCKED"

func update(records: Dictionary, time_ms: int) -> void:
	now_ms = time_ms
	if last_update_ms >= 0 and (time_ms < last_update_ms or time_ms - last_update_ms > RESUME_GAP_MS):
		reset_session("CLOCK_REGRESSION" if time_ms < last_update_ms else "RESUME_GAP")
	last_update_ms = time_ms
	current_records = records.duplicate(true)
	for hand: String in SIDES:
		var incoming: Variant = current_records.get(hand, {})
		_update_side(hand, incoming if incoming is Dictionary else {})

func _update_side(hand: String, record: Dictionary) -> void:
	var session: Dictionary = sessions[hand]
	var error: String = _sample_error(record, hand)
	if not error.is_empty():
		_invalidate(hand, error)
		session["stream_ok"] = false
		session["status"] = "BLOCKED"
		return
	var sample: Dictionary = record["sample"]
	var style: String = str(sample.get("style", ""))
	var signature := "%s|%s|%s" % [record.get("id", ""), record.get("generation", -1), style]
	var number: int = int(sample["sampling_number"])
	var changed: bool = signature != session["signature"]
	if changed:
		_invalidate(hand, "STREAM_CHANGED")
		session["signature"] = signature
		session["counter"] = -1
		session["last_unique_ms"] = -1
	if number < int(session["counter"]):
		_invalidate(hand, "SAMPLE_REGRESSION")
		session["last_unique_ms"] = -1
	var unique: bool = number != int(session["counter"])
	if unique:
		session["counter"] = number
		session["last_unique_ms"] = now_ms
	elif session["last_unique_ms"] < 0 or now_ms - int(session["last_unique_ms"]) > STALE_MS:
		_invalidate(hand, "SAMPLE_STALLED")
		session["stream_ok"] = false
		session["status"] = "BLOCKED"
		return
	session["stream_ok"] = true
	var key: String = style + ":" + hand
	session["profile_key"] = key
	var solution: Dictionary = {}
	var mapping_source := "NONE"
	var candidate_id := ""
	var mapping_error := "PROFILE_MISSING"
	if not profile_error.is_empty():
		mapping_error = "PROFILE_FILE_INVALID"
	elif profiles.has(key):
		var checked: Dictionary = ProfileStore.validate_profile(profiles[key], style, hand)
		if checked.get("ok", false):
			solution = _mapper_solution(checked["profile"])
			mapping_source = "USER_CONFIRMED_PROFILE"
		else:
			mapping_error = "PROFILE_INVALID"
	if solution.is_empty() and experimental_enabled:
		var candidate: Dictionary = Experimental.for_stream(style, hand)
		if not candidate.is_empty():
			solution = _mapper_solution(candidate)
			mapping_source = "EXPERIMENTAL"
			candidate_id = candidate["candidate_id"]
	if solution.is_empty():
		_invalidate(hand, mapping_error)
		session["solution"] = {}
		session["mapping_source"] = "NONE"
		session["candidate_id"] = ""
		session["status"] = "BLOCKED"
		return
	if session["mapping_source"] != mapping_source or session["candidate_id"] != candidate_id:
		_invalidate(hand, "MAPPING_SOURCE_CHANGED")
		events.append("%s MAPPING_SOURCE %s candidate=%s; physical_axes_verified=false; source=%s" % [hand, mapping_source, candidate_id, Experimental.SOURCE_URL if mapping_source == "EXPERIMENTAL" else "stored explicit user confirmation"])
	session["solution"] = solution
	session["mapping_source"] = mapping_source
	session["candidate_id"] = candidate_id
	if session["collecting"]:
		if session["hold_last"] >= 0 and now_ms - int(session["hold_last"]) > MAX_SAMPLE_GAP_MS:
			_invalidate(hand, "SAMPLE_GAP")
		elif unique:
			_collect(hand, sample)
	if session["neutral_valid"]:
		var pose: Basis = Mapper.map_pose(sample["direction"], session["neutral"], session["solution"])
		if not Mapper.is_valid_basis(pose):
			_invalidate(hand, "INVALID_MAPPED_POSE")
	session["status"] = "COLLECTING" if session["collecting"] else ("LIVE" if session["neutral_valid"] else "NEED_RECENTER")

func request_recenter(hand: String = "") -> Dictionary:
	var result := {"started": [], "blocked": {}}
	for side: String in SIDES:
		if not hand.is_empty() and side != hand:
			continue
		var session: Dictionary = sessions[side]
		if session["collecting"]:
			continue
		if session["status"] not in ["NEED_RECENTER", "LIVE"] or not session["stream_ok"]:
			result["blocked"][side] = session["reason"]
			continue
		_invalidate(side, "RECENTER_REQUESTED")
		session["collecting"] = true
		session["last_counted"] = int(session["counter"])
		session["status"] = "COLLECTING"
		result["started"].append(side)
		events.append("%s RECENTER_BEGIN after_sample=%d; coordinate profile unchanged" % [side, session["counter"]])
	return result

func _collect(hand: String, sample: Dictionary) -> void:
	var session: Dictionary = sessions[hand]
	var number: int = int(sample["sampling_number"])
	if number <= int(session["last_counted"]):
		return
	session["last_counted"] = number
	var raw: Basis = sample["direction"]
	if session["hold_count"] > 0 and _angle(session["hold_first"], raw) > STABILITY_DEG:
		_invalidate(hand, "UNSTABLE")
		return
	if session["hold_count"] == 0:
		session["hold_start"] = now_ms
		session["hold_first"] = raw
		session["hold_mean"] = raw.orthonormalized().get_rotation_quaternion()
	else:
		session["hold_mean"] = (session["hold_mean"] as Quaternion).slerp(raw.orthonormalized().get_rotation_quaternion(), 1.0 / float(session["hold_count"] + 1))
	session["hold_last"] = now_ms
	session["hold_count"] += 1
	if session["hold_count"] >= HOLD_SAMPLES and now_ms - int(session["hold_start"]) >= HOLD_MS:
		var neutral: Basis = Basis(session["hold_mean"])
		if not Mapper.is_valid_basis(neutral):
			_invalidate(hand, "INVALID_NEUTRAL")
			return
		session["neutral"] = neutral
		session["neutral_valid"] = true
		session["collecting"] = false
		session["reason"] = "RECENTERED"
		events.append("%s RECENTER_READY new_samples=%d duration_ms=%d; session neutral only; no configuration write" % [hand, session["hold_count"], now_ms - int(session["hold_start"])])

func reset_session(reason: String = "USER_RESET") -> void:
	for hand: String in SIDES:
		_invalidate(hand, reason)
		var session: Dictionary = sessions[hand]
		session["status"] = "NEED_RECENTER" if session["stream_ok"] and not session["solution"].is_empty() else "BLOCKED"
	events.append("SESSION_RESET %s; coordinate profiles preserved" % reason)

func _invalidate(hand: String, reason: String) -> void:
	var session: Dictionary = sessions[hand]
	if session["neutral_valid"] or session["collecting"]:
		events.append("%s SESSION_NEUTRAL_CLEARED %s" % [hand, reason])
	session["neutral_valid"] = false
	session["neutral"] = INVALID_POSE
	session["collecting"] = false
	session["hold_start"] = -1
	session["hold_last"] = -1
	session["hold_count"] = 0
	session["hold_first"] = INVALID_POSE
	session["hold_mean"] = Quaternion.IDENTITY
	session["reason"] = reason

func mapped_pose(hand: String) -> Basis:
	if not sessions.has(hand):
		return INVALID_POSE
	var session: Dictionary = sessions[hand]
	var record: Dictionary = current_records.get(hand, {})
	if session["status"] != "LIVE" or not session["neutral_valid"] or not _sample_error(record, hand).is_empty():
		return INVALID_POSE
	var pose: Basis = Mapper.map_pose(record["sample"]["direction"], session["neutral"], session["solution"])
	return pose if Mapper.is_valid_basis(pose) else INVALID_POSE

func status_for(hand: String) -> Dictionary:
	if not sessions.has(hand):
		return {"status": "BLOCKED", "reason": "UNKNOWN_SIDE", "progress": 0.0}
	var session: Dictionary = sessions[hand]
	var held_ms: int = maxi(0, now_ms - int(session["hold_start"])) if session["hold_start"] >= 0 else 0
	var progress: float = minf(float(session["hold_count"]) / HOLD_SAMPLES, float(held_ms) / HOLD_MS)
	return {"status": session["status"], "reason": session["reason"],
		"profile_key": session["profile_key"], "has_profile": profiles.has(session["profile_key"]),
		"mapping_source": session["mapping_source"], "candidate_id": session["candidate_id"], "profile_error": profile_error,
		"progress": clampf(progress * 100.0, 0.0, 100.0) if session["collecting"] else (100.0 if session["status"] == "LIVE" else 0.0),
		"hold_count": session["hold_count"], "held_ms": held_ms, "hardware_identity_verified": false}

func _sample_error(record: Dictionary, hand: String) -> String:
	if record.is_empty():
		return "NO_STREAM"
	if record.get("side", "") != hand:
		return "WRONG_SIDE"
	if record.get("status", "") != "LIVE":
		return str(record.get("status", "SIGNAL_INVALID"))
	if not record.get("sample") is Dictionary:
		return "MALFORMED_SAMPLE"
	var sample: Dictionary = record["sample"]
	if sample.get("connected", true) != true or sample.get("started", true) != true:
		return "DISCONNECTED"
	if sample.get("fresh", false) != true or sample.get("valid", false) != true:
		return "SIGNAL_INVALID"
	if not sample.get("sampling_number") is int or int(sample["sampling_number"]) <= 0:
		return "INVALID_COUNTER"
	if not sample.get("age_ms") is int or int(sample["age_ms"]) < 0 or int(sample["age_ms"]) > STALE_MS:
		return "STALE"
	var raw: Variant = sample.get("direction")
	if not raw is Basis or not Mapper.is_valid_basis(raw):
		return "INVALID_RAW_POSE"
	for field: String in ["accel_native", "gyro_native"]:
		if sample.has(field) and (not sample[field] is Vector3 or not (sample[field] as Vector3).is_finite()):
			return "NONFINITE_VECTOR"
	return ""

func profile_for_explicit_confirmation(hand: String) -> Dictionary:
	# Called only by the separate, clearly labeled save action, never by A/L.
	if not sessions.has(hand) or not Mapper.is_valid_basis(mapped_pose(hand)):
		return {}
	var session: Dictionary = sessions[hand]
	var record: Dictionary = current_records[hand]
	var style: String = str(record["sample"].get("style", ""))
	var solution: Dictionary = session["solution"]
	var transform: Basis = solution["transform"]
	var profile := {"contract": ProfileStore.CONTRACT,
		"grip_convention": ProfileStore.GRIP_CONVENTION,
		"mapping_convention": ProfileStore.MAPPING_CONVENTION,
		"controller_style": style, "side": hand, "transpose": solution["transpose"],
		"transform_row_major9": [transform.x.x, transform.y.x, transform.z.x, transform.x.y, transform.y.y, transform.z.y, transform.x.z, transform.y.z, transform.z.z],
		"evidence": {"kind": "user_confirmed", "reference": "Explicit in-app R/V save; candidate=%s; sample=%d" % [session["candidate_id"] if not str(session["candidate_id"]).is_empty() else "stored-profile", session["counter"]]}}
	var checked: Dictionary = ProfileStore.validate_profile(profile, style, hand)
	return checked.get("profile", {}) if checked.get("ok", false) else {}

func install_saved_profile(profile: Dictionary) -> bool:
	# Store already reported success. Promote only the current exact convention.
	var hand: String = str(profile.get("side", ""))
	var style: String = str(profile.get("controller_style", ""))
	var checked: Dictionary = ProfileStore.validate_profile(profile, style, hand)
	if not checked.get("ok", false) or not sessions.has(hand):
		return false
	var session: Dictionary = sessions[hand]
	var next: Dictionary = _mapper_solution(checked["profile"])
	var key: String = style + ":" + hand
	profiles[key] = checked["profile"]
	if session["profile_key"] == key and session["solution"].get("transpose") == next["transpose"] and session["solution"].get("transform") == next["transform"]:
		session["mapping_source"] = "USER_CONFIRMED_PROFILE"
		session["candidate_id"] = ""
		session["solution"] = next
	else:
		_invalidate(hand, "SAVED_MAPPING_CHANGED")
		session["status"] = "BLOCKED"
	events.append("%s PROFILE_SAVED_BY_USER; no neutral persisted; physical_axes_verified=false" % hand)
	return true

static func _mapper_solution(profile: Dictionary) -> Dictionary:
	var matrix: Array = profile["transform_row_major9"]
	var transform := Basis(Vector3(matrix[0], matrix[3], matrix[6]), Vector3(matrix[1], matrix[4], matrix[7]), Vector3(matrix[2], matrix[5], matrix[8]))
	# This private token is required by the frozen mapper API, NOT a UI assertion.
	return {"ok": true, "status": "FIT_READY", "transpose": profile["transpose"], "transform": transform}

static func _angle(a: Basis, b: Basis) -> float:
	return rad_to_deg(a.orthonormalized().get_rotation_quaternion().angle_to(b.orthonormalized().get_rotation_quaternion()))

func drain_events() -> Array[String]:
	var result: Array[String] = events.duplicate()
	events.clear()
	return result
