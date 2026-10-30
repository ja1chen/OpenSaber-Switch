extends SceneTree
var failures: Array[String] = []
var checks := 0
func _initialize() -> void:
	call_deferred("run")
func check(value: bool,label: String) -> void:
	checks += 1
	if not value:
		failures.append(label)
		push_error("CHECK_FAIL "+label)
func run() -> void:
	var expected = JSON.parse_string(FileAccess.get_file_as_string(get_script().resource_path.get_base_dir()+"/../fixtures/pcm_expected.json"))
	var game = load("res://game/BeepSaber_Game.tscn").instantiate()
	root.add_child(game)
	await create_timer(1.0).timeout
	check(game.menu._all_songs.size()==3,"packed original discovery lists all authored songs")
	check(game.event_driver.get_script().can_instantiate(),"original EventDriver compiles under native feature profile")
	check(is_equal_approx(float(game.event_driver.sphere_material.get_shader_parameter("contrast")),1.0),"original OpenGL background contrast branch retained")
	var map = load("res://game/Map.gd")
	var audio = load("res://switch_adapter/audio_loader.gd")
	for info in game.menu._all_songs:
		var id = info.filepath.trim_suffix("/").get_file()
		var stream = audio.load_song(info.filepath+info.song_filename)
		check(stream is AudioStreamWAV,"packed audio is PCM-compatible WAV resource")
		check(stream.format==AudioStreamWAV.FORMAT_16_BITS and not stream.stereo and stream.mix_rate==22050,"packed audio stays mono 22050 PCM16, not QOA")
		check(stream.data.size() == expected[id].frames*2,"packed sample length unchanged")
		var hash := HashingContext.new()
		hash.start(HashingContext.HASH_SHA256)
		hash.update(stream.data)
		check(hash.finish().hex_encode()==expected[id].sha256,"packed PCM bit-identical to source clean mix")
		for diff in info.difficulty_beatmaps:
			var data = JSON.parse_string(FileAccess.get_file_as_string(info.filepath+diff.beatmap_filename))
			check(map.load_beatmap(info,diff,data),"packed beatmap loads")
			check(map.note_stack.size()==data._notes.size(),"packed beatmap preserves all notes")
	check(ClassDB.class_exists("CSGPolygon3D"),"host feature fixture supports original Arc scene class")
	print("PACKED_RESULT "+JSON.stringify({"checks":checks,"failures":failures,"source_fallback":false,"audio_listened":false,"hardware_verified":false}))
	game.get_node("SwitchAdapter").request_exit()
