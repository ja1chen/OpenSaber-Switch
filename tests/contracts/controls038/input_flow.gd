extends SceneTree
var game
var bridge
var failures: Array[String]=[]
var checks:=0
func check(ok: bool,label: String) -> void:
 checks+=1
 if not ok: failures.append(label);push_error(label)
func frames(n: int=2) -> void:
 for i in n: await process_frame;await physics_frame
func button(index: int,pressed: bool) -> void:
 var event:=InputEventJoypadButton.new();event.button_index=index;event.pressed=pressed
 Input.parse_input_event(event);await frames()
func tap(index: int) -> void:
 await button(index,true);await button(index,false)
func _initialize() -> void: call_deferred("run")
func run() -> void:
 game=load("res://game/BeepSaber_Game.tscn").instantiate();root.add_child(game);await frames(50)
 bridge=game.get_node("SwitchAdapter")
 check(bridge.control_mode=="dynamic","default dynamic")
 check(bridge.motion.gyro_pose_enabled,"relative gyro pose defaults on")
 await tap(JOY_BUTTON_Y);check(bridge.motion.gyro_pose_enabled and bridge.recenter_direction=="auto","physical X does not change center in menu")
 check(not FileAccess.file_exists("res://switch_adapter/control_mode_panel.gd"),"mode dialog removed from actual PCK")
 var actions: Array[String]=[]
 for action in InputMap.get_actions():
  for event in InputMap.action_get_events(action):
   if event is InputEventJoypadButton and event.button_index==JOY_BUTTON_X: actions.append(action)
 check(not InputMap.has_action("switch_control_mode"),"gameplay mode toggle is removed")
 check(actions==["ui_colorpicker_delete_preset"],"Y remains available to menu-specific actions")
 check(bridge.control_mode=="dynamic","Y does not change control mode in song menu")
 check(not bridge.hint.visible,"menu hint hidden")
 bridge.open_catalog_sources();await frames();await tap(JOY_BUTTON_X);check(bridge.control_mode=="dynamic","Y ignored online")
 game.show_MapSourceDialogs(false)
 # Y has no gameplay mode action, even if held across a state change.
 await button(JOY_BUTTON_X,true)
 await game.start_map(game.menu._all_songs[0],game.menu._all_songs[0].difficulty_beatmaps[0]);await frames(8)
 check(bridge.control_mode=="dynamic","held menu Y does not switch at song start")
 await button(JOY_BUTTON_X,true);check(bridge.control_mode=="dynamic","duplicate held Y ignored")
 await button(JOY_BUTTON_X,false);await button(JOY_BUTTON_X,true)
 check(bridge.control_mode=="dynamic","fresh Y does not change the automatic mode during gameplay")
 check(game.gamestate==game.gamestate_playing and not bridge.hint.visible,"Y does not pause or show instructions")
 await button(JOY_BUTTON_X,true);check(bridge.control_mode=="dynamic","held Y does not change the automatic mode")
 var echo:=InputEventKey.new();echo.physical_keycode=KEY_Y;echo.pressed=true;echo.echo=true;Input.parse_input_event(echo);await frames()
 check(bridge.control_mode=="dynamic","Y key repeat cannot change the automatic mode")
 echo.pressed=false;echo.echo=false;Input.parse_input_event(echo);await frames()
 await button(JOY_BUTTON_X,false);await tap(JOY_BUTTON_X);check(bridge.control_mode=="dynamic","repeated Y remains inactive in gameplay")
 bridge.position_origin=Vector2(0.5,0.4)
 await button(JOY_BUTTON_Y,true)
 check(bridge.motion.gyro_pose_enabled and bridge.recenter_direction=="auto" and bridge.position_origin==Vector2.ZERO,"X centers position without changing Auto tilt")
 await tap(JOY_BUTTON_START);check(game.gamestate==game.gamestate_paused,"plus still pauses")
 check(bridge.hint.visible and bridge.hint.text == "L/ZL: left center | R/ZR: right center | X: center position","pause guide shows hand recenter and then X on one line")
 bridge.position_origin=Vector2(0.4,0.3)
 await button(JOY_BUTTON_Y,true);check(bridge.position_origin==Vector2(0.4,0.3),"X held before pause does not repeat")
 await button(JOY_BUTTON_Y,false);await button(JOY_BUTTON_Y,true)
 check(bridge.position_origin==Vector2.ZERO and bridge.recenter_direction=="auto","fresh X centers position while paused")
 bridge.position_origin=Vector2(0.4,0.3)
 await button(JOY_BUTTON_Y,true);check(bridge.position_origin==Vector2(0.4,0.3),"held X does not repeat")
 var guard_echo:=InputEventKey.new();guard_echo.physical_keycode=KEY_G;guard_echo.pressed=true;guard_echo.echo=true
 Input.parse_input_event(guard_echo);await frames();check(bridge.position_origin==Vector2(0.4,0.3),"position center ignores keyboard repeat")
 guard_echo.pressed=false;guard_echo.echo=false;Input.parse_input_event(guard_echo);await frames()
 await button(JOY_BUTTON_Y,false);await tap(JOY_BUTTON_Y)
 check(bridge.position_origin==Vector2.ZERO and bridge.recenter_direction=="auto" and game.gamestate==game.gamestate_paused,"next X recenters without resuming or changing direction")
 await tap(JOY_BUTTON_X);check(bridge.control_mode=="dynamic","Y does not change mode while paused")
 check(game.gamestate==game.gamestate_paused,"Y does not resume pause")
 await tap(JOY_BUTTON_LEFT_SHOULDER);check(bridge.control_mode=="dynamic","L still separate from mode")
 await tap(JOY_BUTTON_RIGHT_SHOULDER);check(bridge.control_mode=="dynamic","R still separate from mode")
 await tap(JOY_BUTTON_A);await frames(210);check(game.gamestate==game.gamestate_playing and not bridge.hint.visible,"B resumes, no bottom instruction")
 game._on_song_ended();await frames();await tap(JOY_BUTTON_X);check(bridge.control_mode=="dynamic","Y ignored result/name entry")
 game._main_menu_button();await frames();await tap(JOY_BUTTON_X);check(bridge.control_mode=="dynamic","Y ignored after return")
 print("Y_INPUT_RESULT "+JSON.stringify({"checks":checks,"failures":failures,"Y_actions":actions,"device_verified":false}))
 bridge.request_exit()
