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
const HISTORY_CAPACITY := 17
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
	if enabled and sensor.has("history_version") and (not gyro is Vector3 or not turns is Vector3 or not gyro.is_finite() or not turns.is_finite()):
		reset(side)
		_status[side]={"state":"invalid_history","source":"none","processed_samples":0}
		return INVALID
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
	if number==int(old.number):
		_status[side]["processed_samples"] = 0
		return old.output
	if sensor.has("history_version"):
		return _sample_history(side,old,neutral,solution,sensor,sample_ms)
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


# Native history is already deduplicated, but validate the boundary before
# mutating state. Packed arrays avoid a Dictionary allocation per HID sample.
func _sample_history(side: String, old: Dictionary, neutral: Basis, solution: Dictionary,
		sensor: Dictionary, sample_ms: int) -> Basis:
	var numbers: Variant = sensor.get("history_numbers")
	var intervals: Variant = sensor.get("history_intervals_native")
	var angles: Variant = sensor.get("history_angles")
	var gyros: Variant = sensor.get("history_gyros")
	var directions: Variant = sensor.get("history_directions")
	var valid: bool = sensor.get("history_version") == 1 and numbers is PackedInt64Array and intervals is PackedInt64Array and angles is PackedVector3Array and gyros is PackedVector3Array and directions is PackedFloat32Array
	if valid:
		valid = numbers.size()>0 and numbers.size()<=HISTORY_CAPACITY and intervals.size()==numbers.size() and angles.size()==numbers.size() and gyros.size()==numbers.size() and directions.size()==numbers.size()*9
	if valid:
		valid = numbers[-1]==int(sensor.get("sampling_number",-1))
	if valid:
		for i in range(numbers.size()):
			if not angles[i].is_finite() or not gyros[i].is_finite() or not Mapper.is_valid_basis(_history_basis(directions,i)) or (i>0 and numbers[i]<=numbers[i-1]):
				valid = false
				break
	if not valid:
		reset(side)
		_status[side]={"state":"invalid_history","source":"none","processed_samples":0}
		return INVALID
	if numbers[-1]<int(old.number):
		_generations[side]=int(_generations[side])+1
		old.estimated_native=_history_basis(directions,numbers.size()-1).orthonormalized()
		old.output=Mapper.map_pose(old.estimated_native,neutral,solution)
		old.turns=angles[-1];old.number=numbers[-1];old.sample_ms=sample_ms
		_states[side]=old
		_status[side]={"state":"history_counter_reset","source":"gyro","processed_samples":0}
		return old.output
	var processed := 0
	var gaps := 0
	var interval_sum := 0
	var step_sum := 0.0
	var coning_sum := 0.0
	var host_gap: bool = sample_ms-int(old.sample_ms)>MAX_INTERVAL_MS or sample_ms<int(old.sample_ms)
	for i in range(numbers.size()):
		var number: int = numbers[i]
		if number<=int(old.number): continue
		var increment: Vector3 = angles[i]-(old.turns as Vector3)
		if number!=int(old.number)+1 or increment.length()>MAX_STEP_TURNS or intervals[i]<=0:
			# Missing history cannot recover rotation order. Reanchor to the
			# native sample in the SAME neutral, and invalidate the whole sweep.
			old.estimated_native=_history_basis(directions,i).orthonormalized()
			gaps+=1
		else:
			# Adjacent cumulative-angle differences retain measured impulses.
			# Apply the existing small-angle correction per sensor interval,
			# never with render dt. Horizon delta_time is expected in ns; the
			# measured angle/rate consistency guard rejects incompatible units
			# and hidden impulses rather than extrapolating them.
			var correction := _coning_correction(increment,old.gyro,gyros[i],float(intervals[i])/1000000000.0)
			coning_sum+=rad_to_deg(correction.length())
			var radians := increment*TAU+correction
			var arc := radians.length()
			if arc>0.00000001:
				old.estimated_native=(Basis(Quaternion(radians/arc,-arc))*(old.estimated_native as Basis)).orthonormalized()
			step_sum+=rad_to_deg(arc)
		processed+=1
		interval_sum+=maxi(0,intervals[i])
		old.turns=angles[i]
		old.gyro=gyros[i]
		old.number=number
	if gaps>0 or host_gap:
		_generations[side]=int(_generations[side])+1
	old.output=Mapper.map_pose(old.estimated_native,neutral,solution)
	old.sample_ms=sample_ms
	old.gyro=sensor.get("gyro_native",Vector3.ZERO)
	old.skipped_steps=int(old.skipped_steps)+gaps
	_states[side]=old
	_status[side]={"state":"history_resync" if gaps>0 else ("history_gap_integrated" if host_gap else "history_tracking"),
		"source":"gyro","processed_samples":processed,"history_gaps":gaps,"interval_sum_native":interval_sum,
		"step_deg":step_sum,"coning_deg":coning_sum,"skipped_steps":old.skipped_steps}
	return old.output

func _history_basis(values: PackedFloat32Array, index: int) -> Basis:
	var offset := index*9
	return Basis(Vector3(values[offset],values[offset+3],values[offset+6]),
		Vector3(values[offset+1],values[offset+4],values[offset+7]),
		Vector3(values[offset+2],values[offset+5],values[offset+8]))
