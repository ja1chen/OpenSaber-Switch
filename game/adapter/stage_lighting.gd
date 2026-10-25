extends RefCounted
## Only channels with playable light events may start dark. Newer beatmaps can
## contain rotation/unsupported events while their lights live in event boxes.
## Those channels keep the original no-lightshow ambience instead of going dark.

static func initialize(driver: Node, events: Array, left: Color, right: Color) -> Dictionary:
	var channels: Dictionary = {}
	for event in events:
		if event != null and event.type >= 0 and event.type < 5 and event.value >= 0 and event.value <= 12:
			channels[event.type] = true
	if driver.disabled:
		driver.set_all_off()
	else:
		driver.set_all_on(left,right)
		for channel: int in channels: driver.turn_light_off(channel)
	return {"events":events.size(),"authored_light_channels":channels.keys(),"ambient_channels":5-channels.size(),"disabled":driver.disabled}
