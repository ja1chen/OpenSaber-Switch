extends SceneTree

var failures: Array[String] = []
var checks := 0

func _initialize() -> void:
	call_deferred("run")

func check(value: bool, label: String) -> void:
	checks += 1
	if not value:
		failures.append(label)
		push_error("CHECK_FAIL " + label)

func run() -> void:
	var guard = load("res://switch_adapter/resource_guard.gd")
	check(ClassDB.class_exists("FastNoiseLite"), "required FastNoiseLite registered")
	check(ClassDB.class_exists("NoiseTexture2D"), "required NoiseTexture2D registered")
	var original = load("res://game/Arc/Arc.material")
	check(original is ShaderMaterial, "original Arc material loaded")
	var loaded = guard.load_shader_material("res://game/Arc/Arc.material", ["FastNoiseLite", "NoiseTexture2D"])
	check(not loaded.has_meta("switch_guard_fallback"), "normal material never falls back")
	check(loaded != original and loaded.shader == original.shader, "normal shader preserved in distinct copy")
	var arc = load("res://game/Arc/Arc.gd")
	for material in [arc.left_material, arc.right_material, arc.left_material_magnet, arc.right_material_magnet]:
		check(material is ShaderMaterial and not material.has_meta("switch_guard_fallback"), "Arc static material valid without fallback")
	check(arc.left_material != arc.right_material, "left and right shader state isolated")
	print("EXPECTED_GUARD_ERRORS_BEGIN")
	var null_copy = guard.clone_shader_material(null, "deliberate test null")
	check(null_copy is ShaderMaterial and null_copy.get_meta("switch_guard_fallback", false), "null material produces marked fallback without duplicate call")
	var absent_class = guard.load_shader_material("res://game/Arc/Arc.material", ["DeliberatelyMissingNativeClass"])
	check(absent_class is ShaderMaterial and absent_class.get_meta("switch_guard_fallback", false), "missing class detected before material load")
	var missing_file = guard.load_shader_material("res://deliberately_missing.material")
	check(missing_file is ShaderMaterial and missing_file.get_meta("switch_guard_fallback", false), "missing material fails safely")
	print("EXPECTED_GUARD_ERRORS_END")
	await process_frame
	print("RESOURCE_GUARD_RESULT " + JSON.stringify({"checks": checks, "failures": failures, "hardware_verified": false}))
	quit(1 if failures.size() else 0)
