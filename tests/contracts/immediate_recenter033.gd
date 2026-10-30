extends SceneTree
class TestMotion:
	extends "res://switch_adapter/game_motion_input.gd"
	var fixture: Dictionary = {}
	var clock_ms := 10
	func _read_backend_snapshot() -> Dictionary: return fixture
	func _now_ms() -> int: return clock_ms
var failures: Array[String] = []
var checks := 0
func check(value: bool, label: String) -> void:
	checks += 1
	if not value:
		failures.append(label)
		push_error("CHECK_FAIL " + label)
func _initialize() -> void: call_deferred("run")
func sample(side: String, number: int, pose: Basis, generation: int = 1) -> Dictionary:
	return {"id":side,"generation":generation,"side":side,"style":"JoyDual","npad_id":0,
		"sampling_number":number,"connected":true,"started":true,"fresh":true,"valid":true,
		"age_ms":0,"status":"LIVE","accel_native":Vector3(0,1,0),"gyro_native":Vector3(8,7,6),
		"direction":pose,"direction_raw9":[pose.x.x,pose.y.x,pose.z.x,pose.x.y,pose.y.y,pose.z.y,pose.x.z,pose.y.z,pose.z.z]}
func feed(a: TestMotion, left: Dictionary, right: Dictionary, elapsed: int = 16) -> void:
	a.clock_ms += elapsed
	a.fixture={"available":true,"api_version":1,"status":"AVAILABLE","sensors":[left,right]}
	a._poll_motion()
func run() -> void:
	var a := TestMotion.new()
	var l := sample("left",1,Basis(Vector3.UP,0.6))
	var r := sample("right",1,Basis(Vector3.RIGHT,-0.5))
	a.fixture={"available":true,"api_version":1,"status":"AVAILABLE","sensors":[l,r]}
	root.add_child(a)
	check(a.is_ready("left") and a.is_ready("right"),"first valid moving samples need no button or stillness")
	check(a.get_pose("left").is_equal_approx(Basis.IDENTITY),"first sample immediately defines neutral")
	check(a.side_status("left").hold_count==0 and a.side_status("left").held_ms==0,"no averaging or hold timer")
	var right_revision: int = a.side_status("right").revision
	var left_revision: int = a.side_status("left").revision
	l=sample("left",2,Basis(Vector3.UP,1.2)); r=sample("right",2,Basis(Vector3.RIGHT,-0.8))
	feed(a,l,r)
	check(not a.get_pose("left").is_equal_approx(Basis.IDENTITY),"live orientation still drives relative motion")
	var right_pose: Basis = a.get_pose("right")
	var result: Dictionary = a.request_recenter("left")
	check(result.get("completed",[])==["left"],"L completes immediately without COLLECTING")
	check(a.get_pose("left").is_equal_approx(Basis.IDENTITY),"L resets current orientation to zero")
	check(a.side_status("left").revision>left_revision,"LIVE to LIVE recenter increments cut revision")
	check(a.side_status("right").revision==right_revision and a.get_pose("right").is_equal_approx(right_pose),"L does not reset right pose or revision")
	left_revision=a.side_status("left").revision
	a.request_recenter("right")
	check(a.side_status("left").revision==left_revision and a.get_pose("right").is_equal_approx(Basis.IDENTITY),"R affects only right")
	for fault in ["stale","nonfinite","disconnected","wrong_hand","bad_basis"]:
		var bad: Dictionary=l.duplicate(true)
		match fault:
			"stale": bad.age_ms=501
			"nonfinite": bad.gyro_native=Vector3(NAN,0,0)
			"disconnected": bad.connected=false
			"wrong_hand": bad.side="right"
			"bad_basis": bad.direction=Basis(Vector3.ZERO,Vector3.ZERO,Vector3.ZERO)
		feed(a,bad,r)
		check(not a.is_ready("left"),fault+" remains invalid")
		check(a.request_recenter("left").get("completed",[]).is_empty(),fault+" never fabricates a neutral")
		l=sample("left",int(l.sampling_number)+1,Basis(Vector3.UP,float(l.sampling_number)*.2))
		feed(a,l,r)
		check(a.is_ready("left") and a.get_pose("left").is_equal_approx(Basis.IDENTITY),fault+" recovers on first valid moving sample")
	left_revision=a.side_status("left").revision
	l=sample("left",1,Basis(Vector3.UP,2.0),2)
	feed(a,l,r)
	check(a.is_ready("left") and a.side_status("left").revision>left_revision,"reconnected generation immediately recenters and invalidates sweep")
	l=sample("left",9,Basis(Vector3.UP,1.8),2);feed(a,l,r)
	left_revision=a.side_status("left").revision
	l=sample("left",2,Basis(Vector3.UP,.8),2);feed(a,l,r)
	check(a.is_ready("left") and a.side_status("left").revision>left_revision and a.get_pose("left").is_equal_approx(Basis.IDENTITY),"counter regression resets neutral revision even within same stream")
	left_revision=a.side_status("left").revision
	l=sample("left",3,Basis(Vector3.UP,.4),2);r=sample("right",3,Basis(Vector3.RIGHT,.4));feed(a,l,r,1200)
	check(a.is_ready("left") and a.side_status("left").revision>left_revision,"resume gap auto-recenters without hold")
	a._notification(Node.NOTIFICATION_APPLICATION_FOCUS_OUT)
	check(not a.is_ready("left"),"suspension still invalidates tracking")
	a._notification(Node.NOTIFICATION_APPLICATION_FOCUS_IN)
	feed(a,l,r)
	check(a.is_ready("left") and a.is_ready("right"),"focus regain uses valid current samples immediately")
	feed(a,l,r,600)
	check(not a.is_ready("left") and not a.is_ready("right"),"nonprogressing sample stream still rejected")
	l.sampling_number+=1;r.sampling_number+=1;feed(a,l,r)
	check(a.is_ready("left") and a.is_ready("right"),"progress restoration recovers without stillness")
	check(a.drain_events().all(func(e: String): return not e.contains("RECENTER_BEGIN")),"no stillness collection is ever started")
	a.free()
	var game = load("res://game/BeepSaber_Game.tscn").instantiate()
	root.add_child(game)
	await create_timer(0.3).timeout
	var bridge = game.get_node("SwitchAdapter")
	bridge.motion.free()
	a = TestMotion.new()
	a.fixture={"available":true,"api_version":1,"status":"AVAILABLE","sensors":[l,r]}
	bridge.motion=a
	bridge.add_child(a)
	game.left_controller.configure_switch_haptics(a,"left")
	game.right_controller.configure_switch_haptics(a,"right")
	bridge.previous_state=game.gamestate_paused
	game.gamestate=game.gamestate_playing
	for saber in [game.left_saber,game.right_saber]:
		saber.saber_end_past=Vector3(999,999,999)
		for index in saber._swing_cast._prev_ray_positions.size(): saber._swing_cast._prev_ray_positions[index]=Vector3(999,999,999)
	bridge._physics_process(1.0/60.0)
	for side in ["left","right"]:
		var saber = game.left_saber if side=="left" else game.right_saber
		check(a.get_pose(side).is_equal_approx(Basis.IDENTITY),"entry/resume immediately recenters "+side)
		check(saber.saber_end_past.is_equal_approx(saber.saber_end),"entry/reset clears old tip sweep "+side)
		check(bridge.ready_frames[side]==0,"entry/reset retains anti-teleport warmup "+side)
		var reset_all := true
		for index in saber._swing_cast._prev_ray_positions.size():
			reset_all=reset_all and saber._swing_cast._prev_ray_positions[index].is_equal_approx(saber._swing_cast._rays[index].global_position)
		check(reset_all,"entry/reset clears every cast history "+side)
	for node in root.find_children("*", "", true, false):
		if node is AudioStreamPlayer or node is AudioStreamPlayer3D or node is AudioStreamPlayer2D:
			node.stop()
			node.stream = null
	game.queue_free()
	await create_timer(0.15).timeout
	print("RECENTER_033_RESULT ",JSON.stringify({"checks":checks,"failures":failures,"fixture_only":true,"hardware_verified":false}))
	quit(0 if failures.is_empty() else 1)
