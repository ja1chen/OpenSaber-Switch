extends SceneTree
var failures: Array[String] = []
var records: Array[Dictionary] = []

func _initialize() -> void:
	call_deferred("run")

func run() -> void:
	var args := OS.get_cmdline_user_args()
	if args.size() != 1:
		push_error("Supply the canonical bridge script path")
		quit(2)
		return
	var source := FileAccess.get_file_as_string(args[0])
	var begin := source.find("func _process(dt: float) -> void:")
	var end := source.find("\nfunc ", begin + 1)
	if begin < 0 or end < 0:
		quit(2)
		return
	# Execute the actual complete _process body, not a duplicated visibility rule.
	# Surrounding scene services are inert test doubles: no network/audio/input.
	var body := source.substr(begin,end-begin)
	var stub := """extends Node
class GameDouble extends RefCounted:
	var gamestate: String = "menu"
	var gamestate_mapselection: String = "menu"
	var gamestate_playing: String = "playing"
	var gamestate_paused: String = "paused"
	var gamestate_settings: String = "settings"
	var gamestate_mapcomplete: String = "result"
	var gamestate_newhighscore: String = "record"
	var map_source_dialogs = Control.new()
	var highscore_keyboard = Control.new()
	var main_menu
	var highscore_canvas
	var song_player
	var menu
var initialized = true
var game: GameDouble = GameDouble.new()
var motion
var panels = []
var lan_panel
var catalog_button
var upload_button
var catalog_panel
var online_keyboard
var keyboard_purpose
var source_canvas
var catalog_canvas
var hint
var feedback
var flash
var diagnostic = false
var frame_count = 0
var frame_sum = 0.0
var frame_max = 0.0
var diagnostic_time = 0.0
var audio_log_elapsed = 0.0
var frame_text = ""
var last_feedback_msec = 0
func _local_upload_busy(): return false
"""
	var script := GDScript.new()
	script.source_code = stub + body
	if script.reload() != OK:
		quit(2)
		return
	var bridge = script.new()
	root.add_child(bridge)
	bridge.set_process(false)
	bridge.add_child(bridge.game.map_source_dialogs)
	bridge.add_child(bridge.game.highscore_keyboard)
	bridge.game.map_source_dialogs.hide()
	bridge.game.highscore_keyboard.hide()
	var motion_script := GDScript.new()
	motion_script.source_code = "extends RefCounted\nfunc side_status(_side): return {\"status\":\"ready\"}\n"
	assert(motion_script.reload() == OK)
	bridge.motion = motion_script.new()
	bridge.lan_panel = {"visible":false}
	bridge.catalog_panel = {"_download_active":false, "downloading":[], "_install_thread":null}
	bridge.online_keyboard = {"visible":false}
	for property in ["hint", "keyboard_purpose", "feedback"]:
		var label := Label.new()
		bridge.add_child(label)
		bridge.set(property,label)
	for property in ["catalog_button", "upload_button"]:
		var button := Button.new()
		bridge.add_child(button)
		bridge.set(property,button)
	bridge.flash = ColorRect.new()
	bridge.add_child(bridge.flash)
	var points := Label.new()
	var combo := Label.new()
	bridge.add_child(points)
	bridge.add_child(combo)
	points.text = "12345"
	combo.text = "x8"
	var transitions := [
		["initial menu","menu",true], ["start song","playing",false],
		["continue playing","playing",false], ["pause","paused",true],
		["resume countdown (still paused)","paused",true], ["resume playing","playing",false],
		["pause before retry","paused",true], ["retry","playing",false],
		["new record input","record",true], ["result","result",true],
		["retry from result","playing",false], ["return to menu","menu",true],
		["settings","settings",true], ["menu again","menu",true],
		["next song","playing",false], ["pause again","paused",true]
	]
	for row in transitions:
		bridge.game.gamestate = row[1]
		bridge._process(1.0/60.0)
		var passed: bool = bridge.hint.visible == row[2]
		if not passed: failures.append(row[0])
		records.append({"flow":row[0], "expected":row[2], "actual":bridge.hint.visible, "pass":passed})
		if not points.visible or not combo.visible or points.text != "12345" or combo.text != "x8":
			failures.append(row[0]+": score/combo changed")
	print("HINT_RESULT "+JSON.stringify({"source":args[0], "process_body_sha256":body.sha256_text(), "flows":records, "failures":failures, "scope":"actual process method with scene-service doubles; not full game/device QA"}))
	bridge.free()
	quit(0 if failures.is_empty() else 1)
