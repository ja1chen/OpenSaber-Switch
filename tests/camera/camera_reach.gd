extends SceneTree
const Arm = preload("res://switch_adapter/virtual_arm_model.gd")
const Shoulder = preload("res://switch_adapter/bounded_shoulder_compensation.gd")
const Timing = preload("res://switch_adapter/song_timing.gd")
const CameraInput = preload("res://switch_adapter/camera_input.gd")

class Motion:
	extends Node
	var poses := {"left":Basis.IDENTITY,"right":Basis.IDENTITY}
	var revisions := {"left":1,"right":1}
	var side := "left"
	func get_pose(hand: String) -> Basis: return poses[hand]
	func side_status(hand: String) -> Dictionary: return {"ready":hand==side,"revision":revisions[hand],"status":"TEST"}
	func request_recenter(hand: String="") -> Dictionary:
		var completed: Array[String]=[]
		for name: String in ["left","right"]:
			if hand.is_empty() or hand==name:
				poses[name]=Basis.IDENTITY; revisions[name]+=1; completed.append(name)
		return {"completed":completed,"blocked":{}}
	func stop_rumble(_hand: String="") -> void: pass
	func set_haptics_paused(_value: bool) -> void: pass
	func set_motion_paused(_value: bool) -> void: pass
	func request_rumble(_hand: String,_intensity: float,_duration: float) -> bool: return false
	func is_rumbling(_hand: String) -> bool: return false
	func take_performance_status() -> Dictionary: return {}

class Receiver:
	extends RefCounted
	var frames: Array[Dictionary] = []
	var phase := "connected"
	func status() -> Dictionary: return {"state":phase,"error":""}
	func stop() -> void: phase="stopped"
	func take_latest() -> Dictionary:
		return {} if frames.is_empty() else {"frame":frames.pop_front(),"received":Time.get_ticks_msec(),"transit_ms":0}

var checks := 0
var failures: Array[String] = []
var game
var bridge
var motion := Motion.new()
var receiver := Receiver.new()
var input := CameraInput.new()
var sequence := 0
var contacts := 0
func check(ok: bool, label: String) -> void:
	checks += 1
	if not ok: failures.append(label); push_error(label)
func frames(n: int) -> void:
	for i in n: await physics_frame; await process_frame
func _initialize() -> void: call_deferred("run")
func offer(packet: Dictionary) -> void:
	var value := packet.duplicate(true)
	sequence += 1
	value.sequence = sequence; value.state_time = sequence
	value.sent_at = Time.get_unix_time_from_system()
	for side in ["head","left","right"]:
		if value.get(side) != null: value[side].age_ms = 0
	check(input.ingest(value,Time.get_ticks_msec()),"processed fixture passes the real packet parser")
	receiver.frames.append(input.frame)
func cube_for(fixture: Dictionary):
	var cube = root.get_node("GlobalReferences").cube_pool.acquire()
	if cube.get_parent(): cube.get_parent().remove_child(cube)
	game.track.add_child(cube)
	# The ordinary directional-note collider is smaller than a dot-note collider.
	cube.spawn(load("res://game/BeatmapInfo/ColorNoteInfo.gd").new(0,int(fixture.column),int(fixture.row),0 if fixture.side=="left" else 1,0,0),0)
	cube.set_physics_process(false); cube.get_node("AnimationPlayer").stop()
	cube.scale=Vector3.ONE; cube.set_collision_disabled(false)
	return cube
func cut_fixture(fixture: Dictionary, old_height: bool=false) -> bool:
	var side: String = fixture.side
	motion.side = side; motion.revisions[side] += 1
	# Keep the lower-row blade horizontal; aim the other rows with the IMU.
	# Camera translation never supplies an orientation to the game.
	var rise: float = 0.0 if fixture.row==0 else 0.8+0.6*fixture.row-(0.865+0.2*fixture.row)
	var axis := Vector3(0,rise,-0.85).normalized()
	motion.poses[side] = Basis(Vector3.RIGHT,PI/2)*Basis(Quaternion(Vector3.UP,axis))
	var packets: Array = fixture.packets.duplicate(true)
	if old_height:
		for packet in packets:
			packet.session += "-old"
			packet[side].position[1] += 0.185
	offer(packets[0]); await frames(5)
	var cube = cube_for(fixture)
	if old_height:
		var saber = game.left_saber if side=="left" else game.right_saber
		var base: Vector3=saber.global_position
		var tip: Vector3=saber.saber_visual.tip.global_position
		check(minf(base.y,tip.y)>cube.global_position.y+cube.collision_big.shape.size.y/2,"old horizontal blade is above the ordinary low collider")
		check(minf(base.z,tip.z)<cube.global_position.z and maxf(base.z,tip.z)>cube.global_position.z and saber.controller.get_meta("switch_pose_valid",false),"old low-row miss has sufficient depth reach and a valid controller pose")
	var before := contacts
	for packet in packets:
		offer(packet); await frames(1)
		if not cube.mi.visible: break
	var hit: bool = not cube.mi.visible and contacts>before
	cube.clear_from_track(); await frames(2)
	return hit
func run() -> void:
	Engine.max_fps=120
	var fixture_path := OS.get_environment("SABERCAM_GAME_FIXTURES")
	var data = JSON.parse_string(FileAccess.get_file_as_string(fixture_path)) if FileAccess.file_exists(fixture_path) else null
	check(data is Array and data.size()==96,"Swift generated both hands, four lanes, three rows, and four distance/aspect combinations")
	if not data is Array: finish(); return
	game=load("res://game/BeepSaber_Game.tscn").instantiate(); root.add_child(game)
	await create_timer(3.0).timeout
	bridge=game.get_node("SwitchAdapter")
	await game.start_map(game.menu._all_songs[0],game.menu._all_songs[0].difficulty_beatmaps[0])
	game.set_physics_process(false); game.set_process(false); game.song_player.stop()
	bridge.set_process(false)
	for child in game.track.get_children():
		if child.has_method("clear_from_track"): child.clear_from_track()
	root.get_node("Scoreboard").paused=false
	var old_motion=bridge.motion; bridge.motion=motion; bridge.add_child(motion); old_motion.queue_free()
	bridge.saber_cam_receiver=receiver
	for saber in [game.left_saber,game.right_saber]:
		saber._show()
		saber._swing_cast.area_collided.connect(func(_area): contacts+=1)
	await frames(60)
	var orientation: Basis=bridge._recentered_orientation(Basis.IDENTITY,game.left_saber)
	var dynamic: Dictionary=Arm.new().sample("left",orientation,1,true,1.0/60,"shoulder")
	var assist: Dictionary=Shoulder.new().sample("left",orientation,1,true,1.0/60,true)
	check(absf(dynamic.transform.origin.y+assist.offset.y-0.865)<0.001,"phone neutral grip aligns with the actual default Forward/Dynamic height")
	# Negative control: the old Cam baseline puts a horizontal blade just over
	# an ordinary low-row collider, despite its sufficient forward reach.
	check(not await cut_fixture(data[1],true),"old camera hand height misses the low-row collider with this motion")
	for fixture in data:
		check(await cut_fixture(fixture),"actual camera cut: %s lane %d row %d aspect %.3f face %.3f" % [fixture.side,fixture.column,fixture.row,fixture.aspect,fixture.faceHeight])
	# Keep the other session's viewing depth and player translation separate
	# from the sender's scale/reference, including after X and reacquisition.
	motion.side="left"; motion.poses.left=Basis.IDENTITY
	offer(data[1].packets[0]); await frames(4)
	var camera: Camera3D=game.get_node("XROrigin3D/XRCamera3D")
	var head: Node3D=camera.get_node("PlayerHead")
	check(is_equal_approx(camera.position.z,1.0),"combined default camera depth remains one")
	game.xr_origin.position.y=0.15 # Existing player-height setting translates the entire rig.
	var start: Array[Vector3]=[camera.global_position,head.global_position,game.left_controller.global_position]
	var plane := Timing.note_z(0,120,0)
	bridge.set_physics_process(false)
	Input.action_press("switch_move_forward"); bridge._physics_process(0.1); Input.action_release("switch_move_forward")
	var moved: Array[Vector3]=[camera.global_position,head.global_position,game.left_controller.global_position]
	for i in 3: check(moved[i].distance_to(start[i]+Vector3(0,0,-0.1))<0.00001,"D-pad translates view, head collision and hand together "+str(i))
	check(Timing.note_z(0,120,0)==plane,"player movement does not rescale or move the song's hit plane")
	var pose: Basis=game.left_controller.basis
	var farther: Dictionary=data[25].packets[0].duplicate(true)
	offer(farther); bridge._physics_process(1.0/60)
	check(is_equal_approx(game.xr_origin.position.z,-0.1) and game.left_controller.global_position.distance_to(moved[2])<0.00001,"new distance/coordinate space preserves D-pad depth and final hand position")
	var held: Vector3 = game.left_controller.position
	var shifted: Dictionary=farther.duplicate(true)
	shifted.head.position=[0.2,0.1]; shifted.left=null
	offer(shifted); bridge._physics_process(1.0/60)
	bridge._center_game_position(); bridge._physics_process(1.0/60)
	check(game.left_controller.position.distance_to(held-Vector3(0.2,0.1,0))<0.00001,"X translates a missing held hand with the head reference")
	check(camera.position.distance_to(Vector3(0,1.45,1))<0.00001 and is_zero_approx(game.xr_origin.position.z) and is_equal_approx(game.xr_origin.position.y,0.15),"X restores current camera default and clears depth while preserving the player-height setting")
	check(game.left_controller.basis.is_equal_approx(pose),"combined position operations do not rotate the blade")
	var x_origin: Vector2=bridge.position_origin
	for depth in [-0.2,0.2]:
		game.xr_origin.position.z=depth
		for phase in [game.gamestate_paused,game.gamestate_mapselection]:
			game.gamestate=phase; bridge.previous_state=phase
			Input.action_press("switch_move_forward"); bridge._physics_process(0.1); Input.action_release("switch_move_forward")
			check(is_equal_approx(game.xr_origin.position.z,depth),"pause/menu navigation does not move the player")
		game.gamestate=game.gamestate_playing; bridge.previous_state=game.gamestate
		receiver.phase="waiting"; bridge._physics_process(1.0/60)
		check(is_equal_approx(game.xr_origin.position.z,depth) and bridge.control_mode=="dynamic","disconnect preserves player depth while restoring Dynamic")
		receiver.phase="connected"; offer(farther); bridge._physics_process(1.0/60)
		check(is_equal_approx(game.xr_origin.position.z,depth) and bridge.control_mode=="camera","reconnect preserves player depth with final camera coordinates")
	check(x_origin==Vector2(0.2,0.1),"X reference remains a game-plane translation")
	check(load("res://switch_adapter/virtual_arm_score_guard.gd").travel_distance_factor(game.left_controller)==0.0,"camera and D-pad movement are not scored as measured arm travel")
	game.queue_free(); await frames(3); finish()
func finish() -> void:
	print("CAMERA_REACH_RESULT ",JSON.stringify({"checks":checks,"failures":failures,"hardware_verified":false}))
	quit(0 if failures.is_empty() else 1)
