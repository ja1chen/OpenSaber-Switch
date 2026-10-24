extends SceneTree
## Original scene/camera/assets only. Synthetic input, static original cubes.
## No network APIs. This script is a visual fixture, not a gameplay/runtime edit.
const OUT := "/workspace/scratch/ac0c01ec848a/switch-arm-integration/evidence035/render"
class FixtureMotion:
	extends Node
	var pose:=Basis.IDENTITY
	var revision:=1
	func get_pose(_side: String) -> Basis: return pose
	func side_status(_side: String) -> Dictionary: return {"ready":true,"revision":revision,"status":"VISUAL FIXTURE"}
	func request_recenter(_side: String="") -> Dictionary:
		pose=Basis.IDENTITY;revision+=1
		return {"completed":["left","right"]}
	func stop_rumble(_side: String="") -> void: pass
	func set_haptics_paused(_value: bool) -> void: pass
	func set_motion_paused(_value: bool) -> void: pass
	func request_rumble(_side: String,_strength: float,_duration: float) -> bool: return false
	func is_rumbling(_side: String) -> bool: return false
var game
var bridge
var motion:=FixtureMotion.new()
var records: Array=[]
func _initialize() -> void:
	Engine.max_fps=60
	call_deferred("run")
func vector(v: Vector3) -> Array: return [v.x,v.y,v.z]
func transform_record(t: Transform3D) -> Dictionary:
	return {"origin":vector(t.origin),"basis_columns":[vector(t.basis.x),vector(t.basis.y),vector(t.basis.z)]}
func shot(label: String) -> void:
	await RenderingServer.frame_post_draw
	var image:=root.get_texture().get_image()
	if image==null or image.is_empty():
		push_error("RENDER_EMPTY "+label);quit(1);return
	var path:=OUT+"/"+label+".png"
	var error:=image.save_png(path)
	if error!=OK: push_error("RENDER_SAVE_FAILED "+path);quit(1);return
	var record: Dictionary={"label":label,"png":path,"width":image.get_width(),"height":image.get_height(),"input_basis":transform_record(Transform3D(motion.pose,Vector3.ZERO)),"camera":transform_record(game.get_node("XROrigin3D/XRCamera3D").global_transform),"hands":{}}
	for side: String in ["left","right"]:
		var controller=game.left_controller if side=="left" else game.right_controller
		var saber=game.left_saber if side=="left" else game.right_saber
		record.hands[side]={"grip_local":transform_record(controller.transform),"grip_world":transform_record(controller.global_transform),"saber_world":transform_record(saber.global_transform),"tip_world":vector(saber.saber_visual.tip.global_position)}
	records.append(record)
	FileAccess.open(OUT+"/transforms.json",FileAccess.WRITE).store_string(JSON.stringify({"synthetic_input":true,"original_scene":true,"records":records},"  "))
	print("ARM_RENDER_SAVED "+JSON.stringify(record))
func run() -> void:
	if DisplayServer.get_name()=="headless":
		push_error("Graphical display required; refusing to call a headless dummy image verified.");quit(2);return
	DirAccess.make_dir_recursive_absolute(OUT)
	game=load("res://game/BeepSaber_Game.tscn").instantiate()
	root.add_child(game)
	await create_timer(2.0).timeout
	bridge=game.get_node("SwitchAdapter")
	var old=bridge.motion
	bridge.motion=motion;bridge.add_child(motion);old.queue_free()
	var info=game.menu._all_songs[0]
	game.start_map(info,info.difficulty_beatmaps[0])
	await physics_frame
	game.set_process(false);game.set_physics_process(false)
	game.song_player.stop()
	# Freeze normal track advancement/scoring only for repeatable visual poses.
	root.get_node("Scoreboard").paused=true
	for child in game.track.get_children():
		if child.has_method("clear_from_track"): child.clear_from_track()
	for row in 3:
		for col in 4:
			var cube=root.get_node("GlobalReferences").cube_pool.acquire()
			if cube.get_parent(): cube.get_parent().remove_child(cube)
			game.track.add_child(cube)
			cube.spawn(load("res://game/BeatmapInfo/ColorNoteInfo.gd").new(.35,col,row,col%2,8,0),0)
			cube.speed=0
	for saber in [game.left_saber,game.right_saber]: saber._show()
	await create_timer(1.0).timeout
	for item in [["01-neutral",Basis.IDENTITY],["02-left",Basis(Vector3.BACK,.65)],["03-right",Basis(Vector3.BACK,-.65)],["04-up",Basis(Vector3.RIGHT,.65)],["05-down",Basis(Vector3.RIGHT,-.65)]]:
		motion.pose=item[1];motion.revision+=1
		await create_timer(.65).timeout
		await shot(item[0])
	# Six actual intermediate rendered poses, not an interpolated/generated video.
	motion.pose=Basis(Vector3.BACK,.65);motion.revision+=1
	await create_timer(.5).timeout
	for index in 6:
		motion.pose=Basis(Vector3.BACK,.65-1.3*float(index)/5.0)
		await create_timer(.1).timeout
		await shot("motion-%02d"%index)
	print("ARM_RENDER_COMPLETE "+str(records.size())+" images; synthetic fixture, not hardware comfort QA")
	bridge.request_exit()
