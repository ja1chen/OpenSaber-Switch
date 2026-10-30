extends RefCounted
## V3 rotation-event boxes projected onto the fixed OpenSaber ring stage.
## Group geometry differs from official environments: sample active source
## groups across our 13 rings, and project each group's most expressive axis
## onto the ring plane. Timing, filtering and angle transitions remain authored.
const Format = preload("beatmap_v4.gd")
const RING_COUNT := 13
const MAX_KEYS := 100000

static func filtered_indices(filter: Dictionary) -> Array:
	var selected: Array = []
	var kind := int(filter.get("f", 1))
	var p := int(filter.get("p", 1))
	var t := int(filter.get("t", 0))
	for index in RING_COUNT:
		if kind == 1:
			if p > 0 and int(index * p / float(RING_COUNT)) == t: selected.append(index)
		elif kind == 2:
			if index >= p and (index - p) % maxi(1,t) == 0: selected.append(index)
	if filter.get("r", 0) != 0: selected.reverse()
	# Fixed-stage emitter topology: deterministic random order and limits, no
	# global RNG changes. Chunked distributions are represented by our rings.
	if int(filter.get("n",0)) != 0:
		var random := RandomNumberGenerator.new()
		random.seed = int(filter.get("s",0))
		for i in range(selected.size()-1,0,-1):
			var j := random.randi_range(0,i)
			var saved: int = selected[i]; selected[i]=selected[j]; selected[j]=saved
	var limit := float(filter.get("l",0))
	if limit > 0 and limit < 1: selected.resize(maxi(1,ceili(selected.size()*limit)))
	if (int(filter.get("n",0)) & 1) != 0:
		selected.sort()
		if filter.get("r",0) != 0: selected.reverse()
	return selected

static func build(data: Dictionary, clock: Dictionary = {}) -> Dictionary:
	if not str(data.get("version", "")).begins_with("3."): return {"ok":true,"tracks":[],"source_groups":0,"keys":0}
	var groups: Variant = data.get("lightRotationEventBoxGroups", [])
	if not groups is Array: return Format.fail("Invalid V3 rotation groups.")
	if groups.is_empty(): return {"ok":true,"tracks":[],"source_groups":0,"keys":0}
	for event in data.get("basicBeatmapEvents",[]):
		if event is Dictionary and int(event.get("et",-1)) == 8:
			return {"ok":true,"tracks":[],"source_groups":0,"keys":0,"legacy_precedence":true}
	var valid := Format.validate_tree({"groups":groups})
	if not valid.ok: return valid
	var raw: Dictionary = {}
	var count := 0
	for group in groups:
		if not group is Dictionary or not group.get("e", []) is Array: return Format.fail("Invalid V3 rotation group.")
		if not Format.number(group.get("b",0)) or not Format.number(group.get("g",0)): return Format.fail("Invalid rotation group time/id.")
		for box in group.get("e", []):
			if not box is Dictionary or not box.get("l", []) is Array or not box.get("f", {}) is Dictionary: return Format.fail("Invalid V3 rotation box.")
			for key in ["w","d","s","t","b","a","r","i"]:
				if not Format.number(box.get(key,0)): return Format.fail("Invalid rotation distribution number.")
			var filter: Dictionary = box.get("f", {})
			for key in ["f","p","t","r","c","n","s","l","d"]:
				if not Format.number(filter.get(key,0)): return Format.fail("Invalid rotation index filter.")
			if int(filter.get("f",1)) not in [1,2]: return Format.fail("Unknown V3 rotation index filter.")
			var selected := filtered_indices(filter)
			for position in selected.size():
				var index: int = selected[position]
				var fraction := position / maxf(1.0,selected.size()-1.0)
				var delay: float = float(box.get("w",0)) * (fraction if int(box.get("d",1)) == 1 else position)
				var distributed := eased(fraction,int(box.get("i",0)))
				var spread := float(box.get("s",0)) * (distributed if int(box.get("t",1)) == 1 else distributed*maxi(0,selected.size()-1))
				var axis := int(box.get("a",0))
				if axis < 0 or axis > 2: return Format.fail("Invalid V3 rotation axis.")
				var channel := "%d:%d:%d" % [int(group.get("g",0)),axis,index]
				if not raw.has(channel): raw[channel] = {"group":int(group.get("g",0)),"axis":axis,"index":index,"keys":[]}
				for event_index in box.get("l",[]).size():
					var event: Variant = box.l[event_index]
					if not event is Dictionary: return Format.fail("Invalid V3 rotation keyframe.")
					for key in ["b","p","e","r","o","l"]:
						if not Format.number(event.get(key,0)): return Format.fail("Invalid V3 rotation keyframe number.")
					var beat: float = float(group.get("b",0)) + float(event.get("b",0)) + delay
					var angle := float(event.get("r",0)) + (spread if event_index > 0 or box.get("b",0) != 0 else 0.0)
					if box.get("r",0) != 0: angle = -angle
					if absf(beat)>1000000 or absf(angle)>100000 or absf(float(event.get("l",0)))>100: return Format.fail("Excessive V3 rotation value.")
					if not clock.is_empty(): beat = Format.mapped_beat(beat,clock)
					raw[channel]["keys"].append({"b":beat,"r":angle,"p":int(event.get("p",0)),"e":int(event.get("e",-1)),"o":(3-int(event.get("o",0)) if box.get("r",0) != 0 and int(event.get("o",0)) in [1,2] else int(event.get("o",0))),"l":int(event.get("l",0)),"order":count})
					count += 1
					if count > MAX_KEYS: return Format.fail("V3 rotation keyframe budget exceeded.")
	var channels: Array = []
	for channel: Dictionary in raw.values():
		channel["keys"].sort_custom(func(a:Dictionary,b:Dictionary)->bool: return a.b < b.b if a.b != b.b else a.order < b.order)
		var keys: Array = []
		var angle := 0.0
		var travel := 0.0
		for point: Dictionary in channel["keys"]:
			var target := angle
			if point.p == 0:
				var difference := wrapf(float(point.r)-angle,-180.0,180.0)
				if point.o == 1: difference = fposmod(float(point.r)-angle,360.0)
				elif point.o == 2: difference = -fposmod(angle-float(point.r),360.0)
				if point.l != 0: difference += absf(point.l)*360.0*(-1.0 if point.o == 2 else 1.0)
				target = angle + difference
			travel += absf(target-angle)
			var key := {"b":point.b,"r":target,"e":point.e,"p":point.p}
			if not keys.is_empty() and keys[-1].b == key.b: keys[-1] = key
			else: keys.append(key)
			angle = target
		channels.append({"group":channel.group,"axis":channel.axis,"index":channel.index,"keys":keys,"travel":travel})
	# Prioritize authored continuous motion in the visible foreground. Ranking
	# changes only the projection, never key times, angles, holds or easing.
	var best_groups: Dictionary = {}
	for channel: Dictionary in channels:
		if channel.travel <= 0.001: continue
		channel.activity = activity(channel["keys"])
		var group: int = channel.group
		if not best_groups.has(group) or channel.activity > best_groups[group].activity:
			best_groups[group] = channel
	var group_ids: Array = best_groups.keys()
	group_ids.sort_custom(func(a,b): return best_groups[a].activity > best_groups[b].activity if best_groups[a].activity != best_groups[b].activity else a < b)
	var tracks: Array = []
	var mapping: Array = []
	for ring in RING_COUNT:
		var best: Dictionary = {}
		if not group_ids.is_empty():
			var group_id: int = group_ids[ring % group_ids.size()]
			best = best_groups[group_id]
			for channel: Dictionary in channels:
				if channel.group == group_id and channel.index == ring and channel.get("activity",0.0) >= float(best.activity)*0.75:
					best = channel
		tracks.append(best.get("keys",[]))
		mapping.append({"group":best.get("group",-1),"index":best.get("index",ring),"axis":best.get("axis",0),"activity":best.get("activity",0.0)})
	return {"ok":true,"tracks":tracks if not group_ids.is_empty() else [],"mapping":mapping if not group_ids.is_empty() else [],"source_groups":group_ids.size(),"keys":count,"projection":"visible_authored_motion"}

static func activity(keys: Array) -> float:
	var duration := 0.0
	for i in range(1,keys.size()):
		if keys[i].p == 0 and keys[i].e >= 0 and absf(keys[i].r-keys[i-1].r)>0.001:
			duration += maxf(0.0,keys[i].b-keys[i-1].b)
	return duration + minf(keys.size()*0.0001,0.1)

static func eased(value: float, easing: int) -> float:
	var transitions := [Tween.TRANS_QUAD,Tween.TRANS_SINE,Tween.TRANS_CUBIC,Tween.TRANS_QUART,Tween.TRANS_QUINT,Tween.TRANS_EXPO,Tween.TRANS_CIRC,Tween.TRANS_BACK,Tween.TRANS_ELASTIC,Tween.TRANS_BOUNCE]
	if easing <= 0: return value
	if easing >= 100: easing = 24 + (easing-100)*3
	if easing < 1 or easing > 30: return value
	var transition: int = transitions[int((easing-1)/3)]
	var mode: int = [Tween.EASE_IN,Tween.EASE_OUT,Tween.EASE_IN_OUT][(easing-1)%3]
	return Tween.interpolate_value(0.0,1.0,value,1.0,transition,mode)

static func sample(keys: Array, beat: float) -> float:
	if keys.is_empty(): return 0.0
	var low := 0
	var high := keys.size()
	while low < high:
		var mid := (low+high)>>1
		if keys[mid].b <= beat: low=mid+1
		else: high=mid
	var previous := low-1
	var angle := float(keys[previous].r) if previous >= 0 else 0.0
	if low >= keys.size(): return angle
	var next: Dictionary = keys[low]
	if next.p != 0 or next.e < 0: return angle
	var start := float(keys[previous].b) if previous >= 0 else 0.0
	if next.b <= start: return angle
	return lerpf(angle,float(next.r),eased(clampf((beat-start)/(float(next.b)-start),0,1),next.e))
