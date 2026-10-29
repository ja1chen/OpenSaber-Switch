extends SceneTree
const Center = preload("res://switch_adapter/auto_tilt_center.gd")
const Mapper = preload("res://orientation_mapper.gd")
class TestMotion extends "res://switch_adapter/game_motion_input.gd":
	var clock_ms:=0
	var fixture: Dictionary={}
	func _now_ms() -> int:return clock_ms
	func _read_backend_snapshot() -> Dictionary:return fixture
	func _ready() -> void:super._ready();set_process(false);set_physics_process(false)
class RenderMotion extends "res://switch_adapter/game_motion_input.gd":
	var frames: Dictionary={"left":Basis.IDENTITY,"right":Basis.IDENTITY}
	var poses: Dictionary={"left":Basis.IDENTITY,"right":Basis.IDENTITY}
	var revisions: Dictionary={"left":1,"right":1}
	var states: Dictionary={"left":"ready","right":"ready"}
	func _ready() -> void:set_process(false);set_physics_process(false)
	func get_pose(side: String) -> Basis:return poses[side]
	func side_status(side: String) -> Dictionary:return {"revision":revisions[side],"ready":true}
	func get_auto_tilt_frame(side: String) -> Basis:return frames[side]
	func auto_tilt_status(side: String) -> String:return states[side]
	func get_acceleration_sample(_side: String) -> Dictionary:return {"valid":false}
var checks:=0
var failures: Array[String]=[]
func check(ok: bool,label: String) -> void:
	checks+=1
	if not ok:failures.append(label);push_error(label)
func error(a: Basis,b: Basis) -> float:return maxf((a.x-b.x).length(),maxf((a.y-b.y).length(),(a.z-b.z).length()))
func pitch_aligned(frame: Basis, up: Vector3) -> bool:
	var corrected:=frame*up
	return Mapper.is_valid_basis(frame) and frame.x.distance_to(Vector3.RIGHT)<0.00001 and absf(corrected.z)<0.00001 and corrected.y>=-0.00001
func context(number: int,ms: int,pose: Basis,transform: Basis=Basis.IDENTITY,transpose: bool=true,revision: int=1) -> Dictionary:
	var native_pose:=pose*transform
	var raw: Basis=native_pose.transposed() if transpose else native_pose
	return {"ready":true,"stream":"fixture|1","neutral_revision":revision,"observed_ms":ms,
		"solution":{"ok":true,"status":"FIT_READY","transform":transform,"transpose":transpose},
		"sample":{"direction":raw,"accel_native":-(native_pose.transposed()*Vector3.UP),"gyro_native":Vector3.ZERO,"sampling_number":number,"age_ms":0,"valid":true}}
func warm(center,side: String,pose: Basis,transform: Basis=Basis.IDENTITY,transpose: bool=true) -> void:
	for i in 12:center.observe(side,context(i+1,i*20,pose,transform,transpose))
func snapshot(number: int,left: Basis,right: Basis) -> Dictionary:
	var sensors: Array=[]
	for side in ["left","right"]:
		var pose: Basis=left if side=="left" else right
		var sensor: Dictionary=context(number,number*20,pose).sample
		var raw: Basis=sensor.direction
		sensor["direction_raw9"]=PackedFloat32Array([raw.x.x,raw.y.x,raw.z.x,raw.x.y,raw.y.y,raw.z.y,raw.x.z,raw.y.z,raw.z.z])
		sensor.merge({"id":side,"side":side,"npad_id":0,"generation":1,"style":"JoyDual","connected":true,"started":true,"fresh":true,"angle_native":Vector3.ZERO,"delta_time_native":5000000})
		sensors.append(sensor)
	return {"available":true,"api_version":1,"status":"AVAILABLE","sensors":sensors}
func _initialize() -> void:call_deferred("run")
func run() -> void:
	check_centered_tilt()
	# Signed pitch is defined through upright and downward, with lateral lean centered.
	for pitch in [-PI,-PI/2.0,-0.7,0.0,0.00001,0.8,PI/2.0,PI-0.00001,PI]:
		for roll in [-1.1,0.0,0.8]:
			var pose:=Basis(Vector3.UP,0.6)*Basis(Vector3.BACK,roll)*Basis(Vector3.RIGHT,pitch)
			var up:=pose.transposed()*Vector3.UP
			var frame:=Center.from_up(up)
			check(pitch_aligned(frame,up),"proper signed-pitch frame at vertical poles")
			check(error(frame,Basis(Vector3.RIGHT,pitch))<0.00001,"full signed pitch retained while centering lateral lean")
	for transform in Mapper._proper_signed_permutations():
		for transpose in [false,true]:
			for side in ["left","right"]:
				var center:=Center.new();var pose:=Basis(Vector3.RIGHT,-0.8)*Basis(Vector3.BACK,0.4 if side=="left" else -0.4)
				warm(center,side,pose,transform,transpose)
				check(center.status(side)=="ready","quiet background reference acquired")
				check(pitch_aligned(center.frame(side),pose.transposed()*Vector3.UP),"native body acceleration and profile map to same tilt")
	for scale in [0.82,1.0,9.80665]:
		var scaled:=Center.new()
		var pose:=Basis(Vector3.RIGHT,-0.7)
		for i in 12:
			var sample:=context(i+1,i*20,pose);sample.sample.accel_native*=scale;scaled.observe("left",sample)
		check(scaled.status("left")=="ready" and (scaled.frame("left")*pose.transposed()*Vector3.UP).distance_to(Vector3.UP)<0.00001,"normalized direction does not become a position/unit conversion")
	for interval in [16,33,50,100]:
		var slow:=Center.new()
		for i in 12:slow.observe("left",context(i+1,i*interval,Basis(Vector3.RIGHT,-0.7)))
		check(slow.status("left")=="ready","quiet reference works at low observation rate "+str(interval))
	# One current sample is sufficient; duplicates never trigger another capture.
	var center:=Center.new()
	for i in 20:center.observe("left",context(1,i*20,Basis.IDENTITY))
	check(center.status("left")=="ready" and center.revision("left")==2,"single sample applies immediately and duplicates do not reframe")
	for kind in ["stale","impact","fast","nan","zero","no_sensor"]:
		center=Center.new()
		for i in 12:
			var c:=context(i+1,i*20,Basis.IDENTITY)
			match kind:
				"stale":c.sample.age_ms=100
				"impact":c.sample.accel_native=Vector3.UP*2.0
				"fast":c.sample.gyro_native=Vector3.RIGHT*1.0
				"nan":c.sample.accel_native=Vector3(NAN,0,0)
				"zero":c.sample.accel_native=Vector3.ZERO
				"no_sensor":c.sample.erase("accel_native")
			center.observe("left",c)
		check(center.status("left")==("ready" if kind in ["impact","fast"] else "waiting"),"movement is accepted; only unusable data waits: "+kind)
	center=Center.new();warm(center,"left",Basis(Vector3.RIGHT,-0.5));var original:=center.frame("left")
	var c:=context(13,240,Basis(Vector3.RIGHT,-1.1),Basis.IDENTITY,true,2);c.sample.accel_native=Vector3(NAN,0,0);c.sample.gyro_native=Vector3.UP*1.0
	center.observe("left",c)
	check(center.status("left")=="held" and center.details("left").pending and (center.frame("left")*Basis(Vector3.RIGHT,-1.1).transposed()*Vector3.UP).distance_to(Vector3.UP)<0.00001,"cached gravity is provisional when current acceleration is unavailable")
	var before:=center.frame("left")
	c=context(14,3000,Basis(Vector3.RIGHT,-1.3),Basis.IDENTITY,true,3);c.sample.accel_native=Vector3(NAN,0,0);c.sample.gyro_native=Vector3.UP*1.0
	center.observe("left",c)
	check(center.status("left")=="held" and (center.frame("left")*Basis(Vector3.RIGHT,-1.3).transposed()*Vector3.UP).distance_to(Vector3.UP)<0.00001,"expired reference preserves transported tilt when current acceleration is unavailable")
	c.stream="new-generation";center.observe("left",c);check(center.status("left")=="waiting","new sensor generation discards prior tilt")
	center.observe("left",{"ready":false});check(center.status("left")=="waiting","disconnect clears reference")
	center=Center.new();warm(center,"left",Basis(Vector3.RIGHT,-0.6));before=center.frame("left")
	for i in range(13,30):center.observe("left",context(i,i*20,Basis(Vector3.RIGHT,0.3)))
	check(error(before,center.frame("left"))<0.00001,"background gravity does not continuously drag live gyro pose")
	# First reliable gravity may arrive after the neutral capture and movement.
	# It must align the CURRENT pose once, not apply that movement twice.
	center=Center.new()
	var neutral:=Basis(Vector3.RIGHT,-0.2)
	var arrived:=Basis(Vector3.RIGHT,-1.0)*Basis(Vector3.BACK,0.3)
	var relative:=neutral.transposed()*arrived
	for i in 12:
		var delayed:=context(i+1,i*20,arrived)
		delayed.pose=relative
		center.observe("left",delayed)
	check(error(center.frame("left"),Center.from_up(neutral.transposed()*Vector3.UP))<0.00001,"late acquisition preserves the original horizontal reference")
	check(((center.frame("left")*relative)*(arrived.transposed()*Vector3.UP)).distance_to(Vector3.UP)<0.00001,"late acquisition corrects current tilt without applying motion twice")
	center=Center.new();warm(center,"left",Basis(Vector3.RIGHT,-0.6))
	c=context(13,240,Basis(Vector3.RIGHT,-0.6));c.ready=false;c.pose=Basis(Vector3.ZERO,Vector3.ZERO,Vector3.ZERO)
	center.observe("left",c)
	c=context(14,260,Basis(Vector3.RIGHT,-0.8),Basis.IDENTITY,true,2);c.sample.accel_native=Vector3(NAN,0,0)
	center.observe("left",c)
	check(center.status("left")=="held" and center.details("left").pending and (center.frame("left")*Basis(Vector3.RIGHT,-0.8).transposed()*Vector3.UP).distance_to(Vector3.UP)<0.00001,"song reset retains recent gravity as a provisional estimate")
	# Stable acceleration remains usable even if the SDK attitude drifts.
	var drifting:=Center.new();var physical:=Basis(Vector3.RIGHT,-1.0)
	for i in 20:
		var drift:=context(i+1,i*20,Basis(Vector3.RIGHT,-0.3+i*0.1))
		drift.sample.accel_native=-(physical.transposed()*Vector3.UP)
		drifting.observe("left",drift)
	check(drifting.status("left")=="ready" and (drifting.frame("left")*physical.transposed()*Vector3.UP).distance_to(Vector3.UP)<0.00001,"native fused drift cannot prevent independent gravity capture")
	check_immediate_recenter()
	check_reacquisition(false)
	check_reacquisition(true)
	# Actual motion runtime: gravity capture changes only the active hand and
	# publishes a revision when a previously unavailable reference becomes ready.
	var motion:=TestMotion.new();root.add_child(motion);motion.set_auto_tilt_enabled(true)
	var left:=Basis(Vector3.RIGHT,-0.9);var right:=Basis(Vector3.RIGHT,-1.2)*Basis(Vector3.BACK,-0.3)
	for i in 12:motion.clock_ms=i*20;motion.fixture=snapshot(i+1,left,right);motion._poll_motion()
	print("AUTO_ADAPTER_STATE ",JSON.stringify({"left":motion.side_status("left"),"right":motion.side_status("right"),"auto_left":motion.auto_tilt_status("left"),"auto_right":motion.auto_tilt_status("right")}))
	check(motion.auto_tilt_status("left")=="ready" and motion.auto_tilt_status("right")=="ready","real adapter captures both hands")
	var right_frame:=motion.get_auto_tilt_frame("right");var right_revision: int=motion.side_status("right").revision
	var result:=motion.request_recenter("left")
	check(result.completed==["left"] and motion.get_pose("left").is_equal_approx(Basis.IDENTITY),"single hand recenters immediately without hold gate")
	check(error(motion.get_auto_tilt_frame("right"),right_frame)<0.00001 and motion.side_status("right").revision==right_revision,"left reset does not recapture right tilt")
	check((motion.get_auto_tilt_frame("left")*left.transposed()*Vector3.UP).distance_to(Vector3.UP)<0.00001,"adapter keeps measured pitch after recenter")
	# Real adapter must publish the deferred correction, without another L/R.
	var next_number:=13
	# Expire only the left reference while both sensor streams remain live.
	for i in 150:
		motion.clock_ms+=20;motion.fixture=snapshot(next_number,left,right);next_number+=1
		motion.fixture.sensors[0].accel_native=Vector3(NAN,0,0);motion.fixture.sensors[0].gyro_native=Vector3.UP
		motion._poll_motion()
	motion.request_recenter("left")
	var provisional: int=motion.side_status("left").revision
	right_revision=motion.side_status("right").revision
	var actual_left:=Basis(Vector3.RIGHT,-0.2)*Basis(Vector3.BACK,0.3)
	for i in 12:
		motion.clock_ms+=20;motion.fixture=snapshot(next_number,left,right);next_number+=1
		motion.fixture.sensors[0].accel_native=-(actual_left.transposed()*Vector3.UP)
		motion._poll_motion()
	check(motion.auto_tilt_details("left").source=="gravity" and not motion.auto_tilt_details("left").pending,"real adapter replaces held tilt when gravity becomes available")
	check(pitch_aligned(motion.get_auto_tilt_frame("left"),actual_left.transposed()*Vector3.UP),"real adapter actually applies the corrected vertical inclination")
	check(motion.side_status("left").revision>provisional and motion.side_status("right").revision==right_revision,"deferred correction invalidates only the corrected hand sweep")
	# Real adapter accepts deliberate moving snapshots on every button request.
	for i in 4:
		actual_left=Basis(Vector3.RIGHT,-0.4-i*0.15)
		motion.clock_ms+=20;motion.fixture=snapshot(next_number,left,right);next_number+=1
		motion.fixture.sensors[0].accel_native=-(actual_left.transposed()*Vector3.UP)*(0.6+i*0.4)
		motion.fixture.sensors[0].gyro_native=Vector3.UP
		motion._poll_motion()
		right_revision=motion.side_status("right").revision
		motion.request_recenter("left")
		check(motion.auto_tilt_status("left")=="ready" and not motion.auto_tilt_details("left").pending,"real moving recenter completes within the request")
		check(pitch_aligned(motion.get_auto_tilt_frame("left"),actual_left.transposed()*Vector3.UP),"real moving request replaces tilt immediately")
		check(motion.side_status("right").revision==right_revision,"moving left request leaves right sweep intact")
	motion.queue_free();await process_frame
	# Real scene: Y position modes remain active, no old-tip cut across capture.
	var game=load("res://game/BeepSaber_Game.tscn").instantiate();root.add_child(game)
	while not game._startup_intro.finished:await process_frame
	var bridge=game.get_node("SwitchAdapter");bridge.set_physics_process(false);bridge.set_process(false);bridge.previous_state=game.gamestate
	check(bridge.recenter_direction=="auto" and bridge.motion.auto_tilt_enabled,"default Auto activates its revision and sweep handling before any X press")
	var old_motion=bridge.motion;old_motion.set_process(false);old_motion.set_physics_process(false)
	var render:=RenderMotion.new();bridge.add_child(render);bridge.motion=render;bridge.recenter_direction="auto"
	var points: float=root.get_node("Scoreboard").points
	for saber in [game.left_saber,game.right_saber]:saber.set_physics_process(false)
	for visual in root.get_node("Settings").SABER_VISUALS:
		for saber in [game.left_saber,game.right_saber]:
			saber.set_saber(visual[1]);saber.saber_visual._show();saber.saber_visual._anim.advance(2.0)
		await process_frame
		for control in ["shoulder","dynamic","accel"]:
			bridge.control_mode=control;bridge.virtual_arm.reset();bridge.shoulder_compensation.reset();bridge.accel_height_assist.reset();bridge.rotation_history.clear()
			var grips: Dictionary={}
			var travel := {"left":0.0,"right":0.0}
			for i in range(30):
				for side in ["left","right"]:
					var sign_side: float=-1.0 if side=="left" else 1.0
					if i%10==0:
						render.frames[side]=Center.from_up((Basis(Vector3.RIGHT,-0.3-i*0.04)*Basis(Vector3.BACK,sign_side*0.4)).transposed()*Vector3.UP)
						render.revisions[side]+=1
					render.poses[side]=Basis(Vector3(1,2,3).normalized(),i*0.02)
				bridge._physics_process(1.0/60.0)
				for side in ["left","right"]:
					var saber=game.left_saber if side=="left" else game.right_saber
					var controller=game.left_controller if side=="left" else game.right_controller
					var grip: Vector3=saber.saber_visual.get_node("Hilt_Mesh").global_position
					if i==0:grips[side]=grip
					travel[side]=maxf(travel[side],grip.distance_to(grips[side]))
					if i%10==0:check(not controller.get_meta("switch_pose_valid") and saber.saber_end.distance_to(saber.saber_end_past)<0.00001,"auto frame update cannot sweep across an old tip")
					elif i%10>=3:check(controller.get_meta("switch_pose_valid") and controller.get_meta("switch_input_motion"),"continuous Auto movement remains eligible "+control)
			for side in ["left","right"]:check(travel[side]>0.02,"Auto permits visible grip travel in every Y mode "+side+control)
	check(root.get_node("Scoreboard").points==points,"automatic frame captures never grant points")
	check(bridge.RECENTER_DIRECTIONS==["auto","diagonal","up","forward","down"],"Auto first in X cycle")
	render.states.left="held"
	check(bridge._recenter_direction_name().contains("waiting"),"provisional held tilt is not presented as completed calibration")
	render.states.left="ready"
	check(not bridge._recenter_direction_name().contains("waiting"),"completed gravity calibration clears waiting label")
	await check_actual_controls(game,bridge)
	bridge.motion=old_motion;render.queue_free();game.menu.song_preview.stop();await create_timer(0.05).timeout;game.queue_free()
	for i in 5:await process_frame;await physics_frame
	print("AUTO_TILT_RESULT ",JSON.stringify({"checks":checks,"failures":failures,"hardware_verified":false,"continuous_gravity_correction":false}))
	quit(0 if failures.is_empty() else 1)

func check_centered_tilt() -> void:
	# A physical pitch about screen-right, with a lateral lean and arbitrary
	# yaw added, must recenter to the original SIGNED pitch, not its magnitude.
	for roll in [-85,-40,0,35,80]:
		var previous:=Basis.IDENTITY
		for degrees in range(-180,181):
			var pitch:=deg_to_rad(degrees)
			var physical:=Basis(Vector3.UP,0.7)*Basis(Vector3.BACK,deg_to_rad(roll))*Basis(Vector3.RIGHT,pitch)
			var frame:=Center.from_up(physical.transposed()*Vector3.UP)
			var expected:=Basis(Vector3.RIGHT,pitch)
			check(error(frame,expected)<0.00001,"backward, downward and forward pitch survive recenter with lateral lean")
			check(absf(frame.y.x)<0.00001 and frame.x.distance_to(Vector3.RIGHT)<0.00001,"horizontal center never reverses screen-right")
			if degrees>-180:check(error(frame,previous)<0.018,"signed pitch stays continuous through upright and old threshold")
			previous=frame
		var before:=Basis(Vector3.BACK,deg_to_rad(roll))*Basis(Vector3.RIGHT,PI-0.001)
		var after:=Basis(Vector3.BACK,deg_to_rad(roll))*Basis(Vector3.RIGHT,PI+0.001)
		check(error(Center.from_up(before.transposed()*Vector3.UP),Center.from_up(after.transposed()*Vector3.UP))<0.00201,"atan2 wrap does not flip the downward frame")
	# Independent vectors catch the original regression without deriving an
	# expectation from the same angle formula used in production.
	for fixture in [[Vector3(0,0.8,-0.6),Vector3(0,0.8,0.6)],
		[Vector3(0,-0.8,-0.6),Vector3(0,-0.8,0.6)],
		[Vector3(0.6,0.64,-0.48),Vector3(0,0.8,0.6)],
		[Vector3(-0.6,0.64,0.48),Vector3(0,0.8,-0.6)],
		[Vector3(0.6,0.8,0),Vector3.UP],[Vector3(-0.6,0.8,0),Vector3.UP]]:
		check(Center.from_up(fixture[0]).y.distance_to(fixture[1])<0.00001,"independent back/inward/down vectors retain signed pitch")
	# When the body right axis alone is vertical, gravity cannot determine
	# pitch. Keep the last capture and finish once pitch becomes observable.
	var center:=Center.new();warm(center,"left",Basis(Vector3.RIGHT,0.6))
	var prior:=center.frame("left")
	var sideways:=context(13,240,Basis.IDENTITY,Basis.IDENTITY,true,2)
	sideways.sample.accel_native=-Vector3.RIGHT
	center.observe("left",sideways)
	check(error(center.frame("left"),prior)<0.00001 and center.status("left")=="held" and center.details("left").pending,"unobservable sideways pitch holds the previous signed value")
	var revision:=center.revision("left")
	for i in 4:
		sideways.sample.sampling_number=14+i;sideways.observed_ms=260+i*20;center.observe("left",sideways)
	check(center.revision("left")==revision,"unobservable pitch does not clear the sweep every sample")
	var back:=context(18,340,Basis(Vector3.RIGHT,0.9),Basis.IDENTITY,true,2)
	center.observe("left",back)
	check(error(center.frame("left"),Basis(Vector3.RIGHT,0.9))<0.00001 and not center.details("left").pending,"observable backward pitch finishes pending capture once")

func tap(button: JoyButton) -> void:
	for pressed in [true,false]:
		var event:=InputEventJoypadButton.new();event.button_index=button;event.pressed=pressed
		Input.parse_input_event(event)
		await process_frame;await physics_frame

func feed(motion: TestMotion,up: Vector3,scale: float=1.0,turns: Vector3=Vector3.ZERO) -> void:
	motion.clock_ms=Time.get_ticks_msec()
	var number: int=int(motion.fixture.get("test_number",0))+1
	# Native fusion is deliberately unrelated to the expected visible tilt.
	motion.fixture=snapshot(number,Basis(Vector3.RIGHT,0.9),Basis(Vector3.BACK,0.3))
	motion.fixture.test_number=number
	for sensor in motion.fixture.sensors:
		sensor.accel_native=-up*scale
		sensor.angle_native=turns
		sensor.merge({"history_version":1,"history_numbers":PackedInt64Array([number]),
			"history_intervals_native":PackedInt64Array([5000000]),"history_angles":PackedVector3Array([turns]),
			"history_gyros":PackedVector3Array([Vector3.ZERO]),"history_directions":sensor.direction_raw9})
	motion._poll_motion()

func check_actual_controls(game,bridge) -> void:
	var render=bridge.motion
	var motion:=TestMotion.new();bridge.add_child(motion);bridge.motion=motion
	game.left_controller.configure_switch_haptics(motion,"left");game.right_controller.configure_switch_haptics(motion,"right")
	await game.start_map(game.menu._all_songs[0],game.menu._all_songs[0].difficulty_beatmaps[0])
	game._transition_game_state(game.gamestate_paused);bridge.previous_state=game.gamestate
	# Physical X through the input map, native history adapter and actual scene.
	var angle:=acos(0.8)
	var fixtures: Array=[
		[Vector3(0,0.8,-0.6),Basis(Vector3.RIGHT,angle)],
		[Vector3(0.6,0.8,0),Basis.IDENTITY],
		[Vector3(-0.6,0.8,0),Basis.IDENTITY],
		[Vector3(0,0.8,0.6),Basis(Vector3.RIGHT,-angle)],
		[Vector3(0,-0.8,0.6),Basis(Vector3.RIGHT,angle-PI)],
		[Vector3(0,-0.8,-0.6),Basis(Vector3.RIGHT,PI-angle)],
		[Vector3(0.6,0.64,-0.48),Basis(Vector3.RIGHT,angle)],
		[Vector3(-0.6,-0.64,-0.48),Basis(Vector3.RIGHT,PI-angle)]]
	for fixture in fixtures:
		var up: Vector3=fixture[0]
		var expected: Basis=fixture[1]
		feed(motion,up);bridge.recenter_direction="down"
		await tap(JOY_BUTTON_Y) # Physical Nintendo X.
		check(bridge.recenter_direction=="auto","physical X enters Auto with live native-history data")
		bridge._physics_process(1.0/60.0)
		for saber in [game.left_saber,game.right_saber]:
			var blade: Vector3=(saber.saber_visual.tip.global_position-saber.saber_visual.get_node("Hilt_Mesh").global_position).normalized()
			check(blade.distance_to((fixture[1] as Basis).y)<0.00001,"X centers visible blade without folding backward pitch forward")
		feed(motion,up,1.0,Vector3.RIGHT*(0.1/TAU));bridge._physics_process(1.0/60.0)
		for saber in [game.left_saber,game.right_saber]:
			var blade: Vector3=(saber.saber_visual.tip.global_position-saber.saber_visual.get_node("Hilt_Mesh").global_position).normalized()
			check(blade.distance_to((expected*Basis(Vector3.RIGHT,0.1)).y)<0.00001,"post-reset native gyro pitch follows the same physical fore/aft direction")
	# L/R cover the same physical fixtures, each hand and both visual endpoints.
	for fixture in fixtures:
		var up: Vector3=fixture[0]
		for side in ["left","right"]:
			var other: String="right" if side=="left" else "left"
			feed(motion,up)
			var revision: int=motion.side_status(other).revision
			await tap(JOY_BUTTON_LEFT_SHOULDER if side=="left" else JOY_BUTTON_RIGHT_SHOULDER)
			bridge._physics_process(1.0/60.0)
			var saber=game.left_saber if side=="left" else game.right_saber
			var blade: Vector3=(saber.saber_visual.tip.global_position-saber.saber_visual.get_node("Hilt_Mesh").global_position).normalized()
			check(blade.distance_to((fixture[1] as Basis).y)<0.00001,"L/R preserves visible signed pitch for backward, inward and downward grip")
			check(motion.side_status(other).revision==revision,"single-hand correction preserves other sweep revision")
			check(not saber.controller.get_meta("switch_pose_valid") and saber.saber_end.distance_to(saber.saber_end_past)<0.00001,"single-hand correction clears old tip sweep")
	# Centering is an action, not a permanent horizontal lock. Rotate about
	# physical world up after capture, then verify another L/R brings it back.
	for yaw in [-0.3,0.3]:
		feed(motion,Vector3(0,0.8,0.6));motion.request_recenter()
		var initial_turns: Vector3=motion.fixture.sensors[0].angle_native
		feed(motion,Vector3(0,0.8,0.6),1.0,initial_turns+Vector3(0,0.8,0.6)*(yaw/TAU))
		bridge._physics_process(1.0/60.0)
		var blade: Vector3=(game.left_saber.saber_visual.tip.global_position-game.left_saber.saber_visual.get_node("Hilt_Mesh").global_position).normalized()
		check(blade.distance_to(Basis(Vector3.UP,yaw)*Vector3(0,0.8,-0.6))<0.00001,"left/right native gyro remains free after recenter")
		await tap(JOY_BUTTON_LEFT_SHOULDER);bridge._physics_process(1.0/60.0)
		blade=(game.left_saber.saber_visual.tip.global_position-game.left_saber.saber_visual.get_node("Hilt_Mesh").global_position).normalized()
		check(blade.distance_to(Vector3(0,0.8,-0.6))<0.00001,"repeated L clears horizontal motion without losing elevation")
	# Position modes should match the original path for the same final pose.
	# Y changes neither the captured tilt nor the sensor neutral.
	feed(motion,Vector3.BACK);motion.request_recenter()
	bridge.control_mode="dynamic"
	var poses: Dictionary={}
	var neutral: Dictionary={}
	for side in ["left","right"]:poses[side]=motion.get_auto_tilt_frame(side);neutral[side]=motion.side_status(side).neutral_revision
	var grips: Dictionary={}
	var reference:=RenderMotion.new();bridge.add_child(reference)
	for control in ["accel","shoulder","dynamic"]:
		await tap(JOY_BUTTON_X) # Physical Nintendo Y.
		check(bridge.control_mode==control,"Y selects requested position mode inside Auto")
		bridge._physics_process(1.0/60.0)
		grips[control]=game.left_saber.saber_visual.get_node("Hilt_Mesh").global_position
		for side in ["left","right"]:
			check(error(motion.get_auto_tilt_frame(side),poses[side])<0.00001 and motion.side_status(side).neutral_revision==neutral[side],"Y retains tilt and neutral")
			var controller=game.left_controller if side=="left" else game.right_controller
			check(not controller.get_meta("switch_pose_valid"),"Y clears sweep before new position mode")
		var tip: Vector3=game.left_saber.saber_visual.tip.global_position
		for side in ["left","right"]:
			reference.poses[side]=motion.get_auto_tilt_frame(side)*motion.get_pose(side)
			reference.revisions[side]=motion.side_status(side).revision
		bridge.motion=reference;bridge.recenter_direction="up";bridge._physics_process(1.0/60.0)
		check(game.left_saber.saber_visual.get_node("Hilt_Mesh").global_position.distance_to(grips[control])<0.00001 and game.left_saber.saber_visual.tip.global_position.distance_to(tip)<0.00001,"Auto and original Y path agree at the same final pose "+control)
		bridge.motion=motion;bridge.recenter_direction="auto"
	check(grips.dynamic.y<grips.shoulder.y-0.01,"Auto Dynamic applies shoulder height rather than fixing grip")
	check(grips.accel.distance_to(grips.shoulder)<0.00001,"Auto Accel starts at original shoulder path before acceleration reference")
	await tap(JOY_BUTTON_X);check(bridge.control_mode=="accel","Y returns to acceleration mode")
	for i in 18:
		await create_timer(0.02).timeout;feed(motion,Vector3.BACK);bridge._physics_process(0.02)
	check(bridge.accel_status.left=="ready" and bridge.accel_status.right=="ready","Auto allows acceleration reference acquisition")
	var start: Vector3=game.left_saber.saber_visual.get_node("Hilt_Mesh").global_position
	var peak:=0.0
	for i in 10:
		await create_timer(0.02).timeout;feed(motion,Vector3.BACK,1.2);bridge._physics_process(0.02)
		peak=maxf(peak,game.left_saber.saber_visual.get_node("Hilt_Mesh").global_position.y-start.y)
		check(not game.left_controller.get_meta("switch_input_motion"),"Auto acceleration-only travel cannot open a cut gate")
	check(peak>0.005 and peak<=0.08001,"Auto Accel moves actual visible grip with bounded input")
	for side in ["left","right"]:check(error(motion.get_auto_tilt_frame(side),poses[side])<0.00001,"acceleration assist never recaptures tilt")
	bridge.motion=render;motion.queue_free();reference.queue_free()

func check_reacquisition(expired: bool) -> void:
	var center:=Center.new()
	var side: String="left" if expired else "right"
	var reported:=Basis(Vector3.RIGHT,-0.3)
	var physical:=Basis(Vector3.RIGHT,-1.0)*Basis(Vector3.BACK,0.2)
	warm(center,side,reported)
	var start: int=3000 if expired else 240
	var request:=context(13,start,reported,Basis.IDENTITY,true,2)
	request.sample.accel_native=Vector3(NAN,0,0);request.sample.gyro_native=Vector3.UP
	center.observe(side,request)
	check(center.status(side)=="held" and center.details(side).pending,"provisional tilt keeps calibration pending "+str(expired))
	var provisional_revision:=center.revision(side)
	for i in 3:
		var moving:=context(14+i,start+20*(i+1),reported,Basis.IDENTITY,true,2)
		moving.sample.accel_native=Vector3(NAN,0,0);moving.sample.gyro_native=Vector3.UP
		center.observe(side,moving)
	check(center.revision(side)==provisional_revision,"held fallback does not reframe every sample")
	for i in 12:
		# Native/gyro tilt remains biased, while gravity describes the actual hand.
		var quiet:=context(17+i,start+80+i*20,reported,Basis.IDENTITY,true,2)
		quiet.sample.accel_native=-(physical.transposed()*Vector3.UP)
		center.observe(side,quiet)
	check(center.status(side)=="ready" and not center.details(side).pending and center.details(side).source=="gravity","fresh gravity completes held/cached calibration without another button press")
	check(pitch_aligned(center.frame(side),physical.transposed()*Vector3.UP),"fresh gravity removes retained pitch bias and centers lateral lean")
	check(center.revision(side)==provisional_revision+1,"one completed gravity correction publishes one sweep discontinuity")
	var calibrated:=center.frame(side)
	for i in 12:center.observe(side,context(29+i,start+400+i*20,Basis(Vector3.RIGHT,0.5),Basis.IDENTITY,true,2))
	check(error(center.frame(side),calibrated)<0.00001,"completed solve does not become continuous acceleration-driven movement")

func check_immediate_recenter() -> void:
	# Fast music-game interaction: every explicit press overrides the last tilt,
	# even with rotation, varying magnitude and no quiet observation history.
	for side in ["left","right"]:
		var center:=Center.new()
		for i in 8:
			var actual:=Basis(Vector3.RIGHT,-1.2+i*0.18)*Basis(Vector3.BACK,0.2)
			var c:=context(i+1,i*20,Basis(Vector3.RIGHT,0.8),Basis.IDENTITY,true,i+1)
			c.sample.accel_native=-(actual.transposed()*Vector3.UP)*(0.4+i*0.3)
			c.sample.gyro_native=Vector3(1.0,0.2,0.3)
			var prior:=center.revision(side)
			center.observe(side,c)
			check(center.status(side)=="ready" and not center.details(side).pending,"explicit moving recenter applies on this sample")
			check(pitch_aligned(center.frame(side),actual.transposed()*Vector3.UP),"new press replaces previous tilt without stability veto")
			check(center.revision(side)>prior,"immediate capture clears previous sweep")
		# A second press may reuse the still-current sensor sample.
		var c:=context(8,140,Basis.IDENTITY,Basis.IDENTITY,true,9)
		c.sample.accel_native=Vector3.DOWN
		var prior:=center.revision(side)
		center.observe(side,c)
		check(center.status(side)=="ready" and center.revision(side)==prior+1,"same fresh sample can serve a new user recenter")
