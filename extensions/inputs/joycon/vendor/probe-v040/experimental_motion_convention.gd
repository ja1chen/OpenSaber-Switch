extends RefCounted
## Source-derived EXPERIMENTAL baseline, not a measured Horizon coordinate norm.
## Official sixaxis sample displays native direction columns as rows. This motivates
## transpose=true. Identity C is ONLY a common-frame upright-grip hypothesis.
## No per-side flip is guessed. True physical axis signs still need device testing.
## This candidate is bundled code, NEVER a user-confirmed persisted profile.
const Store = preload("res://motion_profile_store.gd")
const CANDIDATE_ID := "sample-columns-upright-v1"
const SOURCE_URL := "https://github.com/switchbrew/switch-examples/blob/8487e0765351217b993e9ea5ab4fb848be2e2ce6/hid/sixaxis/source/main.c#L65-L71"

static func for_stream(style: String, hand: String) -> Dictionary:
	if not ((style == "JoyDual" and hand in ["left", "right"]) or (style == "JoyLeft" and hand == "left") or (style == "JoyRight" and hand == "right")):
		return {}
	return {"candidate_id": CANDIDATE_ID, "contract": Store.CONTRACT,
		"grip_convention": Store.GRIP_CONVENTION, "mapping_convention": Store.MAPPING_CONVENTION,
		"transpose": true, "transform_row_major9": [1, 0, 0, 0, 1, 0, 0, 0, 1],
		"source_url": SOURCE_URL, "physical_axes_verified": false}
