extends RefCounted
## Bounded BeatSaver endpoint and metadata policy. No I/O or content execution.
const API_ORIGIN := "https://api.beatsaver.com"
const CDN_ORIGINS := ["https://cdn.beatsaver.com", "https://r2cdn.beatsaver.com", "https://cfcdn.beatsaver.com"]
const LIMITS := {"metadata": 2097152, "cover": 4194304, "preview": 8388608, "archive": 67108864}

static func request_url(kind: String, page: int, data: String = "") -> String:
	if page < 0 or page > 10000: return ""
	match kind:
		"list":
			if data != "plays": return ""
			return API_ORIGIN + "/maps/plays/" + str(page)
		"text_search":
			if data.length() > 200: return ""
			return API_ORIGIN + "/search/text/%d?q=%s&sortOrder=Relevance&automapper=true" % [page, data.uri_encode()]
		"uploader":
			if not data.is_valid_int() or data.to_int() < 0 or data.length() > 12: return ""
			return API_ORIGIN + "/maps/uploader/%s/%d" % [data, page]
	return ""

static func allows_url(url: String, purpose: String) -> bool:
	if not LIMITS.has(purpose) or url.length() > 2048: return false
	for character in url:
		var code: int = character.unicode_at(0)
		if code <= 32 or code == 127 or character == "\\": return false
	if "#" in url: return false
	if purpose == "metadata":
		if not url.begins_with(API_ORIGIN + "/"): return false
		var path := url.trim_prefix(API_ORIGIN)
		return path.begins_with("/maps/plays/") or path.begins_with("/search/text/") or path.begins_with("/maps/uploader/")
	var origin := ""
	for allowed: String in CDN_ORIGINS:
		if url.begins_with(allowed + "/"): origin = allowed
	if origin.is_empty(): return false
	var path := url.trim_prefix(origin + "/")
	# Only published version hash files returned by the official API. No queries,
	# alternate authorities, ports, percent-decoding or arbitrary CDN paths.
	var extensions: Array = [".jpg",".jpeg",".png"] if purpose == "cover" else [{"preview":".mp3", "archive":".zip"}[purpose]]
	for extension: String in extensions:
		if path.ends_with(extension) and is_hash(path.trim_suffix(extension)): return true
	return false

static func is_hash(value: String) -> bool:
	if value.length() != 40: return false
	for character in value:
		if not character in "0123456789abcdef": return false
	return true

static func parse_page(bytes: PackedByteArray) -> Dictionary:
	if bytes.size() > LIMITS.metadata: return {"ok":false,"error":"Metadata exceeds size limit"}
	var parser := JSON.new()
	if parser.parse(bytes.get_string_from_utf8()) != OK: return {"ok":false,"error":"Invalid catalog JSON"}
	var decoded: Variant = parser.data
	if not decoded is Dictionary or not decoded.get("docs") is Array:
		return {"ok":false,"error":"Invalid catalog response"}
	if decoded.docs.size() > 100: return {"ok":false,"error":"Catalog page has too many entries"}
	var songs: Array[Dictionary] = []
	var skipped := 0
	for raw: Variant in decoded.docs:
		var song := sanitize_song(raw)
		if song.is_empty(): skipped += 1
		else: songs.append(song)
	return {"ok":true,"docs":songs,"skipped":skipped,"end":decoded.docs.is_empty()}

static func sanitize_song(raw: Variant) -> Dictionary:
	if not raw is Dictionary: return {}
	var metadata: Variant = raw.get("metadata")
	var uploader: Variant = raw.get("uploader")
	var versions: Variant = raw.get("versions")
	if not metadata is Dictionary or not uploader is Dictionary or not versions is Array or versions.size() > 32: return {}
	var published: Dictionary = {}
	for version: Variant in versions:
		if not version is Dictionary or version.get("state") != "Published": continue
		var hash_value := _text(version.get("hash"), 40)
		if not is_hash(hash_value): continue
		var valid := true
		for pair in [["downloadURL","archive"],["coverURL","cover"],["previewURL","preview"]]:
			var url := _text(version.get(pair[0]), 2048)
			if not allows_url(url, pair[1]) or not url.get_file().begins_with(hash_value + "."): valid = false
		if not valid: continue
		var diffs: Variant = version.get("diffs")
		if not diffs is Array or diffs.is_empty() or diffs.size() > 100: continue
		var safe_diffs: Array[Dictionary] = []
		for diff: Variant in diffs:
			if not diff is Dictionary: continue
			safe_diffs.append({"difficulty":_text(diff.get("difficulty"),40), "characteristic":_text(diff.get("characteristic"),40), "chroma":bool(diff.get("chroma",false)), "me":bool(diff.get("me",false)), "ne":bool(diff.get("ne",false))})
		if safe_diffs.is_empty(): continue
		published = {"hash":hash_value,"state":"Published","diffs":safe_diffs}
		for key in ["downloadURL","coverURL","previewURL"]: published[key] = version[key]
		break
	if published.is_empty(): return {}
	var duration: Variant = metadata.get("duration", 0.0)
	if not (duration is float or duration is int) or not is_finite(float(duration)) or duration < 0 or duration > 86400: return {}
	var uploader_id: Variant = uploader.get("id", -1)
	if not (uploader_id is int or uploader_id is float) or not is_finite(float(uploader_id)) or uploader_id < 0 or uploader_id > 999999999999: return {}
	return {"id":_text(raw.get("id"),32), "name":_text(raw.get("name"),256), "description":_text(raw.get("description"),8192), "uploader":{"id":int(uploader_id)}, "metadata":{"songName":_text(metadata.get("songName"),256), "songAuthorName":_text(metadata.get("songAuthorName"),256), "levelAuthorName":_text(metadata.get("levelAuthorName"),256), "duration":float(duration)}, "versions":[published]}

static func _text(value: Variant, limit: int) -> String:
	return value.left(limit) if value is String else ""

static func safe_jpeg(bytes: PackedByteArray) -> bool:
	return preload("res://switch_adapter/cover_policy.gd").jpeg(bytes)
