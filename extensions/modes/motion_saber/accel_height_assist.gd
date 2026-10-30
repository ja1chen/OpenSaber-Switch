extends RefCounted
## EXPERIMENTAL short-window height assistance from real accelerometer samples.
## Not 6DoF tracking. Natural stable input is only a gravity/zero-speed hypothesis.
## Never blocks orientation control or asks the player to calibrate/hold still.
## Raw direction is used ONLY for rotation angle magnitude, not world projection.
const G := 9.80665
const MAX_HEIGHT := 0.08
const MAX_SPEED := 0.60
const WINDOW_SECONDS := 0.25
const HOLD_SECONDS := 0.30
const RETURN_SECONDS := 0.25
const REFERENCE_SECONDS := 0.20
const REFERENCE_MIN_SAMPLES := 5
const REFERENCE_ANGLE := 0.015
const REFERENCE_ACCEL_VARIATION := 0.015
const REFERENCE_MAX_ANGULAR_SPEED := 0.20
const ROTATION_WINDOW := 0.13962634015954636 # 8 degrees
const ACCEL_DEADZONE := 0.35
const MAX_ACCEL := 6.0
const MAX_SAMPLE_GAP_MS := 50
const STALE_MS := 60
var _states: Dictionary = {}
var _blocked: Dictionary = {}
# Failed sample watermarks survive auxiliary state cleanup. A cached sample may
# not become fresh again merely because its integration state was discarded.
var _watermarks: Dictionary = {}

func reset(side: String = "") -> void:
	if side.is_empty():
		_states.clear(); _blocked.clear(); _watermarks.clear()
	else:
		_states.erase(side); _blocked.erase(side); _watermarks.erase(side)

func sample(side: String, raw: Dictionary, revision: int, ready: bool,
		now_ms: int, enabled: bool) -> Dictionary:
	if not side in ["left","right"]: return _empty("bad_sample",true)
	if not ready or now_ms < 0 or not _valid_raw(raw):
		return _invalidate(side,"bad_sample")
	var basis: Basis = (raw.direction as Basis).orthonormalized()
	var accel: Vector3 = raw.accel_native
	var number: int = int(raw.sampling_number)
	var generation: int = int(raw.generation)
	var watermark: Dictionary = _watermarks.get(side,{})
	if bool(_blocked.get(side,false)) and not watermark.is_empty() and int(watermark.revision)==revision and int(watermark.generation)==generation and number<=int(watermark.number):
		return _empty("bad_sample",false)
	# Keep the highest consumed number within an epoch, including a failed
	# sequence rollback. Explicit revision/generation changes start a new epoch.
	if watermark.is_empty() or int(watermark.revision)!=revision or int(watermark.generation)!=generation:
		_watermarks[side]={"revision":revision,"generation":generation,"number":number}
	else:
		_watermarks[side].number=maxi(number,int(watermark.number))
	var old: Dictionary = _states.get(side,{})
	var discontinuity: bool = old.is_empty() or old.revision != revision or old.generation != generation or old.enabled != enabled
	if not discontinuity and (now_ms < int(old.time) or number < int(old.number)):
		return _invalidate(side,"bad_sample")
	if not discontinuity and number == int(old.number):
		if now_ms - int(old.time) > STALE_MS:
			return _invalidate(side,"bad_sample")
		# Cached sensor values are never integrated, timed as fresh, or used to
		# accumulate a stable reference. No physics-frame duplication of impulse.
		return _result(old,false,false)
	if not discontinuity and now_ms - int(old.time) > MAX_SAMPLE_GAP_MS:
		discontinuity = true
	if discontinuity:
		_blocked.erase(side)
		var seeded: Dictionary = _seed(revision,generation,enabled,number,now_ms,basis,accel)
		_states[side] = seeded
		return _result(seeded,true,true)
	var dt: float = float(now_ms-int(old.time)) / 1000.0
	if dt <= 0.0:
		return _invalidate(side,"bad_sample")
	var angular_speed: float = _angle(old.basis,basis) / dt
	old.time=now_ms; old.number=number; old.basis=basis
	old.linear=0.0
	if not enabled:
		old.status="disabled"; old.height=0.0; old.velocity=0.0
		_states[side]=old
		return _result(old,false,true)
	if bool(old.armed):
		var magnitude: float = float(old.gravity_scale)
		if accel.length() > magnitude*3.0 or accel.length() < magnitude*0.2:
			return _invalidate(side,"bad_sample")
		if _angle(old.reference_basis,basis) > ROTATION_WINDOW:
			_finish_window(old)
			old.armed=false
			old.status="rotation_window"
			old.candidate_count=0; old.candidate_time=0.0
		else:
			# This projection is invariant under any common sensor-axis mapping
			# (including left/right flips), sign convention and constant unit scale.
			# Only valid in the small rotation window around the natural reference.
			old.linear = (accel.dot(old.gravity_unit)/magnitude-1.0)*G
	var within_reference: bool = not bool(old.armed) or absf(float(old.linear)) < ACCEL_DEADZONE
	var stable: bool = within_reference and angular_speed <= REFERENCE_MAX_ANGULAR_SPEED and _plausible_reference_scale(accel.length())
	if stable:
		if int(old.candidate_count)==0 or _angle(old.candidate_basis,basis)>REFERENCE_ANGLE or accel.distance_to(old.candidate_accel)>maxf(0.00001,old.candidate_accel.length()*REFERENCE_ACCEL_VARIATION):
			old.candidate_basis=basis; old.candidate_accel=accel
			old.candidate_sum=accel; old.candidate_count=1; old.candidate_time=0.0
		else:
			old.candidate_sum+=accel; old.candidate_count+=1; old.candidate_time+=dt
		if float(old.candidate_time)>=REFERENCE_SECONDS and int(old.candidate_count)>=REFERENCE_MIN_SAMPLES:
			var mean: Vector3 = old.candidate_sum/float(old.candidate_count)
			if bool(old.active): _finish_window(old)
			old.gravity_scale=mean.length(); old.gravity_unit=mean.normalized()
			old.reference_basis=basis; old.armed=true; old.cooldown=false; old.status="ready"
			old.velocity=0.0; old.linear=0.0
			# Re-start a bounded reference buffer instead of an ever-growing sum.
			old.candidate_count=0; old.candidate_time=0.0
	else:
		old.candidate_count=0; old.candidate_time=0.0
	if bool(old.armed) and not bool(old.active) and not bool(old.cooldown) and absf(float(old.linear))>ACCEL_DEADZONE:
		old.active=true; old.window_time=0.0; old.hold=0.0; old.velocity=0.0
	if bool(old.active):
		var step: float = minf(dt,WINDOW_SECONDS-float(old.window_time))
		var raw_acceleration: float = float(old.linear)
		var a: float = clampf(signf(raw_acceleration)*maxf(0.0,absf(raw_acceleration)-ACCEL_DEADZONE),-MAX_ACCEL,MAX_ACCEL)
		var previous_velocity: float = old.velocity
		old.velocity=clampf(previous_velocity+a*step,-MAX_SPEED,MAX_SPEED)
		old.height=clampf(float(old.height)+(previous_velocity+float(old.velocity))*0.5*step,-MAX_HEIGHT,MAX_HEIGHT)
		if absf(float(old.height))>=MAX_HEIGHT: old.velocity=0.0
		old.window_time+=step; old.status="active"
		if float(old.window_time)>=WINDOW_SECONDS-0.000001: _finish_window(old)
	else:
		if float(old.hold)>0.0:
			old.hold=maxf(0.0,float(old.hold)-dt)
		else:
			old.height=float(old.height)*exp(-dt/RETURN_SECONDS)
			if absf(float(old.height))<0.00001: old.height=0.0
		if old.status!="rotation_window":
			old.status="decay" if absf(float(old.height))>0.00001 else ("ready" if bool(old.armed) else "waiting_reference")
	_states[side]=old
	return _result(old,false,true)

static func _finish_window(state: Dictionary) -> void:
	if bool(state.active): state.hold=HOLD_SECONDS
	state.active=false; state.velocity=0.0; state.cooldown=true

static func _seed(revision: int,generation: int,enabled: bool,number: int,now_ms: int,basis: Basis,accel: Vector3) -> Dictionary:
	return {"revision":revision,"generation":generation,"enabled":enabled,"number":number,"time":now_ms,"basis":basis,"armed":false,"active":false,"cooldown":false,"height":0.0,"velocity":0.0,"window_time":0.0,"hold":0.0,"linear":0.0,"status":"waiting_reference" if enabled else "disabled","gravity_scale":0.0,"gravity_unit":Vector3.ZERO,"reference_basis":basis,"candidate_basis":basis,"candidate_accel":accel,"candidate_sum":Vector3.ZERO,"candidate_count":0,"candidate_time":0.0}

static func _result(state: Dictionary,reset_history: bool,new_sample: bool) -> Dictionary:
	return {"valid":true,"armed":bool(state.armed),"offset":Vector3(0,float(state.height),0),"status":str(state.status),"reset_history":reset_history,"new_sample":new_sample,"linear_accel_mps2":float(state.linear)}

static func _empty(status: String,reset_history: bool) -> Dictionary:
	return {"valid":false,"armed":false,"offset":Vector3.ZERO,"status":status,"reset_history":reset_history,"new_sample":false,"linear_accel_mps2":0.0}

static func _angle(a: Basis,b: Basis) -> float:
	# Trace angle is invariant to choosing R or transpose(R) for both samples.
	var q1 := a.get_rotation_quaternion()
	var q2 := b.get_rotation_quaternion()
	return 2.0*acos(clampf(absf(q1.dot(q2)),0.0,1.0))

static func _plausible_reference_scale(magnitude: float) -> bool:
	# Supports the documented Joy-Con G-scale and an SI-scaled producer only.
	# Live normalization determines the scale; this is not a unit-verification claim.
	return (magnitude>=0.85 and magnitude<=1.15) or (magnitude>=8.5 and magnitude<=11.5)

static func _valid_raw(raw: Dictionary) -> bool:
	if not bool(raw.get("valid",false)) or not raw.get("accel_native") is Vector3 or not raw.get("direction") is Basis: return false
	if not raw.get("sampling_number") is int or not raw.get("generation") is int or not raw.get("age_ms") is int: return false
	if int(raw.sampling_number)<=0 or int(raw.generation)<0 or int(raw.age_ms)<0 or int(raw.age_ms)>STALE_MS: return false
	var a: Vector3=raw.accel_native
	var b: Basis=raw.direction
	return a.is_finite() and b.is_finite() and a.length()>0.00001 and absf(b.determinant()-1.0)<0.15 and absf(b.x.length_squared()-1.0)<0.15 and absf(b.y.length_squared()-1.0)<0.15 and absf(b.z.length_squared()-1.0)<0.15 and absf(b.x.dot(b.y))<0.15 and absf(b.x.dot(b.z))<0.15 and absf(b.y.dot(b.z))<0.15

func _invalidate(side: String,status: String) -> Dictionary:
	var edge: bool = not bool(_blocked.get(side,false))
	_states.erase(side); _blocked[side]=true
	return _empty(status,edge)
