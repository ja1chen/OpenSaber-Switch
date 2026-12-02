extends SceneTree
const TITLE := "春江花月夜・龍與星空 / OpenSaber 2026"
var game
var fonts: Array = []
var sizes: Array = []
var overlay: CanvasLayer
var samples: Control
var baseline: Image
var checks := 0
var failures: Array[String] = []
var out := ""
var rendered := false
func check(ok:bool,label:String):
 checks+=1
 if not ok:failures.append(label);push_error(label)
func frames(n:int):
 for i in n:await process_frame
func screenshot(name:String):
 if not rendered:return
 overlay.show();await frames(3);await RenderingServer.frame_post_draw
 var image=root.get_texture().get_image().get_region(Rect2i(20,20,1200,180))
 if not out.is_empty():image.save_png(out.path_join(name+".png"))
 if baseline==null:baseline=image
 else:check(image.get_data()==baseline.get_data(),"glyph pixels unchanged after V4 cycle "+name)
 overlay.hide()
func _initialize():
 Engine.max_fps=60
 out=OS.get_environment("TITLE_RENDER_OUTPUT")
 if not out.is_empty():DirAccess.make_dir_recursive_absolute(ProjectSettings.globalize_path(out))
 rendered=DisplayServer.get_name()!="headless"
 call_deferred("run")
func run():
 game=load("res://game/BeepSaber_Game.tscn").instantiate();root.add_child(game)
 while not game._startup_loading.finished:await frames(1)
 while not game.get_node("SwitchAdapter").initialized:await frames(1)
 game.menu._startup_preview_ready=false;game.menu.song_preview.stop()
 var controls=[game.menu.songs_menu,game.menu.get_node("SongInfo_Label"),game.pause_menu.ui_control.get_node("Label")]
 overlay=CanvasLayer.new();overlay.layer=150;root.add_child(overlay)
 samples=ColorRect.new();samples.color=Color.BLACK;samples.position=Vector2(20,20);samples.size=Vector2(1200,180);overlay.add_child(samples)
 for index in controls.size():
  var control=controls[index];var font=control.get_theme_font("font");var size=control.get_theme_font_size("font_size")
  fonts.append(font);sizes.append({"size":size,"metrics":font.get_string_size(TITLE,HORIZONTAL_ALIGNMENT_LEFT,-1,size)})
  var label=Label.new();label.text=TITLE;label.position=Vector2(10,index*55);label.add_theme_font_override("font",font);label.add_theme_font_size_override("font_size",size);samples.add_child(label)
 await screenshot("before")
 var directory="user://title-v4/";DirAccess.make_dir_recursive_absolute(directory)
 var fixtures=get_script().resource_path.get_base_dir().get_base_dir().get_base_dir().path_join("fixtures/v4")
 for name in ["Info.dat","Easy.dat","AudioData.dat","Lightshow.dat"]:
  var file=FileAccess.open(directory+name,FileAccess.WRITE);var bytes=FileAccess.get_file_as_bytes(fixtures.path_join(name))
  if name=="Easy.dat":
   var chart=JSON.parse_string(bytes.get_string_from_utf8());chart["arcs"]=[];chart["chains"]=[];bytes=JSON.stringify(chart).to_utf8_buffer()
  file.store_buffer(bytes);file.close()
 var audio=AudioStreamWAV.new();audio.format=AudioStreamWAV.FORMAT_16_BITS;audio.mix_rate=8000
 var data=PackedByteArray();data.resize(160000);data.fill(0);audio.data=data;audio.save_to_wav(ProjectSettings.globalize_path(directory+"song.wav"))
 var maps=load("res://game/Map.gd");var info=maps.load_map_info(directory)
 for cycle in 3:
  info.song_name=TITLE+" / "+str(cycle)
  await game.start_map(info,info.difficulty_beatmaps[0])
  await frames(200)
  game._on_song_ended();await frames(30)
  game._main_menu_button();await frames(5)
  for index in controls.size():
   var control=controls[index]
   check(control.get_theme_font_size("font_size")==sizes[index].size,"font size stable after V4 return")
   check(control.get_theme_font("font").get_string_size(TITLE,HORIZONTAL_ALIGNMENT_LEFT,-1,sizes[index].size).is_equal_approx(sizes[index].metrics),"font metrics stable after V4 return")
  await screenshot("after-%d"%cycle)
 print("TITLE_RETURN_RESULT ",JSON.stringify({"checks":checks,"failures":failures,"rendered":rendered,"switch_verified":false}))
 game.queue_free();overlay.queue_free();await frames(3)
 quit(0 if failures.is_empty() else 1)
