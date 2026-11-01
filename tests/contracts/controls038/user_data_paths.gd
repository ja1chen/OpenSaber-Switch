extends SceneTree
const Installer = preload("res://switch_adapter/safe_song_install.gd")
const Upload = preload("res://switch_adapter/bounded_upload_request.gd")
var checks := 0
var failures: Array[String] = []
func check(value: bool, label: String) -> void:
	checks += 1
	if not value: failures.append(label)
func _initialize() -> void:
	_run.call_deferred()
func _run() -> void:
	check(root.get_node("Constants").APPDATA_PATH == "user://", "song discovery and deletion use the same root as installation")
	var Timing = load("res://switch_adapter/timing_diagnostics.gd")
	var Motion = load("res://switch_adapter/motion_diagnostics.gd")
	check(ProjectSettings.get_setting("application/config/custom_user_dir_name") == "OpenSaber", "application data identity")
	check(Installer.SONGS_DIRECTORY == "user://Songs", "song root")
	check(Timing.DIRECTORY == "user://Diagnostics", "timing root")
	check(Motion.DIRECTORY == Timing.DIRECTORY, "shared diagnostic root")
	check(Upload.TEMP_ROOT == "user://LanImport", "LAN staging root")
	for directory in ["user://", Installer.SONGS_DIRECTORY, Timing.DIRECTORY, Upload.TEMP_ROOT, "user://temp", "user://cache"]:
		check(DirAccess.make_dir_recursive_absolute(directory) == OK, "create " + directory)
		var path: String = directory.path_join("path-test.bin")
		var file := FileAccess.open(path, FileAccess.WRITE)
		check(file != null, "open " + directory)
		if file == null: continue
		file.store_string("OpenSaber data path roundtrip")
		file.close()
		check(FileAccess.get_file_as_string(path) == "OpenSaber data path roundtrip", "read back " + directory)
		DirAccess.remove_absolute(path)
	print("USER_DATA_PATHS_RESULT ", JSON.stringify({"checks":checks,"failures":failures,"hardware_verified":false}))
	quit(1 if not failures.is_empty() else 0)
