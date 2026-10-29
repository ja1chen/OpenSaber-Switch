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
 await tap(JOY_BUTTON_Y);check(bridge.motion.gyro_pose_enabled and bridge.recenter_direction=="diagonal","physical X does not change center in menu")
 check(not FileAccess.file_exists("res://switch_adapter/control_mode_panel.gd"),"mode dialog removed from actual PCK")
 var actions: Array[String]=[]
 for action in InputMap.get_actions():
  for event in InputMap.action_get_events(action):
   if event is InputEventJoypadButton and event.button_index==JOY_BUTTON_X: actions.append(action)
 check(actions==["ui_colorpicker_delete_preset","switch_control_mode"],"only built-in color-picker preset action shares Y; game handler consumes playing/paused")
 check(bridge.control_mode=="dynamic","Y does not change control mode in song menu")
 check(not bridge.hint.visible,"menu hint hidden")
 bridge.open_catalog_sources();await frames();await tap(JOY_BUTTON_X);check(bridge.control_mode=="dynamic","Y ignored online")
 game.show_MapSourceDialogs(false)
 # A press held before entering the song cannot become a mode change.
 await button(JOY_BUTTON_X,true)
 await game.start_map(game.menu._all_songs[0],game.menu._all_songs[0].difficulty_beatmaps[0]);await frames(8)
 check(bridge.control_mode=="dynamic","held menu Y does not switch at song start")
 await button(JOY_BUTTON_X,true);check(bridge.control_mode=="dynamic","duplicate held Y ignored")
 await button(JOY_BUTTON_X,false);await button(JOY_BUTTON_X,true)
 check(bridge.control_mode=="accel","fresh Y switches to real acceleration assistance during gameplay")
 check(game.gamestate==game.gamestate_playing and not bridge.hint.visible,"Y does not pause or show instructions")
 await button(JOY_BUTTON_X,true);check(bridge.control_mode=="accel","held/duplicate does not double toggle")
 var echo:=InputEventKey.new();echo.physical_keycode=KEY_Y;echo.pressed=true;echo.echo=true;Input.parse_input_event(echo);await frames()
 check(bridge.control_mode=="accel","key repeat ignored")
 echo.pressed=false;echo.echo=false;Input.parse_input_event(echo);await frames()
 await button(JOY_BUTTON_X,false);await tap(JOY_BUTTON_X);check(bridge.control_mode=="shoulder","next released Y switches to original")
 await button(JOY_BUTTON_Y,true);check(bridge.motion.gyro_pose_enabled and bridge.recenter_direction=="up","X selects upward center during play, keeps Gyro")
 await tap(JOY_BUTTON_START);check(game.gamestate==game.gamestate_paused,"plus still pauses")
 check(bridge.hint.visible and bridge.hint.text.contains("Y: control"),"pause-only hint includes Y and mode")
 check(bridge.hint.text.contains("X: center (Up)"),"pause guide identifies current center direction")
 await button(JOY_BUTTON_Y,true);check(bridge.motion.gyro_pose_enabled and bridge.recenter_direction=="up","X held before pause does not toggle")
 await button(JOY_BUTTON_Y,false);await button(JOY_BUTTON_Y,true)
 check(bridge.motion.gyro_pose_enabled and bridge.recenter_direction=="forward" and bridge.hint.text.contains("center (Forward)"),"fresh X selects forward center during pause")
 await button(JOY_BUTTON_Y,true);check(bridge.motion.gyro_pose_enabled and bridge.recenter_direction=="forward","held X does not double toggle")
 var guard_echo:=InputEventKey.new();guard_echo.physical_keycode=KEY_G;guard_echo.pressed=true;guard_echo.echo=true
 Input.parse_input_event(guard_echo);await frames();check(bridge.motion.gyro_pose_enabled and bridge.recenter_direction=="forward","center mode keyboard repeat ignored")
 guard_echo.pressed=false;guard_echo.echo=false;Input.parse_input_event(guard_echo);await frames()
 await button(JOY_BUTTON_Y,false);await tap(JOY_BUTTON_Y)
 check(bridge.motion.gyro_pose_enabled and bridge.recenter_direction=="down" and game.gamestate==game.gamestate_paused,"next X selects downward center without resuming")
 await tap(JOY_BUTTON_X);check(bridge.control_mode=="dynamic","Y switches paused to default dynamic")
 check(game.gamestate==game.gamestate_paused,"Y does not resume pause")
 await tap(JOY_BUTTON_LEFT_SHOULDER);check(bridge.control_mode=="dynamic","L still separate from mode")
 await tap(JOY_BUTTON_RIGHT_SHOULDER);check(bridge.control_mode=="dynamic","R still separate from mode")
 await tap(JOY_BUTTON_A);await frames(210);check(game.gamestate==game.gamestate_playing and not bridge.hint.visible,"B resumes, no bottom instruction")
 game._on_song_ended();await frames();await tap(JOY_BUTTON_X);check(bridge.control_mode=="dynamic","Y ignored result/name entry")
 game._main_menu_button();await frames();await tap(JOY_BUTTON_X);check(bridge.control_mode=="dynamic","Y ignored after return")
 print("Y_INPUT_RESULT "+JSON.stringify({"checks":checks,"failures":failures,"Y_actions":actions,"device_verified":false}))
 bridge.request_exit()
