extends "res://motion_profile_runtime.gd"
## 0.3.3: current valid orientation becomes the session neutral immediately.
## No hold timer, stillness test, sample averaging or calibration is started.
## Frozen validation/mapping remains authoritative; no pose is fabricated.
var neutral_revisions: Dictionary = {"left":0, "right":0}

func _update_side(hand: String, record: Dictionary) -> void:
	super._update_side(hand, record)
	# First valid sample, reconnection and lifecycle invalidation recover without
	# requiring a button or a stationary controller. Bad samples stay BLOCKED.
	if sessions[hand]["status"] == "NEED_RECENTER":
		_instant_recenter(hand)

func request_recenter(hand: String = "") -> Dictionary:
	var result := {"started": [], "completed": [], "blocked": {}}
	if hand not in ["", "left", "right"]:
		result["blocked"][hand] = "INVALID_SIDE"
		return result
	for side: String in SIDES:
		if not hand.is_empty() and side != hand: continue
		if _instant_recenter(side):
			result["started"].append(side)
			result["completed"].append(side)
		else: result["blocked"][side] = sessions[side]["reason"]
	return result

func _instant_recenter(hand: String) -> bool:
	var session: Dictionary = sessions[hand]
	var record: Dictionary = current_records.get(hand, {})
	if not session["stream_ok"] or session["solution"].is_empty() or not _sample_error(record, hand).is_empty(): return false
	var neutral: Basis = record["sample"]["direction"].orthonormalized()
	if not Mapper.is_valid_basis(neutral): return false
	_invalidate(hand, "RECENTERED_IMMEDIATE")
	session["neutral"] = neutral
	session["neutral_valid"] = true
	session["status"] = "LIVE"
	neutral_revisions[hand] = int(neutral_revisions[hand]) + 1
	events.append("%s RECENTER_READY immediate sample=%d; no stillness gate; session only" % [hand, session["counter"]])
	return true

func status_for(hand: String) -> Dictionary:
	var result: Dictionary = super.status_for(hand)
	result["neutral_revision"] = neutral_revisions.get(hand, -1)
	return result
