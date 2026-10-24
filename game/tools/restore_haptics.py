"""Restore bounded per-hand vibration without changing original scoring/motion.

Applied by compose.py after its baseline controller compatibility patch.
Canonical sources live here and in adapter/, never in generated projects.
"""


def apply(out, edit, func, sub):
    def controller(s):
        s = sub(s, 'var _rumble_duration_remaining := 0.0', '''var _rumble_duration_remaining := 0.0

var _switch_haptic_input: WeakRef
var _switch_haptic_side := ""

func configure_switch_haptics(input: Node, side: String) -> void:
	_switch_haptic_input = weakref(input)
	_switch_haptic_side = side''')
        # Fail closed if the baseline stops being the reviewed no-XR stub.
        assert 'pass # Per-side haptics require a native API; do not send XR calls.' in s
        s = func(s, 'simple_rumble', '''func simple_rumble(intensity: float, duration: float) -> void:
	var input: Object = _switch_haptic_input.get_ref() if _switch_haptic_input != null else null
	_is_simple_rumbling = false
	_rumble_duration_remaining = 0.0
	if not is_instance_valid(input) or not input.has_method("request_rumble"): return
	if input.call("request_rumble", _switch_haptic_side, intensity, duration):
		# Native state is authoritative after stop/disconnect/recenter. The local
		# timer preserves the original short pulse arbitration and countdown.
		_is_simple_rumbling = intensity > 0.0 and duration > 0.0
		_rumble_duration_remaining = clampf(duration, 0.0, 0.25) if _is_simple_rumbling else 0.0''')
        s = func(s, 'is_simple_rumbling', '''func is_simple_rumbling() -> bool:
	var input: Object = _switch_haptic_input.get_ref() if _switch_haptic_input != null else null
	return _is_simple_rumbling and is_instance_valid(input) and bool(input.call("is_rumbling", _switch_haptic_side))''')
        # Do not replace per-frame AABB reset with a scoring/swing workaround.
        s = sub(s, 'func _physics_process(_dt: float) -> void:\n\treset_movement_aabb()',
                'func _physics_process(dt: float) -> void:\n\treset_movement_aabb()\n\t_update_rumble(dt)')
        return s

    edit('game/scripts/BeepSaberController.gd', controller)
