extends RefCounted
## Only channels with playable light events may start dark. Newer beatmaps can
## contain rotation/unsupported events while their lights live in event boxes.
## Those channels keep the original no-lightshow ambience instead of going dark.

static func initialize(driver: Node, events: Array, left: Color, right: Color, rotation_data: Dictionary = {}, color_data: Dictionary = {}) -> Dictionary:
	var legacy_rotation := false
	var channels: Dictionary = {}
	for event in events:
		if event != null and event.type == 8: legacy_rotation = true
		if event != null and event.type >= 0 and event.type < 5 and event.value >= 0 and event.value <= 12:
			channels[event.type] = true
	driver.reset_stage_motion(rotation_data,legacy_rotation)
	if driver.disabled:
		driver.set_all_off()
	else:
		driver.set_all_on(left,right)
		for channel: int in channels: driver.turn_light_off(channel)
		driver.configure_stage_colors(color_data, channels, left, right)
	var projected: Array = []
	for channel in color_data.get("channels",[]).size():
		if not channels.has(channel) and not color_data.channels[channel].is_empty():projected.append(channel)
	return {"events":events.size(),"authored_light_channels":channels.keys(),"projected_light_channels":projected,"ambient_channels":5-channels.size()-projected.size(),"disabled":driver.disabled,"rotation_mode":"legacy" if legacy_rotation else ("v3_boxes" if not rotation_data.get("tracks",[]).is_empty() else "none"),"rotation_source_groups":rotation_data.get("source_groups",0),"color_source_groups":color_data.get("source_groups",0)}
