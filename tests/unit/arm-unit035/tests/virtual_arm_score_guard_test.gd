extends SceneTree
const Guard = preload("res://adapter/virtual_arm_score_guard.gd")
class FakeController:
	extends Node3D
	var movement_aabb := AABB()
func _initialize() -> void:
	var c:=FakeController.new()
	var checks:=0
	for extent in [0.0,.25,.5,.75,1.0,100.0]:
		c.movement_aabb=AABB(Vector3.ZERO,Vector3.ONE*extent)
		c.set_meta("switch_virtual_arm",false)
		assert(is_equal_approx(Guard.travel_distance_factor(c),clampf((extent-.5)/.5,0,1))); checks+=1
		c.set_meta("switch_virtual_arm",true)
		assert(Guard.travel_distance_factor(c)==0.0); checks+=1
	c.free()
	print(JSON.stringify({"checks":checks,"failures":[],"virtual_travel_bonus":0.0}))
	quit()
