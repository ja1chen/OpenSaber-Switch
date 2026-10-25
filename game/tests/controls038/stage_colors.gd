extends SceneTree
var checks:=0
var failures:Array[String]=[]
func check(ok:bool,label:String):
	checks+=1
	if not ok:failures.append(label);push_error(label)
func _initialize():call_deferred("run")
func run():
	var colors=load("res://switch_adapter/stage_colors.gd")
	var rotation=load("res://switch_adapter/stage_rotation.gd")
	var lighting=load("res://switch_adapter/stage_lighting.gd")
	var event=load("res://game/BeatmapInfo/EventInfo.gd")
	var fixture={"version":"3.0.0","lightColorEventBoxGroups":[{"b":0,"g":0,"e":[{"e":[{"b":0,"i":0,"c":0,"s":1},{"b":4,"i":1,"c":1,"s":2},{"b":8,"i":2,"c":-1,"s":0},{"b":12,"i":0,"c":2,"s":0.5}]}]}]}
	var source=JSON.stringify(fixture)
	var built=colors.build(fixture)
	check(built.ok and built.tracks.size()==13 and built.channels.size()==5,"V3 colors reach fixed rings and lighting channels")
	check(JSON.stringify(fixture)==source,"source JSON remains unchanged")
	var track=built.tracks[0]
	check(colors.sample(track,0,Color.RED,Color.BLUE).is_equal_approx(Color.RED),"instant primary color")
	check(colors.sample(track,2,Color.RED,Color.BLUE).is_equal_approx(Color(0.5,0,1)),"linear color and brightness interpolation")
	check(colors.sample(track,10,Color.RED,Color.BLUE).is_equal_approx(Color(0,0,2)),"extend preserves previous color and brightness")
	check(colors.sample(track,12,Color.RED,Color.BLUE).is_equal_approx(Color(0.5,0.5,0.5)),"instant white uses authored brightness")
	var spread=fixture.duplicate(true)
	spread.lightColorEventBoxGroups[0].e[0].w=0.5
	spread.lightColorEventBoxGroups[0].e[0].r=1
	spread.lightColorEventBoxGroups[0].e[0].b=1
	var wave=colors.build(spread)
	check(is_equal_approx(wave.tracks[12][0].b,0.5) and is_equal_approx(wave.tracks[12][0].s,2),"wave beat and brightness distributions affect final source emitter")
	var strobed=fixture.duplicate(true)
	strobed.lightColorEventBoxGroups[0].e[0].e=[{"b":0,"c":0,"s":1,"f":4},{"b":4,"c":1,"s":1}]
	var strobe=colors.build(strobed)
	check(colors.sample(strobe.tracks[0],0.05,Color.RED,Color.BLUE).v>0.9 and colors.sample(strobe.tracks[0],0.2,Color.RED,Color.BLUE).v==0,"bounded beat-domain strobe alternates without wall-clock timer")
	var decoder=load("res://switch_adapter/beatmap_v4.gd")
	var clock=decoder.timeline({"version":"4.0.0","songFrequency":44100,"songSampleCount":176400,"bpmData":[{"si":0,"ei":88200,"sb":0,"eb":4},{"si":88200,"ei":176400,"sb":4,"eb":12}]},120)
	var timed=fixture.duplicate(true);timed.lightColorEventBoxGroups[0].e[0].e=[{"b":0,"c":0,"s":1},{"b":8,"i":1,"c":1,"s":1}]
	var mapped=colors.build(timed,[],clock)
	check(colors.sample(mapped.tracks[0],3,Color.RED,Color.BLUE).is_equal_approx(Color(0.5,0,0.5)),"V4 metadata with V3 lighting maps AudioData timing once")
	var rotations={"version":"3.0.0","lightRotationEventBoxGroups":[{"b":0,"g":0,"e":[{"l":[{"b":0,"r":0},{"b":1,"r":10,"e":0}]}]},{"b":0,"g":9,"e":[{"l":[{"b":0,"r":0},{"b":8,"r":180,"e":0}]}]}]}
	var moved=rotation.build(rotations)
	check(moved.mapping[0].group==9,"sustained authored motion reaches nearest ring before numeric group zero")
	var driver=load("res://game/event_driver.tscn").instantiate();root.add_child(driver);driver.set_process(false)
	var original=driver.ring_holder.get_child(0).material_override
	lighting.initialize(driver,[],Color.RED,Color.BLUE,moved,built)
	driver.update_stage_beat(2)
	var ring=driver.ring_holder.get_child(0)
	check(ring.material_override!=original and ring.material_override.albedo_color.is_equal_approx(Color(0.5,0,1)+Color(original.albedo_color.r,original.albedo_color.g,original.albedo_color.b,0)),"actual ring material receives authored bright colors")
	var held:Color=ring.material_override.albedo_color
	driver._process(10)
	check(ring.material_override.albedo_color==held,"paused chart clock holds colors")
	driver.update_stage_beat(0)
	check(ring.material_override.albedo_color.is_equal_approx(Color.RED+Color(original.albedo_color.r,original.albedo_color.g,original.albedo_color.b,0)),"backward seek restores earlier color")
	var basic:Array=[event.new(0,0,5,1)]
	lighting.initialize(driver,basic,Color.RED,Color.BLUE,moved,built)
	driver.process_event(basic[0]);driver.update_stage_beat(4)
	check(driver.diagonal_lasers_material.albedo_color==Color.RED,"authored basic light channel wins over projected color boxes")
	lighting.initialize(driver,[],Color.RED,Color.BLUE)
	check(ring.material_override==original and driver._stage_color_tracks.is_empty(),"next song restores original materials and clears box colors")
	var legacy:Array=[event.new(0,8,1,1)]
	lighting.initialize(driver,legacy,Color.RED,Color.BLUE)
	driver.process_event(legacy[0])
	for tween in get_processed_tweens():tween.custom_step(0.1)
	driver._process(0.1)
	var pose:Basis=ring.basis;driver.update_stage_beat(8)
	check(ring.basis.is_equal_approx(pose),"per-frame stage clock cannot reset legacy pulse rotation")
	driver.disabled=true
	lighting.initialize(driver,[],Color.RED,Color.BLUE,moved,built)
	check(not driver.ring_holder.visible and driver._stage_color_tracks.is_empty(),"events-off setting disables projected colors")
	var bad=fixture.duplicate(true);bad.lightColorEventBoxGroups[0].e[0].e[0].s=NAN
	check(not colors.build(bad).ok,"non-finite lighting rejected")
	bad=fixture.duplicate(true);bad.lightColorEventBoxGroups[0].e[0].f={"f":9}
	check(not colors.build(bad).ok,"unsupported filter rejected cleanly")
	print("STAGE_COLORS_RESULT ",JSON.stringify({"checks":checks,"failures":failures,"hardware_verified":false}))
	driver.queue_free();await process_frame;quit(0 if failures.is_empty() else 1)
