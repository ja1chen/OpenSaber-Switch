extends SceneTree
const Arm = preload("res://adapter/virtual_arm_model.gd")
var failures: Array[String] = []
var checks := 0
func check(ok: bool, label: String) -> void:
	checks += 1
	if not ok: failures.append(label); push_error(label)
func _initialize() -> void:
	var model := Arm.new()
	for side: String in ["left", "right"]:
		var neutral: Dictionary = model.sample(side, Basis.IDENTITY, 0, true, 0.016)
		var expected := Vector3(-0.3 if side == "left" else 0.3, 1.05, 0.05)
		check(neutral.transform.origin.distance_to(expected) < 0.00001, side + " exact neutral")
		check(neutral.reset_history, side + " initial reset")
		check(not model.sample(side, Basis.IDENTITY, 0, true, 0.016).reset_history, "continuous ready")
		check(model.sample(side, Basis.IDENTITY, 1, true, 0.016).reset_history, "instant recenter reset")
		for pitch in range(-180, 181, 15):
			for yaw in range(-180, 181, 15):
				var basis := Basis(Vector3.RIGHT, deg_to_rad(pitch)) * Basis(Vector3.FORWARD, deg_to_rad(yaw))
				var pose: Dictionary = model.sample(side, basis, 1, true, 0.016)
				check(pose.valid and pose.transform.is_finite(), "extreme finite")
				check(pose.transform.basis.is_equal_approx(basis), "blade orientation exact")
				check(absf(pose.shoulder.distance_to(pose.elbow)-Arm.UPPER_ARM)<0.00001 and absf(pose.elbow.distance_to(pose.transform.origin)-Arm.FOREARM)<0.00001, "fixed two-link lengths")
				check(pose.shoulder.distance_to(pose.transform.origin) <= Arm.NEUTRAL_REACH+0.00001, "bounded reach")
				# Compare independent fresh models to avoid differing temporal history.
				var a: Dictionary = Arm.new().sample(side,basis,1,true,0.016)
				var b: Dictionary = Arm.new().sample(side,basis * Basis(Vector3.UP,1.8),1,true,0.016)
				check(a.transform.origin.distance_to(b.transform.origin)<0.00001, "local Y wrist roll leaves grip unchanged")
		check(not model.sample(side,Basis.IDENTITY,1,false,0.016).valid,"disconnect invalid")
		check(model.sample(side,Basis.IDENTITY,1,true,0.016).reset_history,"reconnect resets")
		check(model.sample(side,Basis.IDENTITY,1,true,0.016,"fixed").reset_history,"mode resets")
		check(model.sample(side,Basis.IDENTITY,1,true,0.016,"fixed",false).reset_history,"option resets")
		check(model.sample(side,Basis.IDENTITY,1,true,0.25).reset_history,"long frame resets")
		check(not model.sample(side,Basis(Vector3.ZERO,Vector3.ZERO,Vector3.ZERO),1,true,.016).valid,"zero basis rejects")
		check(not model.sample(side,Basis(Vector3(NAN,0,0),Vector3.UP,Vector3.BACK),1,true,.016).valid,"NaN rejects")
		check(not model.sample(side,Basis.IDENTITY,1,true,INF).valid,"infinite delta rejects")
	# Mirrored blade axes produce mirrored positions, independent of handedness.
	var left: Dictionary=Arm.new().sample("left",Basis(Vector3.FORWARD,.6),0,true,.016)
	var right: Dictionary=Arm.new().sample("right",Basis(Vector3.FORWARD,-.6),0,true,.016)
	check(absf(left.transform.origin.x+right.transform.origin.x)<.00001 and absf(left.transform.origin.y-right.transform.origin.y)<.00001 and absf(left.transform.origin.z-right.transform.origin.z)<.00001,"left/right mirror")
	var smooth := Arm.new()
	smooth.sample("left",Basis.IDENTITY,1,true,.016)
	var tilted: Dictionary=smooth.sample("left",Basis(Vector3.RIGHT,1.0),1,true,.016)
	check(tilted.retraction>0.0 and tilted.retraction < Arm.MAX_ELBOW_RETRACTION * pow(sin(1.0),2),"elbow damped by explicit delta")
	var immediate: Dictionary=smooth.sample("left",Basis.IDENTITY,2,true,.016)
	check(immediate.transform.origin.distance_to(Vector3(-.3,1.05,.05))<.00001 and immediate.reset_history,"recenter snaps neutral without residual damping")
	# Continuity across full revolutions, including back-facing poses and poles.
	for rotation_axis: Vector3 in [Vector3.RIGHT, Vector3.UP, Vector3.FORWARD]:
		var previous := Vector3.ZERO
		for degree in range(-361,362):
			var pose: Dictionary=Arm.new().sample("right",Basis(rotation_axis,deg_to_rad(degree)),0,true,.016)
			if degree > -361: check(pose.transform.origin.distance_to(previous)<.025,"no wrap or pole translation jump")
			previous=pose.transform.origin
	check(not model.sample("left",Basis.IDENTITY.scaled(Vector3(2,1,1)),1,true,.016).valid,"scaled basis rejects")
	check(not model.sample("left",Basis.IDENTITY.scaled(Vector3(-1,1,1)),1,true,.016).valid,"reflected basis rejects")
	check(not model.sample("other",Basis.IDENTITY,1,true,.016).valid,"unknown side rejects")
	var input_guard:=Arm.new()
	check(not input_guard.sample("left",Basis.IDENTITY,1,true,.016).input_motion,"first pose not a swing")
	check(input_guard.sample("left",Basis(Vector3.RIGHT,1.0),1,true,.016).input_motion,"orientation change is a swing candidate")
	check(not input_guard.sample("left",Basis(Vector3.RIGHT,1.0),1,true,.016).input_motion,"elbow tail without input is not a swing")
	check(not input_guard.sample("left",Basis(Vector3.RIGHT,1.0),2,true,.016).input_motion,"revision invalidates input swing")
	for dt: float in [1.0/30.0,1.0/60.0,1.0/120.0]:
		for item in [[0.0,false],[0.000001,false],[0.00001,false],[0.01*dt,false],[0.04*dt,true],[0.5,true]]:
			for axis: Vector3 in [Vector3.RIGHT,Vector3.UP,Vector3.FORWARD]:
				var guard:=Arm.new()
				guard.sample("left",Basis.IDENTITY,0,true,dt)
				check(guard.sample("left",Basis(axis,float(item[0])),0,true,dt).input_motion==bool(item[1]),"dt-normalized input guard covers jitter, slow/small/large swing and roll")
	var zero_dt:=Arm.new()
	zero_dt.sample("left",Basis.IDENTITY,0,true,.016)
	check(not zero_dt.sample("left",Basis(Vector3.UP,.1),0,true,0).input_motion,"zero delta cannot qualify as moving input")
	zero_dt.sample("left",Basis.IDENTITY,0,false,.016)
	check(not zero_dt.sample("left",Basis(Vector3.UP,.1),0,true,.016).input_motion,"reconnect rebuilds input history")
	# Original 4x3 centers, 1.255m blade; geometric reachability at z=0.
	# This is a position/segment check, not cut accuracy, timing, or hardware QA.
	var distances: Dictionary = {}
	for side: String in ["left","right"]:
		var best: Array[float]=[]
		best.resize(12); best.fill(INF)
		for polar in range(0,181,3):
			for azimuth in range(0,360,3):
				var p:=deg_to_rad(polar); var a:=deg_to_rad(azimuth)
				var axis:=Vector3(sin(p)*cos(a),cos(p),sin(p)*sin(a))
				var blade_offset:=Basis.from_euler(Vector3(deg_to_rad(-48.297),0,0))
				var basis:=Basis(Quaternion(Vector3.UP,axis))*blade_offset.inverse()
				var pose: Dictionary=Arm.new().sample(side,basis,0,true,.016)
				var start: Vector3=pose.transform.origin+basis*Vector3(0,0,.023)
				var end:=start+axis*1.255
				for row in 3:
					for col in 4:
						var target:=Vector3(-.9+.6*col,.8+.6*row,0)
						var near:=Geometry3D.get_closest_point_to_segment(target,start,end)
						best[row*4+col]=minf(best[row*4+col],near.distance_to(target))
		for index in 12: check(best[index]<.18, side+" original target reachable "+str(index))
		distances[side]=best
	print(JSON.stringify({"checks":checks,"failures":failures,"nearest_blade_distances_m":distances}))
	quit(0 if failures.is_empty() else 1)
