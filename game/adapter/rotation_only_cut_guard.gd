extends RefCounted
## Eligibility only, never a collision or score decision. For assisted modes.
## local_tip is the actual controller-local grip-to-tip vector, including saber
## offsets/settings. Use the SAME vector at both endpoints to exclude extension
## animation. Bases must share the same coordinate frame and continuous stream.
const MIN_TIP_SPEED := 0.20
const MAX_DT := 0.10

static func sample(current: Basis, previous: Basis, local_tip: Vector3,
		dt: float, discontinuity: bool) -> Dictionary:
	if discontinuity or not is_finite(dt) or dt <= 0.0 or dt > MAX_DT or not local_tip.is_finite() or not _proper_basis(current) or not _proper_basis(previous):
		return {"valid":false, "allowed":false, "speed":0.0}
	var speed: float = (current * local_tip - previous * local_tip).length() / dt
	if not is_finite(speed):
		return {"valid":false, "allowed":false, "speed":0.0}
	return {"valid":true, "allowed":speed >= MIN_TIP_SPEED, "speed":speed}

static func _proper_basis(value: Basis) -> bool:
	if not value.is_finite(): return false
	return absf(value.determinant() - 1.0) < 0.02 and absf(value.x.length_squared() - 1.0) < 0.02 and absf(value.y.length_squared() - 1.0) < 0.02 and absf(value.z.length_squared() - 1.0) < 0.02 and absf(value.x.dot(value.y)) < 0.02 and absf(value.x.dot(value.z)) < 0.02 and absf(value.y.dot(value.z)) < 0.02
