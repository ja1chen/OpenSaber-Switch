extends SceneTree
var checks := 0
var failures: Array[String] = []
func check(ok: bool, label: String):
	checks += 1
	if not ok: failures.append(label); push_error(label)
func write(path: String, text: String):
	var file := FileAccess.open(path, FileAccess.WRITE); file.store_string(text); file.close()
func _initialize(): call_deferred("run")
func run():
	var decoder = load("res://switch_adapter/beatmap_v4.gd")
	var installer = load("res://switch_adapter/safe_song_install.gd").new()
	var directory := "user://light-budget"
	DirAccess.make_dir_recursive_absolute(directory)
	var light := {"version":"4.0.0", "basicEvents":[{"b":1,"i":0}], "basicEventsData":[{"t":0,"i":1,"f":1}], "eventBoxGroups":[{}], "lightColorEvents":[]}
	for i in 60000: light.lightColorEvents.append({"b":i,"i":0,"x":0,"y":0})
	var text := JSON.stringify(light)
	write(directory.path_join("light.dat"), text)
	var generic = decoder.read_json(directory, "light.dat")
	check(not generic.ok and generic.code == "json_complexity", "gameplay/general JSON keeps original node limit")
	var result = decoder.read_json(directory, "light.dat", true)
	check(result.ok, "normal dense lighting may exceed old generic limit")
	if result.ok:
		check(result.data.basicEvents.size() == 1 and result.data.basicEventsData[0].i == 1, "retain exact playable basic events and tables")
		check(not result.data.has("lightColorEvents") and not result.data.has("eventBoxGroups"), "unused dense arrays not retained")
		check(result.data.get("_switch_event_boxes_omitted", false), "event-box compatibility warning retained")
	var staged = installer._parse_json(text.to_utf8_buffer(), "fixture light", true)
	check(staged.ok and staged.data.basicEvents.size() == 1, "installer uses same lighting budget and compact representation")
	staged = installer._parse_json(text.to_utf8_buffer(), "fixture gameplay")
	check(not staged.ok and staged.code == "json_complexity", "installer still bounds gameplay JSON")
	light.customData = {"_requirements":["UnsupportedMod"]}
	text = JSON.stringify(light); write(directory.path_join("required.dat"), text)
	result = decoder.read_json(directory, "required.dat", true)
	check(not result.ok and result.code == "required_mod", "compaction cannot drop required-mod declaration")
	staged = installer._parse_json(text.to_utf8_buffer(), "fixture requirements", true)
	check(not staged.ok and staged.code == "required_mod", "installer retains required-mod rejection")
	var too_large := '{"version":"4.0.0","lightColorEvents":[' + "0,".repeat(1000001) + '0]}'
	write(directory.path_join("over.dat"), too_large)
	result = decoder.read_json(directory, "over.dat", true)
	check(not result.ok and result.code == "json_complexity", "lighting limit remains finite before parsing")
	check(not decoder.compact_lightshow({"eventBoxGroups":"bad"}).ok, "invalid ignored-array structure still rejected")
	print("V4_LIGHT_BUDGET_RESULT " + JSON.stringify({"checks":checks,"failures":failures,"hardware_verified":false}))
	quit(0 if failures.is_empty() else 1)
