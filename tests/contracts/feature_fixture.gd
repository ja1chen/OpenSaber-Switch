extends SceneTree
var game
var failures: Array[String] = []
var seen := {"Bomb":false,"Wall":false,"Arc":false,"ChainLink":false}
var checks := 0
func _initialize() -> void:
	Engine.max_fps = 120
	call_deferred("run")
func check(value: bool, label: String) -> void:
	checks += 1
	if not value:
		failures.append(label)
		push_error("CHECK_FAIL "+label)
func run() -> void:
	game = load("res://game/BeepSaber_Game.tscn").instantiate()
	root.add_child(game)
	await create_timer(1.0).timeout
	var info = game.menu._all_songs[0]
	var diff = info.difficulty_beatmaps[0]
	game.start_map(info,diff)
	var fixture = JSON.parse_string(JSON.stringify({
		"version":"3.3.0",
		"colorNotes":[{"b":4,"x":0,"y":2,"c":0,"d":1},{"b":8,"x":3,"y":1,"c":1,"d":0}],
		"bombNotes":[{"b":5,"x":1,"y":1}],
		"obstacles":[{"b":6,"x":0,"y":0,"d":2,"w":1,"h":5}],
		"sliders":[{"b":4,"x":0,"y":2,"c":0,"d":1,"mu":1,"tb":6,"tx":1,"ty":1,"tc":1,"tmu":1,"m":0}],
		"burstSliders":[{"b":8,"x":3,"y":1,"c":1,"d":0,"tb":9,"tx":2,"ty":2,"sc":4,"s":1}],
		"basicBeatmapEvents":[{"b":1,"et":0,"i":1,"f":1}]
	}))
	var map = load("res://game/Map.gd")
	check(map.load_beatmap(info,diff,fixture),"original v3 loader accepts authored feature fixture")
	check(map.note_stack.size()==2 and map.bomb_stack.size()==1 and map.obstacle_stack.size()==1 and map.arc_stack.size()==1 and map.chain_stack.size()==1,"all original map feature stacks retained")
	var until = Time.get_ticks_msec()+6500
	while Time.get_ticks_msec()<until:
		for node in game.track.get_children():
			var script = node.get_script()
			if not script: continue
			var kind = script.resource_path.get_file().get_basename()
			if seen.has(kind) and (kind!="ChainLink" or node.mi.visible): seen[kind]=true
		await process_frame
	for kind in seen: check(seen[kind],"original "+kind+" scene spawned")
	var bridge = game.get_node("SwitchAdapter")
	var key := InputEventKey.new()
	key.physical_keycode = KEY_J
	key.pressed = true
	Input.parse_input_event(key)
	await create_timer(0.5).timeout
	check(bridge.body_x < -0.9,"virtual body can dodge one outer lane")
	key = InputEventKey.new();key.physical_keycode=KEY_J;Input.parse_input_event(key)
	key = InputEventKey.new();key.physical_keycode=KEY_K;key.pressed=true;Input.parse_input_event(key)
	await create_timer(0.4).timeout
	check(bridge.body_y < -0.6,"virtual body can duck below high wall")
	key = InputEventKey.new();key.physical_keycode=KEY_K;Input.parse_input_event(key)
	game._main_menu_button()
	await create_timer(0.4).timeout
	check(abs(bridge.body_x)<0.01 and abs(bridge.body_y)<0.01,"menu resets virtual body without changing sensor pose")
	var result={"test":"authored v3 feature fixture","seen":seen,"checks":checks,"failures":failures,"hardware_verified":false}
	print("FEATURE_RESULT "+JSON.stringify(result))
	FileAccess.open("user://feature_fixture.json",FileAccess.WRITE).store_string(JSON.stringify(result,"  "))
	bridge.request_exit()
