extends RefCounted
## Synthetic shoulder/arm estimate from orientation, NOT positional tracking.
## Actual Open Saber longitudinal blade axis is +Y. Twist about +Y affects
## blade orientation but cannot independently identify shoulder or elbow motion.
## No accelerometer integration, stationary gating, clocks, or persisted neutral.
const NEUTRAL_REACH := 0.6103277807866851 # sqrt(.35^2 + .50^2)
const UPPER_ARM := 0.34
const FOREARM := 0.33
const NEUTRAL_ELEVATION := -0.6107259643892086 # atan2(-.35, .50)
const MAX_ELBOW_RETRACTION := 0.035
const ELBOW_RATE := 12.0
const REST_HAND_HALF_SPAN := 0.3
const REST_HAND_HEIGHT := 1.05
const REST_HAND_DEPTH := 0.05
# Reject numerical jitter without using synthetic grip/blade translation.
# 0.02 rad/s (1.15 deg/s) is below the pre-existing blade-speed cut gate;
# this is only an input-motion guard, not real user-intent classification.
const MIN_INPUT_ANGLE := 0.00005
const MIN_INPUT_ANGULAR_SPEED := 0.02
var _states: Dictionary = {}

func reset(side: String = "") -> void:
	if side == "": _states.clear()
	else: _states.erase(side)

func sample(side: String, orientation: Basis, revision: int, ready: bool,
		delta: float, mode: String = "shoulder", elbow_compensation: bool = true) -> Dictionary:
	if not side in ["left", "right"]:
		return {"valid":false, "reset_history":true}
	if not ready or not _proper_basis(orientation) or not is_finite(delta) or delta < 0.0 or not mode in ["shoulder", "fixed"]:
		reset(side)
		return {"valid":false, "reset_history":true}
	var old: Dictionary = _states.get(side, {})
	var discontinuity: bool = old.is_empty() or old.get("revision") != revision or old.get("mode") != mode or old.get("elbow") != elbow_compensation or delta > 0.1
	var sign_x: float = -1.0 if side == "left" else 1.0
	var shoulder := Vector3(sign_x * REST_HAND_HALF_SPAN, 1.4, 0.55)
	var axis := orientation.y.normalized()
	# Smooth, globally bounded component mapping. No angle wrapping, pole
	# singularity, or arbitrary wrist-twist-to-position coupling. Large motions
	# intentionally compress: this is a comfort-oriented virtual arm, not IK
	# recovery of a real shoulder from one orientation sensor.
	var yaw: float = axis.x * 0.60
	var elevation: float = NEUTRAL_ELEVATION + axis.z * 0.50
	var direction := Vector3(sin(yaw) * cos(elevation), sin(elevation), -cos(yaw) * cos(elevation))
	var target_retraction: float = MAX_ELBOW_RETRACTION * (axis.x * axis.x + axis.z * axis.z) if elbow_compensation and mode == "shoulder" else 0.0
	var retraction: float = target_retraction
	if not discontinuity:
		retraction = lerpf(float(old.get("retraction", target_retraction)), target_retraction, 1.0 - exp(-ELBOW_RATE * delta))
	var reach: float = NEUTRAL_REACH - retraction
	var hand: Vector3 = shoulder + direction * reach if mode == "shoulder" else Vector3(sign_x * REST_HAND_HALF_SPAN, REST_HAND_HEIGHT, REST_HAND_DEPTH)
	# Two-link elbow is a conservative inferred bend, never an independently
	# measured joint. Fixed link lengths and bounded reach guarantee valid IK.
	var arm := hand - shoulder
	var length := arm.length()
	var unit := arm / length
	var bend_hint := Vector3(sign_x * 0.6, -1.0, 0.0).normalized()
	var perpendicular := bend_hint - unit * bend_hint.dot(unit)
	if perpendicular.length_squared() < 0.0001:
		perpendicular = Vector3.FORWARD - unit * Vector3.FORWARD.dot(unit)
	perpendicular = perpendicular.normalized()
	var along: float = (UPPER_ARM * UPPER_ARM - FOREARM * FOREARM + length * length) / (2.0 * length)
	var elbow := shoulder + unit * along + perpendicular * sqrt(maxf(0.0, UPPER_ARM * UPPER_ARM - along * along))
	var previous_basis: Basis = old.get("basis", orientation)
	var basis_delta_squared: float = (orientation.x - previous_basis.x).length_squared() + (orientation.y - previous_basis.y).length_squared() + (orientation.z - previous_basis.z).length_squared()
	var input_angle: float = 2.0 * asin(clampf(sqrt(basis_delta_squared / 8.0), 0.0, 1.0))
	var angular_speed: float = input_angle / delta if delta > 0.0 else 0.0
	var input_motion: bool = not discontinuity and delta > 0.0 and input_angle >= MIN_INPUT_ANGLE and angular_speed >= MIN_INPUT_ANGULAR_SPEED
	_states[side] = {"basis":orientation, "revision":revision, "mode":mode, "elbow":elbow_compensation, "retraction":retraction}
	return {"valid":true, "reset_history":discontinuity, "transform":Transform3D(orientation, hand), "shoulder":shoulder, "elbow":elbow, "retraction":retraction, "virtual_position":true, "input_motion":input_motion, "input_angular_speed":angular_speed}

func _proper_basis(value: Basis) -> bool:
	if not value.is_finite(): return false
	return absf(value.determinant() - 1.0) < 0.02 and absf(value.x.length_squared() - 1.0) < 0.02 and absf(value.y.length_squared() - 1.0) < 0.02 and absf(value.z.length_squared() - 1.0) < 0.02 and absf(value.x.dot(value.y)) < 0.02 and absf(value.y.dot(value.z)) < 0.02 and absf(value.x.dot(value.z)) < 0.02
