extends RefCounted
## A bounded comfort offset, NOT measured shoulder/hand translation.
## Input is the same mapped orientation used by the virtual arm (+Y blade axis).
## No IMU integration, beatmap input, clocks, calibration or score decisions.
## Consumer MUST discard blade-tip and every sweep-ray history on reset_history.
## First comparison release adjusts shoulder height only. Horizontal motion is
## disabled after original-ray short-swing regression with the 3cm candidate.
const MAX_X := 0.0
const MAX_Y := 0.08
const TIME_CONSTANT := 0.03
const MAX_SPEED := 0.60
const MAX_CONTINUOUS_DT := 0.10
var _states: Dictionary = {}

func reset(side: String = "") -> void:
	if side.is_empty(): _states.clear()
	else: _states.erase(side)

func sample(side: String, orientation: Basis, revision: int, ready: bool,
		dt: float, enabled: bool) -> Dictionary:
	if not side in ["left", "right"]:
		return _invalid()
	if not ready or not _proper_basis(orientation) or not is_finite(dt) or dt <= 0.0:
		reset(side)
		return _invalid()
	var old: Dictionary = _states.get(side, {})
	var discontinuity: bool = old.is_empty() or old.get("revision") != revision or old.get("enabled") != enabled or dt > MAX_CONTINUOUS_DT
	var axis := orientation.y.normalized()
	var target := Vector3(MAX_X * axis.x, MAX_Y * axis.z, 0.0) if enabled else Vector3.ZERO
	# Discontinuities seed the current target immediately. Never animate from
	# the last session/other mode; such motion would create a false sweep.
	var offset: Vector3 = target
	if not discontinuity and enabled:
		offset = _bounded_follow(old["offset"], target, dt)
	_states[side] = {"revision":revision, "enabled":enabled, "offset":offset}
	return {"valid":true, "offset":offset, "reset_history":discontinuity}

## Exact solution for a constant target of speed=min(distance/tau, MAX_SPEED).
## Unlike clamping one exponential step, this is invariant under dt partitioning
## for a held target, including the transition out of the speed-limited region.
static func _bounded_follow(current: Vector3, target: Vector3, dt: float) -> Vector3:
	var difference := target - current
	var distance := difference.length()
	if distance <= 0.00000001: return target
	var knee := MAX_SPEED * TIME_CONSTANT
	var remaining: float
	if distance > knee:
		var linear_time := (distance - knee) / MAX_SPEED
		if dt <= linear_time: remaining = distance - MAX_SPEED * dt
		else: remaining = knee * exp(-(dt - linear_time) / TIME_CONSTANT)
	else:
		remaining = distance * exp(-dt / TIME_CONSTANT)
	return target - difference * (remaining / distance)

static func _invalid() -> Dictionary:
	return {"valid":false, "offset":Vector3.ZERO, "reset_history":true}

static func _proper_basis(value: Basis) -> bool:
	if not value.is_finite(): return false
	return absf(value.determinant() - 1.0) < 0.02 and absf(value.x.length_squared() - 1.0) < 0.02 and absf(value.y.length_squared() - 1.0) < 0.02 and absf(value.z.length_squared() - 1.0) < 0.02 and absf(value.x.dot(value.y)) < 0.02 and absf(value.x.dot(value.z)) < 0.02 and absf(value.y.dot(value.z)) < 0.02
