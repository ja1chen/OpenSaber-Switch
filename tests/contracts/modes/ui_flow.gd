extends SceneTree
var game
var bridge
var failures: Array[String] = []
var checks := 0
func check(value: bool, label: String) -> void:
 checks += 1
 if not value: failures.append(label); push_error(label)
func frames(n: int = 2) -> void:
 for i in n: await process_frame; await physics_frame
func button(index: int, pressed: bool) -> void:
 var event := InputEventJoypadButton.new()
 event.button_index = index
 event.pressed = pressed
 Input.parse_input_event(event)
 await frames(2)
func tap(index: int) -> void:
 await button(index,true)
 await button(index,false)
func _initialize() -> void: call_deferred("run")
func run() -> void:
 game=load("res://game/BeepSaber_Game.tscn").instantiate()
 root.add_child(game)
 await frames(50)
 bridge=game.get_node("SwitchAdapter")
 check(bridge.initialized,"bridge initialized")
 check(bridge.mode_button.visible and not bridge.mode_panel.visible,"menu button visible, modal closed")
 check(bridge.control_mode=="shoulder","baseline default")
 # Reach the new mode action through the actual D-pad path, not direct grab_focus.
 for i in 16:
  if root.gui_get_focus_owner()==bridge.mode_button: break
  await tap(JOY_BUTTON_DPAD_RIGHT)
 check(root.gui_get_focus_owner()==bridge.mode_button,"D-pad reaches mode button")
 await tap(JOY_BUTTON_B)
 check(bridge.mode_panel.visible,"physical A opens mode panel")
 var before_extended: bool=game.left_saber.is_extended()
 var axis := InputEventJoypadMotion.new()
 axis.axis=JOY_AXIS_TRIGGER_LEFT; axis.axis_value=1.0
 Input.parse_input_event(axis)
 await frames(3)
 check(game.left_saber.is_extended()==before_extended,"modal blocks trigger sheath")
 axis.axis_value=0.0; Input.parse_input_event(axis)
 var held_focus=root.gui_get_focus_owner()
 var echo := InputEventKey.new()
 echo.physical_keycode=KEY_RIGHT; echo.pressed=true; echo.echo=true
 Input.parse_input_event(echo)
 await frames(2)
 check(root.gui_get_focus_owner()==held_focus,"modal consumes keyboard repeat")
 await tap(JOY_BUTTON_DPAD_DOWN)
 await button(JOY_BUTTON_B,true)
 check(bridge.control_mode=="dynamic" and not bridge.mode_panel.visible,"A selects dynamic and closes")
 await frames(5)
 check(not bridge.mode_panel.visible,"held A cannot reopen modal")
 await button(JOY_BUTTON_B,false)
 check(root.gui_get_focus_owner()==bridge.mode_button,"focus restored")
 await tap(JOY_BUTTON_B)
 check(bridge.mode_panel.visible,"reopen after release")
 await tap(JOY_BUTTON_A)
 check(not bridge.mode_panel.visible and bridge.control_mode=="dynamic","B cancels without changing mode")
 game.start_map(game.menu._all_songs[0],game.menu._all_songs[0].difficulty_beatmaps[0])
 await frames(10)
 check(not bridge.mode_button.visible and not bridge.hint.visible,"gameplay hides mode button and hint")
 await tap(JOY_BUTTON_START)
 check(game.gamestate==game.gamestate_paused,"plus pauses")
 check(bridge.mode_button.visible and bridge.hint.visible,"pause restores controls")
 check(root.gui_get_focus_owner()!=null,"pause focus assigned after visibility")
 for i in 10:
  if root.gui_get_focus_owner()==bridge.mode_button: break
  await tap(JOY_BUTTON_DPAD_RIGHT)
 check(root.gui_get_focus_owner()==bridge.mode_button,"pause D-pad reaches mode button")
 await tap(JOY_BUTTON_B)
 check(bridge.mode_panel.visible,"pause mode modal opens")
 await tap(JOY_BUTTON_DPAD_UP)
 await button(JOY_BUTTON_B,true)
 check(bridge.control_mode=="shoulder","pause selects original")
 check(game.gamestate==game.gamestate_paused,"select mode does not resume")
 await frames(5)
 check(game.gamestate==game.gamestate_paused and not bridge.mode_panel.visible,"held select cannot activate background")
 await button(JOY_BUTTON_B,false)
 await tap(JOY_BUTTON_B)
 check(bridge.mode_panel.visible,"pause reopen")
 await tap(JOY_BUTTON_A)
 check(game.gamestate==game.gamestate_paused,"B only closes modal, no resume leak")
 await tap(JOY_BUTTON_A)
 await frames(210)
 check(game.gamestate==game.gamestate_playing and not bridge.hint.visible and not bridge.mode_button.visible,"second B resumes and controls hide")
 print("MODE_UI_RESULT "+JSON.stringify({"checks":checks,"failures":failures,"scope":"real original game, injected Joypad button down/up; host not Switch"}))
 bridge.request_exit()
