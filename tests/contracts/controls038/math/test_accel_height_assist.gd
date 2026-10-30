extends SceneTree
const Model = preload("res://accel_height_assist.gd")
var checks := 0
var failures: Array[String]=[]
var clock_ms := 0
var sequence := 1
func check(ok: bool,label: String) -> void:
	checks+=1
	if not ok: failures.append(label); push_error(label)
func raw(accel: Vector3=Vector3.UP,basis: Basis=Basis.IDENTITY,seq: int=-1,generation: int=0) -> Dictionary:
	return {"valid":true,"accel_native":accel,"direction":basis,"sampling_number":sequence if seq<0 else seq,"generation":generation,"age_ms":0}
func tick(model: RefCounted,accel: Vector3=Vector3.UP,basis: Basis=Basis.IDENTITY,dt_ms: int=16,enabled: bool=true,revision: int=0,side: String="left") -> Dictionary:
	clock_ms+=dt_ms; sequence+=1
	return model.sample(side,raw(accel,basis),revision,true,clock_ms,enabled)
func reference(model: RefCounted,gravity: Vector3=Vector3.UP,basis: Basis=Basis.IDENTITY) -> Dictionary:
	var result: Dictionary={}
	for i in range(30): result=tick(model,gravity,basis)
	check(result.valid and result.armed and result.offset==Vector3.ZERO,"natural reference; no offset")
	return result
func _initialize() -> void:
	var m:=Model.new()
	var first: Dictionary=tick(m)
	check(first.valid and not first.armed and first.offset==Vector3.ZERO and first.status=="waiting_reference","no initial claimed position")
	check(not tick(m).reset_history,"waiting reference does not repeatedly clear sweeps")
	reference(m)
	var prior:=Vector3.ZERO
	for i in range(15):
		var r: Dictionary=tick(m,Vector3(0,1.3,0))
		check(r.offset.y>=prior.y and r.offset.y<=.080001,"positive acceleration height bounded")
		check(r.offset.distance_to(prior)<=Model.MAX_SPEED*.016+.000001,"height continuous speed bound")
		prior=r.offset
	check(prior.y>.01,"real accel produces independent height with unchanged orientation")
	var held: Dictionary=tick(m,Vector3(0,1.3,0))
	for i in range(200): held=tick(m,Vector3.UP)
	check(absf(held.offset.y)<.0001,"zero motion returns height without drift")
	m=Model.new(); reference(m)
	for i in range(15): held=tick(m,Vector3(0,.7,0))
	check(held.offset.y<-.01 and held.offset.y>=-.080001,"negative acceleration yields lower height")
	# Sensor axes can be rotated, reflected, reversed, or scaled without changing
	# a near-fixed-orientation vertical acceleration projection.
	var canonical_height: float=held.offset.y
	for mapping: Basis in [Basis(Vector3.RIGHT,.8),Basis.IDENTITY.scaled(Vector3(-1,-1,-1)),Basis.IDENTITY.scaled(Vector3(-1,1,1))]:
		for scale: float in [1.0,9.80665]:
			m=Model.new(); reference(m,mapping*Vector3.UP*scale)
			for i in range(15): held=tick(m,mapping*Vector3(0,.7,0)*scale)
			check(absf(held.offset.y-canonical_height)<.00001,"axis/sign/unit invariance")
	# A constant additive sensor bias learned into the local reference cannot
	# itself create an impulse. This does not claim arbitrary bias correction.
	m=Model.new(); var biased:=Vector3(.03,1.02,-.02); reference(m,biased)
	for i in range(200):
		held=tick(m,biased)
		check(held.offset==Vector3.ZERO,"constant biased rest remains zero")
	# Slow pure tilt in either matrix convention. Up to 8 degrees its projection
	# leakage is below the 0.35m/s2 deadzone; beyond 8 degrees integration stops.
	for transpose: bool in [false,true]:
		m=Model.new(); reference(m)
		for i in range(1,121):
			var rotation:=Basis(Vector3.RIGHT,deg_to_rad(i*.25))
			var measured: Vector3=rotation.transposed()*Vector3.UP
			held=tick(m,measured,rotation.transposed() if transpose else rotation)
			check(held.offset==Vector3.ZERO,"pure tilt is not translation")
		check(not held.armed,"rotation beyond local window invalidates reference")
	# Small gravity-reference error plus a bounded physical tilt must remain
	# below the deadzone. This is a conservative perturbation, not a bias proof.
	for axis: Vector3 in [Vector3.RIGHT,Vector3.FORWARD,Vector3(1,1,1).normalized()]:
		m=Model.new(); var ref_error:=Vector3(.04,1.0,.03); reference(m,ref_error)
		for i in range(1,33):
			var rotation:=Basis(axis,deg_to_rad(float(i)*.24))
			held=tick(m,rotation.transposed()*Vector3.UP+Vector3(.04,0,.03),rotation)
			check(held.offset==Vector3.ZERO,"small reference error and tilt stay below deadzone")
	# Fast axis roll also cannot bootstrap a reference or motion estimate.
	m=Model.new()
	for i in range(100):
		held=tick(m,Vector3.UP,Basis(Vector3.UP,i*.1))
		check(not held.armed and held.offset==Vector3.ZERO,"moving startup stays orientation-only")
	# Repeated cached numbers cannot integrate impulse or accrue reference time.
	m=Model.new(); reference(m)
	held=tick(m,Vector3(0,1.3,0)); var before: Vector3=held.offset
	for i in range(1,4):
		var duplicate: Dictionary=m.sample("left",raw(Vector3(0,2,0)),0,true,clock_ms+i*10,true)
		check(not duplicate.new_sample and duplicate.offset==before,"duplicate not integrated even changed content")
	var stale: Dictionary=m.sample("left",raw(),0,true,clock_ms+61,true)
	check(not stale.valid and stale.reset_history and stale.offset==Vector3.ZERO,"stale clears auxiliary history")
	var stale_again: Dictionary=m.sample("left",{},0,true,clock_ms+77,true)
	check(not stale_again.valid and not stale_again.reset_history,"persistent fault not endless sweep reset")
	# A lying/stale producer may keep age_ms=0. Once that number is stale,
	# discarding integration state must not permit the same sample to resurrect.
	m=Model.new(); reference(m)
	var frozen: Dictionary=raw()
	var stale_time: int=clock_ms+61
	held=m.sample("left",frozen,0,true,stale_time,true)
	check(not held.valid and held.reset_history,"fixed number first stale edge")
	for i in range(1,101):
		held=m.sample("left",frozen,0,true,stale_time+i*16,true)
		check(not held.valid and not held.armed and not held.reset_history and held.offset==Vector3.ZERO,"fixed number cannot resurrect with zero reported age")
	var progressed: Dictionary=frozen.duplicate(); progressed.sampling_number+=1
	held=m.sample("left",progressed,0,true,stale_time+1616,true)
	check(held.valid and held.reset_history and not held.armed,"number advance permits clean rebuild")
	held=m.sample("left",frozen,1,true,stale_time+1632,true)
	check(held.valid and held.reset_history,"explicit revision permits new epoch")
	# Consumer gaps, counter rollback, generations and control changes reset.
	m=Model.new(); reference(m); tick(m,Vector3(0,1.3,0))
	held=tick(m,Vector3(0,1.3,0),Basis.IDENTITY,60)
	check(held.reset_history and not held.armed and held.offset==Vector3.ZERO,"consumer gap not integrated")
	m=Model.new(); reference(m); tick(m,Vector3(0,1.3,0))
	held=m.sample("left",raw(Vector3.UP,Basis.IDENTITY,sequence-2),0,true,clock_ms+16,true)
	check(not held.valid and held.reset_history,"sequence rollback fails closed")
	m=Model.new(); reference(m); tick(m,Vector3(0,1.3,0))
	held=m.sample("left",raw(Vector3.UP,Basis.IDENTITY,sequence+1,1),0,true,clock_ms+16,true)
	check(held.reset_history and not held.armed and held.offset==Vector3.ZERO,"generation resets")
	m=Model.new(); reference(m); tick(m,Vector3(0,1.3,0))
	held=tick(m,Vector3.UP,Basis.IDENTITY,16,false)
	check(held.reset_history and held.offset==Vector3.ZERO and held.status=="disabled","mode off zero exact")
	held=tick(m,Vector3.UP,Basis.IDENTITY,16,true)
	check(held.reset_history and not held.armed,"mode on rebuilds independent reference")
	m=Model.new(); reference(m); tick(m,Vector3(0,1.3,0))
	held=tick(m,Vector3.UP,Basis.IDENTITY,16,true,1)
	check(held.reset_history and held.offset==Vector3.ZERO,"recenter revision clears inertial state")
	# Obvious shocks cannot become initial gravity. Smooth sustained acceleration
	# near 1g remains fundamentally ambiguous, documented rather than concealed.
	m=Model.new()
	for i in range(100): held=tick(m,Vector3(0,2,0))
	check(not held.armed and held.offset==Vector3.ZERO,"2g shock cannot establish reference")
	m=Model.new(); reference(m,Vector3(0,1.1,0))
	for i in range(15): held=tick(m,Vector3.UP)
	check(absf(held.offset.y)<=.08,"misidentified constant acceleration remains bounded")
	# Missing and malformed inputs preserve safe fallback, not fake identity data.
	for field: String in ["valid","accel_native","direction","sampling_number","generation","age_ms"]:
		var broken: Dictionary=raw(); broken.erase(field)
		check(not Model.new().sample("left",broken,0,true,clock_ms,true).valid,"missing field "+field)
	for bad_accel: Vector3 in [Vector3.ZERO,Vector3(NAN,0,0),Vector3(INF,0,0)]:
		check(not Model.new().sample("left",raw(bad_accel),0,true,clock_ms,true).valid,"bad acceleration")
	for bad_basis: Basis in [Basis(Vector3.ZERO,Vector3.ZERO,Vector3.ZERO),Basis.IDENTITY.scaled(Vector3(-1,1,1)),Basis.IDENTITY.scaled(Vector3(1,2,1))]:
		check(not Model.new().sample("left",raw(Vector3.UP,bad_basis),0,true,clock_ms,true).valid,"bad direction")
	var old_raw: Dictionary=raw(); old_raw.age_ms=61
	check(not Model.new().sample("left",old_raw,0,true,clock_ms,true).valid,"raw sample age rejected")
	# Compare exact 200ms pulses consumed at 30/60/100Hz-ish intervals.
	var heights: Array[float]=[]
	for interval: int in [33,16,10]:
		m=Model.new(); reference(m)
		var elapsed:=0
		while elapsed<200:
			var step:=mini(interval,200-elapsed)
			held=tick(m,Vector3(0,1.2,0),Basis.IDENTITY,step)
			elapsed+=step
		heights.append(held.offset.y)
	check(absf(heights[0]-heights[1])<.00001 and absf(heights[1]-heights[2])<.00001,"30/60/100 sample partition exact for constant acceleration")
	print(JSON.stringify({"suite":"accel_height_assist","checks":checks,"failures":failures,"pulse_heights":heights,"device_validation":false}))
	quit(0 if failures.is_empty() else 1)
