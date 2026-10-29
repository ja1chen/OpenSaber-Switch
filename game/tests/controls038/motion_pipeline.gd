extends SceneTree
## Exercise the real frame callbacks, adapter, bridge and saber in the exported PCK.
## A producer models NXMotion's once-per-render-frame refresh before physics.
const Motion = preload("res://switch_adapter/game_motion_input.gd")

class FixtureMotion:
	extends "res://switch_adapter/game_motion_input.gd"
	var fixture := {}
	var clock_ms := 1000
	var reads := 0
	func _read_backend_snapshot() -> Dictionary:
		reads += 1
		return fixture
	func _now_ms() -> int: return clock_ms
	func save_motion_diagnostics(_reason: String = "manual") -> Dictionary:
		return {"ok":true,"skipped":true}

class Producer:
	extends Node
	var owner_test
	var last_frame := -1
	var sample_number := 1
	var expected := Basis.IDENTITY
	func _ready() -> void:
		process_priority = -200
		process_physics_priority = -200
	func refresh() -> void:
		var frame := Engine.get_process_frames()
		if frame == last_frame: return
		last_frame = frame
		sample_number += 6
		var turn := 0.09 * sin(float(sample_number) * 0.023)
		expected = Basis(Vector3.RIGHT, turn * TAU)
		owner_test.motion.clock_ms += 16
		owner_test.motion.fixture = owner_test.snapshot(sample_number, Vector3(turn,0,0),6)
	func _physics_process(_dt: float) -> void: refresh()
	func _process(_dt: float) -> void: refresh()

class Observer:
	extends Node
	var owner_test
	var samples := 0
	var stale_samples := 0
	var max_error_deg := 0.0
	var tip_error := 0.0
	var last_frame := -1
	var repeated := 0
	var repeated_motion := 0
	var fresh_motion := 0
	func _ready() -> void: process_physics_priority = 1
	func _physics_process(_dt: float) -> void:
		var test = owner_test
		samples += 1
		var frame := Engine.get_process_frames()
		var moving: bool = test.game.left_controller.get_meta("switch_input_motion",false)
		if frame==last_frame:
			repeated+=1
			if moving: repeated_motion+=1
		elif moving: fresh_motion+=1
		last_frame=frame
		if test.motion.side_status("left").sampling_number != test.producer.sample_number:
			stale_samples += 1
		max_error_deg = maxf(max_error_deg, test.distance(test.game.left_controller.basis, test.producer.expected))
		tip_error = maxf(tip_error, test.game.left_saber.saber_end.distance_to(test.game.left_saber.saber_visual.tip.global_position))

var game
var bridge
var motion := FixtureMotion.new()
var producer := Producer.new()
var observer := Observer.new()
var checks := 0
var failures: Array[String] = []
var rates := []

func check(ok: bool, label: String) -> void:
	checks += 1
	if not ok: failures.append(label); push_error(label)

func distance(a: Basis, b: Basis) -> float:
	var d := (a.x-b.x).length_squared()+(a.y-b.y).length_squared()+(a.z-b.z).length_squared()
	return rad_to_deg(2.0*asin(clampf(sqrt(d/8.0),0.0,1.0)))

func snapshot(number: int, turns: Vector3, history_count: int = 0) -> Dictionary:
	var sensors := []
	for side: String in ["left","right"]:
		sensors.append({"id":side,"side":side,"npad_id":0,"generation":1,"style":"JoyDual",
			"connected":true,"started":true,"fresh":true,"valid":true,"age_ms":0,
			"sampling_number":number,"direction":Basis.IDENTITY,"gyro_native":Vector3.ZERO,
			"angle_native":turns if side=="left" else Vector3.ZERO,"accel_native":Vector3.UP,
			"direction_raw9":PackedFloat32Array([1,0,0,0,1,0,0,0,1])})
		if history_count>0:
			var numbers := PackedInt64Array();var angles := PackedVector3Array();var gyros := PackedVector3Array()
			var intervals := PackedInt64Array();var directions := PackedFloat32Array()
			for n in range(number-history_count+1,number+1):
				numbers.append(n);intervals.append(5000000);gyros.append(Vector3.ZERO)
				angles.append(Vector3(0.09*sin(n*0.023),0,0) if side=="left" else Vector3.ZERO)
				directions.append_array(PackedFloat32Array([1,0,0,0,1,0,0,0,1]))
			sensors[-1].merge({"history_version":1,"history_numbers":numbers,"history_angles":angles,"history_gyros":gyros,
				"history_intervals_native":intervals,"history_directions":directions})
	return {"available":true,"api_version":1,"sensors":sensors}

func _initialize() -> void: call_deferred("run")
func frames(n: int) -> void:
	for i in n: await physics_frame; await process_frame

func run() -> void:
	Engine.max_fps = 120
	game = load("res://game/BeepSaber_Game.tscn").instantiate()
	root.add_child(game)
	await frames(45)
	bridge = game.get_node("SwitchAdapter")
	# Compare the raw integrated controller basis without a recenter display frame.
	bridge.recenter_direction="diagonal"
	await game.start_map(game.menu._all_songs[0],game.menu._all_songs[0].difficulty_beatmaps[0])
	await frames(2)
	game.set_process(false); game.set_physics_process(false); game.song_player.stop()
	for child in game.track.get_children():
		if child.has_method("clear_from_track"): child.clear_from_track()
	bridge.set_process(false)
	var previous: Node = bridge.motion
	bridge.motion = motion
	motion.fixture = snapshot(1,Vector3.ZERO)
	bridge.add_child(motion)
	previous.queue_free()
	game.left_controller.configure_switch_haptics(motion,"left")
	game.right_controller.configure_switch_haptics(motion,"right")
	await frames(3)
	check(motion._diagnostics._count==0 and not motion._diagnostics.enabled,"production adapter keeps detailed capture disabled while live")
	producer.owner_test = self; observer.owner_test = self
	# Nodes are added inside an already-running frame. The native producer
	# cannot publish a second batch mid-frame after the adapter has polled.
	producer.last_frame=Engine.get_process_frames()
	root.add_child(producer); root.add_child(observer)
	for fps: int in [30,60,120]:
		Engine.max_fps = fps
		await frames(3)
		observer.samples=0; observer.stale_samples=0; observer.max_error_deg=0.0; observer.tip_error=0.0
		observer.last_frame=-1;observer.repeated=0;observer.repeated_motion=0;observer.fresh_motion=0
		var reads_before: int = motion.reads
		var frames_before := Engine.get_process_frames()
		await frames(36)
		var result := {"render_fps_limit":fps,"physics_samples":observer.samples,"stale_samples":observer.stale_samples,
			"max_pose_error_deg":observer.max_error_deg,"max_tip_error":observer.tip_error,"repeated_physics":observer.repeated,"repeated_motion":observer.repeated_motion,"fresh_motion":observer.fresh_motion}
		rates.append(result)
		check(motion.reads-reads_before<=Engine.get_process_frames()-frames_before+1,"native batch polled at most once per rendered frame")
		check(observer.repeated_motion==0 and observer.fresh_motion>0,"fresh rotation opens motion gate; repeated pose does not fabricate another swing")
		if fps==30: check(observer.repeated>0,"30 fps case exercises catch-up physics")
		check(observer.samples>=30,"real physics callbacks ran at render limit %d" % fps)
		check(observer.stale_samples==0,"bridge consumes the current native frame at render limit %d" % fps)
		check(observer.max_error_deg<0.001,"same-frame analytical orientation reaches the actual controller at render limit %d" % fps)
		check(observer.tip_error<0.00001,"saber/collision endpoint follows the current controller at render limit %d" % fps)
	producer.set_process(false); producer.set_physics_process(false)
	observer.set_physics_process(false)
	motion.set_process(false); motion.set_physics_process(false)
	# All Y modes must preserve the orientation; their translations are assists.
	for mode: String in ["shoulder","dynamic","accel"]:
		bridge.control_mode = mode
		bridge._physics_process(1.0/60.0)
		check(distance(game.left_controller.basis,motion.get_pose("left"))<0.001,mode+" preserves the tracked rotation")
	print("MOTION_PIPELINE_RESULT "+JSON.stringify({"checks":checks,"failures":failures,"rates":rates,"device_verified":false}))
	bridge.request_exit()
	quit(0 if failures.is_empty() else 1)
