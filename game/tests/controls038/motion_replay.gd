extends SceneTree
## Private, offline replay: -- --capture <jsonl> --report <ignored output json>.
## No capture is embedded in the project/PCK. This checks the recorded samples,
## not unrecorded 200 Hz motion, physical pose accuracy or device frame timing.
const Mapper = preload("res://orientation_mapper.gd")
const Diagnostics = preload("res://switch_adapter/motion_diagnostics.gd")
const INVALID := Basis(Vector3.ZERO,Vector3.ZERO,Vector3.ZERO)
class ReplayMotion:
	extends "res://switch_adapter/game_motion_input.gd"
	var fixture := {}
	var clock_ms := 0
	func _read_backend_snapshot() -> Dictionary: return fixture
	func _now_ms() -> int: return clock_ms
	func save_motion_diagnostics(_reason: String = "manual") -> Dictionary: return {"ok":true,"skipped":true}
	func _ready() -> void:
		super._ready()
		set_process(false); set_physics_process(false)
var checks := 0
var failures: Array[String] = []
var frames_out := []

func check(ok: bool, label: String) -> void:
	checks += 1
	if not ok and failures.size()<50: failures.append(label); push_error(label)
func matrix(a: Variant) -> Basis:
	if not a is Array or a.size()!=9: return INVALID
	return Basis(Vector3(a[0],a[3],a[6]),Vector3(a[1],a[4],a[7]),Vector3(a[2],a[5],a[8]))
func vector(a: Variant) -> Vector3:
	return Vector3(a[0],a[1],a[2]) if a is Array and a.size()==3 else Vector3(NAN,NAN,NAN)
func distance(a: Basis, b: Basis) -> float:
	var d := (a.x-b.x).length_squared()+(a.y-b.y).length_squared()+(a.z-b.z).length_squared()
	return rad_to_deg(2.0*asin(clampf(sqrt(d/8.0),0.0,1.0)))
func argument(name: String) -> String:
	var args := OS.get_cmdline_user_args()
	var index := args.find(name)
	return args[index+1] if index>=0 and index+1<args.size() else ""
func _initialize() -> void: call_deferred("run")
func run() -> void:
	var capture := argument("--capture"); var report := argument("--report")
	if capture.is_empty() or report.is_empty():
		push_error("Supply --capture and --report paths outside the exported project"); quit(2); return
	var rows := []
	for line: String in FileAccess.get_file_as_string(capture).split("\n",false):
		var parsed: Variant = JSON.parse_string(line)
		if not parsed is Dictionary:
			push_error("Incomplete/malformed capture"); quit(2); return
		rows.append(parsed)
	check(not rows.is_empty() and rows[0].get("rows",-1)==rows.size()-1,"capture header row count agrees")
	var game = load("res://game/BeepSaber_Game.tscn").instantiate()
	root.add_child(game)
	for i in 45: await physics_frame; await process_frame
	var bridge = game.get_node("SwitchAdapter")
	game.set_process(false); game.set_physics_process(false)
	bridge.set_process(false); bridge.set_physics_process(false)
	game.gamestate = game.gamestate_playing
	bridge.previous_state = game.gamestate
	var result := {}
	for enabled: bool in [false,true]:
		var previous: Node = bridge.motion
		var motion := ReplayMotion.new()
		motion.gyro_pose_enabled = enabled
		bridge.motion = motion; bridge.add_child(motion)
		game.left_controller.configure_switch_haptics(motion,"left")
		game.right_controller.configure_switch_haptics(motion,"right")
		previous.free()
		var references := {"left":-1,"right":-1}
		var count := 0
		var max_native_error := 0.0
		var max_controller_error := 0.0
		var tracking_states := {}
		var restored_references := 0
		for row: Dictionary in rows:
			if row.get("kind")!="sample": continue
			var sensors := []
			for side: String in ["left","right"]:
				var h: Dictionary = row.hands[side]
				var sensor := {"id":side,"side":side,"status":h.get("native_status","LIVE"),
					"direction":matrix(h.raw_direction),"direction_raw9":PackedFloat32Array(h.get("native_direction_raw9",[])),
					"gyro_native":vector(h.gyro_native),"angle_native":vector(h.angle_native),"accel_native":vector(h.accel_native)}
				for key: String in ["npad_id","style","generation","connected","started","fresh","valid","sampling_number","age_ms"]:
					sensor[key]=h.get(key)
				# JSON numbers are floats in Godot; the native API publishes these
				# as integers, and the runtime deliberately rejects a float counter.
				for key: String in ["npad_id","generation","sampling_number","age_ms"]:
					sensor[key]=int(sensor[key])
				sensors.append(sensor)
			motion.clock_ms = int(row.hands.left.snapshot_observed_ms)
			motion.fixture = {"available":true,"api_version":1,"sensors":sensors}
			motion._poll_motion()
			# A bounded log can start halfway through a recenter interval. Restore
			# its recorded neutral/profile; do not invent a neutral from that frame.
			# Actual L/R/lifecycle behavior is independently tested in gyro_pose.
			for side: String in ["left","right"]:
				var h: Dictionary = row.hands[side]
				if not h.ready: continue
				var session: Dictionary = motion._runtime.sessions[side]
				# Paused idle polls are deliberately absent from the file. A replay
				# gap can therefore reset the runtime even though the captured live
				# session kept polling. Restore that explicit recorded reference too.
				if references[side]!=int(h.neutral_revision) or distance(session.neutral,matrix(h.neutral_direction))>0.0001:
					restored_references += 1
					session.neutral=matrix(h.neutral_direction); session.neutral_valid=true
					motion._runtime.neutral_revisions[side]=int(h.neutral_revision)
					motion._pose_tracker.reset(side)
					references[side]=int(h.neutral_revision)
				session.solution={"ok":true,"status":"FIT_READY","transpose":h.mapping_transpose,"transform":matrix(h.mapping_transform)}
			motion._update_pose_tracker(); motion._publish_discontinuities()
			bridge._physics_process(1.0/60.0)
			for side: String in ["left","right"]:
				var h: Dictionary = row.hands[side]
				if not h.ready: continue
				count+=1
				var pose: Basis = motion.get_pose(side)
				check(motion.is_ready(side) and Mapper.is_valid_basis(pose),"recorded valid input reaches a finite tracked pose")
				var controller = game.left_controller if side=="left" else game.right_controller
				max_controller_error=maxf(max_controller_error,distance(controller.basis,pose))
				check(distance(controller.basis,pose)<0.001,"actual controller uses this sample's pose")
				var native := matrix(h.get("unconstrained_direction",h.mapped_direction))
				if not enabled:
					max_native_error=maxf(max_native_error,distance(pose,native))
					check(distance(pose,native)<0.0001,"full native path reproduces the recorded mapping")
				var state: Dictionary = motion._pose_tracker.status(side)
				tracking_states[state.state]=int(tracking_states.get(state.state,0))+1
				if enabled:
					frames_out.append({"t_ms":row.t_ms,"side":side,"label":row.label,"phase":row.phase,
						"neutral_revision":h.neutral_revision,"sampling_number":h.sampling_number,
						"native":Diagnostics.matrix(native),"gyro":Diagnostics.matrix(pose),"tracking":state})
		result["gyro" if enabled else "native"]={"poses":count,"max_native_mapping_error_deg":max_native_error,
			"max_controller_error_deg":max_controller_error,"restored_log_references":restored_references,"states":tracking_states}
	var summary := {"checks":checks,"failures":failures,"paths":result,"device_verified":false,
		"scope":"Decimated inputs replayed through MotionState/runtime/tracker/bridge/controller; not physical pose truth or full-rate timing."}
	var file := FileAccess.open(report,FileAccess.WRITE)
	if file==null: push_error("Cannot write private replay report"); quit(2); return
	file.store_string(JSON.stringify({"summary":summary,"poses":frames_out})+"\n");file.close()
	print("MOTION_REPLAY_RESULT "+JSON.stringify(summary))
	bridge.request_exit()
	quit(0 if failures.is_empty() else 1)
