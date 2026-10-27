extends RefCounted
## Read bounded image headers before allocation. This is not a decoder or proof
## of image validity: Godot still validates the complete image after this gate.
const MAX_BYTES := 4 * 1024 * 1024
static func format_from_bytes(bytes: PackedByteArray) -> String:
	for extension in ["png","jpg","webp","bmp"]:
		if allows(bytes,extension): return extension
	return ""

static func decode(bytes: PackedByteArray) -> Image:
	var format := format_from_bytes(bytes)
	if format.is_empty(): return null
	var image := Image.new()
	var error := ERR_INVALID_DATA
	match format:
		"png": error = image.load_png_from_buffer(bytes)
		"jpg": error = image.load_jpg_from_buffer(bytes)
		"webp": error = image.load_webp_from_buffer(bytes)
		"bmp": error = image.load_bmp_from_buffer(bytes)
	if error != OK or image.is_empty() or not _dimensions(image.get_width(),image.get_height()): return null
	if maxi(image.get_width(),image.get_height()) > 512:
		var ratio := 512.0/maxi(image.get_width(),image.get_height())
		image.resize(maxi(1,roundi(image.get_width()*ratio)),maxi(1,roundi(image.get_height()*ratio)))
	return image
static func _dimensions(width: int, height: int) -> bool:
	return width > 0 and height > 0 and width <= 4096 and height <= 4096 and width * height <= 8388608
static func _be32(b: PackedByteArray, p: int) -> int:
	return (int(b[p]) << 24) | (int(b[p+1]) << 16) | (int(b[p+2]) << 8) | int(b[p+3])
static func allows(b: PackedByteArray, extension: String) -> bool:
	if b.size() < 12 or b.size() > MAX_BYTES: return false
	match extension.to_lower():
		"jpg", "jpeg": return jpeg(b)
		"png":
			if b.size() < 33 or b.slice(0,8) != PackedByteArray([137,80,78,71,13,10,26,10]): return false
			if _be32(b,8) != 13 or b.slice(12,16).get_string_from_ascii() != "IHDR": return false
			return _dimensions(_be32(b,16),_be32(b,20))
		"bmp":
			if b.size() < 26 or b[0] != 66 or b[1] != 77: return false
			var header := b.decode_u32(14)
			if header == 12: return _dimensions(b.decode_u16(18),b.decode_u16(20))
			if header >= 40 and header <= 124 and b.size() >= 14 + header:
				return _dimensions(b.decode_s32(18),absi(b.decode_s32(22)))
		"webp":
			if b.slice(0,4).get_string_from_ascii() != "RIFF" or b.slice(8,12).get_string_from_ascii() != "WEBP": return false
			if b.decode_u32(4) + 8 != b.size(): return false
			var p := 12
			while p + 8 <= b.size():
				var kind := b.slice(p,p+4).get_string_from_ascii()
				var length := b.decode_u32(p+4)
				p += 8
				if length > b.size()-p: return false
				if kind == "VP8X":
					if length != 10: return false
					# Animated covers can hide arbitrarily many decoded frames.
					if b[p] & 2: return false
					return _dimensions(1+b[p+4]+(int(b[p+5])<<8)+(int(b[p+6])<<16),1+b[p+7]+(int(b[p+8])<<8)+(int(b[p+9])<<16))
				if kind == "VP8L":
					if length < 5 or b[p] != 0x2f: return false
					var bits := b.decode_u32(p+1)
					return _dimensions(1+(bits&0x3fff),1+((bits>>14)&0x3fff))
				if kind == "VP8 ":
					if length < 10 or b.slice(p+3,p+6) != PackedByteArray([0x9d,0x01,0x2a]): return false
					return _dimensions(b.decode_u16(p+6)&0x3fff,b.decode_u16(p+8)&0x3fff)
				p += length + (length & 1)
	return false
static func jpeg(bytes: PackedByteArray) -> bool:
	if bytes.size() < 4 or bytes.size() > MAX_BYTES or bytes[0] != 0xff or bytes[1] != 0xd8: return false
	var offset := 2
	while offset + 4 <= bytes.size():
		if bytes[offset] != 0xff: return false
		while offset < bytes.size() and bytes[offset] == 0xff: offset += 1
		if offset >= bytes.size(): return false
		var marker := bytes[offset]
		offset += 1
		if marker == 0xd9 or marker == 0xda: return false
		if marker == 0x01 or (marker >= 0xd0 and marker <= 0xd7): continue
		if offset + 2 > bytes.size(): return false
		var length := bytes[offset] * 256 + bytes[offset+1]
		if length < 2 or offset + length > bytes.size(): return false
		if marker in [0xc0,0xc1,0xc2]:
			if length < 8: return false
			return _dimensions(bytes[offset+5]*256+bytes[offset+6],bytes[offset+3]*256+bytes[offset+4])
		offset += length
	return false
