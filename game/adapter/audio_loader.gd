extends RefCounted
static func load_song(path: String) -> AudioStream:
	if path.begins_with("res://"):
		return load(path) as AudioStream
	if not FileAccess.file_exists(path): return null
	var file := FileAccess.open(path, FileAccess.READ)
	if not file or file.get_length() > 64 * 1024 * 1024: return null
	match path.get_extension().to_lower():
		"wav": return AudioStreamWAV.load_from_file(path)
		"ogg", "egg": return AudioStreamOggVorbis.load_from_file(path)
		"mp3": return AudioStreamMP3.load_from_file(path)
	return null
