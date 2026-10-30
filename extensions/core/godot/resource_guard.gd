extends RefCounted
# Fail safely if a resource dependency is unavailable. Normal builds must never
# use this fallback: the PCK/native-module audit rejects those builds first.

static func _fallback(reason: String) -> ShaderMaterial:
	push_error("SWITCH_RESOURCE_GUARD: " + reason)
	var material := ShaderMaterial.new()
	material.set_meta("switch_guard_fallback", true)
	return material

static func clone_shader_material(material: ShaderMaterial, context: String) -> ShaderMaterial:
	if material == null:
		return _fallback("null shader material: " + context)
	var copy := material.duplicate() as ShaderMaterial
	if copy == null:
		return _fallback("shader material duplication failed: " + context)
	return copy

static func load_shader_material(path: String, required_classes: Array = []) -> ShaderMaterial:
	for type_name in required_classes:
		if not ClassDB.class_exists(type_name):
			return _fallback("missing native class " + str(type_name) + " for " + path)
	var material := ResourceLoader.load(path, "ShaderMaterial") as ShaderMaterial
	return clone_shader_material(material, path)
