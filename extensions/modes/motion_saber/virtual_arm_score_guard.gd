extends RefCounted
## Virtual grip travel is never evidence of measured real arm travel.
## Leave the original formula untouched for all non-virtual controllers.
static func travel_distance_factor(controller: Node3D) -> float:
	if bool(controller.get_meta("switch_virtual_arm", false)):
		return 0.0
	return clampf((controller.movement_aabb.get_longest_axis_size() - 0.5) / 0.5, 0.0, 1.0)
