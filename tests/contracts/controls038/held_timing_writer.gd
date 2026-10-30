extends "res://switch_adapter/timing_diagnostics.gd"
var gate := Semaphore.new()
var held := false
func _write_batch(lines: Array[String], path: String, header: Dictionary, close_after: bool) -> Dictionary:
	if not held:
		held = true
		gate.wait()
	return super._write_batch(lines, path, header, close_after)
