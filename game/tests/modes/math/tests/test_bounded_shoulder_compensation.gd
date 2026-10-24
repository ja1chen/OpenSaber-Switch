extends SceneTree
const Model = preload("res://bounded_shoulder_compensation.gd")
var checks := 0
var failures: Array[String] = []
func check(ok: bool, label: String) -> void:
	checks += 1
	if not ok: failures.append(label); push_error(label)
func _initialize() -> void:
	var model := Model.new()
	var up := Basis(Vector3.RIGHT, PI/2.0)
	for side: String in ["left", "right"]:
		var first: Dictionary = model.sample(side, Basis.IDENTITY, 0, true, 1.0/60.0, true)
		check(first.valid and first.reset_history and first.offset == Vector3.ZERO,"first neutral resets")
		check(not model.sample(side,up,0,true,1.0/60.0,true).reset_history,"continuous update")
		check(model.sample(side,up,1,true,1.0/60.0,true).reset_history,"revision resets")
		check(model.sample(side,up,1,true,1.0/60.0,false).offset == Vector3.ZERO,"disabled exact baseline")
		check(model.sample(side,up,1,true,1.0/60.0,true).reset_history,"enable resets")
		check(model.sample(side,up,1,true,0.101,true).reset_history,"long frame resets")
		check(not model.sample(side,up,1,false,.016,true).valid,"not ready invalid")
		check(model.sample(side,up,1,true,.016,true).reset_history,"reconnect resets")
		for bad_dt: float in [0.0,-0.01,INF,NAN]:
			check(not model.sample(side,up,1,true,bad_dt,true).valid,"bad delta invalid")
		for bad_basis: Basis in [Basis(Vector3.ZERO,Vector3.ZERO,Vector3.ZERO), Basis.IDENTITY.scaled(Vector3(-1,1,1)), Basis.IDENTITY.scaled(Vector3(1,2,1)), Basis(Vector3(NAN,0,0),Vector3.UP,Vector3.BACK)]:
			check(not model.sample(side,bad_basis,1,true,.016,true).valid,"bad basis invalid")
		model.reset(side)
		check(model.sample(side,up,1,true,.016,true).reset_history,"explicit reset")
	check(not model.sample("unknown",Basis.IDENTITY,0,true,.016,true).valid,"invalid side")
	# All orientations: bounded height, no horizontal/depth offset, local blade twist inert.
	for pitch in range(-180,181,15):
		for yaw in range(-180,181,15):
			var basis := Basis(Vector3.RIGHT,deg_to_rad(pitch))*Basis(Vector3.FORWARD,deg_to_rad(yaw))
			var a: Dictionary = Model.new().sample("left",basis,0,true,.016,true)
			var b: Dictionary = Model.new().sample("left",basis*Basis(Vector3.UP,1.8),0,true,.016,true)
			var offset: Vector3 = a.offset
			check(a.valid and offset.is_finite() and offset.z == 0.0,"finite planar output")
			check(offset.x == 0.0 and absf(offset.y) <= Model.MAX_Y + 0.000001,"height bounded; horizontal compensation disabled")
			check(offset.distance_to(b.offset)<0.000001,"local blade twist unchanged")
	# Constant-target integration must agree at 30, 60 and 120 Hz.
	var final_offsets: Array[Vector3] = []
	for hz: int in [30,60,120]:
		var m := Model.new()
		m.sample("left",Basis.IDENTITY,0,true,1.0/hz,true)
		var prior := Vector3.ZERO
		for frame in range(hz/3):
			var r: Dictionary = m.sample("left",up,0,true,1.0/hz,true)
			check(r.offset.distance_to(prior)<=Model.MAX_SPEED/hz+0.000001,"speed cap")
			prior=r.offset
		final_offsets.append(prior)
	check(final_offsets[0].distance_to(final_offsets[1])<0.000001 and final_offsets[1].distance_to(final_offsets[2])<0.000001,"30/60/120 held target parity")
	# Exact partitioning also holds across the linear-to-exponential boundary.
	var direct: Vector3 = Model._bounded_follow(Vector3.ZERO,Vector3(0,.08,0),.2)
	var split := Vector3.ZERO
	for dt: float in [.017,.028,.015,.04,.033,.027,.04]: split=Model._bounded_follow(split,Vector3(0,.08,0),dt)
	check(direct.distance_to(split)<0.000001,"uneven dt partition parity")
	# Static tail converges; a revision seeds target, never carries tail forward.
	model.reset()
	model.sample("left",Basis.IDENTITY,0,true,.016,true)
	model.sample("left",up,0,true,.016,true)
	var reset_pose: Dictionary=model.sample("left",Basis.IDENTITY,1,true,.016,true)
	check(reset_pose.reset_history and reset_pose.offset==Vector3.ZERO,"recenter no old tail")
	var left: Dictionary=model.sample("left",up,1,true,.016,true)
	var right: Dictionary=model.sample("right",Basis.IDENTITY,1,true,.016,true)
	check(left.offset.y>0.0 and right.offset==Vector3.ZERO,"independent hands")
	model.reset()
	model.sample("left",Basis.IDENTITY,0,true,.016,true)
	for i in range(600): model.sample("left",up,0,true,1.0/60.0,true)
	var settled: Dictionary=model.sample("left",up,0,true,1.0/60.0,true)
	check(settled.offset.distance_to(Vector3(0,.08,0))<0.000001,"held pose converges without drift")
	print(JSON.stringify({"suite":"bounded_shoulder_compensation","checks":checks,"failures":failures}))
	quit(0 if failures.is_empty() else 1)
