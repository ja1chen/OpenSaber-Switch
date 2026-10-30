extends SceneTree
## Run only in an isolated project containing this script, the installer and
## self-authored fixtures. Never import the full game's autoloads/network UI.

const Installer = preload("res://adapter/safe_song_install.gd")
const FIXTURES := "res://tests/fixtures/song_install/"
var checks := 0
var failures: Array[String] = []
var songs_root := ""
var cancel_saw_staging := false
var reentrant_result: Dictionary = {}
var reentrant_once := false
var injected_write_conflict := false

func _initialize() -> void:
	call_deferred("run")

func check(condition: bool, label: String) -> void:
	checks += 1
	if not condition:
		failures.append(label)
		push_error("SAFE_INSTALL_FAIL " + label)

func _snapshot(path: String) -> Dictionary:
	var result: Dictionary = {}
	var directory := DirAccess.open(path)
	if directory == null:
		return result
	directory.include_hidden = true
	for file in directory.get_files():
		result[file] = FileAccess.get_sha256(path.path_join(file))
	for folder in directory.get_directories():
		result[folder + "/"] = _snapshot(path.path_join(folder))
	return result

func _has_staging() -> bool:
	var directory := DirAccess.open(songs_root)
	if directory == null:
		return false
	directory.include_hidden = true
	for name in directory.get_directories():
		if name.begins_with(".staging-"):
			return true
	return false

func _cancel_after_first_write() -> bool:
	var directory := DirAccess.open(songs_root)
	if directory == null:
		return false
	directory.include_hidden = true
	for name in directory.get_directories():
		if name.begins_with(".staging-") and not _snapshot(songs_root.path_join(name)).is_empty():
			cancel_saw_staging = true
			return true
	return false

func _try_reentrant(installer: RefCounted) -> bool:
	if not reentrant_once:
		reentrant_once = true
		reentrant_result = installer.install_zip(FIXTURES + "valid_root.zip")
	return true

func _inject_write_conflict() -> bool:
	if injected_write_conflict:
		return false
	var directory := DirAccess.open(songs_root)
	if directory == null:
		return false
	directory.include_hidden = true
	for name in directory.get_directories():
		if name.begins_with(".staging-") and FileAccess.file_exists(songs_root.path_join(name).path_join("Info.dat")):
			var blocker := FileAccess.open(songs_root.path_join(name).path_join("Easy.dat"), FileAccess.WRITE)
			blocker.store_string("Self-authored write failure injection")
			blocker.close()
			injected_write_conflict = true
	return false

func run() -> void:
	songs_root = ProjectSettings.globalize_path(Installer.SONGS_DIRECTORY)
	# The explicit test project name prevents accidentally touching a real game.
	if ProjectSettings.get_setting("application/config/name", "") != "OfflineSafeSongInstallerTest":
		push_error("Refusing to run without the isolated test project.")
		quit(2)
		return
	check(not DirAccess.dir_exists_absolute(songs_root), "fresh isolated user data")
	DirAccess.make_dir_recursive_absolute(songs_root.path_join("existing-song"))
	var marker := FileAccess.open(songs_root.path_join("existing-song/do-not-touch.txt"), FileAccess.WRITE)
	marker.store_string("Existing songs must remain byte-for-byte unchanged.")
	marker.close()
	var existing_hash := FileAccess.get_sha256(songs_root.path_join("existing-song/do-not-touch.txt"))
	var manifest: Array = JSON.parse_string(FileAccess.get_file_as_string(FIXTURES + "manifest.json"))
	print("EXPECTED_REJECTION_ERRORS_BEGIN")
	for fixture: Dictionary in manifest:
		print("SAFE_FIXTURE ", fixture.fixture)
		var before := _snapshot(songs_root)
		var installer := Installer.new()
		var result: Dictionary = installer.install_zip(FIXTURES + fixture.fixture)
		check(result.ok == fixture.ok, fixture.fixture + " expected ok=" + str(fixture.ok) + " got " + JSON.stringify(result))
		if fixture.ok and not result.ok:
			continue # Keep reporting failures instead of indexing a missing success payload.
		if fixture.ok:
			check(result.installed_path.begins_with(songs_root + "/") and result.installed_path.get_base_dir().get_base_dir() == songs_root, fixture.fixture + " installs one direct Songs child")
			check(result.song_id.length() <= 57 and not result.song_id.contains("/") and not result.song_id.begins_with("."), fixture.fixture + " safe ID")
			check(FileAccess.file_exists(result.installed_path + "Info.dat") or FileAccess.file_exists(result.installed_path + "info.dat"), fixture.fixture + " playable metadata at installed root")
			check(result.difficulty_count == 1, fixture.fixture + " retains playable difficulty")
			if fixture.fixture in ["valid_root.zip", "valid_wrapped.zip", "valid_stored.zip"]:
				check(FileAccess.get_file_as_bytes(result.installed_path + "Info.dat") == FileAccess.get_file_as_bytes(FIXTURES + "expected_info.json"), fixture.fixture + " preserves all metadata bytes")
			var unchanged := _snapshot(songs_root)
			var repeat: Dictionary = installer.install_zip(FIXTURES + fixture.fixture)
			check(not repeat.ok and repeat.code == "already_installed", fixture.fixture + " duplicate import refused")
			check(_snapshot(songs_root) == unchanged, fixture.fixture + " duplicate never overwrites")
		else:
			check(result.code == fixture.code, fixture.fixture + " expected code=" + str(fixture.code) + " got=" + str(result.code))
			check(not str(result.error).is_empty(), fixture.fixture + " readable rejection")
			check(_snapshot(songs_root) == before, fixture.fixture + " rejected import has no song changes")
		check(not _has_staging(), fixture.fixture + " no staging leftovers")
		check(FileAccess.get_sha256(songs_root.path_join("existing-song/do-not-touch.txt")) == existing_hash, fixture.fixture + " existing song untouched")
	print("EXPECTED_REJECTION_ERRORS_END")
	var installer := Installer.new()
	var before := _snapshot(songs_root)
	var cancelled: Dictionary = installer.install_zip(FIXTURES + "valid_root.zip", Installer.SONGS_DIRECTORY, func() -> bool: return true)
	check(not cancelled.ok and cancelled.code == "cancelled", "cancel before read")
	check(_snapshot(songs_root) == before, "early cancellation changes nothing")
	# An uninstalled archive reaches staging, regardless of its local cache name.
	var copied_zip := "user://cancel-stage-original.zip"
	var copy_file := FileAccess.open(copied_zip, FileAccess.WRITE)
	copy_file.store_buffer(FileAccess.get_file_as_bytes(FIXTURES + "cancellation_source.zip"))
	copy_file.close()
	cancelled = installer.install_zip(copied_zip, Installer.SONGS_DIRECTORY, _cancel_after_first_write)
	check(cancel_saw_staging, "cancellation test reaches staged hidden-file writes")
	check(not cancelled.ok and cancelled.code == "cancelled", "cancel after first staged file")
	check(_snapshot(songs_root) == before and not _has_staging(), "staged cancellation rolls back completely")
	installer.request_cancel()
	cancelled = installer.install_zip(copied_zip)
	check(not cancelled.ok and cancelled.code == "cancelled", "request_cancel is not lost before worker starts")
	var thread := Thread.new()
	check(thread.start(installer.install_zip.bind(copied_zip)) == OK, "start caller-owned offline worker")
	installer.request_cancel()
	var threaded: Dictionary = thread.wait_to_finish()
	check(not threaded.ok and threaded.code == "cancelled", "thread-safe cancellation")
	check(_snapshot(songs_root) == before, "thread cancellation preserves songs")
	var nested: Dictionary = installer.install_zip(copied_zip, Installer.SONGS_DIRECTORY, _try_reentrant.bind(installer))
	check(not nested.ok and nested.code == "cancelled" and reentrant_result.get("code") == "busy", "reentrant call is rejected without corruption")
	var conflict_zip := "user://write-conflict-original.zip"
	var conflict_copy := FileAccess.open(conflict_zip, FileAccess.WRITE)
	conflict_copy.store_buffer(FileAccess.get_file_as_bytes(FIXTURES + "write_failure_source.zip"))
	conflict_copy.close()
	var write_conflict: Dictionary = installer.install_zip(conflict_zip, Installer.SONGS_DIRECTORY, _inject_write_conflict)
	check(injected_write_conflict and not write_conflict.ok and write_conflict.code == "write", "staging write failure detected")
	check(_snapshot(songs_root) == before and not _has_staging(), "write failure rolls back without touching songs")
	var held_root := songs_root + "-held-for-self-authored-test"
	check(DirAccess.rename_absolute(songs_root, held_root) == OK, "prepare isolated symlink boundary test")
	var link_directory := DirAccess.open(songs_root.get_base_dir())
	var link_error := link_directory.create_link(held_root, songs_root.get_file())
	check(link_error == OK, "create isolated destination symlink")
	if link_error == OK:
		var link_result: Dictionary = installer.install_zip(copied_zip)
		check(not link_result.ok and link_result.code == "destination", "destination symlink refused before extraction")
		check(DirAccess.remove_absolute(songs_root) == OK, "remove test symlink itself")
	check(DirAccess.rename_absolute(held_root, songs_root) == OK, "restore isolated Songs directory")
	check(_snapshot(songs_root) == before, "symlink refusal preserves every existing song")
	var alias := "user://totally-different-download-cache-1234.zip"
	var alias_file := FileAccess.open(alias, FileAccess.WRITE)
	alias_file.store_buffer(FileAccess.get_file_as_bytes(FIXTURES + "valid_root.zip"))
	alias_file.close()
	var alias_result: Dictionary = installer.install_zip(alias)
	check(not alias_result.ok and alias_result.code == "already_installed", "same archive under a different filename cannot duplicate a song")
	check(_snapshot(songs_root) == before, "renamed duplicate preserves all existing song bytes")
	var destination: Dictionary = installer.install_zip(copied_zip, "user://Elsewhere/Songs")
	check(not destination.ok and destination.code == "destination", "arbitrary Songs destination rejected")
	check(not DirAccess.dir_exists_absolute(ProjectSettings.globalize_path("user://Elsewhere")), "rejected destination not created")
	var remote: Dictionary = installer.install_zip("https://example.invalid/not-fetched.zip")
	check(not remote.ok and remote.code == "source", "URLs rejected without networking")
	var missing: Dictionary = installer.install_zip("user://missing.zip")
	check(not missing.ok and missing.code == "source", "missing local ZIP readable error")
	var oversize_path := "user://oversize-sparse.zip"
	var oversize := FileAccess.open(oversize_path, FileAccess.WRITE)
	oversize.seek(Installer.MAX_ARCHIVE_BYTES)
	oversize.store_8(0)
	oversize.close()
	var oversized: Dictionary = installer.install_zip(oversize_path)
	check(not oversized.ok and oversized.code == "archive_size", "64 MiB compressed limit checked before reading")
	DirAccess.remove_absolute(ProjectSettings.globalize_path(oversize_path))
	check(_snapshot(songs_root) == before and not _has_staging(), "all errors/cancellations preserve installed state")
	var report := {"checks": checks, "fixtures": manifest.size(), "failures": failures, "network_used": false, "original_downloader_executed": false, "hardware_verified": false, "godot": Engine.get_version_info().string}
	var report_file := FileAccess.open("user://test-result.json", FileAccess.WRITE)
	report_file.store_string(JSON.stringify(report, "  ") + "\n")
	report_file.close()
	print("SAFE_SONG_INSTALL_RESULT " + JSON.stringify(report))
	quit(0 if failures.is_empty() else 1)
