extends SceneTree
const Compensation = preload("res://switch_adapter/bounded_shoulder_compensation.gd")
const Arm = preload("res://switch_adapter/virtual_arm_model.gd")
class FixtureMotion:
	extends Node
	var poses := {"left":Basis.IDENTITY,"right":Basis.IDENTITY}
	var revisions := {"left":1,"right":1}
	var available := {"left":true,"right":true}
	func get_pose(side: String) -> Basis: return poses[side]
	func side_status(side: String) -> Dictionary: return {"ready":available[side],"revision":revisions[side],"status":"TEST"}
	func request_recenter(side: String = "") -> Dictionary:
		for s: String in ["left","right"] if side == "" else [side]: poses[s]=Basis.IDENTITY; revisions[s]+=1
		return {"completed":["left","right"] if side=="" else [side]}
	func stop_rumble(_side: String="") -> void: pass
	func set_haptics_paused(_value: bool) -> void: pass
	func set_motion_paused(value: bool) -> void:
		for side: String in ["left","right"]: available[side]=not value; revisions[side]+=1
	func request_rumble(_side: String,_intensity: float,_duration: float) -> bool: return false
	func is_rumbling(_side: String) -> bool: return false
	func take_performance_status() -> Dictionary: return {}
class FixtureReceiver:
	extends RefCounted
	var phase := "waiting"
	var frames: Array[Dictionary] = []
	var sequence := 0
	func status() -> Dictionary: return {"state":phase,"error":""}
	func take_latest() -> Dictionary:
		return {} if frames.is_empty() else {"frame":frames.pop_front(),"received":Time.get_ticks_msec(),"transit_ms":0}
	func offer_left(x: float) -> void:
		sequence += 1
		frames.append({"version":3,"mode":"position","session":"camera-fixture","sequence":sequence,
			"state_time":sequence,"sent_at":Time.get_ticks_usec()/1000000.0,
			"left":{"position":[x,0.55],"age_ms":0,"eligible":true,"continuity":"left"}})
	func stop() -> void: phase = "stopped"
class OrderProbe:
	extends Node
	var bridge: Node
	var saber: Node3D
	var samples: Array=[]
	func _physics_process(_dt: float) -> void:
		samples.append({"frame":Engine.get_physics_frames(),"priority":process_physics_priority,"grip":saber.get_parent().position,"tip":saber.saber_end,"actual_tip":saber.saber_visual.tip.global_position})
var game
var bridge
var motion:=FixtureMotion.new()
var score
var failures: Array[String]=[]
var checks:=0
var collision_signals:=0
var slot_results:=[]
var sweep_half:=1.0 if "--wide" in OS.get_cmdline_user_args() else .20
var dynamic: bool = "--dynamic" in OS.get_cmdline_user_args()
var slot_mode: String="fixed" if "--fixed" in OS.get_cmdline_user_args() else "shoulder"
func check(ok: bool,label: String) -> void:
	checks+=1
	if not ok: failures.append(label); push_error("CHECK_FAIL "+label)
func _initialize() -> void:
	Engine.max_fps=120
	call_deferred("run")
func frames(n: int) -> void:
	for i in n: await physics_frame; await process_frame
func make_cube(col: int,row: int,hand: int):
	var pool=root.get_node("GlobalReferences").cube_pool
	var cube=pool.acquire()
	if cube.get_parent(): cube.get_parent().remove_child(cube)
	game.track.add_child(cube)
	cube.spawn(load("res://game/BeatmapInfo/ColorNoteInfo.gd").new(0,col,row,hand,8,0),0)
	cube.speed=0
	cube.set_physics_process(false) # Static collision fixture; song-clock motion is tested separately.
	cube.get_node("AnimationPlayer").stop()
	cube.scale=Vector3.ONE
	cube.set_collision_disabled(false)
	return cube
func clear_cube(cube) -> void:
	if is_instance_valid(cube): cube.clear_from_track()
func find_pose(side: String,target: Vector3) -> Basis:
	var best:=INF
	var answer:=Basis.IDENTITY
	for polar in range(0,181,4):
		for azimuth in range(0,360,4):
			var p:=deg_to_rad(polar);var a:=deg_to_rad(azimuth)
			var axis:=Vector3(sin(p)*cos(a),cos(p),sin(p)*sin(a))
			var offset:=Basis.from_euler(Vector3(deg_to_rad(-48.297),0,0))
			var basis:=Basis(Quaternion(Vector3.UP,axis))*offset.inverse()
			var pose: Dictionary=Arm.new().sample(side,basis,0,true,.016,slot_mode)
			var assist: Dictionary=Compensation.new().sample(side,basis,0,true,.016,dynamic)
			var start: Vector3=pose.transform.origin+assist.offset+basis*Vector3(0,0,.023)
			var distance:=Geometry3D.get_closest_point_to_segment(target,start,start+axis*1.255).distance_to(target)
			if distance<best: best=distance;answer=basis
	return answer
func run() -> void:
	score=root.get_node("Scoreboard")
	game=load("res://game/BeepSaber_Game.tscn").instantiate()
	root.add_child(game)
	await frames(60)
	bridge=game.get_node("SwitchAdapter")
	# These collision targets invert the original -48.297-degree blade trim.
	# Keep that explicit legacy direction; Auto sensor/scene coverage is separate.
	bridge.recenter_direction="diagonal"
	bridge.control_mode="dynamic" if dynamic else "shoulder"
	var old=bridge.motion
	bridge.motion=motion
	bridge.add_child(motion)
	old.queue_free()
	await game.start_map(game.menu._all_songs[0],game.menu._all_songs[0].difficulty_beatmaps[0])
	await frames(1)
	game.set_physics_process(false)
	game.set_process(false)
	game.song_player.stop()
	bridge.set_process(false)
	for child in game.track.get_children():
		if child.has_method("clear_from_track"): child.clear_from_track()
	score.paused=false
	for saber in [game.left_saber,game.right_saber]:
		saber._show()
		saber._swing_cast.area_collided.connect(func(_area):collision_signals+=1)
	await frames(60)
	check(bridge.process_physics_priority==-90,"bridge has early physics priority")
	check(game.left_saber.process_physics_priority==0 and game.left_saber._swing_cast.process_physics_priority==0,"saber and sweep follow bridge priority")
	var before:=OrderProbe.new();before.bridge=bridge;before.saber=game.left_saber;before.process_physics_priority=-91;root.add_child(before)
	var after:=OrderProbe.new();after.bridge=bridge;after.saber=game.left_saber;after.process_physics_priority=1;root.add_child(after)
	motion.poses.left=Basis(Vector3.FORWARD,.25)
	await frames(1)
	check(after.samples[-1].tip.distance_to(after.samples[-1].actual_tip)<.00001,"actual callback updates saber tip after bridge")
	check(before.samples[-1].grip.distance_to(after.samples[-1].grip)>.01,"actual callback bridge moves grip between probes")
	before.queue_free();after.queue_free()
	bridge.virtual_arm_mode=slot_mode
	for side: String in ["left","right"]:
		var hand:=0 if side=="left" else 1
		motion.available["right" if side=="left" else "left"]=false
		for row in 3:
			for col in 4:
				var target:=Vector3(-.9+.6*col,.8+.6*row,load("res://switch_adapter/song_timing.gd").HIT_Z)
				var aim:=find_pose(side,target)
				motion.poses[side]=Basis(Vector3.FORWARD,-sweep_half)*aim
				motion.revisions[side]+=1
				await frames(5)
				var cube=make_cube(col,row,hand)
				await frames(3)
				score.restart()
				var signals_before:=collision_signals
				var debug=[]
				for step in range(25):
					motion.poses[side]=Basis(Vector3.FORWARD,-sweep_half+float(step)*sweep_half/12.0)*aim
					await frames(1)
					var saber=game.left_saber if hand==0 else game.right_saber
					debug.append({"near":Geometry3D.get_closest_point_to_segment(cube.global_position,saber.global_position,saber.saber_visual.tip.global_position).distance_to(cube.global_position),"enabled":saber._swing_cast.enabled,"collider_disabled":cube.collision_big.disabled,"cube":cube.global_position,"tip":saber.saber_visual.tip.global_position,"start":saber.global_position})
					if not cube.mi.visible: break
				var hit: bool=not cube.mi.visible
				if not hit: print("FAILED_SLOT_DEBUG ",side,col,row,JSON.stringify(debug))
				check(hit,"actual collision "+side+" slot "+str(col)+","+str(row))
				check(score.points<=150,"single hit base score never above 150")
				check(collision_signals>signals_before,"actual sweep emitted collision")
				slot_results.append({"side":side,"column":col,"row":row,"hit":hit,"points":score.points,"collision_signals":collision_signals-signals_before})
				clear_cube(cube)
				await frames(2)
		motion.available.left=true;motion.available.right=true
	if "--slots-only" in OS.get_cmdline_user_args():
		print("SLOT_ONLY_RESULT "+JSON.stringify({"slots":slot_results,"failures":failures}))
		bridge.request_exit()
		return
	# A stationary overlapping real cube must survive all reset/discontinuity paths.
	motion.available.right=false
	for event: String in ["first_enable","left_recenter","right_recenter","pause_resume","mode_change","control_mode_change","playing_y_change","elbow_change","disconnect_reconnect"]:
		motion.available.left=true
		motion.poses.left=Basis(Vector3.FORWARD,.5)
		motion.revisions.left+=1
		bridge.virtual_arm_mode="shoulder";bridge.virtual_elbow_compensation=true
		await frames(5)
		var cube=make_cube(1,1,0)
		cube.position=Vector3(-.3,1.05,.073)+Basis.from_euler(Vector3(deg_to_rad(-48.297),0,0))*Vector3(0,.65,0)
		score.restart()
		match event:
			"first_enable": bridge.virtual_arm.reset("left");motion.poses.left=Basis.IDENTITY
			"left_recenter": motion.request_recenter("left")
			"right_recenter": motion.poses.left=Basis.IDENTITY;motion.revisions.left+=1;motion.request_recenter("right")
			"pause_resume":
				game.gamestate=game.gamestate_paused;score.paused=true
				await frames(2)
				game.gamestate=game.gamestate_playing;score.paused=false
			"mode_change": bridge.virtual_arm_mode="fixed";motion.poses.left=Basis.IDENTITY
			"control_mode_change":
				game.gamestate=game.gamestate_paused;score.paused=true
				await frames(2)
				var old_receiver=bridge.saber_cam_receiver
				var source:=FixtureReceiver.new();bridge.saber_cam_receiver=source
				source.phase="connected";bridge._physics_process(1.0/60.0)
				check(bridge.control_mode=="camera" and not game.left_controller.get_meta("switch_pose_valid"),"camera connection changes positioning and clears the old sweep")
				source.phase="waiting";bridge._physics_process(1.0/60.0)
				check(bridge.control_mode=="dynamic" and not game.left_controller.get_meta("switch_pose_valid"),"camera disconnect restores Dynamic and clears the old sweep")
				bridge.saber_cam_receiver=old_receiver
				game.gamestate=game.gamestate_playing;score.paused=false
			"playing_y_change":
				game.gamestate=game.gamestate_playing;score.paused=false
				var old_mode: String=bridge.control_mode
				var old_pose: Basis=motion.poses.left
				var button:=InputEventJoypadButton.new();button.button_index=JOY_BUTTON_X;button.pressed=true
				Input.parse_input_event(button);Input.flush_buffered_events()
				check(bridge.control_mode==old_mode,"Y does not change automatic mode while song is active")
				check(motion.poses.left==old_pose,"Y preserves the user's neutral orientation")
				check(game.left_controller.get_meta("switch_pose_valid"),"Y does not interrupt a valid controller")
				var released:=InputEventJoypadButton.new();released.button_index=JOY_BUTTON_X;released.pressed=false;Input.parse_input_event(released);Input.flush_buffered_events()
			"elbow_change": bridge.virtual_elbow_compensation=false;motion.poses.left=Basis.IDENTITY
			"disconnect_reconnect":
				motion.available.left=false
				await frames(3)
				motion.available.left=true;motion.poses.left=Basis.IDENTITY
		await frames(7)
		check(cube.mi.visible and score.points==0,event+" no stationary false hit")
		for step in range(1,9):
			motion.poses.left=Basis(Vector3.FORWARD,float(step)*.04)
			await frames(1)
			if not cube.mi.visible: break
		check(not cube.mi.visible,event+" later genuine movement can hit")
		clear_cube(cube)
		await frames(2)
		# Keep orientation constant while a real original cube traverses the blade.
		var moving_cube=make_cube(1,1,0)
		var crossing: Vector3=game.left_saber.global_position+game.left_saber.global_basis.y*.8
		score.restart()
		for tick in 120:
			moving_cube.position=crossing+Vector3(0,0,-1.0+float(tick)/60.0)
			await frames(1)
		check(moving_cube.mi.visible and score.points==0,event+" 120 stationary frames with moving cube never cut")
		clear_cube(moving_cube)
		await frames(2)
	# Specifically expose an exponential elbow tail with unchanged or tiny noisy input.
	for jitter: float in [0.0,0.000001,0.0005]:
		bridge.virtual_arm_mode="shoulder";bridge.virtual_elbow_compensation=true
		bridge.control_mode="dynamic" if dynamic else "shoulder"
		motion.poses.left=Basis.IDENTITY;motion.revisions.left+=1
		await frames(5)
		motion.poses.left=Basis(Vector3.RIGHT,1.0)
		await frames(1)
		var tail_cube=make_cube(1,1,0)
		tail_cube.position=game.left_saber.global_position+game.left_saber.global_basis.y*.8
		score.restart()
		for tick in 120:
			motion.poses.left=Basis(Vector3.RIGHT,1.0+jitter*(1 if tick%2==0 else -1))
			await frames(1)
		check(tail_cube.mi.visible and score.points==0,"elbow tail/jitter alone never cuts "+str(jitter))
		clear_cube(tail_cube)
	# Pure controller-axis roll still rotates the angled original blade and may cut.
	motion.poses.left=Basis.IDENTITY;motion.revisions.left+=1
	await frames(5)
	var roll_cube=make_cube(1,1,0)
	roll_cube.position=game.left_saber.global_position+game.left_saber.global_basis.y*.8
	score.restart()
	await frames(3)
	for tick in range(1,9):
		motion.poses.left=Basis(Vector3.UP,.04*float(tick))
		await frames(1)
		if not roll_cube.mi.visible: break
	check(not roll_cube.mi.visible,"pure roll still permits actual original blade collision")
	clear_cube(roll_cube)
	# A real cube can also be cut by camera-only wrist translation with a still IMU.
	var source:=FixtureReceiver.new();source.phase="connected";bridge.saber_cam_receiver=source
	motion.poses.left=Basis.IDENTITY;motion.revisions.left+=1
	source.offer_left(0.75);await frames(6)
	var camera_cube=make_cube(1,1,0)
	camera_cube.position=game.left_saber.global_position+game.left_saber.global_basis.y*.8+Vector3(0.55,0,0)
	score.restart();await frames(2)
	for step in range(1,21):
		source.offer_left(0.75-float(step)*0.025)
		await frames(1)
		if not camera_cube.mi.visible: break
	check(not camera_cube.mi.visible and score.points>0,"camera wrist translation with a still IMU cuts an original cube")
	check(game.left_controller.get_meta("switch_virtual_arm",false),"camera proxy remains excluded from measured arm-travel scoring")
	clear_cube(camera_cube)
	# In camera mode, the player's forward translation may also carry a still blade through a cube.
	source.offer_left(0.5);await frames(6)
	var depth_cube=make_cube(1,1,0)
	depth_cube.position=game.left_saber.global_position+game.left_saber.global_basis.y*.8+Vector3(0,0,-1.1)
	score.restart();await frames(3)
	var still_hand: Vector3=game.left_controller.position
	Input.action_press("switch_move_forward")
	for tick in 90:
		source.offer_left(0.5)
		await frames(1)
		if not depth_cube.mi.visible: break
	Input.action_release("switch_move_forward")
	check(not depth_cube.mi.visible and score.points>0 and game.left_controller.position.is_equal_approx(still_hand) and motion.poses.left==Basis.IDENTITY,"connected D-pad translation can carry a stationary blade through a cube")
	check(load("res://switch_adapter/virtual_arm_score_guard.gd").travel_distance_factor(game.left_controller)==0.0,"D-pad translation is not counted as measured arm travel")
	clear_cube(depth_cube)
	bridge._center_game_position()
	source.phase="waiting";await frames(3);bridge.saber_cam_receiver=null
	# Explicit score boundary check through the unchanged original cube cut path.
	var score_cube=make_cube(1,1,0)
	score.restart()
	game.left_controller.movement_aabb=AABB(Vector3.ZERO,Vector3.ONE*100.0)
	score_cube.cut(0,Vector3.DOWN,Plane(Vector3.RIGHT,score_cube.position.x),game.left_controller)
	check(score.points==150,"synthetic 100 m movement AABB cannot raise perfect base cut above 150")
	clear_cube(score_cube)
	# Exercise the real scoring events and preserve the upstream floating feedback.
	var awards: Array[String]=[]
	score.points_awarded.connect(func(_position: Vector3, amount: String) -> void: awards.append(amount))
	bridge.feedback_until_msec=0; bridge.feedback.hide(); bridge.flash.color.a=0.0
	var points_before: int=score.points
	var off_direction_cube=make_cube(1,1,0)
	off_direction_cube.is_dot=false; off_direction_cube.rotation=Vector3.ZERO
	off_direction_cube.cut(0,Vector3.UP,Plane(Vector3.RIGHT,off_direction_cube.position.x),game.left_controller)
	var point_label_index: int=posmod(game.points_label_driver.current_point_label-1,4)
	check(score.points>points_before and not awards.is_empty() and awards.back()!="x" and game.points_label_driver.points_label[point_label_index].text_mesh.text==awards.back(),"correct cut keeps the original floating score")
	check(bridge.feedback_until_msec==0 and not bridge.feedback.visible and bridge.flash.color.a==0.0,"correct cut adds no banner or full-screen flash")
	clear_cube(off_direction_cube)
	var wrong_notes_before: float=score.wrong_notes
	var awards_before: int=awards.size()
	var missed_cube=make_cube(1,1,0)
	missed_cube.on_miss()
	check(is_equal_approx(score.wrong_notes,wrong_notes_before+1.0) and awards.size()==awards_before and bridge.feedback_until_msec==0 and bridge.flash.color.a==0.0,"miss keeps original scoring without an extra banner or flash")
	clear_cube(missed_cube)
	var wrong_cube=make_cube(1,1,0)
	wrong_cube.cut(1,Vector3.DOWN,Plane(Vector3.RIGHT,wrong_cube.position.x),game.right_controller)
	point_label_index=posmod(game.points_label_driver.current_point_label-1,4)
	check(awards.size()==awards_before+1 and awards.back()=="x" and game.points_label_driver.points_label[point_label_index].text_mesh.text=="x" and bridge.feedback_until_msec==0,"wrong color keeps the original floating x without a new banner")
	clear_cube(wrong_cube)
	var bomb=load("res://game/Bomb/Bomb.tscn").instantiate()
	game.track.add_child(bomb)
	bomb.cut(0,Vector3.DOWN,Plane(Vector3.RIGHT,0),game.left_controller)
	check(awards.size()==awards_before+2 and awards.back()=="x" and bridge.feedback_until_msec==0,"bomb keeps the original x without a new banner")
	var wall_area=Area3D.new(); game.track.add_child(wall_area); wall_area.add_to_group("wall")
	game._on_PlayerHead_area_entered(wall_area)
	check(game._in_wall and is_equal_approx(game.song_player.volume_db,-15.0) and bridge.feedback_until_msec==0,"wall keeps its original collision response without a new banner")
	game._on_PlayerHead_area_exited(wall_area); wall_area.queue_free()
	var result={"sweep_half_radians":sweep_half,"slot_mode":slot_mode,"dynamic_shoulder":dynamic,"checks":checks,"failures":failures,"slots":slot_results,"collision_signals":collision_signals,"fixture_scope":"real original scene, physics rays and cube scoring; synthetic orientation/revision source", "hardware_verified":false}
	print("ARM_INTEGRATION_RESULT "+JSON.stringify(result))
	FileAccess.open("user://arm-integration035.json",FileAccess.WRITE).store_string(JSON.stringify(result,"  "))
	bridge.request_exit()
