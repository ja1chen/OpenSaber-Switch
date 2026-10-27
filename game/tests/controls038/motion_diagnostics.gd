extends SceneTree
const Diagnostics = preload("res://switch_adapter/motion_diagnostics.gd")
class InterruptedWrite:
	extends "res://switch_adapter/motion_diagnostics.gd"
	var interrupt := true
	func _write_capture(path: String, payload: PackedByteArray) -> Error:
		if not interrupt: return super._write_capture(path,payload)
		var file := FileAccess.open(path,FileAccess.WRITE)
		if file == null: return FileAccess.get_open_error()
		file.store_buffer(payload.slice(0,payload.size()/3))
		file.close()
		# Simulate an incomplete file with no reported backend error.
		return OK
class TestMotion:
	extends "res://switch_adapter/game_motion_input.gd"
	var clock_ms := 10
	var fixture := {}
	func _read_backend_snapshot() -> Dictionary: return fixture
	func _now_ms() -> int: return clock_ms
	func _ready() -> void:
		start_detailed_motion_capture(120000)
		super._ready()
		set_process(false)
		set_physics_process(false)

var checks := 0
var failures: Array[String] = []
var latest := Diagnostics.DIRECTORY.path_join("motion-latest.jsonl")
var previous := Diagnostics.DIRECTORY.path_join("motion-previous.jsonl")
var screenshot_dir := ""

func _initialize() -> void:
	for arg in OS.get_cmdline_user_args():
		if arg.begins_with("--screenshots="): screenshot_dir=arg.trim_prefix("--screenshots=")
	call_deferred("run")

func capture(name: String) -> void:
	if screenshot_dir.is_empty(): return
	await RenderingServer.frame_post_draw
	root.get_texture().get_image().save_png(screenshot_dir.path_join(name+".png"))
func check(ok: bool, label: String) -> void:
	checks += 1
	if not ok:
		failures.append(label)
		push_error(label)

func sample(side: String, number: int, pose: Basis) -> Dictionary:
	return {"id":side,"side":side,"npad_id":0,"generation":1,"style":"JoyDual",
		"sampling_number":number,"age_ms":0,"connected":true,"started":true,"fresh":true,"valid":true,
		"status":"NATIVE_LIVE","direction":pose,"direction_raw9":PackedFloat32Array(Diagnostics.matrix(pose)),
		"gyro_native":Vector3(0.1,0.2,0.3),"accel_native":Vector3.UP,
		"raw_attributes":3,"raw_delta_time":5000000,"sample_connected":true,
		"fusion_known":true,"fusion_enabled":true,"at_rest_known":false,
		"private_account":"DO_NOT_CAPTURE","song_title":"DO_NOT_CAPTURE"}

func snapshot(number: int, pose: Basis = Basis.IDENTITY) -> Dictionary:
	return {"available":true,"api_version":1,"status":"AVAILABLE","host_ticks_ms":number*50,
		"sensors":[sample("left",number,pose),sample("right",number,Basis.IDENTITY)]}

func feed(motion: TestMotion, number: int, pose: Basis = Basis.IDENTITY, elapsed: int = 17) -> void:
	motion.clock_ms += elapsed
	motion.fixture=snapshot(number,pose)
	motion._poll_motion()

func read_rows(path: String) -> Array:
	var rows: Array = []
	for line: String in FileAccess.get_file_as_string(path).split("\n",false):
		var parsed: Variant = JSON.parse_string(line)
		check(parsed is Dictionary,"each saved JSONL row parses")
		if parsed is Dictionary: rows.append(parsed)
	return rows

func frames(count: int) -> void:
	for i in range(count):
		await physics_frame
		await process_frame

func numbers_close(actual: Variant, expected: Array) -> bool:
	if not actual is Array or actual.size()!=expected.size(): return false
	for i in range(expected.size()):
		if not (actual[i] is float or actual[i] is int) or absf(float(actual[i])-float(expected[i]))>0.000001: return false
	return true

func run() -> void:
	var off := Diagnostics.new()
	off.capture(0,{"left":{"large":"x".repeat(5000)}})
	off.event(0,"disabled")
	check(not off.sample_due(0,true) and off._count==0 and off._bytes==0,"default-off detailed capture skips serialization and buffering")
	off.begin_capture(0,1000)
	off.capture(50,{})
	check(off._count==1 and off.enabled,"explicit bounded capture records")
	off.capture(1000,{})
	off.event(1001,"expired")
	check(not off.enabled and off._count==1,"capture expiry prevents samples and events")
	var motion := TestMotion.new()
	motion.fixture=snapshot(1)
	root.add_child(motion)
	motion.set_diagnostic_context("dynamic","playing")
	check(motion.is_ready("left"),"logging does not gate immediate startup recenter")
	check(not FileAccess.file_exists(latest),"starting and playing do not write the trace")
	var tilt := Basis(Vector3.UP,0.4)*Basis(Vector3.RIGHT,0.2)
	feed(motion,2,tilt,60)
	var pose_before: Basis = motion.get_pose("left")
	var revision_before: int = motion.side_status("left").neutral_revision
	motion.request_recenter("left")
	check(motion.get_pose("left").is_equal_approx(Basis.IDENTITY),"L remains immediate with diagnostics")
	check(motion.side_status("left").neutral_revision==revision_before+1,"manual recenter still changes exactly one neutral")
	# Reject and recover inside the normal 50ms recording interval.
	motion.clock_ms+=1
	motion.fixture=snapshot(3,tilt)
	motion.fixture.sensors[0].valid=false
	motion._poll_motion()
	check(not motion.is_ready("left"),"bad input still blocks tracking")
	feed(motion,4,tilt,1)
	check(motion.is_ready("left"),"existing automatic recovery behavior is unchanged")
	feed(motion,5,tilt,1501)
	motion.set_diagnostic_context("accel","playing")
	motion.set_diagnostic_context("accel","paused")
	check(FileAccess.file_exists(latest),"leaving playing automatically saves")
	var first_text := FileAccess.get_file_as_string(latest)
	var rows := read_rows(latest)
	check(rows[0].kind=="header" and rows[0].schema==4,"saved schema header")
	check(rows[0].game_version==ProjectSettings.get_setting("application/config/version") and rows[0].source=="host_fixture","build and fixture source are explicit")
	var save_status: Dictionary = motion.diagnostic_save_status()
	check(save_status.ok and save_status.verified and save_status.file_bytes==first_text.to_utf8_buffer().size(),"completed status requires exact file verification")
	check(rows[0].pose_source=="gyro","header identifies requested relative gyro pose")
	check(rows[0].gyro_zero_drift_mode==null,"unavailable native zero-drift mode is not invented")
	check(not first_text.contains("DO_NOT_CAPTURE"),"payload whitelist excludes unrelated account and song fields")
	var saw_before := false
	var saw_after := false
	var saw_bad := false
	var saw_recovery := false
	var saw_mode := false
	var saw_poll_gap := false
	var last_seq := 0
	for row: Dictionary in rows.slice(1):
		check(int(row.seq)>last_seq,"saved sequence is chronological")
		last_seq=int(row.seq)
		if row.kind=="event":
			saw_recovery=saw_recovery or row.message.contains("SESSION_NEUTRAL_CLEARED")
			continue
		var hand: Dictionary = row.hands.left
		saw_poll_gap=saw_poll_gap or (hand.poll_interval_ms==1501 and hand.native_snapshot_ms==250)
		saw_bad=saw_bad or (not hand.ready and hand.mapped_direction==null)
		saw_mode=saw_mode or row.mode=="accel"
		if row.label=="before_recenter":
			check(row.pose_source=="gyro" and hand.pose_tracking.state=="missing_imu" and hand.pose_tracking.source=="native","record identifies fallback when the fixture omits integrated angle")
			check(numbers_close(hand.unconstrained_direction,Diagnostics.matrix(pose_before)),"unconstrained and displayed poses are recorded separately")
			saw_before=true
			check(numbers_close(hand.mapped_direction,Diagnostics.matrix(pose_before)),"before-recenter snapshot preserves the old mapped pose")
			check(numbers_close(hand.raw_direction,Diagnostics.matrix(tilt)),"raw native row-major matrix is retained")
			check(numbers_close(hand.native_direction_raw9,Diagnostics.matrix(tilt)),"native packed array is recorded independently of the Basis")
			check(hand.native_status=="NATIVE_LIVE" and hand.raw_attributes==3 and hand.raw_delta_time==5000000 and hand.sample_connected,"native status fields are retained without replacing adapter status")
			check(hand.native_snapshot_ms==100 and hand.poll_interval_ms==0,"recenter repoll retains native timestamp and its own poll interval")
			check(numbers_close(hand.gyro_native,[0.1,0.2,0.3]) and numbers_close(hand.accel_native,[0,1,0]),"numeric IMU vectors are JSON arrays")
			check(hand.fusion_known and hand.fusion_enabled,"available native fusion state is retained")
			check(hand.at_rest==null and not hand.at_rest_known,"unknown native rest state remains unknown")
		if row.label=="after_recenter":
			saw_after=true
			check(numbers_close(hand.neutral_direction,Diagnostics.matrix(tilt)),"after-recenter snapshot includes the new neutral")
	check(saw_before and saw_after,"manual recenter retains both snapshots")
	check(saw_bad and saw_recovery,"sub-interval failure and its neutral-cleared reason are retained")
	check(saw_mode,"mode context is saved")
	check(saw_poll_gap,"a long host poll gap is observable independently of the direction change")
	# Keep counters/time progressing while paused; stale events must not be fabricated.
	var count_before: int = motion._diagnostics._count
	for i in range(6,3006): feed(motion,i,tilt,50)
	check(motion._diagnostics._count==count_before,"paused polling does not evict gameplay evidence")
	check(FileAccess.get_file_as_string(latest)==first_text,"paused polling performs no periodic writes")
	# A renewed capture can add a pause marker without evicting the saved window.
	motion.start_detailed_motion_capture()
	motion._diagnostics.event(motion.clock_ms,"PAUSED_MARKER")
	check(motion._diagnostics._count==count_before+1,"paused event retains the pre-pause window")
	motion.save_motion_diagnostics("second_capture")
	check(FileAccess.get_file_as_string(previous)==first_text,"rotation keeps the preceding complete capture")
	var latest_text := FileAccess.get_file_as_string(latest)
	check(motion.save_motion_diagnostics("unchanged").get("skipped",false),"unchanged capture does not rotate again")
	# Failed target creation must preserve controls and the prior usable capture.
	var blocked_path := "user://motion-diagnostic-blocker"
	var blocker := FileAccess.open(blocked_path,FileAccess.WRITE)
	blocker.store_string("not a directory"); blocker.close()
	motion._diagnostics.event(motion.clock_ms,"WRITE_FAILURE_FIXTURE")
	var failed: Dictionary = motion._diagnostics.save("failure",blocked_path.path_join("child"))
	check(not failed.ok and motion.is_ready("left"),"unwritable destination does not block tracking")
	check(FileAccess.get_file_as_string(latest)==latest_text,"failed save preserves latest capture")
	var nonfinite: Array = Diagnostics.vector(Vector3(NAN,INF,0))
	check(nonfinite[0]==null and nonfinite[1]==null and is_zero_approx(nonfinite[2]),"nonfinite sensor values are explicit JSON nulls")
	check(Diagnostics.raw_matrix([1,2,3])==null,"incomplete native matrix remains unavailable")
	motion.free()
	# Exiting the adapter saves the final marker; use that complete file as baseline.
	latest_text=FileAccess.get_file_as_string(latest)
	# A truncated backend write must not replace a prior complete capture.
	var interrupted := InterruptedWrite.new()
	interrupted.enabled=true
	interrupted.event(100,"INTERRUPTED_WRITE_FIXTURE")
	var short_result: Dictionary = interrupted.save("short_write")
	check(not short_result.ok and short_result.stage=="verify","readback catches an incomplete write even without a backend error")
	check(FileAccess.get_file_as_string(latest)==latest_text,"failed readback preserves the last complete capture")
	var pending := Diagnostics.DIRECTORY.path_join("motion-pending.tmp")
	var partial := FileAccess.get_file_as_bytes(pending)
	interrupted.interrupt=false
	var retry_result: Dictionary = interrupted.save("retry")
	check(retry_result.ok and retry_result.verified,"the same capture can retry after an interrupted write")
	check(FileAccess.get_file_as_bytes(Diagnostics.DIRECTORY.path_join("motion-interrupted.tmp"))==partial,"retry preserves the exact interrupted prefix")
	check(FileAccess.get_file_as_string(previous)==latest_text and not FileAccess.file_exists(pending),"only a verified retry rotates and publishes")
	# Exercise bounded memory, time window and export size independently.
	var bounded = Diagnostics.new()
	bounded.enabled=true
	for i in range(Diagnostics.MAX_ROWS+20): bounded.event(i,"row")
	check(bounded._count==Diagnostics.MAX_ROWS and bounded._dropped==20,"row cap evicts oldest records")
	bounded=Diagnostics.new()
	bounded.enabled=true
	for i in range(1500): bounded.capture(i*50,{"left":{"fixture_payload":"x".repeat(4000)}})
	check(bounded._bytes<=Diagnostics.MAX_BUFFER_BYTES and bounded._dropped>0,"byte cap bounds memory independently of row count")
	var cap_result: Dictionary = bounded.save("capacity","user://capacity-test")
	var cap_file := FileAccess.open(cap_result.path,FileAccess.READ)
	check(cap_file.get_length()<Diagnostics.MAX_BUFFER_BYTES+4096,"file stays within buffer cap plus small header")
	cap_file.close()
	bounded=Diagnostics.new()
	bounded.enabled=true
	bounded.capture(0,{})
	bounded.capture(Diagnostics.WINDOW_MS+1,{})
	check(bounded._count==1 and bounded._dropped==1,"active recording expires the old time window")
	check(bounded.sample_due(Diagnostics.WINDOW_MS+20)==false and bounded.sample_due(Diagnostics.WINDOW_MS+20,true),"rate limit supports forced fault and recenter samples")
	# Actual scene wiring: a pause transition invokes the saver, with no fixture API shortcuts.
	var game=load("res://game/BeepSaber_Game.tscn").instantiate()
	root.add_child(game)
	await frames(210 if not screenshot_dir.is_empty() else 50)
	var bridge=game.get_node("SwitchAdapter")
	bridge.motion.free()
	motion=TestMotion.new(); motion.fixture=snapshot(1)
	bridge.motion=motion; bridge.add_child(motion)
	for controller in [game.left_controller,game.right_controller]:
		controller.configure_switch_haptics(motion,"left" if controller==game.left_controller else "right")
	var info=game.menu._all_songs[0]
	await game.start_map(info,info.difficulty_beatmaps[0])
	await frames(90 if not screenshot_dir.is_empty() else 8)
	check(not bridge.motion_save_label.visible,"save status stays hidden during gameplay")
	feed(motion,2,tilt,50)
	game._transition_game_state(game.gamestate_paused)
	await frames(45 if not screenshot_dir.is_empty() else 8)
	var scene_rows:=read_rows(latest)
	check(scene_rows[0].save_reason=="paused","actual scene pause saves the trace")
	check(motion._diagnostics.phase=="paused" and motion._diagnostics.mode==bridge.control_mode,"actual bridge supplies control context")
	check(bridge.motion_save_label.visible and bridge.motion_save_label.text=="Motion log saved","actual pause shows a verified save acknowledgement")
	check(not bridge.motion_save_label.get_global_rect().intersects(bridge.hint.get_global_rect()),"save acknowledgement does not overlap pause instructions")
	await capture("pause-saved")
	game._transition_game_state(game.gamestate_playing)
	await frames(90 if not screenshot_dir.is_empty() else 2)
	motion._diagnostics=InterruptedWrite.new()
	motion.start_detailed_motion_capture()
	motion.set_diagnostic_context(bridge.control_mode,"playing")
	feed(motion,3,tilt,50)
	game._transition_game_state(game.gamestate_paused)
	await frames(45 if not screenshot_dir.is_empty() else 8)
	check(not motion.diagnostic_save_status().ok and motion.diagnostic_save_status().stage=="verify","actual bridge retains a failed write result")
	check(bridge.motion_save_label.visible and bridge.motion_save_label.text=="Motion log could not be saved","failed save cannot display the earlier success acknowledgement")
	await capture("pause-save-failed")
	game._transition_game_state(game.gamestate_playing)
	await frames(2)
	check(not bridge.motion_save_label.visible,"resuming hides the save acknowledgement")
	motion._diagnostics.interrupt=false
	print("MOTION_DIAGNOSTICS_RESULT "+JSON.stringify({"checks":checks,"failures":failures,"fixture_only":true,"hardware_verified":false}))
	bridge.request_exit()
