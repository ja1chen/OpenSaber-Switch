extends SceneTree
func _initialize() -> void:
 var checked: Array[String] = []
 var native: Dictionary = {}
 var paths := ["res://switch_adapter/original_bridge.gd","res://game/BeepSaber_Game.gd","res://switch_adapter/song_title_fonts.gd","res://switch_adapter/game_motion_input.gd","res://switch_adapter/motion_diagnostics.gd","res://switch_adapter/gyro_pose_tracker.gd","res://switch_adapter/accel_height_assist.gd","res://game/BeepCube/BeepCube_SliceParticles.gd","res://game/BeepCube/BeepCube.gd","res://switch_adapter/render_preparation.gd","res://switch_adapter/stage_lighting.gd","res://switch_adapter/startup_loading.gd","res://switch_adapter/beatmap_v4.gd","res://switch_adapter/safe_song_install.gd","res://game/Map.gd","res://game/BeatmapInfo/MapInfo.gd","res://game/BeatmapInfo/DifficultyInfo.gd","res://game/BeatmapInfo/ChainInfo.gd","res://game/Chain/ChainLink.gd","res://switch_adapter/stage_rotation.gd","res://switch_adapter/timing_diagnostics.gd","res://switch_adapter/song_timing.gd","res://switch_adapter/stage_colors.gd","res://switch_adapter/runtime_performance.gd","res://switch_adapter/tv_style.gd","res://switch_adapter/home_browser.gd","res://switch_adapter/song_preview.gd","res://switch_adapter/auto_tilt_center.gd","res://switch_adapter/left_stick_icon.gd"]
 var regex := RegEx.new();regex.compile("[A-Za-z_][A-Za-z_0-9]*")
 for path in paths:
  var script=load(path)
  assert(script is GDScript and script.can_instantiate(),path)
  checked.append(path)
  var source_without_comments := ""
  for line in FileAccess.get_file_as_string(path).split("\n"):
   source_without_comments += line.split("#",true,1)[0]+"\n"
  for token in regex.search_all(source_without_comments):
   var name := token.get_string()
   if ClassDB.class_exists(name): native[name]=true
 print("DEPENDENCY_DELTA "+JSON.stringify({"scripts_loaded":checked,"native_classes":native.keys(),"fontfile_native_parent":ClassDB.get_parent_class("FontFile")}))
 quit()
