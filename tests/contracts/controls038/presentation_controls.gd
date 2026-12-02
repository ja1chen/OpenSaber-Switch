extends SceneTree
const Cover = preload("res://switch_adapter/cover_policy.gd")
const Policy = preload("res://switch_adapter/catalog_policy.gd")
class SpyMotion:
 extends "res://switch_adapter/game_motion_input.gd"
 var requests: Array[String] = []
 func request_recenter(side: String = "") -> Dictionary:
  requests.append(side)
  return super.request_recenter(side)
var game
var bridge
var checks := 0
var failures: Array[String] = []
func check(ok: bool, label: String) -> void:
 checks+=1
 if not ok: failures.append(label);push_error(label)
func frames(n: int = 2) -> void:
 for i in n: await process_frame;await physics_frame
func tap(button: JoyButton) -> void:
 await button_event(button,true);await button_event(button,false)
func button_event(button: JoyButton,pressed: bool) -> void:
 var event:=InputEventJoypadButton.new();event.button_index=button;event.pressed=pressed
 Input.parse_input_event(event);await frames()
func axis_event(axis: JoyAxis,value: float) -> void:
 var event:=InputEventJoypadMotion.new();event.axis=axis;event.axis_value=value
 Input.parse_input_event(event);await frames()
func _initialize() -> void: call_deferred("run")
func run() -> void:
 var fixtures: String=get_script().resource_path.get_base_dir().get_base_dir().get_base_dir().path_join("fixtures/covers")
 for name in ["rgb.png","rgba.png","palette.png","gray16.png","interlaced.png"]:
  var bytes:=FileAccess.get_file_as_bytes(fixtures.path_join(name))
  var image=Cover.decode(bytes)
  check(image!=null,"PNG variant decodes: "+name)
  if image!=null:
   check(image.get_width()==(4 if name=="interlaced.png" else 3),"PNG width retained: "+name)
   if name in ["rgba.png","palette.png","interlaced.png"]:check(absf(image.get_pixel(0,0).a-96.0/255.0)<0.01,"PNG transparency retained: "+name)
 var png:=FileAccess.get_file_as_bytes(fixtures.path_join("rgba.png"))
 var malformed:=png.duplicate();malformed[16]=1
 check(Cover.decode(malformed)==null,"oversize PNG rejected before allocation")
 check(Cover.decode(png.slice(0,28))==null,"truncated header rejected")
 var large:=Image.create(1024,512,false,Image.FORMAT_RGBA8);large.fill(Color(0.3,0.4,0.5,0.5))
 var resized=Cover.decode(large.save_png_to_buffer())
 check(resized.get_size()==Vector2i(512,256),"cover downsampling preserves aspect ratio")
 var file:=FileAccess.open("user://png-content.jpg",FileAccess.WRITE);file.store_buffer(png);file.close()
 var loader=load("res://switch_adapter/cover_loader.gd").new();root.add_child(loader)
 var loaded:=[]
 loader.load_texture("user://png-content.jpg",func(texture,main,index):loaded.append([texture,main,index]),true,3)
 await frames()
 check(loaded.size()==1 and loaded[0][0]!=null and loaded[0][1] and loaded[0][2]==3,"local PNG content loads despite JPG extension")
 loader.queue_free()
 var hash_value: String="0123456789abcdef0123456789abcdef01234567"
 for ext in ["png","jpg","jpeg"]:
  check(Policy.allows_url("https://cdn.beatsaver.com/"+hash_value+"."+ext,"cover"),"bounded online cover URL: "+ext)
 check(not Policy.allows_url("https://cdn.beatsaver.com/"+hash_value+".png?other=x","cover"),"cover URL bounds retained")
 game=load("res://game/BeepSaber_Game.tscn").instantiate();root.add_child(game)
 while not game._startup_loading.finished:await frames(1)
 bridge=game.get_node("SwitchAdapter")
 var style=bridge.tv_style
 var styled:=0
 for control in bridge.layer.find_children("*","Control",true,false):
  if control is Button or control is ItemList:
   styled+=1;check(control.get_meta("switch_tv_styled",false),"shared style covers "+str(control.get_path()))
 check(styled>50,"audit includes keyboards, settings and download controls")
 var dynamic_button:=Button.new();bridge.layer.add_child(dynamic_button);await frames()
 check(dynamic_button.get_meta("switch_tv_styled",false),"dynamic buttons receive shared style")
 dynamic_button.queue_free()
 game.menu.songs_menu.grab_focus();await frames()
 check(game.menu.songs_menu.get_theme_stylebox("focus").border_color==style.ACCENT,"song list uses shared focus border")
 game.menu.get_node("Play_Button").grab_focus();await frames()
 check(game.menu.get_node("Play_Button").get_theme_stylebox("normal").bg_color==style.ACCENT,"main menu focused button uses shared accent")
 check(game.menu.songs_menu.get_theme_color("font_selected_color")==style.TEXT,"unfocused selected row remains readable")
 bridge.open_catalog_sources();await frames()
 var source_cards: Array=bridge.source_canvas.ui_control.find_children("*","Button",true,false)
 for card in source_cards:
  if not card.is_visible_in_tree() or card.disabled:continue
  var descriptions: Array=card.find_children("*","RichTextLabel",true,false)
  if descriptions.is_empty():continue
  card.grab_focus();await frames()
  check(descriptions[0].get_theme_color("default_color")==style.INK,"source card description contrasts with focused fill")
 bridge._cancel();await frames()
 var diff=game.menu._currently_selected_songlist_ref[0].difficulty_beatmaps[0]
 var old_name: String=diff.custom_name;var old_difficulty: String=diff.difficulty
 diff.custom_name="Custom label must stay out";diff.difficulty="ExpertPlus"
 game.menu._select_song(0)
 check(game.menu.diff_menu.get_item_text(0)=="ExpertPlus","actual menu uses difficulty, not custom label")
 diff.characteristic="OneSaber";game.menu._select_song(0)
 check(game.menu.diff_menu.get_item_text(0)=="ExpertPlus (OneSaber)","nonstandard characteristic stays distinguishable")
 diff.custom_name=old_name;diff.difficulty=old_difficulty;diff.characteristic="Standard";game.menu._select_song(0)
 var catalog=bridge.catalog_panel
 catalog.item_list.clear();catalog.item_list.add_item("PNG fixture")
 catalog._current_cover_to_download=0
 catalog._update_cover(0,200,PackedStringArray(),png)
 check(catalog.item_list.get_item_icon(0)!=null,"online catalog decodes PNG bytes")
 var previous: Node=bridge.motion
 var spy:=SpyMotion.new();bridge.add_child(spy);bridge.motion=spy
 game.left_controller.configure_switch_haptics(spy,"left");game.right_controller.configure_switch_haptics(spy,"right")
 previous.queue_free();await frames()
 await game.start_map(game.menu._all_songs[0],game.menu._all_songs[0].difficulty_beatmaps[0]);await frames()
 spy.requests.clear()
 for side in ["left","right"]:
  var button: JoyButton=JOY_BUTTON_LEFT_SHOULDER if side=="left" else JOY_BUTTON_RIGHT_SHOULDER
  var axis: JoyAxis=JOY_AXIS_TRIGGER_LEFT if side=="left" else JOY_AXIS_TRIGGER_RIGHT
  await tap(button)
  check(spy.requests==[side],"shoulder resets corresponding hand: "+side);spy.requests.clear()
  await axis_event(axis,0.3);check(spy.requests.is_empty(),"trigger deadzone: "+side)
  await axis_event(axis,0.9);check(spy.requests==[side],"trigger resets corresponding hand: "+side)
  await axis_event(axis,0.95);await button_event(button,true)
  check(spy.requests==[side],"held trigger and overlapping shoulder do not repeat reset: "+side)
  await button_event(button,false);await axis_event(axis,0.0);spy.requests.clear()
  await axis_event(axis,0.9);check(spy.requests==[side],"released trigger rearms: "+side)
  await axis_event(axis,0.0);spy.requests.clear()
 check(not InputMap.has_action("switch_pose_source") and not InputMap.has_action("switch_left_sheath"),"obsolete X comparison and sheath actions removed")
 var score=root.get_node("Scoreboard");var points: float=score.points
 check(bridge.recenter_direction=="forward","startup defaults to Forward")
 bridge.position_origin=Vector2(0.5,0.3);spy.requests.clear()
 await tap(JOY_BUTTON_Y)
 check(bridge.position_origin==Vector2.ZERO and bridge.recenter_direction=="forward" and spy.requests.is_empty(),"X centers position without changing controller neutral")
 for mode in ["diagonal","up","forward","down","auto"]:
  bridge.recenter_direction=mode
  for saber in [game.left_saber,game.right_saber]:
   var original_basis: Basis=saber.basis
   for trim in [Vector3.ZERO,Vector3(8,-12,17)]:
    saber.rotation_degrees=saber.offset_rot+trim
    var orientation: Basis=bridge._recentered_orientation(Basis.IDENTITY,saber)
    var direction: Vector3=(orientation*saber.basis.y).normalized()
    var target: Vector3={"up":Vector3.UP,"forward":Vector3.FORWARD,"down":Vector3.DOWN,"auto":Vector3.FORWARD}.get(mode,saber.basis.y)
    check(direction.distance_to(target)<0.00001,"actual neutral blade direction including trim: "+mode)
    var measured:=Basis(Vector3.RIGHT,0.23)
    var frame:=Basis(Vector3.RIGHT,-PI/2.0 if mode in ["forward","auto"] else (PI if mode=="down" else 0.0))
    var moved: Basis=bridge._recentered_orientation(frame.transposed()*measured*frame,saber)
    check((moved*saber.basis.y).distance_to(measured*target)<0.00001,"grip-local movement maps to screen axes: "+mode)
   saber.basis=original_basis
 check(score.points==points,"position centering and orientation transforms do not award points")
 game._transition_game_state(game.gamestate_paused);await frames()
 var continue_button: Button=game.pause_menu.ui_control.get_node("continue")
 check(continue_button.get_theme_stylebox("normal").bg_color==style.ACCENT,"pause uses same focused button style")
 game._transition_game_state(game.gamestate_playing);game._on_song_ended();await frames()
 check(bridge.result_actions.is_visible_in_tree() and root.gui_get_focus_owner()==bridge.result_repeat,"results present shared buttons and default Repeat focus")
 check(not game.endscore.get_node("Repeat").visible and game.endscore.get_node("Repeat/Collision").disabled,"old result action has no duplicate visual or collision")
 await tap(JOY_BUTTON_DPAD_RIGHT)
 check(root.gui_get_focus_owner()==bridge.result_menu and bridge.result_menu.get_theme_stylebox("normal").bg_color==style.ACCENT,"results Main Menu has visible keyboard focus")
 await tap(JOY_BUTTON_B)
 check(game.gamestate==game.gamestate_mapselection,"A activates focused Main Menu instead of always retrying")
 print("PRESENTATION_CONTROLS_RESULT ",JSON.stringify({"checks":checks,"failures":failures,"styled_controls":styled,"png_variants":5,"hardware_verified":false}))
 bridge.request_exit()
