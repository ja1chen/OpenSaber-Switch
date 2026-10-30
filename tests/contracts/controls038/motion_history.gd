extends SceneTree
const Tracker = preload("res://switch_adapter/gyro_pose_tracker.gd")
const Mapper = preload("res://orientation_mapper.gd")
const Metrics = preload("res://switch_adapter/runtime_performance.gd")
var checks := 0
var failures: Array[String] = []
var cases := []
const INVALID := Basis(Vector3.ZERO,Vector3.ZERO,Vector3.ZERO)

func check(value: bool, label: String) -> void:
	checks+=1
	if not value: failures.append(label);push_error(label)
func distance(a: Basis,b: Basis) -> float:
	var d := (a.x-b.x).length_squared()+(a.y-b.y).length_squared()+(a.z-b.z).length_squared()
	return rad_to_deg(2.0*asin(clampf(sqrt(d/8.0),0.0,1.0)))
func solution() -> Dictionary: return {"ok":true,"status":"FIT_READY","transpose":true,"transform":Basis.IDENTITY}
func packed_direction(value: Basis) -> PackedFloat32Array:
	return PackedFloat32Array([value.x.x,value.y.x,value.z.x,value.x.y,value.y.y,value.z.y,value.x.z,value.y.z,value.z.z])
func imu(n: int, raw: Basis, turns: Vector3, gyro: Vector3 = Vector3.ZERO) -> Dictionary:
	return {"sampling_number":n,"age_ms":0,"direction":raw,"angle_native":turns,"gyro_native":gyro}
func batch(numbers: PackedInt64Array, angles: PackedVector3Array, raw: Basis) -> Dictionary:
	var result := imu(numbers[-1],raw,angles[-1])
	var directions := PackedFloat32Array();var intervals := PackedInt64Array();var gyros := PackedVector3Array()
	for i in numbers.size(): directions.append_array(packed_direction(raw));intervals.append(5000000);gyros.append(Vector3.ZERO)
	result.merge({"history_version":1,"history_numbers":numbers,"history_angles":angles,"history_gyros":gyros,"history_directions":directions,"history_intervals_native":intervals})
	return result
func output(tracker,side: String,sensor: Dictionary,neutral: Basis = Basis.IDENTITY,revision: int = 1,clock_ms: int = 10) -> Basis:
	return tracker.sample(side,Mapper.map_pose(sensor.direction,neutral,solution()),neutral,solution(),revision,true,sensor,clock_ms,true)

# Analytic orientation and its body-frame angular velocity, independent of
# the production recurrence. Input samples are fixed at 200 Hz for this test.
func analytic(t: float, mirror: float) -> Dictionary:
	var a := mirror*0.8*sin(TAU*1.3*t)
	var b := 0.5*cos(TAU*1.3*t)
	var c := mirror*0.3*sin(TAU*0.7*t)
	var da := mirror*0.8*TAU*1.3*cos(TAU*1.3*t)
	var db := -0.5*TAU*1.3*sin(TAU*1.3*t)
	var dc := mirror*0.3*TAU*0.7*cos(TAU*0.7*t)
	var x := Basis(Vector3.RIGHT,a);var y := Basis(Vector3.UP,b);var z := Basis(Vector3.BACK,c)
	return {"pose":x*y*z,"rate":z.transposed()*y.transposed()*Vector3(da,0,0)+z.transposed()*Vector3(0,db,0)+Vector3(0,0,dc)}
func trajectory(fps: int, mirror: float) -> Dictionary:
	var tracker := Tracker.new()
	var side := "left" if mirror<0.0 else "right"
	var first := analytic(0.0,mirror)
	var neutral: Basis = first.pose.transposed()
	var last_rate: Vector3 = first.rate
	var turns := Vector3.ZERO
	output(tracker,side,imu(1,neutral,turns,last_rate/TAU),neutral,1,0)
	var next_frame := 1
	var numbers := PackedInt64Array();var angles := PackedVector3Array();var directions := PackedFloat32Array();var intervals := PackedInt64Array();var gyros := PackedVector3Array()
	var max_error := 0.0;var processed := 0;var final := Basis.IDENTITY
	for n in range(1,12001):
		var state := analytic(n*0.005,mirror)
		# Integrate the synthetic sensor increment independently with Simpson's
		# rule. A coarse trapezoid would add its own one-minute drift to input.
		var middle := analytic((n-0.5)*0.005,mirror)
		turns+=(last_rate+4.0*(middle.rate as Vector3)+(state.rate as Vector3))*(0.005/6.0/TAU)
		last_rate=state.rate
		numbers.append(n+1);angles.append(turns);directions.append_array(packed_direction(state.pose.transposed()));intervals.append(5000000);gyros.append(last_rate/TAU)
		if n!=roundi(float(next_frame)*200.0/fps) and n!=12000: continue
		var sensor := imu(n+1,state.pose.transposed(),turns,last_rate/TAU)
		sensor.merge({"history_version":1,"history_numbers":numbers,"history_angles":angles,"history_gyros":gyros,"history_directions":directions,"history_intervals_native":intervals})
		final=output(tracker,side,sensor,neutral,1,n*5+(2 if next_frame%2==0 else -2))
		max_error=maxf(max_error,distance(final,Mapper.map_pose(sensor.direction,neutral,solution())))
		processed+=int(tracker.status(side).get("processed_samples",0))
		numbers=PackedInt64Array();angles=PackedVector3Array();directions=PackedFloat32Array();intervals=PackedInt64Array();gyros=PackedVector3Array()
		next_frame+=1
	return {"fps":fps,"mirror":mirror,"max_error_deg":max_error,"processed":processed,"final":final}
func _initialize() -> void: call_deferred("run")
func run() -> void:
	for mirror: float in [-1.0,1.0]:
		var reference := Basis.IDENTITY
		for fps: int in [30,60,120]:
			var result := trajectory(fps,mirror)
			check(result.processed==12000,"all 12000 samples consumed exactly once at %d fps" % fps)
			check(result.max_error_deg<0.2,"one-minute analytic multi-axis error stays below 0.2 degrees at %d fps" % fps)
			if fps==30: reference=result.final
			else: check(distance(reference,result.final)<0.001,"same samples produce frame-rate independent orientation")
			result.erase("final");cases.append(result)
	var tracker := Tracker.new()
	output(tracker,"left",imu(1,Basis.IDENTITY,Vector3.ZERO))
	var sensor := batch(PackedInt64Array([2,3]),PackedVector3Array([Vector3(0.05,0,0),Vector3(0.1,0,0)]),Basis.IDENTITY)
	var pose := output(tracker,"left",sensor)
	check(distance(pose,Basis(Vector3.RIGHT,TAU*0.1))<0.001,"short impulses use integrated angles even when endpoint gyros are zero")
	var generation: int = tracker.generation("left")
	check(output(tracker,"left",sensor)==pose and tracker.status("left").processed_samples==0 and tracker.generation("left")==generation,"catch-up callback never reintegrates history")
	output(tracker,"right",imu(1,Basis.IDENTITY,Vector3.ZERO))
	check(tracker.status("right").state=="seeded","left processing does not advance right")
	var raw := Basis(Vector3.UP,0.3)
	sensor=batch(PackedInt64Array([8]),PackedVector3Array([Vector3(0.5,0,0)]),raw)
	pose=output(tracker,"left",sensor)
	check(distance(pose,raw.transposed())<0.001 and tracker.generation("left")>generation and tracker.status("left").history_gaps==1,"missing history reanchors within the existing neutral and cuts sweep history")
	pose=output(tracker,"left",sensor,raw,2)
	check(distance(pose,Basis.IDENTITY)<0.001,"same-sample recenter never replays pre-neutral history")
	var malformed := sensor.duplicate(true)
	malformed.sampling_number=9
	malformed.history_numbers=PackedInt64Array([9,9])
	check(output(tracker,"left",malformed,raw,2)==INVALID,"malformed packed arrays fail closed")
	# Validate backwards counters and invalid vector boundaries independently.
	output(tracker,"left",imu(100,Basis.IDENTITY,Vector3.ZERO))
	generation=tracker.generation("left")
	pose=output(tracker,"left",batch(PackedInt64Array([1,2]),PackedVector3Array([Vector3.ZERO,Vector3.ZERO]),raw))
	check(distance(pose,raw.transposed())<0.001 and tracker.generation("left")>generation,"backwards history counter cannot continue an old sweep")
	sensor=batch(PackedInt64Array([3]),PackedVector3Array([Vector3(NAN,0,0)]),raw)
	check(output(tracker,"left",sensor)==INVALID,"nonfinite history cannot become usable pose")
	var metrics := Metrics.new()
	for i in 30: metrics.observe_frame(1.0/30.0)
	var report: Dictionary = metrics.take({"swap":{"count":30,"total_us":30000,"max_us_cumulative":2000}},{})
	check(absf(report.frame_mean_ms-1000.0/30.0)<0.001 and report.frame_p95_upper_ms==34,"bounded histogram reports frame statistics")
	check(not report.native_interval_complete and report.native_phases.swap.count==0,"initial native snapshot is a baseline, not a complete interval")
	metrics.observe_frame(0.02)
	report=metrics.take({"swap":{"count":32,"total_us":33000,"max_us_cumulative":2000}},{})
	check(report.frames==1 and report.native_phases.swap.count==2 and report.native_phases.swap.mean_us==1500 and report.native_interval_complete,"interval statistics reset and use cumulative-counter differences")
	check(JSON.stringify(report).to_utf8_buffer().size()<4096,"summary fits bounded timing writer row budget")
	check(not metrics.observe_frame(0.5,"playing"),"phase transition discards the mixed frame")
	metrics.observe_frame(0.02,"playing")
	report=metrics.take({},{})
	check(report.frames==1 and report.phase=="playing" and report.frame_mean_ms==20,"phase-local window excludes the prior menu")
	print("MOTION_HISTORY_RESULT "+JSON.stringify({"checks":checks,"failures":failures,"trajectories":cases,"hardware_verified":false}))
	quit(0 if failures.is_empty() else 1)
