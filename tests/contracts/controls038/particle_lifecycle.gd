extends SceneTree
var failures := 0
var p
var holder
func _initialize(): call_deferred("run")
func check(label, passed, detail = {}):
 print("CHECK ", JSON.stringify({"name":label,"passed":passed,"detail":detail}))
 if not passed: failures += 1
func wait_seconds(seconds):
 # The effect expires against wall time. A headless startup timer can advance
 # from an initial engine delta before the same wall time has actually elapsed.
 var deadline := Time.get_ticks_usec() + int(seconds * 1000000.0)
 while Time.get_ticks_usec() < deadline:
  await process_frame
func state(): return {"visible":p.visible,"emitting":p.c1.emitting,"can_process":p.c1.can_process()}
func expired(): return not p.visible and not p.c1.emitting
func run():
 holder = Node3D.new()
 root.add_child(holder)
 p = load("res://game/BeepCube/BeepCube_SliceParticles.tscn").instantiate()
 holder.add_child(p)
 holder.process_mode = Node.PROCESS_MODE_DISABLED
 p.fire()
 check("child_ticks_when_cut_cube_disabled",p.c1.can_process(),state())
 await wait_seconds(1.3)
 check("cut_effect_expires_under_disabled_parent",expired(),state())
 p.fire()
 await wait_seconds(0.15)
 paused = true
 await wait_seconds(1.3)
 check("pause_does_not_preserve_old_burst",expired(),state())
 paused = false
 p.fire()
 await wait_seconds(0.6)
 p.fire()
 await wait_seconds(0.6)
 check("new_burst_not_killed_by_old_expiry",p.visible,state())
 await wait_seconds(0.6)
 check("reused_burst_expires",expired(),state())
 p.fire()
 p.reset()
 check("track_clear_reset_is_immediate",expired(),state())
 p.fire()
 Engine.time_scale = 0.01
 await wait_seconds(1.3)
 check("real_time_expiry_not_scaled_time",expired(),state())
 Engine.time_scale = 1.0
 Engine.max_fps = 5
 p.fire()
 await wait_seconds(1.6)
 check("low_fps_expiry",expired(),state())
 Engine.max_fps = 0
 # Reset and a new spawn must not accidentally resume stale particles.
 p.reset()
 holder.process_mode = Node.PROCESS_MODE_ALWAYS
 await wait_seconds(0.2)
 check("reenable_parent_does_not_resurrect_effect",expired(),state())
 print("PARTICLE_LIFECYCLE_RESULT "+JSON.stringify({"checks":9,"failures":failures,"device_verified":false}))
 quit(0 if failures == 0 else 1)
