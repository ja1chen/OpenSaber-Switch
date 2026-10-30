extends RefCounted
## Pure, bounded HOST/DEVICE-independent three-pose convention fit.
## Game frame: +X screen-right, +Y up (handle long axis), +Z toward viewer.
## Ordered motions: top right (-Z), top away (-X), button face right (+Y).
## A fit only shows that the observations agree with a candidate. In particular,
## doing an instruction backwards can fit another convention: this is not a
## hardware-verification result or a general arbitrary-SO(3) mounting solver.
## No HID access, persistence, clocks, integration, or device calibration here.

const MIN_ANGLE_DEG: float = 20.0
const MAX_ANGLE_DEG: float = 75.0
const MAX_AXIS_ERROR_DEG: float = 20.0
const MIN_MARGIN_DEG: float = 10.0
const ORTHONORMAL_TOLERANCE: float = 0.01
const DETERMINANT_TOLERANCE: float = 0.015
const ANGLE_BOUND_EPSILON_DEG: float = 0.001
const TARGET_AXES: Array[Vector3] = [Vector3.FORWARD, Vector3.LEFT, Vector3.UP]


static func is_valid_basis(value: Basis) -> bool:
	return basis_error(value).is_empty()


static func basis_error(value: Basis) -> String:
	if not value.x.is_finite() or not value.y.is_finite() or not value.z.is_finite():
		return "NONFINITE_BASIS"
	if absf(value.x.length_squared() - 1.0) > ORTHONORMAL_TOLERANCE \
			or absf(value.y.length_squared() - 1.0) > ORTHONORMAL_TOLERANCE \
			or absf(value.z.length_squared() - 1.0) > ORTHONORMAL_TOLERANCE \
			or absf(value.x.dot(value.y)) > ORTHONORMAL_TOLERANCE \
			or absf(value.x.dot(value.z)) > ORTHONORMAL_TOLERANCE \
			or absf(value.y.dot(value.z)) > ORTHONORMAL_TOLERANCE \
			or absf(value.determinant() - 1.0) > DETERMINANT_TOLERANCE:
		return "NOT_SO3"
	return ""


static func solve(neutral: Basis, poses: Array) -> Dictionary:
	var result: Dictionary = {
		"ok": false, "status": "REJECTED", "reason": "",
		"angles_deg": [], "axis_dot_products": [], "axis_triple_product": 0.0,
		"candidates": [], "score_deg": INF, "runner_up_deg": INF,
		"margin_deg": 0.0, "axis_errors_deg": [],
	}
	if poses.size() != 3:
		result["reason"] = "NEED_EXACTLY_THREE_POSES"
		return result
	var neutral_error: String = basis_error(neutral)
	if not neutral_error.is_empty():
		result["reason"] = "NEUTRAL_" + neutral_error
		return result
	for index: int in range(3):
		if not poses[index] is Basis:
			result["reason"] = "POSE_%d_NOT_BASIS" % (index + 1)
			return result
		var pose_error: String = basis_error(poses[index])
		if not pose_error.is_empty():
			result["reason"] = "POSE_%d_%s" % [index + 1, pose_error]
			return result

	var transforms: Array[Basis] = _proper_signed_permutations()
	var candidates: Array[Dictionary] = []
	for transpose: bool in [false, true]:
		var interpreted_neutral: Basis = _interpret(neutral, transpose)
		var axes: Array[Vector3] = []
		var angles: Array[float] = []
		for pose: Basis in poses:
			var relative: Basis = interpreted_neutral.inverse() * _interpret(pose, transpose)
			var axis_angle: Dictionary = _axis_angle(relative)
			axes.append(axis_angle["axis"])
			angles.append(axis_angle["angle_deg"])
		# The two interpretations have equal relative angles. Keep diagnostics even
		# when an angle is invalid, rather than trying to invent a useful axis.
		if not transpose:
			result["angles_deg"] = angles
			result["axis_dot_products"] = [axes[0].dot(axes[1]), axes[0].dot(axes[2]), axes[1].dot(axes[2])]
			result["axis_triple_product"] = axes[0].dot(axes[1].cross(axes[2]))
		for transform_index: int in range(transforms.size()):
			var transform: Basis = transforms[transform_index]
			var errors: Array[float] = []
			var total: float = 0.0
			var maximum: float = 0.0
			for index: int in range(3):
				var aligned_axis: Vector3 = transform * axes[index]
				var error_deg: float = rad_to_deg(acos(clampf(aligned_axis.dot(TARGET_AXES[index]), -1.0, 1.0)))
				errors.append(error_deg)
				total += error_deg
				maximum = maxf(maximum, error_deg)
			candidates.append({
				"candidate_id": "%s_%02d" % ["TRANSPOSED" if transpose else "RAW", transform_index],
				"transpose": transpose, "transform": transform,
				"score_deg": total / 3.0, "max_axis_error_deg": maximum,
				"axis_errors_deg": errors,
				"axis_triple_product": axes[0].dot(axes[1].cross(axes[2])),
			})
	candidates.sort_custom(_candidate_less)
	result["candidates"] = candidates
	var best: Dictionary = candidates[0]
	result["score_deg"] = best["score_deg"]
	result["runner_up_deg"] = candidates[1]["score_deg"]
	result["margin_deg"] = result["runner_up_deg"] - result["score_deg"]
	result["axis_errors_deg"] = best["axis_errors_deg"]
	result["best_candidate_id"] = best["candidate_id"]
	for index: int in range(3):
		var angle: float = result["angles_deg"][index]
		if angle < MIN_ANGLE_DEG - ANGLE_BOUND_EPSILON_DEG:
			result["reason"] = "POSE_%d_ANGLE_TOO_SMALL" % (index + 1)
			return result
		if angle > MAX_ANGLE_DEG + ANGLE_BOUND_EPSILON_DEG:
			result["reason"] = "POSE_%d_ANGLE_TOO_LARGE" % (index + 1)
			return result
	# Check ambiguity before fit quality so a tied boundary is explicitly rejected.
	# No candidate is ever accepted unless BOTH gates pass.
	if result["margin_deg"] < MIN_MARGIN_DEG:
		result["reason"] = "AMBIGUOUS_CANDIDATES"
		return result
	if best["max_axis_error_deg"] > MAX_AXIS_ERROR_DEG:
		result["reason"] = "AXIS_ERROR_TOO_LARGE"
		return result
	result.merge({
		"ok": true, "status": "FIT_READY", "reason": "",
		"transpose": best["transpose"], "transform": best["transform"],
		"candidate_id": best["candidate_id"],
		"selected_axis_triple_product": best["axis_triple_product"],
	}, true)
	return result


static func map_pose(raw: Basis, neutral: Basis, solution: Dictionary) -> Basis:
	# Zero is an invalid/sentinel Basis, never a successful neutral orientation.
	var invalid: Basis = Basis(Vector3.ZERO, Vector3.ZERO, Vector3.ZERO)
	if solution.get("ok", false) != true or solution.get("status", "") != "FIT_READY":
		return invalid
	if not solution.get("transpose") is bool or not solution.get("transform") is Basis:
		return invalid
	if not is_valid_basis(raw) or not is_valid_basis(neutral):
		return invalid
	var transform: Basis = solution["transform"]
	if not _is_proper_signed_permutation(transform):
		return invalid
	var transpose: bool = solution["transpose"]
	var relative: Basis = _interpret(neutral, transpose).inverse() * _interpret(raw, transpose)
	return transform * relative * transform.inverse()


static func _interpret(raw: Basis, transpose: bool) -> Basis:
	# Only called after finite / near-SO(3) validation. This projection removes
	# small floating-point drift, not reflection, scale, or malformed input.
	var rotation: Basis = raw.orthonormalized()
	return rotation.transposed() if transpose else rotation


static func _axis_angle(rotation: Basis) -> Dictionary:
	var quaternion: Quaternion = rotation.orthonormalized().get_rotation_quaternion().normalized()
	# q and -q encode the same rotation. Use the shortest [0, PI] rotation;
	# otherwise arbitrary quaternion sign changes could reverse the axis.
	if quaternion.w < 0.0:
		quaternion = -quaternion
	var imaginary: Vector3 = Vector3(quaternion.x, quaternion.y, quaternion.z)
	var sine_half: float = imaginary.length()
	var angle_deg: float = rad_to_deg(2.0 * atan2(sine_half, maxf(0.0, quaternion.w)))
	return {"axis": imaginary / sine_half if sine_half > 0.000001 else Vector3.ZERO,
		"angle_deg": angle_deg}


static func _proper_signed_permutations() -> Array[Basis]:
	var axes: Array[Vector3] = [Vector3.RIGHT, Vector3.UP, Vector3.BACK]
	var result: Array[Basis] = []
	for first: int in range(3):
		for second: int in range(3):
			if first == second:
				continue
			for sign_first: float in [-1.0, 1.0]:
				for sign_second: float in [-1.0, 1.0]:
					var x: Vector3 = axes[first] * sign_first
					var y: Vector3 = axes[second] * sign_second
					# Cross product enforces determinant +1; no mirror transforms.
					result.append(Basis(x, y, x.cross(y)))
	return result


static func _is_proper_signed_permutation(value: Basis) -> bool:
	if not is_valid_basis(value):
		return false
	for candidate: Basis in _proper_signed_permutations():
		if value.is_equal_approx(candidate):
			return true
	return false


static func _candidate_less(left: Dictionary, right: Dictionary) -> bool:
	if left["score_deg"] == right["score_deg"]:
		return left["candidate_id"] < right["candidate_id"]
	return left["score_deg"] < right["score_deg"]
