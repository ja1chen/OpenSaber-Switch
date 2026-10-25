extends SceneTree
# Actual adapter getter, original scene, actual PCK. Sensor data alone is synthetic.
class TestMotion:
	extends "res://switch_adapter/game_motion_input.gd"
	var number := 1
	var progress := true
	var source_valid := true
	var acceleration := Vector3.UP
	var raw_orientation := Basis.IDENTITY
	func _ready() -> void:
		super._ready()
		set_process(false)
		process_physics_priority = -110
	func _physics_process(_dt: float) -> void:
		if progress: number += 1
		_poll_motion()
	func _read_backend_snapshot() -> Dictionary:
		var sensors: Array = []
		for side in ["left","right"]:
			sensors.append({"id":side,"generation":1,"side":side,"style":"JoyDual","npad_id":0,
				"sampling_number":number,"connected":true,"started":true,"fresh":true,"valid":source_valid,
				"age_ms":0,"status":"LIVE","accel_native":acceleration,"gyro_native":Vector3.ZERO,
				"direction":raw_orientation,"direction_raw9":[1,0,0,0,1,0,0,0,1]})
		return {"available":true,"api_version":1,"status":"AVAILABLE","sensors":sensors}
var checks := 0
var failures: Array[String] = []
var game
var bridge
var motion: TestMotion
func check(ok: bool, name: String) -> void:
	checks += 1
	if not ok: failures.append(name);push_error(name)
func frames(n: int) -> void:
	for i in n: await physics_frame;await process_frame
func _initialize() -> void: call_deferred("run")
func run() -> void:
	game=load("res://game/BeepSaber_Game.tscn").instantiate();root.add_child(game);await frames(30)
	bridge=game.get_node("SwitchAdapter")
	bridge.motion.free();motion=TestMotion.new();bridge.motion=motion;bridge.add_child(motion)
	for side in ["left","right"]:
		var controller=game.left_controller if side=="left" else game.right_controller
		controller.configure_switch_haptics(motion,side)
	await game.start_map(game.menu._all_songs[0],game.menu._all_songs[0].difficulty_beatmaps[0]);await frames(3)
	game.set_process(false);game.set_physics_process(false);game.song_player.stop()
	for cube in game.track.get_children():
		if cube.has_method("clear_from_track"): cube.clear_from_track()
	bridge._select_control_mode("accel");await frames(25)
	var raw: Dictionary=motion.get_acceleration_sample("left")
	check(raw.valid and raw.accel_native==Vector3.UP and raw.direction==Basis.IDENTITY,"real getter forwards raw sensor acceleration and unmapped basis")
	check(raw.sampling_number==motion.number and raw.side_revision==motion.side_status("left").revision,"getter counter/revision same as selected orientation sample")
	check(bridge.accel_status.left=="ready","passive reference becomes ready without user stillness gate")
	var start: Vector3=game.left_controller.position
	var score=root.get_node("Scoreboard");score.restart();score.paused=false
	var cube=root.get_node("GlobalReferences").cube_pool.acquire()
	if cube.get_parent(): cube.get_parent().remove_child(cube)
	game.track.add_child(cube)
	cube.spawn(load("res://game/BeatmapInfo/ColorNoteInfo.gd").new(0,1,1,0,8,0),0)
	cube.set_physics_process(false);cube.speed=0;cube.get_node("AnimationPlayer").stop();cube.scale=Vector3.ONE
	cube.position=game.left_saber.global_position+game.left_saber.global_basis.y*.7
	cube.set_collision_disabled(false)
	motion.acceleration=Vector3(0,1.20,0)
	var peak := 0.0
	var opened_gate := false
	for i in 12:
		await frames(1)
		peak=maxf(peak,game.left_controller.position.y-start.y)
		opened_gate=opened_gate or game.left_controller.get_meta("switch_input_motion")
	check(peak>.005 and peak<=.08001,"real acceleration reaches rendered original controller with bounded positive height")
	check(absf(game.left_controller.position.x-start.x)<.00001 and absf(game.left_controller.position.z-start.z)<.00001,"assist does not invent horizontal/depth movement")
	check(not opened_gate and cube.mi.visible and score.points==0,"translation-only acceleration never cuts overlapping real cube")
	motion.acceleration=Vector3.UP
	await frames(100)
	check(absf(game.left_controller.position.y-start.y)<.005,"short-window height returns rather than integrating forever")
	check(cube.mi.visible and score.points==0,"hold and return tail do not cut")
	cube.clear_from_track()
	motion.progress=false;await frames(8)
	check(bridge.accel_status.left=="bad_sample","same sample counter rejected despite age_ms zero")
	check(game.left_controller.get_meta("switch_pose_valid"),"accel stale does not block still-valid orientation before orientation own timeout")
	motion.progress=true;await frames(25)
	check(bridge.accel_status.left=="ready","new samples can rebuild passive reference")
	motion.request_recenter("left");await frames(1)
	check(bridge.accel_status.left=="waiting_reference" and bridge.ready_frames.left==0,"L revision clears left reference and sweep immediately")
	check(bridge.accel_status.right=="ready","L leaves right reference independent")
	bridge._select_control_mode("shoulder");await frames(3)
	check(bridge.accel_height_assist._states.is_empty(),"leaving accel clears both estimates")
	check(game.left_controller.get_meta("switch_pose_valid"),"original mode remains playable with no acceleration prerequisite")
	print("ACCEL_GAME_RESULT "+JSON.stringify({"checks":checks,"failures":failures,"peak_height_m":peak,"source":"synthetic raw sensor snapshots through actual adapter and original scene","device_verified":false}))
	bridge.request_exit()
