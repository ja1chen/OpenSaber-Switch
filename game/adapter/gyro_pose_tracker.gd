extends RefCounted
## Experimental relative gyro pose; native fused direction is the comparison path.
## Native angle increments track the three body-axis gyros (turns expected).
## Two device captures support D_next = exp(-TAU * dangle) * D for native D.
## This is an inferred sensor contract, not measured physical pose accuracy.
## Integrate a rotation vector, never Euler angles or synthetic translation.
const Mapper = preload("res://orientation_mapper.gd")
const INVALID := Basis(Vector3.ZERO,Vector3.ZERO,Vector3.ZERO)
const MAX_INTERVAL_MS := 100
const MAX_CONTINUOUS_INTERVAL_MS := 1000
const MAX_STEP_TURNS := 0.5
const MAX_CONING_ARC := 0.5 # Radians; small-angle expansion only.
var _states: Dictionary = {}
var _status: Dictionary = {}
var _generations := {"left":0,"right":0}

func reset(side: String = "") -> void:
	for hand: String in ["left","right"]:
		if not side.is_empty() and side!=hand: continue
		_states.erase(hand)
		_status.erase(hand)
		_generations[hand]=int(_generations[hand])+1

func generation(side: String) -> int:
	return int(_generations.get(side,0))

func status(side: String) -> Dictionary:
	return _status.get(side,{}).duplicate()

func sample(side: String, original: Basis, neutral: Basis, solution: Dictionary,
		neutral_revision: int, ready: bool, sensor: Dictionary, observed_ms: int, enabled: bool) -> Basis:
	if side not in ["left","right"]: return INVALID
	if not ready or not Mapper.is_valid_basis(original):
		if _states.has(side): reset(side)
		_status[side]={"state":"invalid","source":"none"}
		return INVALID
	var gyro: Variant = sensor.get("gyro_native")
	var turns: Variant = sensor.get("angle_native")
	if not enabled or not gyro is Vector3 or not turns is Vector3 or not gyro.is_finite() or not turns.is_finite():
		if _states.has(side): reset(side)
		_status[side]={"state":"native" if not enabled else "missing_imu","source":"native"}
		return original
	var raw: Basis = sensor.get("direction",INVALID)
	if not Mapper.is_valid_basis(raw) or not Mapper.is_valid_basis(neutral) or not Mapper.is_valid_basis(Mapper.map_pose(raw,neutral,solution)):
		reset(side)
		_status[side]={"state":"invalid_mapping","source":"none"}
		return INVALID
	var number := int(sensor.get("sampling_number",0))
	var sample_ms := observed_ms-maxi(0,int(sensor.get("age_ms",0)))
	var old: Dictionary = _states.get(side,{})
	if old.is_empty() or int(old.neutral_revision)!=neutral_revision:
		_generations[side]=int(_generations[side])+1
		_states[side]={"estimated_native":raw.orthonormalized(),"output":original,"neutral_revision":neutral_revision,
			"turns":turns,"gyro":gyro,"sample_ms":sample_ms,"number":number,"skipped_steps":0}
		_status[side]={"state":"seeded","source":"gyro","skipped_steps":0}
		return original
	if number==int(old.number): return old.output
	var elapsed := sample_ms-int(old.sample_ms)
	var increment: Vector3 = turns-(old.turns as Vector3)
	var step_turns := increment.length()
	var state := "tracking"
	var coning := Vector3.ZERO
	if elapsed<=0 or elapsed>MAX_CONTINUOUS_INTERVAL_MS or number<int(old.number) or step_turns>MAX_STEP_TURNS:
		# A broken clock/counter cannot define a trustworthy increment. Long
		# lifecycle gaps normally reset the session upstream before this point.
		_generations[side]=int(_generations[side])+1
		old.skipped_steps=int(old.skipped_steps)+1
		state="resync_gap" if elapsed<=0 or elapsed>MAX_CONTINUOUS_INTERVAL_MS else "resync_counter"
	else:
		if elapsed>MAX_INTERVAL_MS:
			# The accumulated angle still measures the turn through a short stall.
			# Dropping it would leave a permanent offset after the next sample.
			# Update pose but start a new sweep: no collision across missing time.
			_generations[side]=int(_generations[side])+1
			state="gap_integrated"
		var radians := increment*TAU
		if elapsed<=MAX_INTERVAL_MS:
			coning=_coning_correction(increment,old.gyro,gyro,float(elapsed)/1000.0)
			radians+=coning
		var step_radians := radians.length()
		if step_radians>0.00000001:
			var rotation := Basis(Quaternion(radians/step_radians,-step_radians))
			old.estimated_native=(rotation*(old.estimated_native as Basis)).orthonormalized()
		old.output=Mapper.map_pose(old.estimated_native,neutral,solution)
	old.merge({"turns":turns,"gyro":gyro,"sample_ms":sample_ms,"number":number},true)
	_states[side]=old
	_status[side]={"state":state,"source":"gyro","step_deg":step_turns*360.0,
		"elapsed_ms":elapsed,"coning_deg":rad_to_deg(coning.length()),"skipped_steps":old.skipped_steps}
	return old.output

func _coning_correction(turns: Vector3, previous: Vector3, current: Vector3, seconds: float) -> Vector3:
	# Body rotations at different times do not commute. For a locally linear
	# angular rate, the second term of the ordered rotation is
	# (dt^2 / 12) * omega_start.cross(omega_end). This estimates ordering lost
	# when several HID samples are represented by one cumulative-angle delta.
	# It adds no temporal smoothing, axis lock or gravity-derived correction.
	if turns.length_squared()<1e-16: return Vector3.ZERO
	if maxf(previous.length(),current.length())*TAU*seconds>MAX_CONING_ARC: return Vector3.ZERO
	var average := (previous+current)*0.5*seconds
	# Endpoints cannot describe an impulse/reversal hidden between polls. In
	# that case trust the measured cumulative increment, without extrapolation.
	if (average-turns).length()>0.5*maxf(average.length(),turns.length())+0.000001: return Vector3.ZERO
	return previous.cross(current)*(TAU*TAU*seconds*seconds/12.0)
