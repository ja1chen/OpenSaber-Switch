extends SceneTree

var checks := 0
var failures: Array[String] = []
var decoder
var map_class
var map_info_class
var fixtures := ""
var directory := "user://v4-regression/"

func check(ok: bool, label: String) -> void:
	checks += 1
	if not ok:
		failures.append(label)
		push_error(label)

func read(name: String) -> Dictionary:
	return JSON.parse_string(FileAccess.get_file_as_string(fixtures.path_join(name)))

func _initialize() -> void:
	create_timer(90).timeout.connect(func(): check(false, "V4 regression did not complete"); finish())
	fixtures = get_script().resource_path.get_base_dir().get_base_dir().get_base_dir().path_join("fixtures/v4")
	call_deferred("run")

func run() -> void:
	decoder = load("res://switch_adapter/beatmap_v4.gd")
	map_class = load("res://game/Map.gd")
	map_info_class = load("res://game/BeatmapInfo/MapInfo.gd")
	var source := read("Info.dat")
	var data := read("Easy.dat")
	var audio := read("AudioData.dat")
	var lights := read("Lightshow.dat")
	var unchanged := JSON.stringify([source, data, audio, lights])
	var info = map_info_class.new_v4(source, directory)
	check(info != null, "V4 metadata creates game MapInfo")
	if info == null: finish(); return
	check(info.song_name == "V4 Original Fixture" and info.beats_per_minute == 120, "title and correct bpm field")
	check(info.song_filename == "song.wav", "main audio never replaced by preview.wav")
	check(info.audio_data_filename == "AudioData.dat", "audio-data reference retained")
	check(info.difficulty_beatmaps[0].lightshow_filename == "Lightshow.dat", "difficulty lightshow reference retained")
	check(info.difficulty_beatmaps[0].difficulty_rank == 7, "difficulty rank mapped")
	DirAccess.make_dir_recursive_absolute(directory)
	for name in ["Info.dat", "Easy.dat", "AudioData.dat", "Lightshow.dat"]:
		var file := FileAccess.open(directory + name, FileAccess.WRITE)
		file.store_string(JSON.stringify(read(name)))
		file.close()
	check(map_class.load_map_info(directory) != null, "actual discovery entry accepts V4 metadata")
	var decoded: Dictionary = decoder.decode_beatmap(data, audio, lights, 120.0)
	check(decoded.ok, "all indexed object types decode: " + str(decoded.get("error", "")))
	if not decoded.ok: finish(); return
	check(decoded.data.colorNotes.size() == 4, "note count preserved")
	check(decoded.data.bombNotes.size() == 1 and decoded.data.obstacles.size() == 1, "bomb/wall counts preserved")
	check(decoded.data.sliders.size() == 1 and decoded.data.burstSliders.size() == 1, "arc/chain counts preserved")
	var notes: Array = decoded.data.colorNotes
	check(notes[0].b == 0 and notes[1].b == 4 and notes[2].b == 6 and notes[3].b == 8, "unsorted beats become audio-time ordered")
	check(notes[0].c == 0 and notes[0].x == 0, "omitted zero index and color decode correctly")
	check(notes[2].x == 3 and notes[2].c == 1 and notes[2].a == 15, "shared note data supplies position/color/angle")
	check(decoded.data.obstacles[0].b == 2 and decoded.data.obstacles[0].d == 4, "wall duration maps both ends across tempo change")
	var arc: Dictionary = decoded.data.sliders[0]
	check(arc.b == 4 and arc.tb == 6 and arc.tc == 6, "arc endpoint time and tail direction preserved")
	check(is_equal_approx(arc.mu, 1.2) and is_equal_approx(arc.tmu, 1.4) and arc.m == 2, "arc control data preserved")
	var chain: Dictionary = decoded.data.burstSliders[0]
	check(chain.b == 6 and chain.tb == 8 and chain.sc == 4 and chain.tx == 1, "chain endpoint time and slices preserved")
	var crossing := data.duplicate(true)
	crossing.chains[0].hb = 2
	crossing.chains[0].tb = 8
	crossing.chainsData[0].c = 4
	crossing.chainsData[0].s = 1.0
	var crossing_result: Dictionary = decoder.decode_beatmap(crossing, audio, lights, 120.0)
	check(crossing_result.ok and crossing_result.data.burstSliders[0]._slice_beats == [2.0, 4.0, 5.0, 6.0], "each chain slice maps separately across BPM boundary")
	check(decoded.data.basicBeatmapEvents[0].b == 6 and decoded.data.basicBeatmapEvents[0].i == 0 and decoded.data.basicBeatmapEvents[1].i == 5, "equal-time independent lights preserve authored order")
	check(map_class.load_beatmap(info, info.difficulty_beatmaps[0], data), "actual Map.load_beatmap adapter succeeds")
	check(map_class.note_stack.size() == 4 and map_class.note_stack[-1].beat == 0, "game stack count and next-note order")
	check(map_class.note_stack[1].beat == 6 and map_class.arc_stack[0].tail_cut_direction == 6, "actual game model timing and arc tail direction")
	check(map_class.event_stack.size() == 3 and map_class.event_stack[-1].value == 0, "actual event stack uses independent lights")
	check(JSON.stringify([source, data, audio, lights]) == unchanged, "decoder does not mutate any source dictionary")
	var omitted := audio.duplicate(true)
	omitted.bpmData[0].erase("si"); omitted.bpmData[0].erase("sb")
	check(decoder.timeline(omitted, 120.0).ok, "omitted zero BPM-region values supported")
	var clock: Dictionary = decoder.timeline(audio, 120.0)
	for point in [[0,0], [2,2], [4,4], [8,6], [12,8], [16,10], [-2,-2]]:
		check(is_equal_approx(decoder.mapped_beat(point[0], clock), point[1]), "piecewise sample clock " + str(point[0]))
	# Explicit sample offset must remain audible time, not be discarded as beat zero.
	var shifted := audio.duplicate(true)
	shifted.songSampleCount += 4410
	for region in shifted.bpmData:
		region.si += 4410; region.ei += 4410
	var shifted_clock: Dictionary = decoder.timeline(shifted, 120.0)
	check(shifted_clock.ok and is_equal_approx(decoder.mapped_beat(0, shifted_clock), 0.2), "sample offset preserved")
	# One metadata file can contain supported and rotation-only difficulties.
	var mixed := source.duplicate(true)
	mixed.difficultyBeatmaps.append({"characteristic": "360Degree", "difficulty": "Expert", "beatmapDataFilename": "rotation.dat"})
	var mixed_info = map_info_class.new_v4(mixed, directory)
	check(mixed_info != null and mixed_info.difficulty_beatmaps.size() == 1, "mixed song retains playable difficulty")
	var one := source.duplicate(true); one.difficultyBeatmaps[0].characteristic = "OneSaber"
	var one_info = map_info_class.new_v4(one, directory)
	check(one_info.difficulty_beatmaps[0].characteristic == "OneSaber" and one_info.difficulty_beatmaps[0].custom_name.contains("OneSaber"), "characteristic visible in difficulty label")
	var future := data.duplicate(true); future.version = "4.1.0"
	check(decoder.decode_beatmap(future, audio, lights, 120.0).ok, "V4.1 without dynamic NJS supported")
	var no_lights: Dictionary = decoder.decode_beatmap(data, audio, {}, 120.0)
	check(no_lights.ok and no_lights.data.basicBeatmapEvents.is_empty() and not no_lights.warnings.is_empty(), "missing optional lightshow uses ambience with diagnostic")
	var boxes := lights.duplicate(true); boxes.eventBoxGroups = [{"b": 0}]
	check(not decoder.decode_beatmap(data, audio, boxes, 120.0).warnings.is_empty(), "event box limitation reported")
	# Legacy gameplay inside V4 metadata uses the same clock and embedded lights.
	var legacy3 := {"version": "3.3.0", "colorNotes": [{"b": 8, "c": 1}], "obstacles": [{"b": 2, "d": 6}], "sliders": [{"b": 4, "tb": 8}], "burstSliders": [{"b": 8, "tb": 12, "sc": 4, "s": 1}], "basicBeatmapEvents": [{"b": 8, "et": 1, "i": 5}]}
	var legacy_result: Dictionary = decoder.decode_beatmap(legacy3, audio, {}, 120.0)
	check(legacy_result.ok and legacy_result.data.colorNotes[0].b == 6 and legacy_result.data.basicBeatmapEvents[0].b == 6, "V3 hybrid notes and embedded lights share audio clock: " + str(legacy_result.get("error", "")))
	if not legacy_result.ok: finish(); return
	check(legacy_result.data.obstacles[0].d == 4 and legacy_result.data.sliders[0].tb == 6, "V3 hybrid wall/arc spans mapped")
	var legacy2 := {"_version": "2.6.0", "_notes": [{"_time": 8, "_type": 0}], "_obstacles": [{"_time": 2, "_duration": 6}], "_sliders": [{"_headTime": 4, "_tailTime": 8}], "_events": [{"_time": 8}]}
	legacy_result = decoder.decode_beatmap(legacy2, audio, {}, 120.0)
	check(legacy_result.ok and legacy_result.data._notes[0]._time == 6 and legacy_result.data._obstacles[0]._duration == 4 and legacy_result.data._sliders[0]._tailTime == 6, "V2 hybrid uses correct legacy field names")
	# Legacy-only songs still go directly through the pinned parser.
	var old_info = map_info_class.new_v2({"_version": "2.1.0", "_beatsPerMinute": 120, "_difficultyBeatmapSets": [{"_difficultyBeatmaps": [{"_difficulty": "Easy"}]}]}, directory)
	check(map_class.load_beatmap(old_info, old_info.difficulty_beatmaps[0], legacy3) and map_class.note_stack[0].beat == 8, "V3 ordinary song keeps original timing")
	check(map_class.load_beatmap(old_info, old_info.difficulty_beatmaps[0], legacy2) and map_class.note_stack[0].beat == 8, "V2 ordinary song keeps original timing")
	var invalid := data.duplicate(true); invalid.colorNotes[0].i = 999
	check(not map_class.load_beatmap(info, info.difficulty_beatmaps[0], invalid), "invalid index fails actual loader")
	check(map_class.note_stack.is_empty() and map_class.event_stack.is_empty() and map_class.arc_stack.is_empty() and map_class.chain_stack.is_empty() and map_class.bomb_stack.is_empty() and map_class.obstacle_stack.is_empty(), "failure cannot reuse previous gameplay or lights")
	check(not map_class.last_load_error.is_empty(), "failure supplies player-facing reason")
	for table in ["colorNotes", "bombNotes", "obstacles"]:
		for bad_index in [-1, 0.5, "0", 999]:
			invalid = data.duplicate(true); invalid[table][0].i = bad_index
			check(not decoder.decode_beatmap(invalid, audio, lights, 120.0).ok, "bad index refused: " + table + str(bad_index))
	for property in ["songFrequency", "songSampleCount"]:
		invalid = audio.duplicate(true); invalid[property] = 0
		check(not decoder.timeline(invalid, 120.0).ok, "invalid audio property " + property)
	invalid = audio.duplicate(true); invalid.bpmData[1].sb = 3
	check(not decoder.timeline(invalid, 120.0).ok, "overlapping beat regions refused")
	invalid = audio.duplicate(true); invalid.bpmData.reverse()
	check(not decoder.timeline(invalid, 120.0).ok, "unsorted regions refused")
	invalid = data.duplicate(true); invalid.colorNotes[0].r = 15
	check(not decoder.decode_beatmap(invalid, audio, lights, 120.0).ok, "rotation lanes refused")
	invalid = data.duplicate(true); invalid.njsEvents = [{"b": 1}]
	check(not decoder.decode_beatmap(invalid, audio, lights, 120.0).ok, "dynamic NJS refused")
	invalid = lights.duplicate(true); invalid.basicEvents[0].i = 999
	check(not decoder.decode_beatmap(data, audio, invalid, 120.0).ok, "invalid independent light index refused")
	invalid = lights.duplicate(true); invalid.eventBoxGroups = true
	check(not decoder.decode_beatmap(data, audio, invalid, 120.0).ok, "malformed optional lighting fails without a runtime exception")
	check(not decoder.prepare(directory, data, "../outside.dat", "", 120.0).ok, "runtime path escape refused")
	# Exercise actual scene transition / stage initialization with self-authored audio.
	var game = load("res://game/BeepSaber_Game.tscn").instantiate(); root.add_child(game)
	while not game._startup_loading.finished: await process_frame
	game.set_physics_process(false)
	var silence := AudioStreamWAV.new()
	silence.format = AudioStreamWAV.FORMAT_16_BITS
	silence.mix_rate = 8000
	var samples := PackedByteArray(); samples.resize(160000); samples.fill(0)
	silence.data = samples
	check(silence.save_to_wav(ProjectSettings.globalize_path(directory + "song.wav")) == OK, "self-authored test audio written")
	var file: FileAccess
	await game.start_map(info, info.difficulty_beatmaps[0])
	check(game.gamestate == game.gamestate_playing and map_class.note_stack.size() == 4, "V4 scene enters playable state with all objects")
	check(game.song_player.stream != null and game._render_preparation.last_report.success, "V4 audio and preparation complete")
	check(map_class.load_beatmap(info, info.difficulty_beatmaps[0], crossing), "crossing chain loads actual game model")
	check(map_class.chain_stack[0].slice_beats == [2.0, 4.0, 5.0, 6.0], "chain timing array survives model construction")
	var link = game.get_node("ChainLinkPool").acquire()
	link.spawn(map_class.chain_stack[0], 0.0, Vector2.ZERO, Vector2.ONE, Vector2.UP, 2)
	check(link.beat == 5.0, "actual pooled chain link uses per-slice arrival time")
	link.clear_from_track()
	await game.start_map(info, info.difficulty_beatmaps[0])
	check(map_class.event_stack.size() == 3 and map_class.note_stack.size() == 4, "repeated V4 loads reset rather than accumulate objects")
	game._main_menu_button()
	var broken := data.duplicate(true); broken.colorNotes[0].i = 999
	file = FileAccess.open(directory + "Easy.dat", FileAccess.WRITE)
	file.store_string(JSON.stringify(broken)); file.close()
	await game.start_map(info, info.difficulty_beatmaps[0])
	check(game.gamestate == game.gamestate_mapselection and not game._map_start_in_progress, "bad V4 stays in menu and releases loading lock")
	check(game._render_preparation._label.text.contains("Invalid metadata index"), "bad V4 shows concrete failure in song menu")
	check(map_class.note_stack.is_empty() and map_class.event_stack.is_empty(), "scene failure clears all previous objects")
	game.queue_free()
	await process_frame; await process_frame; await process_frame
	call_deferred("finish")

func finish() -> void:
	print("V4_BEATMAP_RESULT ", JSON.stringify({"checks": checks, "failures": failures, "switch_verified": false}))
	quit(0 if failures.is_empty() else 1)
