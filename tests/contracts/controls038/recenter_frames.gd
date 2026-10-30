extends SceneTree
const Mapper = preload("res://orientation_mapper.gd")
const Tracker = preload("res://switch_adapter/gyro_pose_tracker.gd")
class FixtureMotion extends "res://switch_adapter/game_motion_input.gd":
	var poses := {"left":Basis.IDENTITY,"right":Basis.IDENTITY}
	var rev := {"left":1,"right":1}
	func _ready() -> void: set_process(false);set_physics_process(false)
	func get_pose(side: String) -> Basis: return poses[side]
	func side_status(side: String) -> Dictionary: return {"ready":true,"revision":rev[side]}
	func get_acceleration_sample(_side: String) -> Dictionary: return {"valid":false}
	func request_recenter(side: String = "") -> Dictionary:
		var done: Array = []
		for hand in ["left","right"]:
			if side.is_empty() or hand==side: poses[hand]=Basis.IDENTITY;rev[hand]+=1;done.append(hand)
		return {"started":done,"completed":done,"blocked":{}}
var checks := 0
var failures: Array[String] = []
var max_direction_error := 0.0
var max_gyro_error := 0.0
var witness := {}
func check(ok: bool,label: String) -> void:
	checks+=1
	if not ok:failures.append(label);push_error(label)
func frame(mode: String) -> Basis:
	return Basis(Vector3.RIGHT,-PI/2.0 if mode=="forward" else (PI if mode=="down" else 0.0))
func target(mode: String,saber) -> Vector3:
	return {"up":Vector3.UP,"forward":Vector3.FORWARD,"down":Vector3.DOWN}.get(mode,saber.basis.y.normalized())
func basis_error(a: Basis,b: Basis) -> float:
	return maxf((a.x-b.x).length(),maxf((a.y-b.y).length(),(a.z-b.z).length()))
func reset_helpers(bridge) -> void:
	bridge.virtual_arm.reset();bridge.shoulder_compensation.reset();bridge.accel_height_assist.reset()
	bridge.rotation_history.clear();bridge.ready_frames={"left":0,"right":0};bridge.revisions={"left":-1,"right":-1}
func _initialize() -> void: call_deferred("run")
func run() -> void:
	var game=load("res://game/BeepSaber_Game.tscn").instantiate();root.add_child(game)
	while not game._startup_intro.finished:await process_frame
	var bridge=game.get_node("SwitchAdapter")
	bridge.set_process(false);bridge.set_physics_process(false)
	var points: float=root.get_node("Scoreboard").points
	var axes: Array[Vector3]=[Vector3.RIGHT,Vector3.UP,Vector3.BACK,Vector3(1,2,-3).normalized()]
	# Independent world-space strokes: expected output is W * neutral, while
	# sensor-local input is constructed by expressing W in the held grip frame.
	for mode in ["diagonal","up","forward","down"]:
		bridge.recenter_direction=mode
		var p:=frame(mode)
		for saber in [game.left_saber,game.right_saber]:
			var original: Basis=saber.basis
			for trim in [Vector3.ZERO,Vector3(8,-12,17),Vector3(-18,23,-31),Vector3(-131.7,0,0),Vector3(180,-180,180)]:
				saber.rotation_degrees=saber.offset_rot+trim
				var neutral: Basis=bridge._recentered_orientation(Basis.IDENTITY,saber)
				check((neutral*saber.basis.y).normalized().distance_to(target(mode,saber))<0.00001,"neutral direction with hand/trim "+mode)
				for axis in axes:
					for angle in [-0.7,-0.1,0.1,0.7]:
						var w:=Basis(axis,angle)*Basis(Vector3(2,-1,1).normalized(),angle*0.3)
						var mapped: Basis=bridge._recentered_orientation(p.transposed()*w*p,saber)
						var error:=basis_error(mapped,w*neutral)
						max_direction_error=maxf(max_direction_error,error)
						check(error<0.00002 and Mapper.is_valid_basis(mapped),"full noncommuting rotation, no lost axis: "+mode)
				saber.basis=original
			# Twist around the held long axis must not become lateral blade travel.
			var twist: Basis=bridge._recentered_orientation(Basis(Vector3.UP,0.6),saber)
			if mode!="diagonal":check((twist*saber.basis.y).normalized().distance_to(target(mode,saber))<0.00001,"twist remains twist "+mode)
		# Exercise every proper signed profile and both native matrix conventions.
		for transform in Mapper._proper_signed_permutations():
			for transpose in [false,true]:
				var solution: Dictionary={"ok":true,"status":"FIT_READY","transpose":transpose,"transform":transform}
				var n:=Basis(Vector3(1,2,3).normalized(),0.83)
				for axis in axes:
					var w:=Basis(axis,0.4)
					var raw: Basis=n*transform.transposed()*p.transposed()*w*p*transform
					var raw_neutral: Basis=n.transposed() if transpose else n
					if transpose: raw=raw.transposed()
					var local: Basis=Mapper.map_pose(raw,raw_neutral,solution)
					var result: Basis=bridge._recentered_orientation(local,game.left_saber)
					var zero: Basis=bridge._recentered_orientation(Basis.IDENTITY,game.left_saber)
					check(basis_error(result,w*zero)<0.00002,"raw sensor/profile frame survives mode "+mode)
	# Exact witnesses for the two reported failures, including both hands.
	for mode in ["forward","down"]:
		bridge.recenter_direction=mode;var p:=frame(mode)
		var w:=Basis(Vector3.DOWN if mode=="forward" else Vector3.BACK,0.25)
		for side in ["left","right"]:
			var saber=game.left_saber if side=="left" else game.right_saber
			var observed: Vector3=(bridge._recentered_orientation(p.transposed()*w*p,saber)*saber.basis.y).normalized()
			witness[mode+"_"+side]={"expected_right":(w*target(mode,saber)).x,"observed_right":observed.x}
			check(observed.x>0.24,"horizontal stroke has correct sign and gain "+mode+side)
		# Production gyro integration from arbitrary raw neutral, no Euler angles.
		for transpose in [false,true]:
			var transform:=Basis(Vector3.UP,PI/2.0)
			var n:=Basis(Vector3(1,2,3).normalized(),0.83)
			var raw_neutral: Basis=n.transposed() if transpose else n
			var solution: Dictionary={"ok":true,"status":"FIT_READY","transpose":transpose,"transform":transform}
			for axis in axes:
				var tracker:=Tracker.new()
				var body_axis: Vector3=transform.transposed()*p.transposed()*axis
				var native_axis: Vector3=body_axis if transpose else -(n*body_axis)
				for side in ["left","right"]:
					tracker.sample(side,Basis.IDENTITY,raw_neutral,solution,1,true,{"direction":raw_neutral,"sampling_number":1,"age_ms":0,"angle_native":Vector3.ZERO,"gyro_native":Vector3.ZERO},0,true)
				for i in range(1,401):
					var radians:=0.35*sin(float(i)*TAU/40.0)
					for side in ["left","right"]:
						var sensor: Dictionary={"direction":raw_neutral,"sampling_number":i+1,"age_ms":0,"angle_native":native_axis*radians/TAU,"gyro_native":Vector3.ZERO}
						var local: Basis=tracker.sample(side,Basis.IDENTITY,raw_neutral,solution,1,true,sensor,i*16,true)
						var saber=game.left_saber if side=="left" else game.right_saber
						var actual: Basis=bridge._recentered_orientation(local,saber)
						var expected: Basis=Basis(axis,radians)*bridge._recentered_orientation(Basis.IDENTITY,saber)
						max_gyro_error=maxf(max_gyro_error,basis_error(actual,expected))
				check(max_gyro_error<0.0001,"gyro round trips preserve all physical axes "+mode)
	await check_common_final_poses(game,bridge)
	check(root.get_node("Scoreboard").points==points,"frame changes do not grant scores")
	game.menu.song_preview.stop()
	await create_timer(0.05).timeout
	game.queue_free()
	for i in 5: await process_frame;await physics_frame
	print("RECENTER_FRAMES_RESULT ",JSON.stringify({"checks":checks,"failures":failures,"max_direction_error":max_direction_error,"max_gyro_error":max_gyro_error,"horizontal_witnesses":witness,"hardware_verified":false}))
	quit(0 if failures.is_empty() else 1)

# A preset describes the captured neutral, not a different position coordinate
# system. Generate inputs by solving the displayed scene pose, then compare the
# real grip/tip coordinates after distinct travel paths and a common hold.
func input_for_world_pose(bridge, mode: String, desired: Basis, saber) -> Basis:
	var p:=frame(mode)
	var zero: Basis=bridge._recentered_orientation(Basis.IDENTITY,saber)
	return p.transposed()*desired*zero.transposed()*p

func check_common_final_poses(game,bridge) -> void:
	var old_motion=bridge.motion;old_motion.set_process(false);old_motion.set_physics_process(false)
	var fixture:=FixtureMotion.new();bridge.add_child(fixture);bridge.motion=fixture
	bridge.previous_state=game.gamestate
	for saber in [game.left_saber,game.right_saber]:saber.set_physics_process(false)
	var max_endpoint_error:=0.0;var max_path_error:=0.0
	var forward_positions: Dictionary={}
	var targets: Array[Basis]=[Basis(Vector3.RIGHT,-PI/2.0),Basis.IDENTITY,Basis(Vector3.UP,0.43)*Basis(Vector3.RIGHT,-0.7)*Basis(Vector3.BACK,0.18)]
	for visual in root.get_node("Settings").SABER_VISUALS:
		for saber in [game.left_saber,game.right_saber]:saber.set_saber(visual[1])
		await process_frame
		for trim in [Vector3.ZERO,Vector3(13,-21,32)]:
			for saber in [game.left_saber,game.right_saber]:
				saber.rotation_degrees=saber.offset_rot+trim
				saber.position=saber.offset_pos+Vector3(0.04,-0.03,0.06)
			for control in ["shoulder","dynamic","accel"]:
				bridge.control_mode=control
				for target_index in targets.size():
					var target_pose: Basis=targets[target_index]
					var reference: Dictionary={};var path_reference: Dictionary={}
					for mode in ["diagonal","up","forward","down"]:
						bridge.recenter_direction=mode;reset_helpers(bridge)
						fixture.poses={"left":Basis.IDENTITY,"right":Basis.IDENTITY}
						bridge._physics_process(1.0/120.0)
						check(not game.left_controller.get_meta("switch_pose_valid"),"recenter starts a fresh sweep "+mode)
						var goals: Dictionary={}
						for side in ["left","right"]:
							var saber=game.left_saber if side=="left" else game.right_saber
							goals[side]=input_for_world_pose(bridge,mode,target_pose*saber.basis.inverse(),saber)
						# Distinct start orientations converge to the same absolute target.
						for i in range(1,61):
							for side in ["left","right"]:fixture.poses[side]=Basis(Quaternion.IDENTITY.slerp((goals[side] as Basis).get_rotation_quaternion(),i/60.0))
							bridge._physics_process(1.0/120.0)
						for i in 120:bridge._physics_process(1.0/120.0)
						for side in ["left","right"]:
							var saber=game.left_saber if side=="left" else game.right_saber
							var actual: Basis=saber.global_basis
							check(basis_error(actual,target_pose)<0.00002,"actual full sword pose reaches common target "+mode+side)
							var hilt: Vector3=saber.saber_visual.get_node("Hilt_Mesh").global_position
							var tip: Vector3=saber.saber_visual.tip.global_position
							if mode=="diagonal":reference[side]=hilt;reference[side+"_tip"]=tip
							max_endpoint_error=maxf(max_endpoint_error,maxf(hilt.distance_to(reference[side]),tip.distance_to(reference[side+"_tip"])))
							check(hilt.distance_to(reference[side])<0.00002 and tip.distance_to(reference[side+"_tip"])<0.00002,"same final pose yields same visible grip and tip "+mode+side+control)
							if target_index==0 and trim==Vector3.ZERO and visual[0]=="Default saber":forward_positions[control+"_"+mode+"_"+side]=var_to_str(hilt)
						# Thereafter all modes follow the exact same noncommuting world path.
						for i in range(1,13):
							var common: Basis=Basis(Vector3.UP,0.12*sin(i*0.21))*Basis(Vector3.RIGHT,0.08*sin(i*0.31))*target_pose
							for side in ["left","right"]:
								var saber=game.left_saber if side=="left" else game.right_saber
								fixture.poses[side]=input_for_world_pose(bridge,mode,common*saber.basis.inverse(),saber)
							bridge._physics_process(1.0/120.0)
							for side in ["left","right"]:
								var saber=game.left_saber if side=="left" else game.right_saber
								var hilt: Vector3=saber.saber_visual.get_node("Hilt_Mesh").global_position
								var key: String=side+str(i)
								if mode=="diagonal":path_reference[key]=hilt
								max_path_error=maxf(max_path_error,hilt.distance_to(path_reference[key]))
								check(hilt.distance_to(path_reference[key])<0.00002,"common continuing path is preset independent "+mode+side)
						fixture.request_recenter("left");bridge._physics_process(1.0/120.0)
						check(bridge.ready_frames.left==0 and game.left_saber.saber_end.distance_to(game.left_saber.saber_end_past)<0.00001,"single hand recenter drops old trajectory "+mode)
	check(max_endpoint_error<0.00002,"all common endpoints stay within positional tolerance")
	check(max_path_error<0.00002,"all common trajectories stay within positional tolerance")
	print("COMMON_POSE_POSITIONS ",JSON.stringify({"max_endpoint_error":max_endpoint_error,"max_path_error":max_path_error,"forward_positions":forward_positions}))
	bridge.motion=old_motion;fixture.queue_free()
