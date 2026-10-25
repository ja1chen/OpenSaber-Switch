extends SceneTree
var checks := 0
var failures: Array[String] = []
var rotation
var driver
var map_class
var event_class
var initializer
var reports: Array = []
func check(ok: bool, label: String) -> void:
 checks+=1
 if not ok: failures.append(label);push_error(label)
func _initialize() -> void:
 call_deferred("run")
func step_tweens(seconds:float) -> void:
 for tween in get_processed_tweens(): tween.custom_step(seconds)
func run() -> void:
 rotation=load("res://switch_adapter/stage_rotation.gd")
 map_class=load("res://game/Map.gd")
 event_class=load("res://game/BeatmapInfo/EventInfo.gd")
 initializer=load("res://switch_adapter/stage_lighting.gd")
 driver=load("res://game/event_driver.tscn").instantiate();root.add_child(driver);driver.set_process(false)
 var fixture={"version":"3.3.0","lightRotationEventBoxGroups":[{"b":0,"g":0,"e":[{"f":{"f":1,"p":1,"t":0},"a":1,"l":[{"b":0,"r":0,"e":-1},{"b":4,"r":90,"e":0},{"b":8,"r":90,"p":1},{"b":12,"r":180,"e":3}]}]}]}
 var bpm=load("res://switch_adapter/beatmap_v4.gd")
 var timing=bpm.timeline({"version":"4.0.0","songFrequency":44100,"songSampleCount":176400,"bpmData":[{"si":0,"ei":88200,"sb":0,"eb":4},{"si":88200,"ei":176400,"sb":4,"eb":12}]},120.0)
 var timed=fixture.duplicate(true);timed.lightRotationEventBoxGroups[0].e[0].l=[{"b":0,"r":0,"e":-1},{"b":8,"r":90,"e":0}]
 var mapped=rotation.build(timed,timing)
 check(mapped.ok and is_equal_approx(rotation.sample(mapped.tracks[0],3),45),"V4 metadata/V3 gameplay shares AudioData time mapping")
 var spread=fixture.duplicate(true)
 spread.lightRotationEventBoxGroups[0].e[0].w=0.5
 spread.lightRotationEventBoxGroups[0].e[0].d=1
 spread.lightRotationEventBoxGroups[0].e[0].s=90
 spread.lightRotationEventBoxGroups[0].e[0].t=1
 spread.lightRotationEventBoxGroups[0].e[0].b=1
 var distributed=rotation.build(spread)
 check(distributed.ok and is_equal_approx(distributed.tracks[12][1].b,4.5),"wave beat distribution reaches final emitter at declared delay")
 check(is_equal_approx(distributed.tracks[12][1].r,180),"angle distribution includes first key when requested")
 var mirrored=fixture.duplicate(true)
 mirrored.lightRotationEventBoxGroups[0].e[0].r=1
 mirrored.lightRotationEventBoxGroups[0].e[0].l=[{"b":0,"r":0,"e":-1},{"b":4,"r":90,"e":0,"o":1,"l":1}]
 var inverted=rotation.build(mirrored)
 check(inverted.ok and is_equal_approx(rotation.sample(inverted.tracks[0],2),-225),"axis inversion also mirrors directed full turns")
 var original=JSON.stringify(fixture)
 var built:Dictionary=rotation.build(fixture)
 check(built.ok and built.tracks.size()==13 and built.keys==52,"V3 rotation boxes compile to fixed stage tracks")
 check(JSON.stringify(fixture)==original,"rotation compilation leaves source untouched")
 var track:Array=built.tracks[0]
 check(is_equal_approx(rotation.sample(track,2),45),"linear target interpolates before its timestamp")
 check(is_equal_approx(rotation.sample(track,4),90),"authored angle reached on target beat")
 check(is_equal_approx(rotation.sample(track,6),90),"extend preserves authored hold")
 check(is_equal_approx(rotation.sample(track,10),135),"quadratic in-out easing midpoint")
 check(rotation.filtered_indices({"f":2,"p":1,"t":3})==[1,4,7,10],"step and offset index filtering")
 check(rotation.filtered_indices({"f":1,"p":2,"t":1})==[7,8,9,10,11,12],"division index filtering")
 check(rotation.filtered_indices({"f":2,"p":1,"t":3,"r":1})==[10,7,4,1],"reverse distribution order")
 var report:Dictionary=initializer.initialize(driver,[],Color.RED,Color.BLUE,built)
 check(report.rotation_mode=="v3_boxes","V3 mode activates only when no legacy ring events")
 var ring=driver.ring_holder.get_child(0)
 driver.update_stage_beat(0);var first:Basis=ring.basis
 driver.update_stage_beat(2);check(not ring.basis.is_equal_approx(first),"actual ring transforms follow V3 beat")
 check(ring.basis.is_equal_approx(driver._ring_bases[0].rotated(Vector3.BACK,-PI/4)),"source clockwise rotation projects clockwise on the stage")
 var paused_pose:Basis=ring.basis;driver._process(30.0)
 check(ring.basis.is_equal_approx(paused_pose),"V3 motion does not advance while the song clock is paused")
 driver.update_stage_beat(4);var held:Basis=ring.basis
 driver.update_stage_beat(6);check(ring.basis.is_equal_approx(held),"actual ring respects authored hold")
 driver.update_stage_beat(2);check(not ring.basis.is_equal_approx(held),"seeking backwards samples timeline instead of accumulating rotation")
 var legacy:Array=[event_class.new(0,8,1,1)]
 report=initializer.initialize(driver,legacy,Color.RED,Color.BLUE,built)
 check(report.rotation_mode=="legacy" and driver._stage_rotation_tracks.is_empty(),"legacy rotation wins when both formats coexist")
 driver.process_event(legacy[0]);step_tweens(0.25)
 var old_tween:Tween=driver._ring_rotation_tween
 check(driver.ring_rot_speed>0,"old song pulse is active for leakage regression")
 initializer.initialize(driver,[],Color.RED,Color.BLUE,built)
 check(not old_tween.is_valid() and driver._ring_rotation_tween==null,"switch kills previous ring tween")
 driver.update_stage_beat(2);var new_pose:Basis=ring.basis
 step_tweens(3);driver._process(1.0)
 check(ring.basis.is_equal_approx(new_pose) and is_zero_approx(driver.ring_rot_speed),"expired previous pulse cannot modify next song")
 initializer.initialize(driver,legacy,Color.RED,Color.BLUE)
 driver.process_event(legacy[0]);var previous:Tween=driver._ring_rotation_tween
 driver.process_event(legacy[0])
 check(not previous.is_valid() and driver._ring_rotation_tween.is_valid(),"overlapping legacy pulses own exactly one tween")
 step_tweens(0.1);driver._process(0.1)
 driver.rings_in=true;driver.ring_rot_inv_dir=true
 driver.left_laser_anim_player.speed_scale=0
 initializer.initialize(driver,[],Color.RED,Color.BLUE)
 check(ring.basis.is_equal_approx(driver._ring_bases[0]) and not driver.rings_in and not driver.ring_rot_inv_dir and ring.position.is_equal_approx(driver._ring_positions[0]),"repeat restores authored initial ring state")
 check(is_equal_approx(driver.left_laser_anim_player.speed_scale,1),"song switch resets inherited laser stop speed")
 driver.disabled=true
 initializer.initialize(driver,[],Color.RED,Color.BLUE,built)
 first=ring.basis;driver.update_stage_beat(2)
 check(ring.basis.is_equal_approx(first) and not driver.ring_holder.visible,"disabled events do not animate boxes")
 driver.disabled=false
 # Mirror/loops and wave distributions are independent numerical expectations.
 var loops=fixture.duplicate(true);loops.lightRotationEventBoxGroups[0].e[0].l[1]={"b":4,"r":90,"o":1,"l":1,"e":0}
 var looped:Dictionary=rotation.build(loops)
 check(looped.ok and is_equal_approx(rotation.sample(looped.tracks[0],2),225),"loop count contributes full turns")
 var bad=fixture.duplicate(true);bad.lightRotationEventBoxGroups[0].e[0].l="bad"
 check(not rotation.build(bad).ok,"malformed rotation data fails cleanly")
 var precedence=fixture.duplicate(true);precedence.basicBeatmapEvents=[{"b":0,"et":8,"i":1}]
 check(rotation.build(precedence).tracks.is_empty(),"unused box projection is bypassed for authored legacy rings")
 # Optional actual-device JSON stays outside the PCK and source bundle.
 for arg in OS.get_cmdline_user_args():
  if not arg.begins_with("--fixtures="):continue
  var base=arg.trim_prefix("--fixtures=")
  for folder in ["map-2","map-3"]:
   var path=base.path_join(folder)+"/"
   var info=map_class.load_map_info(path);var diff=info.difficulty_beatmaps[0]
   var data=JSON.parse_string(FileAccess.get_file_as_string(path+diff.beatmap_filename))
   check(map_class.load_beatmap(info,diff,data),folder+" actual V3 map loads")
   check(not map_class.stage_rotation.get("tracks",[]).is_empty(),folder+" actual rotation compilation reaches Map model")
   initializer.initialize(driver,map_class.event_stack,Color.RED,Color.BLUE,map_class.stage_rotation)
   var moved=0
   for frame in 1800:
    var before:Array=[]
    for node in driver.ring_holder.get_children():
     if node is Node3D:before.append(node.basis)
    driver.update_stage_beat(frame/30.0)
    var i=0;var changed=false
    for node in driver.ring_holder.get_children():
     if node is Node3D:
      changed=changed or not node.basis.is_equal_approx(before[i]);i+=1
    if changed:moved+=1
   check(moved>30,folder+" previously stationary stage animates through actual first 60 beats")
   reports.append({"fixture":folder,"motion_frames_of_1800":moved,"source_groups":map_class.stage_rotation.source_groups,"compiled_keys":map_class.stage_rotation.keys})
 driver.queue_free();await process_frame
 print("STAGE_ROTATION_RESULT ",JSON.stringify({"checks":checks,"failures":failures,"replays":reports,"switch_verified":false}))
 quit(0 if failures.is_empty() else 1)
