extends SceneTree
const CameraInput=preload("res://switch_adapter/camera_input.gd")
const CameraMotion=preload("res://switch_adapter/camera_motion_input.gd")
const ScoreGuard=preload("res://switch_adapter/virtual_arm_score_guard.gd")
var checks:=0
var failures:Array[String]=[]
func check(ok:bool,name:String)->void:
	checks+=1
	if not ok: failures.append(name)
func sensor(seq:int,q:Quaternion,side:String="left",generation:int=1)->Dictionary:
	return {"version":1,"session":"imu","sequence":seq,"side":side,"generation":generation,"recenter":0,"sent_at":Time.get_unix_time_from_system(),"valid":true,"age_ms":5,"quaternion":[q.x,q.y,q.z,q.w],"acceleration":[0,9.81,0]}
func position(seq:int)->Dictionary:
	return {"version":3,"mode":"position","session":"camera","sequence":seq,"state_time":seq,"sent_at":Time.get_unix_time_from_system(),"left":{"position":[0.2,0.6],"age_ms":80,"eligible":true,"continuity":"wrist/1"}}
func _initialize()->void: call_deferred("exercise")
func exercise()->void:
	var game=load("res://game/BeepSaber_Game.tscn").instantiate();root.add_child(game)
	await create_timer(3.0).timeout
	var bridge=game.get_node("SwitchAdapter")
	check(bridge.recenter_direction == "forward","Mac camera mode also defaults to Forward")
	bridge.recenter_direction = "up" # Existing independent-IMU fixtures use an upright neutral.
	bridge.camera_input=CameraInput.new();bridge.camera_motion=CameraMotion.new();bridge.camera_visual_mode=false
	var now:=Time.get_ticks_msec()
	check(bridge.camera_input.ingest(JSON.parse_string(JSON.stringify(position(1))),now),"position-only protocol needs no direction")
	bridge._camera_physics(1.0/60)
	check(not game.left_controller.get_meta("switch_pose_valid",true),"position alone cannot enable cuts")
	check(not game.left_saber.visible,"no visual orientation fallback")
	check(bridge.camera_motion.ingest(JSON.parse_string(JSON.stringify(sensor(1,Quaternion.IDENTITY))),now),"accept six-axis orientation")
	bridge._camera_physics(1.0/60);bridge._camera_physics(1.0/60)
	check(game.left_controller.get_meta("switch_pose_valid",false),"fresh position plus fresh IMU enables cuts")
	check(ScoreGuard.travel_distance_factor(game.left_controller) == 0.0,"monocular positions are not scored as measured 3D arm travel")
	var original:Vector3=game.left_controller.position
	check(bridge.camera_motion.ingest(sensor(2,Quaternion(Vector3.FORWARD,PI/2)),now),"new IMU without new camera frame")
	bridge._camera_physics(1.0/60)
	var blade:Vector3=game.left_controller.transform.basis*game.left_saber.transform.basis.y.normalized()
	check(blade.dot(Vector3.RIGHT)>0.99,"IMU changes blade direction independently")
	check(game.left_controller.position.is_equal_approx(original),"orientation never shifts camera hand position")
	check(bridge.camera_motion.request_recenter("left","up",now).completed==["left"],"immediate single-hand recenter")
	bridge._camera_physics(1.0/60)
	check(not game.left_controller.get_meta("switch_pose_valid",true),"recenter clears sweep history")
	check(bridge.camera_motion.ingest(sensor(3,Quaternion.IDENTITY,"right"),now),"independent right controller")
	check(bridge.camera_motion.sample("right",now)!=null,"right live")
	var disconnect=sensor(4,Quaternion.IDENTITY);disconnect.valid=false
	check(bridge.camera_motion.ingest(disconnect,now),"accept left disconnect")
	bridge._camera_physics(1.0/60)
	check(not game.left_saber.visible and not game.left_controller.get_meta("switch_pose_valid",true),"disconnect revokes visible pose and hits")
	check(bridge.camera_motion.sample("right",now)!=null,"left disconnect does not affect right")
	var bad=sensor(5,Quaternion.IDENTITY);bad.quaternion=[0,0,0,0]
	check(not bridge.camera_motion.ingest(bad,now),"reject invalid quaternion")
	check(not bridge.camera_motion.ingest(sensor(5,Quaternion.IDENTITY),now,Time.get_unix_time_from_system()+1),"reject queued old IMU packet")
	check(bridge.camera_motion.sample("right",now+251)==null,"stale orientation fails closed")
	var dirty=position(2);dirty.left.direction=[0,1]
	check(bridge.camera_input.ingest(dirty,now) and bridge.camera_input.point("left",now)==null,"position mode ignores a malformed visual-direction point without rejecting independent data")
	var tilt=CameraMotion.new()
	var zero=sensor(1,Quaternion.IDENTITY);zero.acceleration=[0,0,0]
	check(tilt.ingest(zero,now),"accept orientation without observable gravity")
	tilt.orientation("left","auto",Vector3.UP,now)
	check(tilt.pending_tilt.get("left",false),"unobservable tilt requests one fresh correction")
	var fresh=sensor(2,Quaternion.IDENTITY);fresh.acceleration=[0,0,-9.81]
	check(tilt.ingest(fresh,now),"fresh signed gravity observation")
	var tilted:Basis=tilt.orientation("left","auto",Vector3.UP,now)
	check((tilted*Vector3.UP).dot(Vector3.BACK)>0.99 and not tilt.pending_tilt.get("left",false),"next valid gravity completes tilt without a stillness gate")
	tilt.request_recenter("left","up",now)
	var trim:=Vector3(0.0001,-1,0).normalized()
	var aligned:Basis=tilt.orientation("left","up",trim,now)
	check((aligned*trim).is_equal_approx(Vector3.UP),"retain trim near opposite blade axis")
	var map_type=load("res://game/Map.gd")
	map_type.current_info=map_type.load_map_info("res://songs/first_light/")
	game.song_player.stream=AudioStreamWAV.new()
	game.gamestate=game.gamestate_playing
	bridge.camera_valid={"left":true,"right":true}
	bridge.control_mode="dynamic";bridge._update_automatic_control_mode(true)
	check(bridge.control_mode == "camera" and not bridge.camera_valid.left and not bridge.camera_valid.right,"camera activation clears sweep history")
	# Camera positions are optional updates. Exercise a completely empty camera stream.
	bridge.camera_input=CameraInput.new();bridge.camera_motion=CameraMotion.new()
	bridge.camera_valid={"left":false,"right":false};bridge.camera_position_live={"left":false,"right":false}
	now=Time.get_ticks_msec()
	var initial_position:Vector3=game.left_controller.position
	check(bridge.camera_motion.ingest(sensor(1,Quaternion.IDENTITY),now),"IMU starts with no camera packets")
	bridge._camera_physics(1.0/60);bridge._camera_physics(1.0/60)
	check(game.left_saber.visible and game.left_controller.get_meta("switch_pose_valid",false),"camera absent does not disable controller or cuts")
	check(game.left_controller.position.is_equal_approx(initial_position),"before first detection keep existing handle position")
	check(bridge.camera_input.ingest(position(1),now),"optional camera position arrives")
	bridge._camera_physics(1.0/60)
	check(not game.left_controller.get_meta("switch_pose_valid",true),"first camera offset seeds a new sweep instead of a teleport cut")
	bridge._camera_physics(1.0/60)
	var held:Vector3=game.left_controller.position
	var missing=position(2);missing.left=null
	check(bridge.camera_input.ingest(missing,now),"camera reports missing wrist")
	check(bridge.camera_motion.ingest(sensor(2,Quaternion(Vector3.FORWARD,PI/2)),now),"IMU updates during missing wrist")
	bridge._camera_physics(1.0/60)
	blade=game.left_controller.transform.basis*game.left_saber.transform.basis.y.normalized()
	check(blade.dot(Vector3.RIGHT)>0.99 and game.left_saber.visible,"missing wrist keeps responsive IMU orientation")
	check(game.left_controller.get_meta("switch_pose_valid",false),"missing wrist does not revoke normal cuts")
	check(game.left_controller.position.is_equal_approx(held),"missing wrist retains last accepted position")
	bridge.camera_input.last_received=now-351
	bridge._camera_physics(1.0/60)
	check(game.left_controller.get_meta("switch_pose_valid",false),"camera UDP timeout does not stop IMU control")
	var weak=position(3);weak.left.eligible=false;weak.left.position=[0.7,0.2]
	check(bridge.camera_input.ingest(weak,now),"weak position received")
	bridge._camera_physics(1.0/60)
	check(not game.left_controller.position.is_equal_approx(held),"position updates do not depend on the legacy cut-eligibility flag")
	bridge._camera_physics(1.0/60)
	check(game.left_controller.get_meta("switch_pose_valid",false),"position recovery keeps ordinary IMU cuts after reseeding")
	var reacquired=position(4);reacquired.left.position=[0.75,0.2];reacquired.left.continuity="wrist/2"
	check(bridge.camera_input.ingest(reacquired,now),"camera reacquires at a different position")
	bridge._camera_physics(1.0/60)
	check(not game.left_controller.position.is_equal_approx(held) and not game.left_controller.get_meta("switch_pose_valid",true),"reacquisition applies position and clears only the discontinuous sweep")
	bridge._camera_physics(1.0/60)
	check(game.left_controller.get_meta("switch_pose_valid",false),"normal cuts resume after reseeding")
	bridge.camera_motion.hands.left.received=now-101
	bridge._camera_physics(1.0/60)
	check(not game.left_saber.visible and not game.left_controller.get_meta("switch_pose_valid",true),"IMU timeout still disables invalid orientation")
	# Pause Y uses the same mode cycle on the independent Mac IMU path.
	game._startup_loading.finished = true
	game.gamestate = game.gamestate_paused; bridge.previous_state = game.gamestate
	now = Time.get_ticks_msec()
	bridge.camera_motion = CameraMotion.new()
	bridge.camera_motion.ingest(sensor(1,Quaternion.IDENTITY),now)
	bridge.camera_motion.ingest(sensor(2,Quaternion.IDENTITY,"right"),now)
	bridge._camera_physics(1.0/60)
	var before_y: Vector3 = game.left_controller.position
	var origin_before_y: Vector2 = bridge.position_origin
	for mode in ["auto","down","forward","diagonal","up"]:
		var event := InputEventJoypadButton.new(); event.button_index = JOY_BUTTON_X; event.pressed = true
		bridge._input(event); event.pressed = false; bridge._input(event)
		bridge._camera_physics(1.0/60)
		check(bridge.recenter_direction == mode and game.left_controller.position.is_equal_approx(before_y) and bridge.position_origin == origin_before_y,"Mac pause Y changes angle without moving the grip or X reference: "+mode)
		for saber in [game.left_saber,game.right_saber]:
			var expected: Vector3 = {"forward":Vector3.FORWARD,"down":Vector3.DOWN,"auto":Vector3.UP,"up":Vector3.UP}.get(mode,saber.basis.y.normalized())
			check(saber.global_basis.y.normalized().is_equal_approx(expected),"Mac Y applies the new neutral to both blades immediately: "+mode)
	# X must translate held desktop grips too; camera absence never blocks IMU.
	var final_point := position(5)
	final_point.version=4; final_point.game_space={"epoch":1,"revision":1}
	final_point.left.position=[-0.3,0.865]; final_point.head={"position":[0.2,0.1],"age_ms":0}
	now=Time.get_ticks_msec()
	bridge.camera_input.ingest(final_point,now)
	bridge.camera_motion.ingest(sensor(3,Quaternion.IDENTITY),now)
	bridge._camera_physics(1.0/60); bridge._camera_physics(1.0/60)
	var held_basis: Basis=game.left_controller.basis
	var missing_final := final_point.duplicate(true)
	missing_final.sequence=6; missing_final.state_time=6; missing_final.left=null
	bridge.camera_input.ingest(missing_final,now); bridge._camera_physics(1.0/60)
	game.xr_origin.position.z=0.4
	bridge._center_game_position(); bridge._camera_physics(1.0/60)
	check(game.left_controller.position.distance_to(Vector3(-0.5,0.765,0.05))<0.00001,"desktop X translates a held missing hand by the same head reference")
	check(is_zero_approx(game.xr_origin.position.z) and game.get_node("XROrigin3D/XRCamera3D").position.distance_to(Vector3(0,1.45,1))<0.00001,"desktop X restores the shared camera and player depth")
	missing_final.sequence=7; missing_final.state_time=7; missing_final.head=null
	bridge.camera_input.ingest(missing_final,now); bridge._center_game_position()
	missing_final.sequence=8; missing_final.state_time=8; missing_final.head={"position":[0.4,0.2],"age_ms":0}
	bridge.camera_input.ingest(missing_final,now); bridge._camera_physics(1.0/60); bridge._camera_physics(1.0/60)
	check(not bridge.position_center_pending and game.left_controller.position.distance_to(Vector3(-0.7,0.665,0.05))<0.00001,"the next head resolves pending desktop X without leaving the held hand behind")
	check(game.left_controller.basis.is_equal_approx(held_basis) and game.left_controller.get_meta("switch_pose_valid",false),"held-hand recenter preserves the live IMU pose and restores ordinary cuts")
	bridge.set_physics_process(false)
	bridge.camera_motion.references["left"]=Basis.IDENTITY
	bridge.camera_motion.hands["left"]={"valid":true,"received":Time.get_ticks_msec()-200,"transit":0,"age_ms":0}
	bridge._process(0.016)
	check(not bridge.camera_motion.references.has("left"),"frame status sampling still expires an old IMU reference without a tracking banner")
	print("CAMERA_FUSION_RESULT ",JSON.stringify({"checks":checks,"failures":failures}))
	game.queue_free();quit(0 if failures.is_empty() else 1)
