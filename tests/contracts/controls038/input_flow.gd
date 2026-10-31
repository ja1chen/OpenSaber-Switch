extends SceneTree
var game
var bridge
var failures: Array[String]=[]
var checks:=0
func check(ok: bool,label: String) -> void:
 checks+=1
 if not ok: failures.append(label);push_error(label)
func visible_recenter_confirmation() -> bool:
 for node in bridge.layer.find_children("*","Label",true,false):
  if node.is_visible_in_tree() and (node.text in ["Position centered","LEFT RECENTERED","RIGHT RECENTERED"] or node.text.begins_with("Center angle:")):
   return true
 return false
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
 await tap(JOY_BUTTON_Y);check(bridge.motion.gyro_pose_enabled and bridge.recenter_direction=="forward","physical X does not change center in menu")
 check(not FileAccess.file_exists("res://switch_adapter/control_mode_panel.gd"),"mode dialog removed from actual PCK")
 var actions: Array[String]=[]
 for action in InputMap.get_actions():
  for event in InputMap.action_get_events(action):
   if event is InputEventJoypadButton and event.button_index==JOY_BUTTON_X: actions.append(action)
 check(not InputMap.has_action("switch_control_mode"),"gameplay mode toggle is removed")
 check(actions==["ui_colorpicker_delete_preset","switch_recenter_direction"],"Y has a pause angle action while online and settings keep their shortcuts")
 check(bridge.control_mode=="dynamic","Y does not change control mode in song menu")
 check(not bridge.hint.visible,"menu hint hidden")
 bridge.open_catalog_sources();await frames();await tap(JOY_BUTTON_X);check(bridge.control_mode=="dynamic","Y ignored online")
 game.show_MapSourceDialogs(false)
 # Y has no gameplay mode action, even if held across a state change.
 await button(JOY_BUTTON_X,true)
 await game.start_map(game.menu._all_songs[0],game.menu._all_songs[0].difficulty_beatmaps[0]);await frames(8)
 check(bridge.control_mode=="dynamic","held menu Y does not switch at song start")
 var camera: Camera3D=game.get_node("XROrigin3D/XRCamera3D")
 var head: Node3D=game.get_node("XROrigin3D/XRCamera3D/PlayerHead")
 check(is_equal_approx(camera.position.z,1.0) and absf(head.global_position.z)<0.001,"default camera uses z=1 while the head collision stays at the beat line")
 var up:=InputEventJoypadButton.new();up.button_index=JOY_BUTTON_DPAD_UP;up.pressed=true
 var down:=InputEventJoypadButton.new();down.button_index=JOY_BUTTON_DPAD_DOWN;down.pressed=true
 check(up.is_action_pressed("switch_move_forward") and down.is_action_pressed("switch_move_backward"),"physical D-pad up and down map to forward and backward")
 var camera_start: Vector3=camera.global_position
 var head_start: Vector3=head.global_position
 var left_start: Vector3=game.left_controller.global_position
 Input.action_press("switch_move_forward")
 bridge._physics_process(0.05);bridge._physics_process(0.05)
 Input.action_release("switch_move_forward")
 check(absf(game.xr_origin.position.z+0.1)<0.001,"held up moves forward at the original simulator speed")
 check(absf(camera.global_position.z-camera_start.z+0.1)<0.001 and absf(head.global_position.z-head_start.z+0.1)<0.001,"view and head collision move together")
 check(absf(game.left_controller.global_position.z-left_start.z+0.1)<0.001,"D-pad movement carries the controller")
 bridge._physics_process(0.05)
 check(absf(game.xr_origin.position.z+0.1)<0.001,"releasing the D-pad keeps the new depth")
 Input.action_press("switch_move_backward")
 bridge._physics_process(0.05)
 Input.action_release("switch_move_backward")
 check(absf(game.xr_origin.position.z+0.05)<0.001,"down moves backward")
 var stick:=InputEventJoypadMotion.new();stick.axis=JOY_AXIS_LEFT_Y;stick.axis_value=-1.0
 Input.parse_input_event(stick);bridge._physics_process(0.05)
 stick.axis_value=0.0;Input.parse_input_event(stick)
 check(absf(game.xr_origin.position.z+0.05)<0.001,"left stick does not activate D-pad depth movement")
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
 check(bridge.motion.gyro_pose_enabled and bridge.recenter_direction=="forward" and bridge.position_origin==Vector2.ZERO and is_zero_approx(game.xr_origin.position.z),"X centers all position axes without changing Forward")
 await button(JOY_BUTTON_X,true)
 await tap(JOY_BUTTON_START);check(game.gamestate==game.gamestate_paused,"plus still pauses")
 await button(JOY_BUTTON_X,true)
 check(bridge.recenter_direction=="forward","Y held before pause does not change the angle mode")
 await button(JOY_BUTTON_X,false)
 check(bridge.hint.visible and bridge.hint.text == "L/ZL: left center | R/ZR: right center | X: center position\nD-pad up/down: forward/back | Y: center angle (Forward)","pause guide places the three recenter controls above movement and angle")
 bridge.position_origin=Vector2(0.4,0.3)
 await button(JOY_BUTTON_Y,true);check(bridge.position_origin==Vector2(0.4,0.3),"X held before pause does not repeat")
 await button(JOY_BUTTON_Y,false);await button(JOY_BUTTON_Y,true)
 check(bridge.position_origin==Vector2.ZERO and bridge.recenter_direction=="forward","fresh X centers position while paused")
 bridge.position_origin=Vector2(0.4,0.3)
 await button(JOY_BUTTON_Y,true);check(bridge.position_origin==Vector2(0.4,0.3),"held X does not repeat")
 var guard_echo:=InputEventKey.new();guard_echo.physical_keycode=KEY_G;guard_echo.pressed=true;guard_echo.echo=true
 Input.parse_input_event(guard_echo);await frames();check(bridge.position_origin==Vector2(0.4,0.3),"position center ignores keyboard repeat")
 guard_echo.pressed=false;guard_echo.echo=false;Input.parse_input_event(guard_echo);await frames()
 await button(JOY_BUTTON_Y,false);await tap(JOY_BUTTON_Y)
 check(bridge.position_origin==Vector2.ZERO and bridge.recenter_direction=="forward" and game.gamestate==game.gamestate_paused,"next X recenters without resuming or changing direction")
 check(not visible_recenter_confirmation(),"position recenter does not show a transient message")
 bridge.feedback_until_msec=0;bridge.feedback.hide()
 await tap(JOY_BUTTON_LEFT_SHOULDER);await tap(JOY_BUTTON_RIGHT_SHOULDER)
 check(not bridge.feedback.visible and not visible_recenter_confirmation(),"left and right recenter do not show extra messages")
 var focus_before: Control=root.gui_get_focus_owner()
 bridge.position_origin=Vector2(0.4,0.3)
 for mode in ["diagonal","up","auto","down","forward"]:
  await button(JOY_BUTTON_X,true)
  check(bridge.recenter_direction==mode and bridge.motion.auto_tilt_enabled==(mode=="auto"),"pause Y selects the next blade angle: "+mode)
  check(bridge.control_mode=="dynamic" and bridge.position_origin==Vector2(0.4,0.3),"angle selection preserves position mode and X reference: "+mode)
  check(root.gui_get_focus_owner()==focus_before and game.gamestate==game.gamestate_paused,"angle selection preserves pause focus: "+mode)
  var lines: PackedStringArray=bridge.hint.text.split("\n")
  check(lines.size()==2 and lines[0].ends_with("X: center position") and lines[1].ends_with("Y: center angle ("+bridge._recenter_direction_name()+")"),"pause shows recenter controls above the selected angle: "+mode)
  check(not bridge.feedback.visible and not visible_recenter_confirmation(),"angle recenter does not show an extra message: "+mode)
  await button(JOY_BUTTON_X,true)
  check(bridge.recenter_direction==mode,"holding Y does not repeat the angle change: "+mode)
  echo.pressed=true;echo.echo=true;Input.parse_input_event(echo);await frames()
  check(bridge.recenter_direction==mode,"keyboard repeat does not cycle the pause angle: "+mode)
  echo.pressed=false;echo.echo=false;Input.parse_input_event(echo);await frames()
  await button(JOY_BUTTON_X,false)
 echo.pressed=true;Input.parse_input_event(echo);await frames()
 check(bridge.recenter_direction=="diagonal","fresh keyboard Y also selects the next angle while paused")
 echo.pressed=false;Input.parse_input_event(echo);await frames()
 check(bridge.control_mode=="dynamic","pause Y never selects a position mode")
 check(game.gamestate==game.gamestate_paused,"Y does not resume pause")
 await tap(JOY_BUTTON_LEFT_SHOULDER);check(bridge.control_mode=="dynamic","L still separate from mode")
 await tap(JOY_BUTTON_RIGHT_SHOULDER);check(bridge.control_mode=="dynamic","R still separate from mode")
 await tap(JOY_BUTTON_A);await frames(210);check(game.gamestate==game.gamestate_playing and not bridge.hint.visible,"B resumes, no bottom instruction")
 await tap(JOY_BUTTON_X);check(bridge.recenter_direction=="diagonal","playing Y preserves the angle selected during pause")
 game._on_song_ended();await frames();await tap(JOY_BUTTON_X);check(bridge.control_mode=="dynamic" and bridge.recenter_direction=="diagonal","Y preserves game modes in result/name entry")
 game._main_menu_button();await frames();await tap(JOY_BUTTON_X);check(bridge.control_mode=="dynamic","Y ignored after return")
 print("Y_INPUT_RESULT "+JSON.stringify({"checks":checks,"failures":failures,"Y_actions":actions,"device_verified":false}))
 bridge.request_exit()
