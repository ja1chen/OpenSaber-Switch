extends RefCounted
## Stores only deliberately confirmed coordinate conventions, never a neutral
## pose, raw samples, npad slot/generation, or a device-unique identifier.
## The key isolates style + side within CONTRACT, not identical-style hardware
## models. There are no factory presets and FIT_READY is not confirmation.
##
## Schema 1, all object keys are exact allowlists:
## {schema_version: 1, contract: CONTRACT, profiles: {"JoyDual:left": {
##   contract: CONTRACT, grip_convention: GRIP_CONVENTION,
##   mapping_convention: MAPPING_CONVENTION,
##   controller_style: "JoyDual", side: "left",
##   transpose: false, transform_row_major9: [1,0,0, 0,1,0, 0,0,1],
##   evidence: {kind: "user_confirmed", reference: "explicit confirmation"}
## }}}
## The example documents shape only, and is NOT a verified hardware preset.
## Paths other than DEFAULT_PATH are a trusted host-test seam, not user input.
## Single-writer store: same-directory temp, flush, readback, then rename.
## Never deletes the prior file to emulate replacement on a failing platform.
## Godot flush/rename does not establish power-loss durability on Switch.

const CONTRACT: String = "libnx-4.12.0-nx-api1-rowmajor-v1"
const GRIP_CONVENTION: String = "upright-buttons-toward-player-v1"
const MAPPING_CONVENTION: String = "active-relative-conjugation-v1"
const SCHEMA_VERSION: int = 1
const DEFAULT_PATH: String = "user://motion-profiles.json"
const MAX_FILE_BYTES: int = 64 * 1024
const MAX_REFERENCE_BYTES: int = 256
const MAX_PROFILES: int = 4
const PROFILE_KEYS: Array[String] = ["contract", "grip_convention", "mapping_convention", "controller_style", "side", "transpose", "transform_row_major9", "evidence"]
const WRAPPER_KEYS: Array[String] = ["schema_version", "contract", "profiles"]
const EVIDENCE_KEYS: Array[String] = ["kind", "reference"]


static func validate_profile(data: Variant, style: String, side: String) -> Dictionary:
	if not _valid_style_side(style, side):
		return _profile_result(false, {}, "INVALID_STYLE_SIDE")
	if not data is Dictionary or not _exact_keys(data, PROFILE_KEYS):
		return _profile_result(false, {}, "INVALID_PROFILE_SHAPE")
	if not data["contract"] is String or data["contract"] != CONTRACT:
		return _profile_result(false, {}, "PROFILE_CONTRACT_MISMATCH")
	if not data["grip_convention"] is String or data["grip_convention"] != GRIP_CONVENTION:
		return _profile_result(false, {}, "GRIP_CONVENTION_MISMATCH")
	if not data["mapping_convention"] is String or data["mapping_convention"] != MAPPING_CONVENTION:
		return _profile_result(false, {}, "MAPPING_CONVENTION_MISMATCH")
	if not data["controller_style"] is String or data["controller_style"] != style \
			or not data["side"] is String or data["side"] != side:
		return _profile_result(false, {}, "PROFILE_STYLE_SIDE_MISMATCH")
	if not data["transpose"] is bool:
		return _profile_result(false, {}, "TRANSPOSE_NOT_BOOL")
	var values: Variant = data["transform_row_major9"]
	if not values is Array or values.size() != 9:
		return _profile_result(false, {}, "TRANSFORM_NOT_NINE_NUMBERS")
	var rows: Array[int] = [0, 0, 0]
	var columns: Array[int] = [0, 0, 0]
	var canonical: Array[int] = []
	for index: int in range(9):
		var value: Variant = values[index]
		if not _finite_number(value):
			return _profile_result(false, {}, "TRANSFORM_NONFINITE_OR_NONNUMERIC")
		if value != -1 and value != 0 and value != 1:
			return _profile_result(false, {}, "TRANSFORM_NOT_SIGNED_PERMUTATION")
		canonical.append(int(value))
		if value != 0:
			rows[index / 3] += 1
			columns[index % 3] += 1
	if rows != [1, 1, 1] or columns != [1, 1, 1]:
		return _profile_result(false, {}, "TRANSFORM_NOT_SIGNED_PERMUTATION")
	var determinant: int = canonical[0] * (canonical[4] * canonical[8] - canonical[5] * canonical[7]) \
		- canonical[1] * (canonical[3] * canonical[8] - canonical[5] * canonical[6]) \
		+ canonical[2] * (canonical[3] * canonical[7] - canonical[4] * canonical[6])
	if determinant != 1:
		return _profile_result(false, {}, "TRANSFORM_NOT_PROPER_ROTATION")
	var evidence: Variant = data["evidence"]
	if not evidence is Dictionary or not _exact_keys(evidence, EVIDENCE_KEYS):
		return _profile_result(false, {}, "INVALID_EVIDENCE_SHAPE")
	if not evidence["kind"] is String or evidence["kind"] != "user_confirmed":
		return _profile_result(false, {}, "EVIDENCE_NOT_USER_CONFIRMED")
	if not evidence["reference"] is String:
		return _profile_result(false, {}, "INVALID_EVIDENCE_REFERENCE")
	var reference: String = evidence["reference"]
	if reference.strip_edges().is_empty() or reference.to_utf8_buffer().size() > MAX_REFERENCE_BYTES:
		return _profile_result(false, {}, "INVALID_EVIDENCE_REFERENCE")
	for index: int in range(reference.length()):
		if reference.unicode_at(index) < 32 or reference.unicode_at(index) == 127:
			return _profile_result(false, {}, "INVALID_EVIDENCE_REFERENCE")
	return _profile_result(true, {
		"contract": CONTRACT, "grip_convention": GRIP_CONVENTION,
		"mapping_convention": MAPPING_CONVENTION,
		"controller_style": style, "side": side,
		"transpose": data["transpose"], "transform_row_major9": canonical,
		"evidence": {"kind": "user_confirmed", "reference": reference},
	}, "")


static func load_profiles(path: String = DEFAULT_PATH) -> Dictionary:
	if not _valid_path(path):
		return _store_result(false, {}, "INVALID_PATH")
	var absolute_path: String = ProjectSettings.globalize_path(path)
	if DirAccess.dir_exists_absolute(absolute_path):
		return _store_result(false, {}, "PATH_IS_DIRECTORY")
	if not FileAccess.file_exists(path):
		return _store_result(true, {}, "")
	var file: FileAccess = FileAccess.open(path, FileAccess.READ)
	if file == null:
		return _store_result(false, {}, "READ_OPEN_FAILED_%d" % FileAccess.get_open_error())
	var length: int = file.get_length()
	if length <= 0 or length > MAX_FILE_BYTES:
		file.close()
		return _store_result(false, {}, "EMPTY_OR_OVERSIZED_FILE")
	var bytes: PackedByteArray = file.get_buffer(length)
	var read_error: Error = file.get_error()
	file.close()
	if bytes.size() != length or read_error != OK:
		return _store_result(false, {}, "INCOMPLETE_READ")
	if not _valid_utf8(bytes):
		return _store_result(false, {}, "INVALID_UTF8")
	var source: String = bytes.get_string_from_utf8()
	if source.to_utf8_buffer() != bytes:
		return _store_result(false, {}, "INVALID_UTF8")
	var scanner: StrictJson = StrictJson.new()
	var syntax_error: String = scanner.validate(source)
	if not syntax_error.is_empty():
		return _store_result(false, {}, syntax_error)
	var parser: JSON = JSON.new()
	if parser.parse(source) != OK:
		return _store_result(false, {}, "INVALID_JSON")
	return _validate_wrapper(parser.data)


static func save_confirmed_profile(profile: Variant, user_confirmed: Variant, path: String = DEFAULT_PATH) -> Dictionary:
	if typeof(user_confirmed) != TYPE_BOOL or not user_confirmed:
		return _store_result(false, {}, "EXPLICIT_CONFIRMATION_REQUIRED")
	if not profile is Dictionary or not profile.get("controller_style") is String or not profile.get("side") is String:
		return _store_result(false, {}, "INVALID_PROFILE_SHAPE")
	var validated: Dictionary = validate_profile(profile, profile["controller_style"], profile["side"])
	if not validated["ok"]:
		return _store_result(false, {}, validated["error"])
	# A damaged original is evidence, not a reason to erase it or silently reset.
	var previous: Dictionary = load_profiles(path)
	if not previous["ok"]:
		return _store_result(false, {}, "EXISTING_STORE_" + previous["error"])
	var profiles: Dictionary = previous["profiles"].duplicate(true)
	profiles[profile["controller_style"] + ":" + profile["side"]] = validated["profile"]
	var wrapper: Dictionary = {"schema_version": SCHEMA_VERSION, "contract": CONTRACT, "profiles": profiles}
	var serialized: String = JSON.stringify(wrapper, "\t", true) + "\n"
	var payload: PackedByteArray = serialized.to_utf8_buffer()
	if payload.size() > MAX_FILE_BYTES:
		return _store_result(false, {}, "OUTPUT_OVERSIZED")
	# Unique names let later saves proceed after interruption without trusting,
	# overwriting, promoting, or deleting a previous writer's partial file.
	var temporary: String = _unused_temporary_path(path)
	if temporary.is_empty():
		return _store_result(false, {}, "TEMP_NAME_UNAVAILABLE")
	var writer: FileAccess = FileAccess.open(temporary, FileAccess.WRITE)
	if writer == null:
		return _store_result(false, {}, "TEMP_OPEN_FAILED_%d" % FileAccess.get_open_error())
	writer.store_buffer(payload)
	writer.flush()
	var write_error: Error = writer.get_error()
	var written: int = writer.get_position()
	writer.close()
	if write_error != OK or written != payload.size():
		_remove_owned_temporary(temporary)
		return _store_result(false, {}, "TEMP_WRITE_FAILED")
	var reread: FileAccess = FileAccess.open(temporary, FileAccess.READ)
	if reread == null:
		_remove_owned_temporary(temporary)
		return _store_result(false, {}, "TEMP_READBACK_FAILED")
	var identical: bool = reread.get_length() == payload.size() and reread.get_buffer(payload.size()) == payload
	var reread_error: Error = reread.get_error()
	reread.close()
	if not identical or reread_error != OK:
		_remove_owned_temporary(temporary)
		return _store_result(false, {}, "TEMP_READBACK_MISMATCH")
	var checked: Dictionary = load_profiles(temporary)
	if not checked["ok"]:
		_remove_owned_temporary(temporary)
		return _store_result(false, {}, "TEMP_VALIDATION_" + checked["error"])
	# The native same-filesystem rename is the only replacement operation.
	# If unavailable/failing, retain the old target, never delete it as fallback.
	var rename_error: Error = DirAccess.rename_absolute(ProjectSettings.globalize_path(temporary), ProjectSettings.globalize_path(path))
	if rename_error != OK:
		_remove_owned_temporary(temporary)
		return _store_result(false, {}, "ATOMIC_RENAME_FAILED_%d" % rename_error)
	return _store_result(true, profiles, "")


static func _unused_temporary_path(path: String) -> String:
	# Single application writer only: GDScript FileAccess has no exclusive-create
	# primitive. Independent writers must be serialized outside this store.
	for attempt: int in range(8):
		var candidate: String = "%s.tmp.%d.%d.%d" % [path, Time.get_ticks_usec(), randi(), attempt]
		if not FileAccess.file_exists(candidate) and not DirAccess.dir_exists_absolute(ProjectSettings.globalize_path(candidate)):
			return candidate
	return ""


static func _remove_owned_temporary(path: String) -> void:
	# A cleanup failure leaves an ignored orphan; it never triggers old-file
	# deletion. This is only called after this save created the new temp itself.
	DirAccess.remove_absolute(ProjectSettings.globalize_path(path))


static func _validate_wrapper(data: Variant) -> Dictionary:
	if not data is Dictionary or not _exact_keys(data, WRAPPER_KEYS):
		return _store_result(false, {}, "INVALID_WRAPPER_SHAPE")
	# JSON has one number type: 1 and 1.0 decode alike. Booleans/strings do not.
	if not _finite_number(data["schema_version"]) or data["schema_version"] != SCHEMA_VERSION:
		return _store_result(false, {}, "UNSUPPORTED_SCHEMA")
	if not data["contract"] is String or data["contract"] != CONTRACT:
		return _store_result(false, {}, "STORE_CONTRACT_MISMATCH")
	if not data["profiles"] is Dictionary or data["profiles"].size() > MAX_PROFILES:
		return _store_result(false, {}, "INVALID_PROFILES_SHAPE")
	var profiles: Dictionary = {}
	for key: Variant in data["profiles"]:
		if not key is String:
			return _store_result(false, {}, "INVALID_PROFILE_KEY")
		var parts: PackedStringArray = key.split(":", true)
		if parts.size() != 2 or not _valid_style_side(parts[0], parts[1]):
			return _store_result(false, {}, "INVALID_PROFILE_KEY")
		var validated: Dictionary = validate_profile(data["profiles"][key], parts[0], parts[1])
		if not validated["ok"]:
			return _store_result(false, {}, key + ":" + validated["error"])
		profiles[key] = validated["profile"]
	return _store_result(true, profiles, "")


static func _valid_style_side(style: String, side: String) -> bool:
	return (style == "JoyDual" and side in ["left", "right"]) \
		or (style == "JoyLeft" and side == "left") or (style == "JoyRight" and side == "right")


static func _valid_path(path: String) -> bool:
	for index: int in range(path.length()):
		if path.unicode_at(index) == 0:
			return false
	return not path.is_empty() and not path.ends_with("/") and (path == DEFAULT_PATH or path.is_absolute_path())


static func _valid_utf8(bytes: PackedByteArray) -> bool:
	# Check before decoding, so malformed disk data cannot cause replacement
	# characters or engine decoding diagnostics to masquerade as valid evidence.
	var position: int = 0
	while position < bytes.size():
		var first: int = bytes[position]
		position += 1
		if first < 128:
			if first == 0:
				return false
			continue
		var continuation: int = 0
		var codepoint: int = 0
		var minimum: int = 0
		if first >= 194 and first <= 223:
			continuation = 1
			codepoint = first & 31
			minimum = 128
		elif first >= 224 and first <= 239:
			continuation = 2
			codepoint = first & 15
			minimum = 2048
		elif first >= 240 and first <= 244:
			continuation = 3
			codepoint = first & 7
			minimum = 65536
		else:
			return false
		if position + continuation > bytes.size():
			return false
		for ignored: int in range(continuation):
			var byte: int = bytes[position]
			position += 1
			if byte < 128 or byte > 191:
				return false
			codepoint = (codepoint << 6) | (byte & 63)
		if codepoint < minimum or codepoint > 1114111 or (codepoint >= 55296 and codepoint <= 57343):
			return false
	return true


static func _finite_number(value: Variant) -> bool:
	return (typeof(value) == TYPE_INT or typeof(value) == TYPE_FLOAT) and is_finite(float(value))


static func _exact_keys(data: Dictionary, expected: Array[String]) -> bool:
	if data.size() != expected.size():
		return false
	for key: Variant in data:
		if not key is String or not key in expected:
			return false
	return true


static func _profile_result(ok: bool, profile: Dictionary, error: String) -> Dictionary:
	return {"ok": ok, "profile": profile, "error": error}


static func _store_result(ok: bool, profiles: Dictionary, error: String) -> Dictionary:
	return {"ok": ok, "profiles": profiles, "error": error}


class StrictJson:
	## Godot's JSON parser is deliberately permissive and loses duplicate keys.
	## This bounded grammar pass rejects duplicates (including escaped aliases),
	## trailing commas, non-JSON numbers, excessive nesting, and extra tokens.
	extends RefCounted
	var source: String = ""
	var position: int = 0
	var tokens: int = 0
	var error: String = ""

	func validate(text: String) -> String:
		source = text
		position = 0
		tokens = 0
		error = ""
		if not _value(0):
			return error
		_whitespace()
		return "JSON_TRAILING_CONTENT" if position != source.length() else ""

	func _value(depth: int) -> bool:
		_whitespace()
		tokens += 1
		if depth > 8 or tokens > 256:
			return _fail("JSON_COMPLEXITY_LIMIT")
		if position >= source.length():
			return _fail("JSON_INCOMPLETE")
		var character: String = source[position]
		if character == "{":
			return _object(depth)
		if character == "[":
			return _array(depth)
		if character == "\"":
			return _string()
		for literal: String in ["true", "false", "null"]:
			if source.substr(position, literal.length()) == literal:
				position += literal.length()
				return true
		return _number()

	func _object(depth: int) -> bool:
		position += 1
		_whitespace()
		if _consume("}"):
			return true
		var keys: Dictionary = {}
		while position < source.length():
			var start: int = position
			if not _string():
				return false
			var key: Variant = JSON.parse_string(source.substr(start, position - start))
			if not key is String:
				return _fail("JSON_INVALID_KEY")
			if keys.has(key):
				return _fail("JSON_DUPLICATE_KEY")
			keys[key] = true
			_whitespace()
			if not _consume(":") or not _value(depth + 1):
				return _fail("JSON_INVALID_OBJECT")
			_whitespace()
			if _consume("}"):
				return true
			if not _consume(","):
				return _fail("JSON_INVALID_OBJECT")
			_whitespace()
		return _fail("JSON_INCOMPLETE_OBJECT")

	func _array(depth: int) -> bool:
		position += 1
		_whitespace()
		if _consume("]"):
			return true
		while position < source.length():
			if not _value(depth + 1):
				return false
			_whitespace()
			if _consume("]"):
				return true
			if not _consume(","):
				return _fail("JSON_INVALID_ARRAY")
		return _fail("JSON_INCOMPLETE_ARRAY")

	func _string() -> bool:
		if not _consume("\""):
			return _fail("JSON_EXPECTED_STRING")
		while position < source.length():
			var character: String = source[position]
			position += 1
			if character == "\"":
				return true
			if character.unicode_at(0) < 32:
				return _fail("JSON_CONTROL_CHARACTER")
			if character == "\\":
				if position >= source.length():
					return _fail("JSON_INCOMPLETE_ESCAPE")
				var escaped: String = source[position]
				position += 1
				if escaped == "u":
					var codepoint: int = _hex_quad()
					if codepoint <= 0:
						return _fail("JSON_INVALID_UNICODE_ESCAPE")
					if codepoint >= 55296 and codepoint <= 56319:
						if not _consume("\\") or not _consume("u"):
							return _fail("JSON_UNPAIRED_SURROGATE")
						var low: int = _hex_quad()
						if low < 56320 or low > 57343:
							return _fail("JSON_UNPAIRED_SURROGATE")
					elif codepoint >= 56320 and codepoint <= 57343:
						return _fail("JSON_UNPAIRED_SURROGATE")
				elif not escaped in ["\"", "\\", "/", "b", "f", "n", "r", "t"]:
					return _fail("JSON_INVALID_ESCAPE")
		return _fail("JSON_INCOMPLETE_STRING")

	func _hex_quad() -> int:
		var start: int = position
		for ignored: int in range(4):
			if position >= source.length() or not source[position] in "0123456789abcdefABCDEF":
				return -1
			position += 1
		return source.substr(start, 4).hex_to_int()

	func _number() -> bool:
		var start: int = position
		var exponent_value: int = 0
		_consume("-")
		if not _consume("0"):
			if position >= source.length() or not source[position] in "123456789":
				return _fail("JSON_INVALID_NUMBER")
			_digits()
		if _consume("."):
			if not _digits():
				return _fail("JSON_INVALID_FRACTION")
		if _consume("e") or _consume("E"):
			var negative_exponent: bool = false
			if not _consume("+"):
				negative_exponent = _consume("-")
			var exponent_start: int = position
			if not _digits():
				return _fail("JSON_INVALID_EXPONENT")
			# This schema only needs -1/0/1 and version 1. Keep accepted numeric
			# encodings far inside float range, before Godot's permissive decoder
			# can overflow or silently turn an underflow into a zero matrix cell.
			var exponent: String = source.substr(exponent_start, position - exponent_start)
			if exponent.length() > 2 or exponent.to_int() > 32:
				return _fail("JSON_NUMBER_ENCODING_LIMIT")
			exponent_value = exponent.to_int() * (-1 if negative_exponent else 1)
		if position - start > 64:
			return _fail("JSON_NUMBER_ENCODING_LIMIT")
		# Every numeric field of schema 1 is exactly -1, 0, or 1. Check the
		# decimal coefficient before float decoding, so 1.00000000000000001
		# cannot round to 1 and sneak a non-discrete transform past validation.
		var token: String = source.substr(start, position - start).trim_prefix("-").to_lower()
		var coefficient: String = token.split("e")[0]
		var dot: int = coefficient.find(".")
		var fractional_digits: int = 0 if dot < 0 else coefficient.length() - dot - 1
		coefficient = coefficient.replace(".", "")
		while coefficient.begins_with("0"):
			coefficient = coefficient.substr(1)
		if coefficient.is_empty():
			return true
		var trailing_zeros: int = 0
		while coefficient.ends_with("0"):
			coefficient = coefficient.left(-1)
			trailing_zeros += 1
		if coefficient != "1" or exponent_value + trailing_zeros - fractional_digits != 0:
			return _fail("JSON_NUMBER_NOT_SCHEMA_VALUE")
		return true

	func _digits() -> bool:
		var start: int = position
		while position < source.length() and source[position] in "0123456789":
			position += 1
		return position != start

	func _consume(character: String) -> bool:
		if position < source.length() and source[position] == character:
			position += 1
			return true
		return false

	func _whitespace() -> void:
		while position < source.length() and source[position] in [" ", "\t", "\r", "\n"]:
			position += 1

	func _fail(reason: String) -> bool:
		if error.is_empty():
			error = reason
		return false
