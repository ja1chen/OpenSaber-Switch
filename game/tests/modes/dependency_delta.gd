extends SceneTree
func _initialize() -> void:
 var checked: Array[String] = []
 var native: Dictionary = {}
 var paths := ["res://switch_adapter/original_bridge.gd","res://game/BeepSaber_Game.gd","res://switch_adapter/control_mode_panel.gd","res://switch_adapter/bounded_shoulder_compensation.gd","res://switch_adapter/rotation_only_cut_guard.gd"]
 var regex := RegEx.new();regex.compile("[A-Za-z_][A-Za-z_0-9]*")
 for path in paths:
  var script=load(path)
  assert(script is GDScript and script.can_instantiate(),path)
  checked.append(path)
  for token in regex.search_all(FileAccess.get_file_as_string(path)):
   var name := token.get_string()
   if ClassDB.class_exists(name): native[name]=true
 print("DEPENDENCY_DELTA "+JSON.stringify({"scripts_loaded":checked,"native_classes":native.keys()}))
 quit()
