extends RefCounted
## V4 is decoded in memory into the pinned player's V2 metadata/V3 objects.
## Source files are never rewritten. See game/docs/V4-SUPPORT.md for boundaries.
## Indexed-object approach informed by OpenSaberPlus (MIT); implementation here
## validates indices and includes independent lightshows and sample-based timing.

const MAX_JSON_BYTES := 8 * 1024 * 1024
const MAX_NODES := 250000
const MAX_LIGHTSHOW_NODES := 1000000
const UNUSED_LIGHT_ARRAYS := ["waypoints", "waypointsData", "indexFilters", "eventBoxGroups", "lightColorEventBoxes", "lightColorEvents", "lightRotationEventBoxes", "lightRotationEvents", "lightTranslationEventBoxes", "lightTranslationEvents", "fxEventBoxes", "floatFxEvents"]
const PLAYABLE := ["Standard", "OneSaber", "NoArrows", "Lawless"]
const RANKS := {"Easy": 1, "Normal": 3, "Hard": 5, "Expert": 7, "ExpertPlus": 9}

static func fail(message: String, code: String = "beatmap") -> Dictionary:
	return {"ok": false, "code": code, "error": message}

static func number(value: Variant) -> bool:
	return (value is int or value is float) and is_finite(float(value))

static func safe_reference(value: Variant) -> bool:
	if not value is String or value.is_empty() or value.length() > 240: return false
	if value.begins_with("/") or value.contains("\\") or value.contains(":"): return false
	for part in value.split("/"):
		if part.is_empty() or part.begins_with(".") or part.ends_with(".") or part.ends_with(" "): return false
	for character in value:
		if character.unicode_at(0) < 32: return false
	return true

static func validate_tree(data: Dictionary) -> Dictionary:
	var pending: Array = [data]
	var visited := 0
	while not pending.is_empty():
		visited += 1
		if visited > MAX_NODES: return fail("JSON contains too many elements.", "json_complexity")
		var node: Variant = pending.pop_back()
		if node is float and not is_finite(node): return fail("Non-finite JSON number.", "json")
		if node is Dictionary:
			for key in node:
				if key in ["requirements", "_requirements"] and (not node[key] is Array or not node[key].is_empty()):
					return fail("This difficulty requires unsupported mods.", "required_mod")
				pending.append(node[key])
		elif node is Array: pending.append_array(node)
	return {"ok": true}

static func compact_lightshow(data: Dictionary) -> Dictionary:
	# These official lighting arrays are not rendered by this player. Release
	# them immediately after bounded parsing, before traversing/retaining data.
	for key in UNUSED_LIGHT_ARRAYS:
		if not data.has(key): continue
		if not data[key] is Array: return fail("Expected an array: " + key)
		if key == "eventBoxGroups" and not data[key].is_empty(): data._switch_event_boxes_omitted = true
		data.erase(key)
	return {"ok":true, "data":data}

static func read_json(directory: String, filename: String, lightshow: bool = false) -> Dictionary:
	if not safe_reference(filename) or filename.get_extension().to_lower() not in ["dat", "json"]:
		return fail("Unsafe JSON reference: " + filename, "reference")
	var file := FileAccess.open(directory.path_join(filename), FileAccess.READ)
	if file == null: return fail("Referenced JSON file is missing: " + filename, "reference")
	if file.get_length() < 1 or file.get_length() > MAX_JSON_BYTES: return fail("JSON size exceeds loader bounds.", "json_size")
	var bytes := file.get_buffer(file.get_length())
	var text := bytes.get_string_from_utf8()
	if text.to_utf8_buffer() != bytes: return fail("JSON must use valid UTF-8.", "json")
	var depth := 0
	var nodes := 0
	var node_budget := MAX_LIGHTSHOW_NODES if lightshow else MAX_NODES
	var quoted := false
	var escaped := false
	for byte in bytes:
		if quoted:
			if escaped: escaped = false
			elif byte == 92: escaped = true
			elif byte == 34: quoted = false
		elif byte == 34: quoted = true
		elif byte in [123, 91]:
			nodes += 1
			depth += 1
			if depth > 48: return fail("JSON nesting exceeds loader bounds.", "json_depth")
		elif byte in [125, 93]: depth -= 1
		elif byte == 44: nodes += 1
		if nodes > node_budget: return fail("JSON contains too many elements: " + filename, "json_complexity")
	var json := JSON.new()
	if json.parse(text) != OK or not json.data is Dictionary: return fail("Invalid JSON object: " + filename, "json")
	if lightshow:
		var compact := compact_lightshow(json.data)
		if not compact.ok: return compact
	var result := validate_tree(json.data)
	if result.ok: result.data = json.data
	return result

static func metadata(source: Dictionary) -> Dictionary:
	if source.has("_version") or source.get("version") not in ["4.0.0", "4.0.1"]:
		return fail("Unsupported or conflicting Info.dat version.", "unsupported_version")
	var valid := validate_tree(source)
	if not valid.ok: return valid
	if not source.get("song") is Dictionary or not source.get("audio") is Dictionary:
		return fail("V4 Info.dat needs song and audio objects.", "metadata")
	var song: Dictionary = source.song
	var audio: Dictionary = source.audio
	if not song.get("title") is String or song.title.strip_edges().is_empty(): return fail("Missing song title.", "metadata")
	for key in ["title", "subTitle", "author"]:
		if song.has(key) and (not song[key] is String or song[key].length() > 4096): return fail("Invalid song text.", "metadata")
	if not number(audio.get("bpm")) or audio.bpm <= 0 or audio.bpm > 10000: return fail("V4 audio.bpm must be positive.", "metadata")
	for key in ["previewStartTime", "previewDuration", "songDuration"]:
		if audio.has(key) and (not number(audio[key]) or audio[key] < 0): return fail("Invalid audio timing.", "metadata")
	for value in [audio.get("songFilename"), source.get("coverImageFilename", ""), audio.get("audioDataFilename", ""), source.get("songPreviewFilename", "")]:
		if value != "" and not safe_reference(value): return fail("Unsafe V4 file reference.", "reference")
	if not safe_reference(audio.get("songFilename")): return fail("Missing song audio reference.", "reference")
	if not source.get("difficultyBeatmaps") is Array or source.difficultyBeatmaps.size() > 512: return fail("Invalid V4 difficulty list.", "metadata")
	var diffs: Array = []
	var extras: Array = []
	var authors: Array[String] = []
	var skipped := 0
	for item in source.difficultyBeatmaps:
		if not item is Dictionary: return fail("Invalid difficulty object.", "metadata")
		if item.get("characteristic", "Standard") not in PLAYABLE:
			skipped += 1
			continue
		if not item.get("difficulty") is String or item.difficulty.is_empty(): return fail("Missing difficulty name.", "metadata")
		if not safe_reference(item.get("beatmapDataFilename")): return fail("Unsafe beatmap reference.", "reference")
		var light: Variant = item.get("lightshowDataFilename", "")
		if light != "" and not safe_reference(light): return fail("Unsafe lightshow reference.", "reference")
		for key in ["noteJumpMovementSpeed", "noteJumpStartBeatOffset"]:
			if item.has(key) and not number(item[key]): return fail("Invalid note jump metadata.", "metadata")
		var custom: Variant = item.get("customData", {})
		if not custom is Dictionary: return fail("Invalid difficulty customData.", "metadata")
		custom = custom.duplicate(true)
		if custom.get("difficultyLabel") is String: custom._difficultyLabel = custom.difficultyLabel
		var characteristic: String = item.get("characteristic", "Standard")
		if characteristic != "Standard": custom._difficultyLabel = str(custom.get("_difficultyLabel", item.difficulty)) + " (" + characteristic + ")"
		diffs.append({"_difficulty": item.difficulty, "_difficultyRank": RANKS.get(item.difficulty, 0), "_beatmapFilename": item.beatmapDataFilename, "_noteJumpMovementSpeed": item.get("noteJumpMovementSpeed", 10), "_noteJumpStartBeatOffset": item.get("noteJumpStartBeatOffset", 0), "_customData": custom})
		extras.append({"lightshow": light, "characteristic": characteristic})
		var beatmap_authors: Variant = item.get("beatmapAuthors", {})
		if beatmap_authors is Dictionary and beatmap_authors.get("mappers", []) is Array:
			for author in beatmap_authors.get("mappers", []):
				if author is String and not authors.has(author): authors.append(author)
	if diffs.is_empty(): return fail("No supported playable difficulties.", "unsupported_characteristic")
	var info := {"_version": "2.1.0", "_songName": song.title, "_songSubName": song.get("subTitle", ""), "_songAuthorName": song.get("author", ""), "_levelAuthorName": ", ".join(authors), "_beatsPerMinute": audio.bpm, "_songFilename": audio.songFilename, "_coverImageFilename": source.get("coverImageFilename", ""), "_previewStartTime": audio.get("previewStartTime", 0), "_previewDuration": audio.get("previewDuration", 0), "_difficultyBeatmapSets": [{"_beatmapCharacteristicName": "Standard", "_difficultyBeatmaps": diffs}], "_customData": source.get("customData", {})}
	return {"ok": true, "info": info, "audio_data": audio.get("audioDataFilename", ""), "preview": source.get("songPreviewFilename", ""), "extras": extras, "skipped": skipped}

static func timeline(audio: Dictionary, bpm: float) -> Dictionary:
	if not number(bpm) or bpm <= 0: return fail("Invalid base BPM.", "audio_data")
	if audio.is_empty(): return {"ok": true, "regions": [], "bpm": bpm}
	var valid := validate_tree(audio)
	if not valid.ok: return valid
	if audio.get("version") != "4.0.0": return fail("Unsupported AudioData version.", "unsupported_version")
	if not number(audio.get("songFrequency")) or audio.songFrequency <= 0 or audio.songFrequency > 384000: return fail("Invalid audio sample rate.", "audio_data")
	if not number(audio.get("songSampleCount")) or audio.songSampleCount <= 0: return fail("Invalid audio sample count.", "audio_data")
	if not audio.get("bpmData") is Array or audio.bpmData.is_empty(): return fail("AudioData needs BPM regions.", "audio_data")
	var regions: Array = []
	for region in audio.bpmData:
		if not region is Dictionary: return fail("Invalid BPM region.", "audio_data")
		region = region.duplicate()
		for key in ["si", "ei", "sb", "eb"]:
			if not number(region.get(key, 0)): return fail("Invalid BPM region bounds.", "audio_data")
			region[key] = region.get(key, 0)
		if region.si < 0 or region.ei <= region.si or region.ei > audio.songSampleCount or region.eb <= region.sb: return fail("Empty or reversed BPM region.", "audio_data")
		if not regions.is_empty():
			var previous: Dictionary = regions[-1]
			if absf(region.sb - previous.eb) > 0.001 or region.si != previous.ei: return fail("BPM regions must be contiguous and ordered.", "audio_data")
		regions.append(region)
	return {"ok": true, "regions": regions, "frequency": float(audio.songFrequency), "bpm": bpm}

static func mapped_beat(beat: float, clock: Dictionary) -> float:
	var regions: Array = clock.regions
	if regions.is_empty(): return beat
	var low := 0
	var high := regions.size() - 1
	while low < high:
		var mid := (low + high + 1) >> 1
		if float(regions[mid].sb) <= beat: low = mid
		else: high = mid - 1
	var region: Dictionary = regions[low]
	var sample: float = region.si + (beat - region.sb) * (region.ei - region.si) / (region.eb - region.sb)
	return sample / clock.frequency * clock.bpm / 60.0

static func arrays(data: Dictionary, keys: Array) -> Dictionary:
	for key in keys:
		if not data.get(key, []) is Array: return fail("Expected an array: " + key)
		for item in data.get(key, []):
			if not item is Dictionary: return fail("Expected an object in: " + key)
			for field in item:
				if field in ["b", "r", "i", "x", "y", "c", "d", "a", "w", "h", "hb", "tb", "hr", "tr", "hi", "ti", "ai", "ci", "m", "tm", "tx", "ty", "s", "t", "f", "p", "e"] and (not number(item[field]) or absf(float(item[field])) > 10000000): return fail("Invalid or excessive object number in: " + key)
	return {"ok": true}

static func indexed(data: Dictionary, table: String, index: Variant) -> Dictionary:
	if not number(index) or index != int(index) or index < 0 or index >= data.get(table, []).size(): return fail("Invalid metadata index: " + table)
	return {"ok": true, "data": data[table][int(index)]}

static func rotation_free(item: Dictionary) -> bool:
	for key in ["r", "hr", "tr"]:
		if item.get(key, 0) != 0: return false
	return true

static func ordered(items: Array, key: String) -> void:
	for i in items.size(): items[i]._order = i
	items.sort_custom(func(a: Dictionary, b: Dictionary) -> bool: return a[key] < b[key] if a[key] != b[key] else a._order < b._order)
	for item in items: item.erase("_order")

static func decode_beatmap(data: Dictionary, audio: Dictionary, light: Dictionary, bpm: float) -> Dictionary:
	var clock := timeline(audio, bpm)
	if not clock.ok: return clock
	var valid := validate_tree(data)
	if not valid.ok: return valid
	if data.has("_version") and data.has("version"): return fail("Conflicting beatmap versions.", "unsupported_version")
	var version: String = str(data.get("version", data.get("_version", "")))
	if version not in ["4.0.0", "4.1.0"]:
		if not version.begins_with("2.") and not version.begins_with("3."): return fail("Unsupported beatmap version.", "unsupported_version")
		return retime_legacy(data, clock)
	valid = arrays(data, ["colorNotes", "colorNotesData", "bombNotes", "bombNotesData", "obstacles", "obstaclesData", "arcs", "arcsData", "chains", "chainsData", "spawnRotations", "spawnRotationsData", "njsEvents", "njsEventData"])
	if not valid.ok: return valid
	for note in data.get("colorNotesData", []):
		if (note.get("c", 0) != 0 and note.get("c", 0) != 1) or note.get("d", 0) < 0 or note.get("d", 0) > 8 or note.get("d", 0) != int(note.get("d", 0)): return fail("Invalid note metadata color/direction.")
	if not data.get("spawnRotations", []).is_empty(): return fail("Rotation beatmaps are unsupported.", "unsupported_characteristic")
	if not data.get("njsEvents", []).is_empty(): return fail("Dynamic NJS is not supported.", "unsupported_feature")
	var slice_budget := 0
	var result := {"version": "3.3.0", "colorNotes": [], "bombNotes": [], "obstacles": [], "sliders": [], "burstSliders": [], "basicBeatmapEvents": []}
	for key in ["colorNotes", "bombNotes", "obstacles"]:
		for item in data.get(key, []):
			if not rotation_free(item): return fail("Rotation lanes are unsupported.", "unsupported_characteristic")
			var record := indexed(data, key + "Data", item.get("i", 0))
			if not record.ok: return record
			var object: Dictionary = record.data.duplicate(true)
			object.b = mapped_beat(float(item.get("b", 0)), clock)
			if key == "colorNotes":
				if (object.get("c", 0) != 0 and object.get("c", 0) != 1) or object.get("d", 0) < 0 or object.get("d", 0) > 8: return fail("Invalid note color/direction.")
				object.c = object.get("c", 0) # V4 omitted fields mean zero, V3's default color is -1.
			if key == "obstacles":
				if object.get("d", 0) < 0: return fail("Negative obstacle duration.")
				object.d = mapped_beat(float(item.get("b", 0)) + float(object.get("d", 0)), clock) - object.b
			result[key].append(object)
	for key in ["arcs", "chains"]:
		for item in data.get(key, []):
			if not rotation_free(item): return fail("Rotation lanes are unsupported.", "unsupported_characteristic")
			var head := indexed(data, "colorNotesData", item.get("hi" if key == "arcs" else "i", 0))
			var record := indexed(data, key + "Data", item.get("ai" if key == "arcs" else "ci", 0))
			if not head.ok: return head
			if not record.ok: return record
			var source: Dictionary = record.data
			var object := {"b": mapped_beat(float(item.get("hb", 0)), clock), "tb": mapped_beat(float(item.get("tb", 0)), clock), "x": head.data.get("x", 0), "y": head.data.get("y", 0), "c": head.data.get("c", 0), "d": head.data.get("d", 0)}
			if object.tb < object.b: return fail("Tail precedes head.")
			if key == "arcs":
				var tail := indexed(data, "colorNotesData", item.get("ti", 0))
				if not tail.ok: return tail
				object.merge({"tx": tail.data.get("x", 0), "ty": tail.data.get("y", 0), "tc": tail.data.get("d", 0), "mu": source.get("m", 1), "tmu": source.get("tm", 1), "m": source.get("a", 0)})
				result.sliders.append(object)
			else:
				if source.get("c", 0) < 1 or source.get("c", 0) > 1024 or source.get("c", 0) != int(source.get("c", 0)) or source.get("s", 1) <= 0: return fail("Invalid chain slice count/squish.")
				object.merge({"tx": source.get("tx", 0), "ty": source.get("ty", 0), "sc": source.get("c", 0), "s": source.get("s", 1)})
				slice_budget += int(object.sc)
				if slice_budget > 100000: return fail("Chain expansion exceeds object budget.")
				object._slice_beats = slice_times(float(item.get("hb", 0)), float(item.get("tb", 0)), int(object.sc), float(object.s), clock)
				result.burstSliders.append(object)
	var lighting := convert_lightshow(light, clock)
	if not lighting.ok: return lighting
	result.basicBeatmapEvents = lighting.events
	for key in ["colorNotes", "bombNotes", "obstacles", "basicBeatmapEvents"]: ordered(result[key], "b")
	for key in ["sliders", "burstSliders"]: ordered(result[key], "b")
	return {"ok": true, "data": result, "warnings": lighting.warnings}

static func slice_times(head: float, tail: float, count: int, squish: float, clock: Dictionary) -> Array:
	var beats: Array = []
	for i in count:
		beats.append(mapped_beat(lerpf(head, tail, float(i) / maxf(1.0, count - 1.0) * squish), clock))
	return beats

static func convert_lightshow(light: Dictionary, clock: Dictionary) -> Dictionary:
	if light.is_empty(): return {"ok": true, "events": [], "warnings": ["No independent lightshow; using stage ambience."]}
	var valid := validate_tree(light)
	if not valid.ok: return valid
	if light.get("version") != "4.0.0": return fail("Unsupported lightshow version.", "unsupported_version")
	valid = arrays(light, ["basicEvents", "basicEventsData", "colorBoostEvents", "colorBoostEventsData"])
	if not valid.ok: return valid
	var events: Array = []
	for item in light.get("basicEvents", []):
		var record := indexed(light, "basicEventsData", item.get("i", 0))
		if not record.ok: return record
		events.append({"b": mapped_beat(float(item.get("b", 0)), clock), "et": record.data.get("t", 0), "i": record.data.get("i", 0), "f": record.data.get("f", 1)})
	var warnings: Array = []
	if not light.get("eventBoxGroups", []) is Array: return fail("Expected an array: eventBoxGroups")
	if light.get("_switch_event_boxes_omitted", false) or not light.get("eventBoxGroups", []).is_empty(): warnings.append("Event-box lighting is not rendered; unassigned channels retain stage ambience.")
	if not light.get("colorBoostEvents", []).is_empty(): warnings.append("Color boost is not rendered by this stage.")
	return {"ok": true, "events": events, "warnings": warnings}

static func retime_legacy(data: Dictionary, clock: Dictionary) -> Dictionary:
	# V4 Info.dat may point to V2/V3 gameplay. Their embedded lighting remains
	# authoritative; V4 AudioData maps all their times to the same audio clock.
	var output: Dictionary = data.duplicate(true)
	var v2 := data.has("_version")
	var keys := ["_notes", "_obstacles", "_events", "_sliders"] if v2 else ["colorNotes", "bombNotes", "obstacles", "basicBeatmapEvents", "sliders", "burstSliders"]
	for key in keys:
		if not output.get(key, []) is Array: return fail("Invalid legacy object list.")
		for object in output.get(key, []):
			if not object is Dictionary: return fail("Invalid legacy object.")
			var time_key := "_time" if v2 else "b"
			var tail_key := "_tailTime" if v2 else "tb"
			if key == "_sliders": time_key = "_headTime"
			if not number(object.get(time_key, 0)): return fail("Invalid legacy beat.")
			var beat := float(object.get(time_key, 0))
			object[time_key] = mapped_beat(beat, clock)
			if key in ["obstacles", "_obstacles"]:
				var duration_key := "_duration" if v2 else "d"
				if not number(object.get(duration_key, 0)): return fail("Invalid legacy duration.")
				object[duration_key] = mapped_beat(beat + float(object.get(duration_key, 0)), clock) - object[time_key]
			if key in ["_sliders", "sliders", "burstSliders"]:
				if not number(object.get(tail_key, 0)): return fail("Invalid legacy tail.")
				var tail := float(object.get(tail_key, 0))
				object[tail_key] = mapped_beat(tail, clock)
				if key == "burstSliders":
					if not number(object.get("sc", 0)) or object.get("sc", 0) < 1 or object.get("sc", 0) > 1024: return fail("Invalid legacy chain slice count.")
					object._slice_beats = slice_times(beat, tail, int(object.sc), float(object.get("s", 1)), clock)
		ordered(output.get(key, []), "_headTime" if key == "_sliders" else ("_time" if v2 else "b"))
	return {"ok": true, "data": output, "warnings": [], "rotation_clock": clock}

static func prepare(directory: String, data: Dictionary, audio_filename: String, light_filename: String, bpm: float) -> Dictionary:
	var audio: Dictionary = {}
	var light: Dictionary = {}
	if not audio_filename.is_empty():
		var loaded := read_json(directory, audio_filename)
		if not loaded.ok: return loaded
		audio = loaded.data
	# V2/V3 have embedded lights, even when referenced by V4 Info.dat.
	if str(data.get("version", "")).begins_with("4.") and not light_filename.is_empty():
		var loaded := read_json(directory, light_filename, true)
		if not loaded.ok: return loaded
		light = loaded.data
	return decode_beatmap(data, audio, light, bpm)
