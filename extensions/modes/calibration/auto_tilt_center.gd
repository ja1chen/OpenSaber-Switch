extends RefCounted
## Recenter-only signed pitch estimate; never changes the gyro integration or native
## fusion settings. Body up uses -accel, checked against quiet NX captures.
## libnx exposes raw fields; this does not promote their units to verified SI.
## Vectors are normalized; no conversion to physical displacement or score.
const Mapper = preload("res://orientation_mapper.gd")
const MAX_AGE_MS := 60
const MAX_REFERENCE_AGE_MS := 2000
const FALLBACK := Basis(Vector3.RIGHT, -PI/2.0)
var _states: Dictionary = {}
var _revisions := {"left":0,"right":0}
func clear(side: String) -> void:
	if _states.has(side):_states.erase(side);_revisions[side]+=1
func revision(side: String) -> int: return int(_revisions.get(side,0))
func frame(side: String) -> Basis: return _states.get(side,{}).get("frame",FALLBACK)
func status(side: String) -> String: return str(_states.get(side,{}).get("status","waiting"))
func details(side: String) -> Dictionary:
	var state: Dictionary=_states.get(side,{})
	var pose: Basis=state.get("display",FALLBACK)
	var captured: Basis=state.get("frame",FALLBACK)
	return {"state":status(side),"pending":state.get("pending",true),"source":state.get("source","none"),
		"reason":state.get("reason","no_reference"),"window_samples":state.get("window",[]).size(),
		"reference_age_ms":maxi(0,int(state.get("time",0))-int(state.reference_time)) if int(state.get("reference_time",-100000))>=0 else -1,
		"center_direction":[captured.y.x,captured.y.y,captured.y.z],
		"blade_direction":[pose.y.x,pose.y.y,pose.y.z],
		"elevation_deg":rad_to_deg(asin(clampf(pose.y.y,-1.0,1.0))),"revision":revision(side)}
static func has_pitch(up: Vector3) -> bool:
	return up.is_finite() and Vector2(up.y,up.z).length_squared()>0.000000000001
static func from_up(up: Vector3, held: Basis=FALLBACK) -> Basis:
	if not up.is_finite() or up.length_squared()<0.5 or not has_pitch(up):return held
	# Recenter the lateral lean, but preserve signed fore/aft pitch. Project
	# gravity onto the controller's YZ pitch plane; including X in a horizontal
	# magnitude folds backward lean forward and turns inward lean into pitch.
	# A pure X rotation keeps screen-right fixed across upright and inverted
	# poses. atan2 wrapping at +/-PI does not introduce a rotation discontinuity.
	return Basis(Vector3.RIGHT,atan2(-up.z,up.y))

func observe(side: String, context: Dictionary) -> void:
	if side not in ["left","right"]:return
	var sample: Dictionary=context.get("sample",{})
	var solution: Dictionary=context.get("solution",{})
	var raw: Basis=sample.get("direction",Basis(Vector3.ZERO,Vector3.ZERO,Vector3.ZERO))
	var transform: Basis=solution.get("transform",Basis.IDENTITY)
	var relative: Basis=context.get("pose",Basis.IDENTITY)
	if not sample.get("valid",false) or not Mapper.is_valid_basis(raw) or not Mapper.is_valid_basis(transform) or not solution.get("ok",false):
		clear(side);return
	var signature: String=str(context.get("stream",""))+"|"+str(solution.get("transpose"))+"|"+str(transform)
	var number:=int(sample.get("sampling_number",0))
	var now:=int(context.get("observed_ms",0))-maxi(0,int(sample.get("age_ms",0)))
	var neutral_revision:=int(context.get("neutral_revision",0))
	var fresh: bool=int(sample.get("age_ms",0))<=MAX_AGE_MS
	var old: Dictionary=_states.get(side,{})
	if old.is_empty() or old.signature!=signature or now<int(old.time) or number<int(old.number):
		old={"signature":signature,"number":-1,"time":now,"neutral_revision":-1,"window":[],"reference":Vector3.ZERO,"body_reference":Vector3.ZERO,"reference_time":-100000,"reference_number":-1,"frame":FALLBACK,"pending":true,"provisional":false,"status":"waiting","source":"none","reason":"collecting"}
		_revisions[side]+=1
	var orientation: Basis=raw.transposed() if solution.get("transpose",false) else raw
	if number!=int(old.number):
		var acceleration: Variant=sample.get("accel_native")
		# An explicit recenter is a best-effort snapshot, not a stillness test.
		# Accept movement/force and arbitrary nonzero scale; only unavailable,
		# stale or non-finite/zero data cannot describe a usable direction.
		var usable: bool=acceleration is Vector3 and acceleration.is_finite() and acceleration.length_squared()>0.00000001 and fresh
		old.reason="instant_sample" if usable else "invalid_or_stale"
		if usable:
			old.body_reference=-(acceleration as Vector3).normalized()
			old.reference=orientation*old.body_reference
			old.reference_time=now;old.reference_number=number
			old.window=[{"time":now}]
		else:old.window=[]
	# A logical song/session reset can invalidate the relative pose while the
	# same native stream is still live. Keep its bounded gravity evidence, but
	# do not apply a frame until the motion pipeline is ready again.
	if not context.get("ready",false) or not Mapper.is_valid_basis(relative):
		old.pending=true;old.provisional=false;old.status="waiting"
		old.merge({"number":number,"time":now},true);_states[side]=old
		return
	if neutral_revision!=int(old.neutral_revision):old.pending=true;old.provisional=false
	# Only a reference that includes this very sensor sample completes the
	# calibration immediately, including during movement. Cached or held tilt
	# is provisional only when current acceleration is unavailable.
	if old.pending and fresh and int(old.reference_time)>=0 and int(old.reference_number)==number:
		var up_body: Vector3=transform*(old.body_reference as Vector3)
		var neutral_up: Vector3=relative*up_body
		old.center_native=orientation*transform.transposed()*relative.transposed()*transform
		if has_pitch(neutral_up):
			old.frame=from_up(neutral_up)
			old.pending=false;old.provisional=false;old.status="ready";old.source="gravity";_revisions[side]+=1
		else:
			# Exact sideways gravity carries no signed pitch information. Keep the
			# prior pitch immediately; one later usable sample completes the reset.
			if not old.provisional:_revisions[side]+=1
			old.provisional=true;old.status="held";old.source="held";old.reason="pitch_unobservable"
	elif old.pending and fresh and not old.provisional:
		if now-int(old.reference_time)<=MAX_REFERENCE_AGE_MS:
			var up_body: Vector3=transform*orientation.transposed()*(old.reference as Vector3)
			old.frame=from_up(relative*up_body,old.frame);old.source="cached"
		elif old.has("center_native"):
			var previous: Basis=old.center_native
			var current: Basis=old.get("display",(old.frame as Basis)) if number==int(old.number) else (old.frame as Basis)*transform*previous.transposed()*orientation*transform.transposed()
			old.frame=from_up(relative*current.transposed()*Vector3.UP,old.frame);old.source="held"
		else:old.source="none"
		if old.source!="none":
			old.center_native=orientation*transform.transposed()*relative.transposed()*transform
			old.status="held";old.provisional=true;_revisions[side]+=1
		else:old.status="waiting"
	old.display=(old.frame as Basis)*relative
	old.merge({"number":number,"time":now,"neutral_revision":neutral_revision},true)
	_states[side]=old
