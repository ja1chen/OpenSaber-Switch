extends RefCounted
## Pure validation/state layer. Real app only supplies NXMotion snapshots.
## Tests inject fixtures explicitly; no sample synthesis occurs here.

const STALE_MS: int = 500
const CALIBRATION_GAP_MS: int = 250
const RESUME_GAP_MS: int = 1000
const CALIBRATION_MS: int = 1800
const MIN_CALIBRATION_SAMPLES: int = 40
const MAPPING_NOTE := "GUIDED FIT: raw pose hidden until session mapping; FIT_READY is NOT physical verification"
const GYRO_FALLBACK := "native raw units (not verified rad/s)"
var backend_status: String = "NO_BACKEND"
var records: Dictionary = {}
var environment: Dictionary = {}
var npads: Array = []
var backend_diagnostics: Dictionary = {}
var metadata: Dictionary = {}
var events: Array[String] = []
var last_ingest_ms: int = -1
var source_label: String = "NXMotion live backend; hardware acceptance NOT VERIFIED"

func ingest(snapshot: Dictionary, now_ms: int) -> void:
	if last_ingest_ms >= 0 and now_ms - last_ingest_ms > RESUME_GAP_MS:
		for item: Dictionary in records.values():
			_clear_local(item, "RESUME_GAP")
			events.append("%s RESUME_GAP: local reference and bias cleared" % item["id"])
	last_ingest_ms = now_ms
	environment = snapshot.get("environment", {})
	npads = snapshot.get("npads", [])
	backend_diagnostics = {"stop_failures": snapshot.get("stop_failures", 0), "last_stop_result": snapshot.get("last_stop_result", -1), "last_stop_failure_result": snapshot.get("last_stop_failure_result", -1)}
	metadata = snapshot.get("units", {})
	if not bool(snapshot.get("available", false)):
		_set_backend(str(snapshot.get("status", "NO_BACKEND")))
		_invalidate_all(backend_status)
		return
	if int(snapshot.get("api_version", -1)) != 1:
		_set_backend("API_MISMATCH")
		_invalidate_all(backend_status)
		return
	_set_backend("AVAILABLE")
	var seen: Dictionary = {}
	var sensors: Variant = snapshot.get("sensors", [])
	if not sensors is Array:
		_set_backend("MALFORMED_BACKEND")
		_invalidate_all(backend_status)
		return
	for incoming: Variant in sensors:
		if not incoming is Dictionary:
			continue
		var sample: Dictionary = incoming
		var id: String = str(sample.get("id", ""))
		if id.is_empty():
			continue
		seen[id] = true
		var generation: int = int(sample.get("generation", snapshot.get("generation", 0)))
		if not records.has(id):
			records[id] = _new_record(id, generation)
		var record: Dictionary = records[id]
		if int(record["generation"]) != generation:
			_clear_local(record, "GENERATION_CHANGED")
			record["last_sample"] = -1
			record["generation"] = generation
			events.append("%s generation=%d: local reference and bias cleared" % [id, generation])
		record["sample"] = sample.duplicate(true)
		record["side"] = str(sample.get("side", "unknown"))
		var next_status: String = _sample_status(sample)
		var number: int = int(sample.get("sampling_number", 0))
		if next_status == "LIVE" and int(record["last_sample"]) > number:
			_clear_local(record, "SAMPLE_REGRESSION")
			events.append("%s sample counter regressed: local state cleared" % id)
		var unique: bool = next_status == "LIVE" and number != int(record["last_sample"])
		if next_status != "LIVE":
			if record["status"] == "LIVE" or record["calibration"] == "COLLECTING":
				_clear_local(record, next_status)
		else:
			record["pose"] = (record["neutral"] as Basis).inverse() * (sample["direction"] as Basis)
			if unique:
				_collect_calibration(record, now_ms)
				record["last_sample"] = number
		record["pose_visible"] = next_status == "LIVE"
		_set_record_status(record, next_status)
	for id: String in records.keys():
		if not seen.has(id):
			var record: Dictionary = records[id]
			if record["status"] != "DISCONNECTED":
				_clear_local(record, "DISCONNECTED")
			_expire_sample(record, "DISCONNECTED")
			record["pose_visible"] = false
			_set_record_status(record, "DISCONNECTED")

func _new_record(id: String, generation: int) -> Dictionary:
	return {"id": id, "generation": generation, "side": "unknown", "sample": {},
		"status": "NEW", "last_sample": -1, "pose_visible": false, "pose": Basis.IDENTITY,
		"neutral": Basis.IDENTITY, "recentered": false, "bias": Vector3.ZERO,
		"bias_ready": false, "calibration": "NOT_STARTED", "cal_count": 0,
		"cal_start_ms": -1, "cal_last_ms": -1, "cal_sum": Vector3.ZERO,
		"cal_first_gyro": Vector3.ZERO, "cal_first_accel": Vector3.ZERO}

func _sample_status(sample: Dictionary) -> String:
	if str(sample.get("status", "")) == "HID_UNAVAILABLE":
		return "HID_UNAVAILABLE"
	if not bool(sample.get("connected", false)):
		return "DISCONNECTED"
	var raw_status: String = str(sample.get("status", "UNKNOWN"))
	if raw_status in ["UNSUPPORTED", "HANDLE_ERROR", "START_ERROR", "SENSOR_DISCONNECTED", "INVALID_DATA", "ZERO_SIGNAL", "WAITING_FOR_SAMPLE", "WAITING_FOR_PROGRESS"]:
		return raw_status
	if not bool(sample.get("started", false)):
		return "START_ERROR" if int(sample.get("start_result", 0)) != 0 else "NOT_STARTED"
	if int(sample.get("sampling_number", 0)) <= 0 or int(sample.get("age_ms", -1)) < 0:
		return "NO_SAMPLES"
	if not bool(sample.get("fresh", false)) or int(sample.get("age_ms", STALE_MS + 1)) > STALE_MS:
		return "STALE"
	if not sample.get("accel_native") is Vector3 or not sample.get("gyro_native") is Vector3:
		return "MALFORMED_VECTOR"
	if not (sample["accel_native"] as Vector3).is_finite() or not (sample["gyro_native"] as Vector3).is_finite():
		return "NONFINITE"
	if not sample.get("direction") is Basis:
		return "MALFORMED_BASIS"
	var basis: Basis = sample["direction"]
	if not basis.is_finite():
		return "NONFINITE"
	if not wellformed_basis(basis):
		return "MALFORMED_BASIS"
	var raw: Variant = sample.get("direction_raw9", [])
	if not (raw is PackedFloat32Array or raw is PackedFloat64Array or raw is Array) or raw.size() != 9:
		return "MALFORMED_MATRIX"
	for component: Variant in raw:
		if not (component is float or component is int) or not is_finite(float(component)):
			return "NONFINITE"
	if not bool(sample.get("valid", false)):
		return raw_status if raw_status in ["WAITING_FOR_SAMPLE", "WAITING_FOR_PROGRESS", "INVALID_DATA"] else "INVALID_SAMPLE"
	return "LIVE"

func wellformed_basis(value: Basis) -> bool:
	return value.is_finite() and absf(value.x.length() - 1.0) < 0.15 \
		and absf(value.y.length() - 1.0) < 0.15 and absf(value.z.length() - 1.0) < 0.15 \
		and absf(value.x.dot(value.y)) < 0.15 and absf(value.x.dot(value.z)) < 0.15 \
		and absf(value.y.dot(value.z)) < 0.15 and absf(value.determinant() - 1.0) < 0.25

func _clear_local(record: Dictionary, reason: String) -> void:
	if record["calibration"] == "COLLECTING":
		record["calibration"] = "CANCELLED_" + reason
	elif bool(record["bias_ready"]):
		record["calibration"] = "CLEARED_" + reason
	record["bias_ready"] = false
	record["bias"] = Vector3.ZERO
	record["neutral"] = Basis.IDENTITY
	record["recentered"] = false
	record["pose_visible"] = false
	record["pose"] = Basis.IDENTITY
	record["cal_count"] = 0
	record["cal_start_ms"] = -1
	record["cal_last_ms"] = -1
	record["cal_sum"] = Vector3.ZERO

func _invalidate_all(reason: String) -> void:
	for record: Dictionary in records.values():
		_clear_local(record, reason)
		_expire_sample(record, reason)
		_set_record_status(record, reason)

func _set_backend(value: String) -> void:
	if value != backend_status:
		events.append("BACKEND " + value)
	backend_status = value

func _set_record_status(record: Dictionary, value: String) -> void:
	if record["status"] != value:
		events.append("%s %s -> %s start_result=%s generation=%s" % [record["id"], record["status"], value, str(record["sample"].get("start_result", "n/a")), str(record["generation"])])
	record["status"] = value

func selected(side: String) -> Dictionary:
	var ids: Array = records.keys()
	ids.sort_custom(func(a: String, b: String) -> bool: return int(records[a]["sample"].get("npad_id", 999)) < int(records[b]["sample"].get("npad_id", 999)))
	var fallback: Dictionary = {}
	for id: String in ids:
		var record: Dictionary = records[id]
		if record["side"] != side:
			continue
		if record["status"] == "LIVE":
			return record
		if fallback.is_empty() or (fallback["status"] == "DISCONNECTED" and record["status"] != "DISCONNECTED"):
			fallback = record
	return fallback

func two_hand_ready() -> bool:
	var left: Dictionary = selected("left")
	var right: Dictionary = selected("right")
	return not left.is_empty() and not right.is_empty() and left["status"] == "LIVE" and right["status"] == "LIVE" and left["id"] != right["id"]

func recenter() -> int:
	var count: int = 0
	for side: String in ["left", "right", "combined"]:
		var record: Dictionary = selected(side)
		if record.is_empty() or record["status"] != "LIVE":
			continue
		record["neutral"] = record["sample"]["direction"]
		record["recentered"] = true
		record["pose"] = Basis.IDENTITY
		count += 1
		events.append("%s RECENTER accepted fresh valid sample=%s" % [record["id"], str(record["sample"]["sampling_number"])])
	if count == 0:
		events.append("RECENTER rejected: no fresh valid rotation")
	return count

func begin_calibration() -> int:
	var count: int = 0
	for side: String in ["left", "right", "combined"]:
		var record: Dictionary = selected(side)
		if record.is_empty() or record["status"] != "LIVE":
			continue
		# A repeated command explicitly restarts collection, never reuses old samples.
		record["calibration"] = "COLLECTING"
		record["bias_ready"] = false
		record["bias"] = Vector3.ZERO
		record["cal_start_ms"] = -1
		record["cal_last_ms"] = -1
		record["cal_count"] = 0
		record["cal_sum"] = Vector3.ZERO
		count += 1
		events.append("%s CALIBRATION start: stationary local gyro bias, not HID persistent calibration" % record["id"])
	if count == 0:
		events.append("CALIBRATION rejected: no fresh valid stream")
	return count

func _collect_calibration(record: Dictionary, now_ms: int) -> void:
	if record["calibration"] != "COLLECTING":
		return
	var sample: Dictionary = record["sample"]
	var gyro: Vector3 = sample["gyro_native"]
	var accel: Vector3 = sample["accel_native"]
	if not bool(sample.get("at_rest_known", false)) or not bool(sample.get("at_rest", false)):
		_cancel_calibration(record, "MOVEMENT_OR_REST_UNKNOWN")
		return
	if int(record["cal_start_ms"]) < 0:
		record["cal_start_ms"] = now_ms
		record["cal_first_gyro"] = gyro
		record["cal_first_accel"] = accel
	elif now_ms - int(record["cal_last_ms"]) > CALIBRATION_GAP_MS:
		_cancel_calibration(record, "SAMPLE_GAP")
		return
	# Native-unit stability guard; no rad/s or degree/s assumption is made.
	if gyro.distance_to(record["cal_first_gyro"]) > 0.01 or accel.distance_to(record["cal_first_accel"]) > 0.06:
		_cancel_calibration(record, "MOVEMENT")
		return
	record["cal_last_ms"] = now_ms
	record["cal_count"] += 1
	record["cal_sum"] += gyro
	if now_ms - int(record["cal_start_ms"]) >= CALIBRATION_MS and int(record["cal_count"]) >= MIN_CALIBRATION_SAMPLES:
		record["bias"] = record["cal_sum"] / float(record["cal_count"])
		record["bias_ready"] = true
		record["calibration"] = "LOCAL_BIAS_READY"
		events.append("%s LOCAL_BIAS_READY samples=%d bias_native=%s; affects gyro readout only" % [record["id"], record["cal_count"], str(record["bias"])])

func _cancel_calibration(record: Dictionary, reason: String) -> void:
	record["calibration"] = "CANCELLED_" + reason
	record["cal_count"] = 0
	record["cal_sum"] = Vector3.ZERO
	events.append("%s CALIBRATION %s" % [record["id"], record["calibration"]])

func drain_events() -> Array[String]:
	var result: Array[String] = events.duplicate()
	events.clear()
	return result

func _expire_sample(record: Dictionary, reason: String) -> void:
	# A removed backend stream is not a fresh cached measurement. Keep identity
	# and init codes for diagnosis, but remove usable vector/matrix payloads.
	var sample: Dictionary = record["sample"]
	sample["fresh"] = false
	sample["valid"] = false
	sample["connected"] = false
	sample["started"] = false
	sample["status"] = reason
	sample["age_ms"] = -1
	sample["sampling_number"] = 0
	sample["at_rest_known"] = false
	for key: String in ["accel_native", "gyro_native", "direction", "direction_raw9", "angle_native"]:
		sample.erase(key)
