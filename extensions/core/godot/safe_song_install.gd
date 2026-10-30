extends RefCounted
## Offline, fail-closed ZIP installer. Never calls HTTP, executes map resources, or
## changes settings. Only our own user://OpenSaber/Songs directory is writable.
## Run this synchronous operation on a caller-owned worker if the UI must remain
## responsive; cancel_check must then be thread-safe. Cancellation is cooperative.
## Files and JSON are preserved byte-for-byte, never converted or stripped.

const V4 = preload("beatmap_v4.gd")

const SONGS_DIRECTORY := "user://OpenSaber/Songs"
const MAX_ARCHIVE_BYTES := 64 * 1024 * 1024
const MAX_FILE_BYTES := 64 * 1024 * 1024
const MAX_TOTAL_BYTES := 128 * 1024 * 1024
const MAX_ENTRIES := 512
const MAX_JSON_BYTES := 8 * 1024 * 1024
const MAX_JSON_DEPTH := 48
const MAX_JSON_NODES := 250000
const DATA_EXTENSIONS := ["dat", "json", "ogg", "egg", "wav", "mp3", "png", "jpg", "jpeg", "webp", "bmp", "txt", "md", "license"]
const AUDIO_EXTENSIONS := ["ogg", "egg", "wav", "mp3"]
const COVER_EXTENSIONS := ["png", "jpg", "jpeg", "webp", "bmp"]

var _cancel_requested := false
var _cancel_check := Callable()
var _busy := false
var _state_lock := Mutex.new()
var _crc_table := PackedInt64Array()

func request_cancel() -> void:
	_state_lock.lock()
	_cancel_requested = true
	_state_lock.unlock()

func install_zip(zip_path: String, songs_directory: String = SONGS_DIRECTORY, cancel_check: Callable = Callable()) -> Dictionary:
	_state_lock.lock()
	if _busy:
		_state_lock.unlock()
		return _fail("busy", "An installation is already running on this installer.")
	_busy = true
	_state_lock.unlock()
	_cancel_check = cancel_check
	var result := _install(zip_path, songs_directory)
	_cancel_check = Callable()
	_state_lock.lock()
	_busy = false
	_cancel_requested = false
	_state_lock.unlock()
	return result

func _fail(code: String, message: String) -> Dictionary:
	return {"ok": false, "code": code, "error": message, "installed_path": "", "song_id": ""}

func _cancelled() -> bool:
	_state_lock.lock()
	var requested := _cancel_requested
	_state_lock.unlock()
	return requested or (_cancel_check.is_valid() and bool(_cancel_check.call()))

func _cancel_result() -> Dictionary:
	return _fail("cancelled", "Installation cancelled. Existing songs were not changed.")

func _install(zip_path: String, songs_directory: String) -> Dictionary:
	if _cancelled():
		return _cancel_result()
	var root := ProjectSettings.globalize_path(SONGS_DIRECTORY).trim_suffix("/")
	var requested := ProjectSettings.globalize_path(songs_directory).trim_suffix("/")
	if requested != root or _has_symlink_ancestor(root):
		return _fail("destination", "Songs may only be installed into this game's own non-symlink OpenSaber/Songs directory.")
	if zip_path.contains("://") and not zip_path.begins_with("user://") and not zip_path.begins_with("res://"):
		return _fail("source", "The installer accepts a local ZIP file, not a URL.")
	var source := FileAccess.open(zip_path, FileAccess.READ)
	if source == null:
		return _fail("source", "The local ZIP file cannot be opened.")
	var length := source.get_length()
	if length < 22 or length > MAX_ARCHIVE_BYTES:
		return _fail("archive_size", "ZIP size must be between 22 bytes and 64 MiB.")
	var archive := source.get_buffer(length)
	source.close()
	if archive.size() != length:
		return _fail("source", "The ZIP could not be read completely.")
	var inspected := _inspect_zip(archive)
	if not inspected.ok:
		return inspected
	if _cancelled():
		return _cancel_result()
	var entries: Array = inspected.entries
	var files: Dictionary = {}
	for entry: Dictionary in entries:
		if not entry.directory:
			files[entry.name] = {"size": entry.expanded, "path": ""}
	var located := _locate_song_root(files)
	if not located.ok:
		return located
	var prefix: String = located.prefix
	for entry: Dictionary in entries:
		if not str(entry.name).begins_with(prefix):
			return _fail("song_root", "All ZIP entries must belong to the single song folder.")
	# ID depends only on archive bytes, not a random download/cache filename.
	var id := _safe_id(archive)
	var destination := root.path_join(id)
	if _path_exists(destination):
		return _fail("already_installed", "This song's install directory already exists. Nothing was overwritten.")
	if DirAccess.make_dir_recursive_absolute(root) != OK or _has_symlink_ancestor(root):
		return _fail("destination", "The game's Songs directory is not writable or contains a symlink.")
	var nonce := Crypto.new().generate_random_bytes(12).hex_encode()
	if nonce.length() != 24:
		return _fail("staging", "Could not create a unique staging identifier.")
	var staging := root.path_join(".staging-" + id + "-" + nonce)
	if DirAccess.make_dir_absolute(staging) != OK:
		return _fail("staging", "Could not create the temporary song directory.")
	# Do not retain all expanded song files in RAM. Stream each bounded entry into
	# private staging, verify its final CRC/size, and roll back on any failure.
	# The archive buffer is <=64 MiB; input/output/ring buffers are <=64 KiB each.
	for entry: Dictionary in entries:
		if _cancelled():
			return _rollback(staging, _cancel_result())
		var relative := str(entry.name).substr(prefix.length()).trim_suffix("/")
		var target := staging.path_join(relative)
		if entry.directory:
			if not relative.is_empty() and (DirAccess.make_dir_recursive_absolute(target) != OK or _has_symlink_ancestor(target)):
				return _rollback(staging, _fail("write", "A safe staging directory could not be created."))
			var empty_result := _decode_entry(archive, entry, null)
			if not empty_result.ok:
				return _rollback(staging, empty_result)
			continue
		var parent := target.get_base_dir()
		if DirAccess.make_dir_recursive_absolute(parent) != OK or _has_symlink_ancestor(parent) or _path_exists(target):
			return _rollback(staging, _fail("write", "A safe staging path could not be created: " + relative))
		var file := FileAccess.open(target, FileAccess.WRITE)
		if file == null:
			return _rollback(staging, _fail("write", "Could not write the staged song file: " + relative))
		var decoded := _decode_entry(archive, entry, file)
		file.flush()
		var write_error := file.get_error()
		file.close()
		if not decoded.ok:
			return _rollback(staging, decoded)
		if write_error != OK:
			return _rollback(staging, _fail("write", "The staged song could not be written completely: " + relative))
		files[entry.name].path = target
	var validated := _validate_song(files)
	if not validated.ok:
		return _rollback(staging, validated)
	if _cancelled():
		return _rollback(staging, _cancel_result())
	if _path_exists(destination) or _has_symlink_ancestor(root):
		return _rollback(staging, _fail("already_installed", "The destination now exists or is unsafe. Nothing was overwritten."))
	# Same-filesystem directory rename is the commit point. The app must serialize
	# installs; no existing target is ever deliberately replaced. The private user
	# data directory is trusted against concurrent modification by other processes.
	if DirAccess.rename_absolute(staging, destination) != OK:
		return _rollback(staging, _fail("commit", "Could not commit the staged song. Existing songs were not changed."))
	return {"ok": true, "code": "installed", "error": "", "installed_path": destination + "/", "song_id": id, "song_name": validated.song_name, "file_count": files.size(), "difficulty_count": validated.difficulty_count}

func _inspect_zip(data: PackedByteArray) -> Dictionary:
	var end := -1
	for offset in range(data.size() - 22, maxi(-1, data.size() - 65558), -1):
		if _u32(data, offset) == 0x06054b50 and offset + 22 + _u16(data, offset + 20) == data.size():
			end = offset
			break
	if end < 0:
		return _fail("zip_directory", "ZIP end-of-directory is missing, truncated, or has trailing data.")
	if end >= 20 and _u32(data, end - 20) == 0x07064b50:
		return _fail("zip64", "ZIP64 archives are not supported.")
	var count := _u16(data, end + 10)
	var central_size := _u32(data, end + 12)
	var central_start := _u32(data, end + 16)
	if count == 0xffff or central_size == 0xffffffff or central_start == 0xffffffff:
		return _fail("zip64", "ZIP64 archives are not supported.")
	if _u16(data, end + 4) != 0 or _u16(data, end + 6) != 0 or _u16(data, end + 8) != count:
		return _fail("zip_multidisk", "Split or multi-disk ZIP archives are not supported.")
	if count < 1 or count > MAX_ENTRIES:
		return _fail("entry_count", "A song ZIP must contain 1 to 512 entries.")
	if central_start + central_size != end:
		return _fail("zip_directory", "ZIP central-directory offset or length is invalid.")
	var cursor := central_start
	var entries: Array = []
	var names: Dictionary = {}
	var parent_case: Dictionary = {}
	var total := 0
	for index in range(count):
		if _cancelled():
			return _cancel_result()
		if cursor + 46 > end or _u32(data, cursor) != 0x02014b50:
			return _fail("zip_directory", "A ZIP central-directory record is invalid.")
		var needed := _u16(data, cursor + 6)
		var flags := _u16(data, cursor + 8)
		var method := _u16(data, cursor + 10)
		var crc := _u32(data, cursor + 16)
		var compressed := _u32(data, cursor + 20)
		var expanded := _u32(data, cursor + 24)
		var name_size := _u16(data, cursor + 28)
		var extra_size := _u16(data, cursor + 30)
		var comment_size := _u16(data, cursor + 32)
		var disk := _u16(data, cursor + 34)
		var attributes := _u32(data, cursor + 38)
		var local := _u32(data, cursor + 42)
		var next := cursor + 46 + name_size + extra_size + comment_size
		if next > end or name_size < 1 or name_size > 1024:
			return _fail("zip_directory", "A ZIP filename or central record exceeds its bounds.")
		if needed > 20 or compressed == 0xffffffff or expanded == 0xffffffff or local == 0xffffffff or disk == 0xffff:
			return _fail("zip64", "ZIP64 or a newer unsupported ZIP format was requested.")
		if disk != 0:
			return _fail("zip_multidisk", "Split ZIP entries are not supported.")
		if (flags & ~0x080e) != 0 or (method == 0 and (flags & 6) != 0):
			return _fail("zip_encrypted", "Encrypted or unsupported ZIP entry flags are not allowed.")
		if method != 0 and method != 8:
			return _fail("zip_method", "Only stored and DEFLATE ZIP entries are supported.")
		if compressed > MAX_ARCHIVE_BYTES or expanded > MAX_FILE_BYTES:
			return _fail("file_size", "A ZIP entry exceeds the 64 MiB per-file limit.")
		total += expanded
		if total > MAX_TOTAL_BYTES:
			return _fail("total_size", "Expanded song data exceeds 128 MiB.")
		if method == 0 and compressed != expanded:
			return _fail("zip_size", "A stored ZIP entry has inconsistent sizes.")
		var raw_name := data.slice(cursor + 46, cursor + 46 + name_size)
		var name := raw_name.get_string_from_utf8()
		if name.to_utf8_buffer() != raw_name:
			return _fail("path", "ZIP filenames must use valid UTF-8.")
		if (flags & 0x0800) == 0:
			for byte in raw_name:
				if byte >= 128:
					return _fail("path", "Non-ASCII ZIP filenames must declare UTF-8 encoding.")
		var directory := name.ends_with("/")
		var clean_name := name.trim_suffix("/") if directory else name
		var path_error := _validate_relative_path(clean_name)
		if not path_error.is_empty():
			return _fail("path", path_error)
		var mode := (attributes >> 16) & 0xffff
		var kind := mode & 0xf000
		if kind == 0xa000 or kind not in [0, 0x4000, 0x8000] or (not directory and (mode & 0x49) != 0):
			return _fail("zip_link", "Links, special files, and executable file permissions are not allowed.")
		if (kind == 0x4000 or (attributes & 0x10) != 0) and not directory:
			return _fail("zip_link", "ZIP directory attributes do not match the filename.")
		if directory and (kind == 0x8000 or expanded != 0 or crc != 0):
			return _fail("zip_directory", "Directory entries must be empty and have directory attributes.")
		if not directory and clean_name.get_extension().to_lower() not in DATA_EXTENSIONS:
			return _fail("file_type", "This ZIP contains an unsupported or executable file type: " + clean_name)
		var lower := clean_name.to_lower()
		if names.has(lower):
			return _fail("duplicate_path", "ZIP contains duplicate or case-colliding paths: " + clean_name)
		names[lower] = {"directory": directory, "name": clean_name}
		var parts := clean_name.split("/")
		var partial := ""
		for part_index in range(parts.size() if directory else parts.size() - 1):
			partial = parts[part_index] if partial.is_empty() else partial + "/" + parts[part_index]
			if parent_case.has(partial.to_lower()) and parent_case[partial.to_lower()] != partial:
				return _fail("duplicate_path", "ZIP contains differently cased directory names.")
			parent_case[partial.to_lower()] = partial
		var extra_error := _validate_extra(data, cursor + 46 + name_size, extra_size)
		if not extra_error.is_empty():
			return _fail("zip_extra", extra_error)
		if local + 30 > central_start or _u32(data, local) != 0x04034b50:
			return _fail("zip_offset", "ZIP local-header offset is invalid.")
		if _u16(data, local + 4) != needed or _u16(data, local + 6) != flags or _u16(data, local + 8) != method:
			return _fail("zip_header", "ZIP local and central headers disagree.")
		var local_name_size := _u16(data, local + 26)
		var local_extra_size := _u16(data, local + 28)
		var payload := local + 30 + local_name_size + local_extra_size
		var payload_end := payload + compressed
		if local_name_size != name_size or payload_end > central_start or data.slice(local + 30, local + 30 + local_name_size) != raw_name:
			return _fail("zip_header", "ZIP local filename or payload bounds do not match the directory.")
		extra_error = _validate_extra(data, local + 30 + local_name_size, local_extra_size)
		if not extra_error.is_empty():
			return _fail("zip_extra", extra_error)
		if (flags & 8) == 0:
			if _u32(data, local + 14) != crc or _u32(data, local + 18) != compressed or _u32(data, local + 22) != expanded:
				return _fail("zip_header", "ZIP local CRC or sizes do not match the directory.")
		else:
			if _u32(data, local + 14) not in [0, crc] or _u32(data, local + 18) not in [0, compressed] or _u32(data, local + 22) not in [0, expanded]:
				return _fail("zip_header", "ZIP streaming-entry placeholder values are inconsistent.")
			var descriptor := payload_end
			if descriptor + 4 <= central_start and _u32(data, descriptor) == 0x08074b50:
				descriptor += 4
			if descriptor + 12 > central_start or _u32(data, descriptor) != crc or _u32(data, descriptor + 4) != compressed or _u32(data, descriptor + 8) != expanded:
				return _fail("zip_descriptor", "ZIP streaming-entry data descriptor is invalid.")
			payload_end = descriptor + 12
		entries.append({"name": name, "directory": directory, "method": method, "crc": crc, "compressed": compressed, "expanded": expanded, "offset": local, "payload": payload, "end": payload_end})
		cursor = next
	if cursor != end:
		return _fail("zip_directory", "ZIP directory count or length does not match its records.")
	for lower: String in parent_case:
		if names.has(lower) and not names[lower].directory:
			return _fail("path_conflict", "A ZIP file is also used as a directory.")
	entries.sort_custom(func(a: Dictionary, b: Dictionary) -> bool: return a.offset < b.offset)
	var expected := 0
	for entry: Dictionary in entries:
		if entry.offset != expected:
			return _fail("zip_offset", "ZIP payloads overlap, contain gaps, or have an executable prefix.")
		expected = entry.end
	if expected != central_start:
		return _fail("zip_offset", "ZIP payload boundaries do not end at the central directory.")
	return {"ok": true, "entries": entries}

func _validate_extra(data: PackedByteArray, offset: int, size: int) -> String:
	var cursor := offset
	while cursor < offset + size:
		if cursor + 4 > offset + size:
			return "A ZIP extra-field header is truncated."
		var tag := _u16(data, cursor)
		var length := _u16(data, cursor + 2)
		if cursor + 4 + length > offset + size:
			return "A ZIP extra field extends outside its record."
		if tag == 0x0001:
			return "ZIP64 extra fields are not supported."
		if tag not in [0x5455, 0x7875, 0x000a, 0x5855]:
			return "Unsupported ZIP extra field; alternate paths, links and encryption are not accepted."
		cursor += 4 + length
	return ""

func _decode_entry(archive: PackedByteArray, entry: Dictionary, target: FileAccess) -> Dictionary:
	if entry.method == 0:
		if _crc32_range(archive, entry.payload, entry.expanded) != entry.crc:
			if _cancelled():
				return _cancel_result()
			return _fail("zip_integrity", "ZIP CRC check failed: " + entry.name)
		var copied := 0
		while copied < entry.expanded:
			if _cancelled():
				return _cancel_result()
			var count := mini(65536, entry.expanded - copied)
			if target != null:
				target.store_buffer(archive.slice(entry.payload + copied, entry.payload + copied + count))
				if target.get_error() != OK:
					return _fail("write", "Could not write the staged song file: " + entry.name)
			copied += count
		return {"ok": true}
	# ZIP stores raw DEFLATE. Add a trusted GZIP wrapper with the previously
	# cross-checked CRC/size. Native zlib verifies both. A 64 KiB ring buffer is
	# drained to private staging between feeds, checking size BEFORE each write.
	# Input is sliced from the archive in 32 KiB pieces, never copied wholesale.
	var header := PackedByteArray([0x1f, 0x8b, 8, 0, 0, 0, 0, 0, 0, 255])
	var trailer := PackedByteArray()
	trailer.resize(8)
	trailer.encode_u32(0, entry.crc)
	trailer.encode_u32(4, entry.expanded)
	var stream := StreamPeerGZIP.new()
	if stream.start_decompression(false, 65536) != OK:
		return _fail("zip_integrity", "Could not initialize bounded decompression.")
	var cursor := 0
	var expanded := 0
	while cursor < entry.compressed + 18:
		if _cancelled():
			stream.clear()
			return _cancel_result()
		var input: PackedByteArray
		if cursor < 10:
			input = header.slice(cursor)
		elif cursor < entry.compressed + 10:
			var offset: int = entry.payload + cursor - 10
			input = archive.slice(offset, mini(offset + 32768, entry.payload + entry.compressed))
		else:
			input = trailer.slice(cursor - 10 - entry.compressed)
		var written := stream.put_partial_data(input)
		if written[0] != OK:
			stream.clear()
			return _fail("zip_integrity", "ZIP DEFLATE stream, CRC, or size is corrupt: " + entry.name)
		var available := stream.get_available_bytes()
		if expanded + available > entry.expanded:
			stream.clear()
			return _fail("zip_integrity", "ZIP expands beyond its declared size: " + entry.name)
		if available > 0:
			var output := stream.get_data(available)
			if output[0] != OK:
				stream.clear()
				return _fail("zip_integrity", "Could not read bounded decompression output.")
			if target != null:
				target.store_buffer(output[1])
				if target.get_error() != OK:
					stream.clear()
					return _fail("write", "Could not write the staged song file: " + entry.name)
			expanded += available
		if written[1] == 0 and available == 0:
			stream.clear()
			return _fail("zip_integrity", "ZIP DEFLATE stream has trailing bytes or made no progress: " + entry.name)
		cursor += written[1]
	# zlib at Z_STREAM_END consumes zero further bytes. This probe requires a
	# real end-of-stream including its verified trailer, even for empty files.
	var probe := stream.put_partial_data(PackedByteArray([0]))
	var finished: bool = probe[0] == OK and probe[1] == 0 and stream.get_available_bytes() == 0
	stream.clear()
	if not finished or expanded != entry.expanded:
		return _fail("zip_integrity", "ZIP DEFLATE stream did not terminate with the declared size: " + entry.name)
	return {"ok": true}

func _validate_relative_path(path: String) -> String:
	if path.is_empty() or path.length() > 1024 or path.begins_with("/") or path.contains("\\") or path.contains(":"):
		return "Absolute paths, URLs, backslashes, and empty ZIP paths are not allowed."
	for code in range(path.length()):
		var character := path.unicode_at(code)
		if character < 32 or character == 127 or char(character) in ["<", ">", "\"", "|", "?", "*"]:
			return "A ZIP path contains control or platform-reserved characters."
	for part in path.split("/", true):
		if part.is_empty() or part == "." or part == ".." or part.ends_with(".") or part.ends_with(" ") or part.to_utf8_buffer().size() > 240:
			return "ZIP paths may not contain traversal, empty, oversized, or ambiguous components."
		var stem := part.get_slice(".", 0).to_upper()
		if stem in ["CON", "PRN", "AUX", "NUL"] or (stem.length() == 4 and stem.substr(0, 3) in ["COM", "LPT"] and stem.substr(3).is_valid_int()):
			return "ZIP paths may not use reserved device names."
	return ""

func _locate_song_root(files: Dictionary) -> Dictionary:
	var info_name := ""
	for name: String in files:
		if name.get_file().to_lower() == "info.dat":
			if not info_name.is_empty():
				return _fail("metadata", "A song ZIP must contain exactly one Info.dat.")
			info_name = name
	if info_name.is_empty() or info_name.get_file() not in ["Info.dat", "info.dat"]:
		return _fail("metadata", "The ZIP needs exactly one Info.dat or info.dat using supported capitalization.")
	var parts := info_name.split("/")
	if parts.size() > 2:
		return _fail("song_root", "Info.dat must be at the ZIP root or inside one top-level song folder.")
	var prefix := parts[0] + "/" if parts.size() == 2 else ""
	for name: String in files:
		if not name.begins_with(prefix):
			return _fail("song_root", "A wrapped song ZIP may contain only one top-level song folder.")
	return {"ok": true, "prefix": prefix, "info_name": info_name}

func _validate_song(files: Dictionary) -> Dictionary:
	var located := _locate_song_root(files)
	if not located.ok:
		return located
	var info_name: String = located.info_name
	var prefix: String = located.prefix
	var parsed := _read_staged_json(files, info_name)
	if not parsed.ok:
		return parsed
	var info: Dictionary = parsed.data
	var v4_metadata: Dictionary = {}
	var audio_data: Dictionary = {}
	if info.has("version") and not info.has("_version"):
		v4_metadata = V4.metadata(info)
		if not v4_metadata.ok: return v4_metadata
		info = v4_metadata.info
		if not v4_metadata.audio_data.is_empty():
			var audio_reference := _check_reference(v4_metadata.audio_data, prefix, files, ["dat", "json"], "audio data")
			if not audio_reference.ok: return audio_reference
			var audio_result := _read_staged_json(files, prefix + v4_metadata.audio_data)
			if not audio_result.ok: return audio_result
			audio_data = audio_result.data
			var clock := V4.timeline(audio_data, info._beatsPerMinute)
			if not clock.ok: return clock
		if not v4_metadata.preview.is_empty():
			var preview_reference := _check_reference(v4_metadata.preview, prefix, files, AUDIO_EXTENSIONS, "preview audio")
			if not preview_reference.ok: return preview_reference
	if info.has("version") or not info.get("_version") is String or not str(info._version).begins_with("2."):
		return _fail("unsupported_version", "This player supports V2 and V4 Info.dat metadata.")
	if not info.get("_songName") is String or str(info._songName).strip_edges().is_empty():
		return _fail("metadata", "Info.dat is missing a non-empty song name.")
	for key: String in ["_songName", "_songSubName", "_songAuthorName", "_levelAuthorName", "_environmentName"]:
		if info.has(key) and (not info[key] is String or str(info[key]).length() > 4096):
			return _fail("metadata", "Invalid text metadata field: " + key)
	if not _number(info.get("_beatsPerMinute")) or float(info._beatsPerMinute) <= 0.0 or float(info._beatsPerMinute) > 10000.0:
		return _fail("metadata", "Info.dat needs a finite positive beats-per-minute value.")
	for key: String in ["_previewStartTime", "_previewDuration", "_songTimeOffset"]:
		if info.has(key) and not _number(info[key]):
			return _fail("metadata", "Invalid numeric metadata field: " + key)
	var reference := _check_reference(info.get("_songFilename"), prefix, files, AUDIO_EXTENSIONS, "audio")
	if not reference.ok:
		return reference
	if info.has("_coverImageFilename") and info._coverImageFilename != "":
		reference = _check_reference(info._coverImageFilename, prefix, files, COVER_EXTENSIONS, "cover image")
		if not reference.ok:
			return reference
		if files[prefix + info._coverImageFilename].size > 4 * 1024 * 1024:
			return _fail("metadata", "The cover image exceeds this player's 4 MiB loader limit.")
	if not info.get("_difficultyBeatmapSets") is Array or info._difficultyBeatmapSets.is_empty():
		return _fail("metadata", "Info.dat must contain at least one difficulty set.")
	var difficulty_count := 0
	var checked_maps: Dictionary = {}
	var difficulty_index := 0
	for set_data: Variant in info._difficultyBeatmapSets:
		if not set_data is Dictionary or not set_data.get("_difficultyBeatmaps") is Array or set_data._difficultyBeatmaps.is_empty():
			return _fail("metadata", "Each difficulty set must contain beatmaps.")
		if set_data.has("_beatmapCharacteristicName") and set_data._beatmapCharacteristicName not in ["Standard", "OneSaber", "NoArrows", "Lawless", "Lightshow"]:
			return _fail("unsupported_characteristic", "Rotation or unknown map characteristics are not supported by this player.")
		if difficulty_count + set_data._difficultyBeatmaps.size() > MAX_ENTRIES:
			return _fail("metadata", "Info.dat contains more than 512 difficulty entries.")
		for difficulty: Variant in set_data._difficultyBeatmaps:
			if not difficulty is Dictionary or not difficulty.get("_difficulty") is String or str(difficulty._difficulty).is_empty():
				return _fail("metadata", "A difficulty entry is invalid or unnamed.")
			for key: String in ["_difficultyRank", "_noteJumpMovementSpeed", "_noteJumpStartBeatOffset"]:
				if difficulty.has(key) and not _number(difficulty[key]):
					return _fail("metadata", "A difficulty contains an invalid numeric field: " + key)
			reference = _check_reference(difficulty.get("_beatmapFilename"), prefix, files, ["dat", "json"], "beatmap")
			if not reference.ok:
				return reference
			difficulty_count += 1
			var map_name: String = prefix + difficulty._beatmapFilename
			var light_data: Dictionary = {}
			var light_name := ""
			if not v4_metadata.is_empty():
				light_name = v4_metadata.extras[difficulty_index].lightshow
				if not light_name.is_empty():
					reference = _check_reference(light_name, prefix, files, ["dat", "json"], "lightshow")
					if not reference.ok: return reference
					var light_result := _read_staged_json(files, prefix + light_name, true)
					if not light_result.ok: return light_result
					light_data = light_result.data
			difficulty_index += 1
			var map_key := map_name + "|" + light_name
			if checked_maps.has(map_key): continue
			var map_result := _read_staged_json(files, map_name)
			if not map_result.ok:
				return map_result
			var beatmap: Dictionary = map_result.data
			if beatmap.has("_version") and beatmap.has("version"):
				return _fail("unsupported_version", "Beatmap has conflicting version fields: " + map_name)
			var version: Variant = beatmap.get("_version", beatmap.get("version", info._version))
			if not version is String:
				return _fail("unsupported_version", "Beatmap version must be a string: " + map_name)
			var v2 := (beatmap.has("_version") or not beatmap.has("version")) and (str(version).begins_with("1.") or str(version).begins_with("2."))
			var v3 := beatmap.has("version") and str(version).begins_with("3.")
			var v4 := beatmap.has("version") and str(version) in ["4.0.0", "4.1.0"]
			if v4 or not v4_metadata.is_empty():
				var converted := V4.decode_beatmap(beatmap, audio_data, light_data, info._beatsPerMinute)
				if not converted.ok: return converted
				checked_maps[map_key] = true
				continue
			if not v2 and not v3:
				return _fail("unsupported_version", "Unsupported beatmap version: " + map_name)
			var array_fields: Array = ["_notes", "_obstacles", "_events", "_sliders"] if v2 else ["colorNotes", "bombNotes", "obstacles", "sliders", "burstSliders", "basicBeatmapEvents"]
			for key: String in array_fields:
				if beatmap.has(key) and not beatmap[key] is Array:
					return _fail("beatmap", "A beatmap element collection is not an array: " + key)
				for element: Variant in beatmap.get(key, []):
					if not element is Dictionary:
						return _fail("beatmap", "A beatmap element is not an object: " + key)
			checked_maps[map_key] = true
	return {"ok": true, "prefix": prefix, "song_name": info._songName, "difficulty_count": difficulty_count}

func _number(value: Variant) -> bool:
	return (value is int or value is float) and is_finite(float(value))

func _check_reference(value: Variant, prefix: String, files: Dictionary, extensions: Array, label: String) -> Dictionary:
	if not value is String or not _validate_relative_path(str(value)).is_empty():
		return _fail("reference", "Invalid or unsafe " + label + " reference in Info.dat.")
	if str(value).get_extension().to_lower() not in extensions:
		return _fail("reference", "The " + label + " format is not supported by this player.")
	if not files.has(prefix + str(value)):
		return _fail("reference", "Referenced " + label + " is missing or has different filename capitalization: " + str(value))
	return {"ok": true}

func _read_staged_json(files: Dictionary, name: String, lightshow: bool = false) -> Dictionary:
	if files[name].size < 1 or files[name].size > MAX_JSON_BYTES:
		return _fail("json_size", "Metadata/beatmap JSON must be non-empty and no larger than 8 MiB: " + name)
	var source := FileAccess.open(files[name].path, FileAccess.READ)
	if source == null or source.get_length() != files[name].size:
		return _fail("read", "The staged JSON could not be read safely: " + name)
	var bytes := source.get_buffer(files[name].size)
	source.close()
	if bytes.size() != files[name].size:
		return _fail("read", "The staged JSON could not be read completely: " + name)
	return _parse_json(bytes, name, lightshow)

func _parse_json(bytes: PackedByteArray, label: String, lightshow: bool = false) -> Dictionary:
	if bytes.is_empty() or bytes.size() > MAX_JSON_BYTES:
		return _fail("json_size", "Metadata/beatmap JSON must be non-empty and no larger than 8 MiB: " + label)
	# Bound nesting before passing untrusted input to the JSON parser.
	var depth := 0
	var in_string := false
	var escaped := false
	var structural_nodes := 0
	var node_budget: int = V4.MAX_LIGHTSHOW_NODES if lightshow else MAX_JSON_NODES
	for index in range(bytes.size()):
		if (index & 0xffff) == 0 and _cancelled():
			return _cancel_result()
		var byte := bytes[index]
		if in_string:
			if escaped:
				escaped = false
			elif byte == 92:
				escaped = true
			elif byte == 34:
				in_string = false
		elif byte == 34:
			in_string = true
		elif byte == 123 or byte == 91:
			structural_nodes += 1
			depth += 1
			if depth > MAX_JSON_DEPTH:
				return _fail("json_depth", "JSON nesting exceeds the safe parser limit: " + label)
		elif byte == 125 or byte == 93:
			depth -= 1
		elif byte == 44:
			structural_nodes += 1
		if structural_nodes > node_budget:
			return _fail("json_complexity", "JSON contains too many elements: " + label)
	var json_text := bytes.get_string_from_utf8()
	if json_text.to_utf8_buffer() != bytes:
		return _fail("json", "JSON must use valid UTF-8: " + label)
	var parser := JSON.new()
	if parser.parse(json_text) != OK or not parser.data is Dictionary:
		return _fail("json", "Invalid metadata/beatmap JSON object: " + label)
	if lightshow:
		var compact := V4.compact_lightshow(parser.data)
		if not compact.ok: return compact
	var pending: Array = [parser.data]
	var visited := 0
	while not pending.is_empty():
		visited += 1
		if visited > MAX_JSON_NODES:
			return _fail("json_complexity", "JSON contains too many elements: " + label)
		if (visited & 0x3ff) == 0 and _cancelled():
			return _cancel_result()
		var node: Variant = pending.pop_back()
		if node is float and not is_finite(node):
			return _fail("json", "JSON contains a non-finite numeric value: " + label)
		if node is Dictionary:
			for key: String in node:
				if key in ["_requirements", "requirements"]:
					if not node[key] is Array or not node[key].is_empty():
						return _fail("required_mod", "This song requires mods that this player does not support: " + label)
				pending.append(node[key])
		elif node is Array:
			pending.append_array(node)
	return {"ok": true, "data": parser.data}

func _safe_id(archive: PackedByteArray) -> String:
	var hashing := HashingContext.new()
	hashing.start(HashingContext.HASH_SHA256)
	hashing.update(archive)
	return "song-" + hashing.finish().hex_encode().substr(0, 32)

func _crc32_range(bytes: PackedByteArray, offset: int, length: int) -> int:
	if _crc_table.is_empty():
		_crc_table.resize(256)
		for index in range(256):
			var value := index
			for bit in range(8):
				value = (value >> 1) ^ (0xedb88320 if (value & 1) != 0 else 0)
			_crc_table[index] = value
	var crc := 0xffffffff
	for index in range(length):
		if (index & 0xffff) == 0 and _cancelled():
			return -1
		crc = _crc_table[(crc ^ bytes[offset + index]) & 0xff] ^ (crc >> 8)
	return crc ^ 0xffffffff

func _u16(data: PackedByteArray, offset: int) -> int:
	return data.decode_u16(offset)

func _u32(data: PackedByteArray, offset: int) -> int:
	return data.decode_u32(offset)

func _path_exists(path: String) -> bool:
	return FileAccess.file_exists(path) or DirAccess.dir_exists_absolute(path) or _is_link(path)

func _is_link(path: String) -> bool:
	var parent := DirAccess.open(path.get_base_dir())
	return parent != null and parent.is_link(path.get_file())

func _has_symlink_ancestor(path: String) -> bool:
	var current := path
	while not current.is_empty() and current != current.get_base_dir():
		if _is_link(current):
			return true
		current = current.get_base_dir()
	return false

func _rollback(staging: String, result: Dictionary) -> Dictionary:
	if not _remove_staging(staging):
		result["cleanup_warning"] = "An incomplete temporary song directory remains: " + staging.get_file()
	return result

func _remove_staging(path: String) -> bool:
	# Never follow a link, even if another process modified our temporary files.
	if _has_symlink_ancestor(path.get_base_dir()):
		return false
	if _is_link(path):
		return DirAccess.remove_absolute(path) == OK
	var directory := DirAccess.open(path)
	if directory == null:
		return not _path_exists(path)
	directory.include_hidden = true
	var good := true
	for filename in directory.get_files():
		good = (DirAccess.remove_absolute(path.path_join(filename)) == OK) and good
	for dirname in directory.get_directories():
		good = _remove_staging(path.path_join(dirname)) and good
	return (DirAccess.remove_absolute(path) == OK) and good
