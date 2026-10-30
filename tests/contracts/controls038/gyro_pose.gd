extends SceneTree
const Tracker = preload("res://switch_adapter/gyro_pose_tracker.gd")
const Mapper = preload("res://orientation_mapper.gd")
const INVALID := Basis(Vector3.ZERO,Vector3.ZERO,Vector3.ZERO)
class TestMotion:
	extends "res://switch_adapter/game_motion_input.gd"
	var clock_ms := 10
	var fixture := {}
	func _read_backend_snapshot() -> Dictionary: return fixture
	func _now_ms() -> int: return clock_ms
	func _ready() -> void:
		super._ready()
		set_process(false)
		set_physics_process(false)
var checks := 0
var failures: Array[String] = []
var multi_axis_results := []
func check(ok: bool, label: String) -> void:
	checks+=1
	if not ok: failures.append(label);push_error(label)
func distance(a: Basis,b: Basis) -> float:
	var d := (a.x-b.x).length_squared()+(a.y-b.y).length_squared()+(a.z-b.z).length_squared()
	return rad_to_deg(2.0*asin(clampf(sqrt(d/8.0),0.0,1.0)))
func solution(transpose: bool = true, transform: Basis = Basis.IDENTITY) -> Dictionary:
	return {"ok":true,"status":"FIT_READY","transpose":transpose,"transform":transform}
func imu(number: int, raw: Basis = Basis.IDENTITY, turns: Vector3 = Vector3.ZERO, gyro: Vector3 = Vector3.ZERO) -> Dictionary:
	return {"sampling_number":number,"direction":raw,"gyro_native":gyro,"angle_native":turns,"age_ms":0}
func step(tracker: RefCounted, number: int, raw: Basis = Basis.IDENTITY, turns: Vector3 = Vector3.ZERO, ms: int = -1, revision: int = 1) -> Basis:
	return tracker.sample("left",raw.transposed(),Basis.IDENTITY,solution(),revision,true,imu(number,raw,turns),number*16 if ms<0 else ms,true)
func _initialize() -> void: call_deferred("run")
func run() -> void:
	var tracker := Tracker.new()
	step(tracker,1)
	var output := Basis.IDENTITY
	for i in range(1,61): output=step(tracker,i+1,Basis(Vector3.UP,deg_to_rad(2.0*i)))
	check(output.is_equal_approx(Basis.IDENTITY),"quiet gyro stays still through 120 degrees of fused-direction drift")
	output=step(tracker,62,Basis(Vector3.UP,deg_to_rad(120.0)))
	check(output.is_equal_approx(Basis.IDENTITY),"next sample cannot restore a rejected fused heading")
	# A known noncommuting sequence ends with zero cumulative component sum,
	# but must end at a 120-degree rotation, not identity or Euler zero.
	tracker=Tracker.new();step(tracker,1)
	var turns := Vector3.ZERO
	var number := 1
	for move: Vector3 in [Vector3.RIGHT,Vector3.UP,Vector3.LEFT,Vector3.DOWN]:
		number+=1;turns+=move*0.25;output=step(tracker,number,Basis.IDENTITY,turns)
	check(distance(output,Basis(Vector3.BACK,Vector3.LEFT,Vector3.DOWN))<0.001,"three-axis integration preserves rotation order and real diagonal motion")
	check(turns.is_zero_approx() and distance(output,Basis.IDENTITY)>119.0,"cumulative angle components are increments, not Euler orientation")
	# Analytic single-axis strokes from an arbitrary starting pose and coordinate
	# profile; no native fused motion is provided after the initial reference.
	var neutral := Basis(Vector3(1,2,3).normalized(),0.8)
	var transform := Basis(Vector3.UP,PI/2.0)
	for transpose: bool in [true,false]:
		for axis: Vector3 in [Vector3.RIGHT,Vector3.UP,Vector3(1,1,1).normalized()]:
			tracker=Tracker.new()
			tracker.sample("left",Basis.IDENTITY,neutral,solution(transpose,transform),1,true,imu(1,neutral),0,true)
			var maximum_error := 0.0
			var valid := true
			for i in range(1,6401):
				var radians := 1.2*sin(float(i)*TAU/64.0)
				output=tracker.sample("left",Basis.IDENTITY,neutral,solution(transpose,transform),1,true,imu(i+1,neutral,axis*radians/TAU),i*16,true)
				var expected := transform*Basis(axis,radians)*transform.inverse() if transpose else transform*neutral.inverse()*Basis(axis,-radians)*neutral*transform.inverse()
				maximum_error=maxf(maximum_error,distance(expected,output))
				valid=valid and Mapper.is_valid_basis(output)
			check(maximum_error<0.01,"100 rapid cycles match analytic pose without smoothing lag: "+str([transpose,axis,maximum_error]))
			check(valid and tracker.status("left").skipped_steps==0,"normal rapid strokes retain valid orientation without discarded steps")
	# Independent closed-form path with continuous, noncommuting body rotations.
	# Integrate the analytical body angular rate at the capture's 200 Hz cadence,
	# then let the production tracker consume only 30/60/120 Hz observations.
	# A single-axis test cannot expose the rotation-order loss inside each batch.
	for fps: int in [30,60,120]:
		for jitter_ms: int in [0,2]:
			var result := multi_axis_case(fps,jitter_ms)
			multi_axis_results.append(result)
			check(result.max_error_deg < (2.0 if jitter_ms==0 else 5.0),"60 seconds of closed-form multi-axis motion: "+str(result))
	tracker=Tracker.new();step(tracker,1)
	output=step(tracker,2,Basis.IDENTITY,Vector3(0.125,0,0))
	check(distance(output,Basis(Vector3.RIGHT,PI/4))<0.001,"integrated angle retains a short impulse missed by both endpoint gyros")
	var held := output
	var generation: int = tracker.generation("left")
	output=step(tracker,2,Basis.IDENTITY,Vector3(0.4,0,0),35)
	check(output==held and tracker.generation("left")==generation,"duplicate sample never integrates twice")
	output=step(tracker,3,Basis(Vector3.UP,1.2),Vector3(0.4,0,0),300)
	check(distance(output,Basis(Vector3.RIGHT,deg_to_rad(144.0)))<0.001 and tracker.generation("left")>generation,"short stall retains measured turn but drops collision history")
	output=step(tracker,4,Basis.IDENTITY,Vector3(0.425,0,0),316)
	check(distance(output,Basis(Vector3.RIGHT,deg_to_rad(153.0)))<0.001,"motion after a stall has no permanent lost-turn offset")
	held=output
	output=step(tracker,5,Basis.IDENTITY,Vector3(20,0,0),332)
	check(output==held and tracker.status("left").state=="resync_counter","large cumulative counter reset cannot produce a phantom stroke")
	output=step(tracker,1,Basis.IDENTITY,Vector3.ZERO,348)
	check(output==held,"regressed sample counter cannot produce a phantom stroke")
	output=step(tracker,1,Basis.IDENTITY,Vector3.ZERO,348,2)
	check(output.is_equal_approx(Basis.IDENTITY),"recenter discards integration immediately even on the same sample")
	output=tracker.sample("right",Basis.IDENTITY,Basis.IDENTITY,solution(),1,true,imu(1),16,true)
	check(output.is_equal_approx(Basis.IDENTITY),"left and right integration states are independent")
	var native_pose := Basis(Vector3.UP,1.2)
	output=tracker.sample("right",native_pose,Basis.IDENTITY,solution(),1,true,imu(2),32,false)
	check(output==native_pose and tracker.status("right").source=="native","Native comparison returns exact original mapping")
	output=tracker.sample("right",native_pose,Basis.IDENTITY,solution(),1,true,{},48,true)
	check(output==native_pose and tracker.status("right").state=="missing_imu","missing IMU is explicit native fallback")
	output=tracker.sample("right",native_pose,Basis.IDENTITY,solution(),1,true,imu(3,Basis.IDENTITY,Vector3(NAN,0,0)),64,true)
	check(output==native_pose,"nonfinite angle cannot contaminate the output")
	output=tracker.sample("right",native_pose,Basis.IDENTITY,solution(),1,false,imu(4),80,true)
	check(output==INVALID,"not-ready stream remains invalid")
	output=tracker.sample("right",INVALID,Basis.IDENTITY,solution(),1,true,imu(5),96,true)
	check(output==INVALID,"invalid original pose cannot become fabricated tracking")
	# Production adapter: validity gates, source switch, L/R and lifecycle.
	var motion := TestMotion.new();motion.fixture=snapshot(1,Basis.IDENTITY)
	root.add_child(motion)
	check(motion.gyro_pose_enabled and motion.is_ready("left"),"actual adapter starts with relative gyro and immediate neutral")
	feed(motion,2,Basis(Vector3.UP,1.2))
	check(distance(Basis.IDENTITY,motion.get_pose("left"))<0.001,"actual adapter excludes unsupported fused rotation")
	var left_revision: int = motion.side_status("left").revision
	var right_revision: int = motion.side_status("right").revision
	motion.request_recenter("right")
	check(motion.side_status("left").revision==left_revision and motion.side_status("right").revision>right_revision,"one-hand recenter leaves the other hand's sweep intact")
	motion.request_recenter("left")
	check(motion.get_pose("left").is_equal_approx(Basis.IDENTITY),"L immediately clears integrated pose")
	feed(motion,3,Basis(Vector3.UP,1.6),16,Vector3(0.125,0,0))
	check(distance(motion.get_pose("left"),Basis(Vector3.RIGHT,PI/4))<0.001,"actual adapter maps gyro motion through the existing coordinate profile")
	left_revision=motion.side_status("left").revision
	motion.set_gyro_pose_enabled(false)
	check(motion._diagnostics.pose_source=="native","diagnostics identify native comparison")
	check(distance(motion.get_pose("left"),motion._runtime.mapped_pose("left"))<0.0001,"switching to Native returns the original pipeline")
	check(motion.side_status("left").revision>left_revision,"source switch clears collision history")
	left_revision=motion.side_status("left").revision
	motion.set_gyro_pose_enabled(true)
	check(motion._diagnostics.pose_source=="gyro" and motion.side_status("left").revision>left_revision,"return to Gyro starts new integration and sweep")
	motion.request_recenter("left")
	check(motion.get_pose("left").is_equal_approx(Basis.IDENTITY),"recenter remains immediate after source switching")
	left_revision=motion.side_status("left").revision
	feed(motion,4,Basis(Vector3.UP,2.0),200,Vector3(0.15,0,0))
	check(motion.side_status("left").revision>left_revision and distance(motion.get_pose("left"),Basis(Vector3.RIGHT,deg_to_rad(9.0)))<0.001,"short stall updates pose from measured turns and invalidates cuts")
	motion.clock_ms+=16;motion.fixture=snapshot(5,Basis.IDENTITY)
	motion.fixture.sensors[0].valid=false;motion._poll_motion()
	check(not motion.is_ready("left"),"bad native sample stays blocked")
	feed(motion,6,Basis(Vector3.UP,1.8))
	check(motion.get_pose("left").is_equal_approx(Basis.IDENTITY),"recovery uses a new immediate neutral")
	motion.set_motion_paused(true)
	check(not motion.is_ready("left"),"lifecycle pause invalidates integrated cache")
	motion.set_motion_paused(false);feed(motion,7,Basis(Vector3.UP,2.0))
	check(motion.get_pose("left").is_equal_approx(Basis.IDENTITY),"resume cannot restore stale integration")
	motion.free()
	print("GYRO_POSE_RESULT "+JSON.stringify({"checks":checks,"failures":failures,"multi_axis":multi_axis_results,"device_verified":false}))
	quit(0 if failures.is_empty() else 1)

func analytical_state(t: float) -> Dictionary:
	var a := 0.8*sin(TAU*1.3*t)
	var b := 0.5*cos(TAU*1.3*t)
	var c := 0.3*sin(TAU*0.7*t)
	var da := 0.8*TAU*1.3*cos(TAU*1.3*t)
	var db := -0.5*TAU*1.3*sin(TAU*1.3*t)
	var dc := 0.3*TAU*0.7*cos(TAU*0.7*t)
	var x := Basis(Vector3.RIGHT,a); var y := Basis(Vector3.UP,b); var z := Basis(Vector3.BACK,c)
	return {"pose":x*y*z,"rate":z.transposed()*y.transposed()*Vector3(da,0,0)+z.transposed()*Vector3(0,db,0)+Vector3(0,0,dc)}

func multi_axis_case(fps: int, jitter_ms: int) -> Dictionary:
	var tracker := Tracker.new()
	var first := analytical_state(0.0)
	var neutral: Basis = first.pose.transposed()
	var last_rate: Vector3 = first.rate
	var turns := Vector3.ZERO
	tracker.sample("left",Basis.IDENTITY,neutral,solution(),1,true,imu(1,neutral,turns,last_rate/TAU),0,true)
	var frame := 1
	var max_error := 0.0
	for sample_number in range(1,12001):
		var current := analytical_state(float(sample_number)/200.0)
		turns += (last_rate+(current.rate as Vector3))*0.5*0.005/TAU
		last_rate = current.rate
		if sample_number != roundi(float(frame)*200.0/fps): continue
		var observed_ms := sample_number*5 + (jitter_ms if frame%2==0 else -jitter_ms)
		var output: Basis = tracker.sample("left",Basis.IDENTITY,neutral,solution(),1,true,
			imu(sample_number+1,neutral,turns,current.rate/TAU),observed_ms,true)
		max_error = maxf(max_error,distance(neutral*(current.pose as Basis),output))
		frame += 1
	return {"fps":fps,"jitter_ms":jitter_ms,"max_error_deg":max_error}
func snapshot(number: int, pose: Basis, turns: Vector3 = Vector3.ZERO) -> Dictionary:
	var sensors := []
	for side: String in ["left","right"]:
		var basis := pose if side=="left" else Basis.IDENTITY
		var sensor := imu(number,basis,turns if side=="left" else Vector3.ZERO)
		sensor.merge({"id":side,"side":side,"npad_id":0,"generation":1,"style":"JoyDual",
			"connected":true,"started":true,"fresh":true,"valid":true,
			"direction_raw9":PackedFloat32Array([basis.x.x,basis.y.x,basis.z.x,basis.x.y,basis.y.y,basis.z.y,basis.x.z,basis.y.z,basis.z.z]),"accel_native":Vector3.UP})
		sensors.append(sensor)
	return {"available":true,"api_version":1,"status":"AVAILABLE","sensors":sensors}
func feed(motion: TestMotion, number: int, pose: Basis, elapsed: int = 16, turns: Vector3 = Vector3.ZERO) -> void:
	motion.clock_ms+=elapsed;motion.fixture=snapshot(number,pose,turns);motion._poll_motion()
