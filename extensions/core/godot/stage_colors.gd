extends RefCounted
## Bounded V3 color-box projection onto the existing stage, not EDM geometry.
const Format = preload("beatmap_v4.gd")
const Rotation = preload("stage_rotation.gd")
const MAX_KEYS := 100000

static func build(data: Dictionary, mapping: Array = [], clock: Dictionary = {}) -> Dictionary:
	if not str(data.get("version", "")).begins_with("3."): return {"ok":true,"tracks":[],"channels":[],"keys":0}
	var groups: Variant = data.get("lightColorEventBoxGroups",[])
	if not groups is Array: return Format.fail("Invalid V3 color groups.")
	var valid := Format.validate_tree({"groups":groups})
	if not valid.ok: return valid
	var raw: Dictionary = {}
	var count := 0
	for group in groups:
		if not group is Dictionary or not group.get("e",[]) is Array or not Format.number(group.get("b",0)) or not Format.number(group.get("g",0)): return Format.fail("Invalid V3 color group.")
		for box in group.e:
			if not box is Dictionary or not box.get("e",[]) is Array or not box.get("f",{}) is Dictionary: return Format.fail("Invalid V3 color box.")
			for key in ["w","d","r","t","b","i"]:
				if not Format.number(box.get(key,0)): return Format.fail("Invalid V3 brightness distribution.")
			for key in ["f","p","t","r","c","n","s","l","d"]:
				if not Format.number(box.get("f",{}).get(key,0)): return Format.fail("Invalid V3 color filter.")
			if int(box.get("f",{}).get("f",1)) not in [1,2]: return Format.fail("Unknown V3 color filter.")
			var indices := Rotation.filtered_indices(box.get("f",{}))
			for position in indices.size():
				var index: int = indices[position]
				var fraction := float(position)/maxf(1.0,indices.size()-1)
				var delay: float = box.get("w",0)*(fraction if int(box.get("d",1))==1 else position)
				var spread: float = box.get("r",0)*Rotation.eased(fraction,int(box.get("i",0)))*(1.0 if int(box.get("t",1))==1 else maxi(0,indices.size()-1))
				var id := "%d:%d" % [int(group.get("g",0)),index]
				if not raw.has(id): raw[id]={"group":int(group.get("g",0)),"index":index,"keys":[]}
				for i in box.e.size():
					var event: Variant = box.e[i]
					if not event is Dictionary: return Format.fail("Invalid V3 color event.")
					for key in ["b","i","c","s","f","sb","sf"]:
						if not Format.number(event.get(key,0)): return Format.fail("Invalid V3 color value.")
					if int(event.get("i",0)) not in [0,1,2] or int(event.get("c",0)) not in [-1,0,1,2]: return Format.fail("Unknown V3 color/transition.")
					var beat: float = group.get("b",0)+event.get("b",0)+delay
					var brightness: float = event.get("s",1)+(spread if i>0 or box.get("b",0)!=0 else 0.0)
					if absf(beat)>1000000 or absf(brightness)>100 or absf(float(event.get("f",0)))>1000: return Format.fail("Excessive V3 color value.")
					if not clock.is_empty(): beat=Format.mapped_beat(beat,clock)
					raw[id]["keys"].append({"b":beat,"i":int(event.get("i",0)),"c":int(event.get("c",0)),"s":clampf(brightness,0,4),"f":clampf(event.get("f",0),0,32),"sb":clampf(event.get("sb",0),0,4),"sf":int(event.get("sf",0)),"order":count})
					count+=1
					if count>MAX_KEYS: return Format.fail("V3 color keyframe budget exceeded.")
	var by_group: Dictionary = {}
	for channel: Dictionary in raw.values():
		channel["keys"].sort_custom(func(a,b):return a.b<b.b if a.b!=b.b else a.order<b.order)
		var keys: Array = []
		var previous := {"c":0,"s":0.0,"f":0.0,"sb":0.0,"sf":0}
		for source: Dictionary in channel["keys"]:
			var key := source.duplicate()
			if key.i==2:
				for field in ["c","s","f","sb","sf"]:key[field]=previous[field]
			elif key.c == -1: key.c=previous.c
			if not keys.is_empty() and keys[-1].b==key.b:keys[-1]=key
			else:keys.append(key)
			previous=key
		channel["keys"]=keys
		if keys.is_empty(): continue
		var energy := 0.0
		for i in range(1,keys.size()):
			var brightness: float = (keys[i-1].s+keys[i].s)*0.5 if keys[i].i==1 else keys[i-1].s
			energy += maxf(0,keys[i].b-keys[i-1].b)*brightness
		channel.activity=energy+minf(keys.size()*0.0001,0.1)
		if not by_group.has(channel.group):by_group[channel.group]=[]
		by_group[channel.group].append(channel)
	var ids: Array = by_group.keys();ids.sort()
	var tracks: Array = []
	var channels: Array = []
	if not ids.is_empty():
		for ring in 13:
			var group: int = mapping[ring].group if ring<mapping.size() and by_group.has(mapping[ring].group) else ids[ring%ids.size()]
			var index: int = mapping[ring].index if ring<mapping.size() else ring
			tracks.append(select(by_group[group],index))
		for channel in 5:channels.append(select(by_group[ids[channel%ids.size()]],int(channel*13/5.0)))
	return {"ok":true,"tracks":tracks,"channels":channels,"keys":count,"source_groups":ids.size()}

static func select(channels: Array, index: int) -> Array:
	var best: Dictionary = {}
	var preferred: Dictionary = {}
	for channel: Dictionary in channels:
		if channel.index==index: preferred=channel
		if best.is_empty() or channel.activity>best.activity:best=channel
	if not preferred.is_empty() and preferred.activity>=float(best.activity)*0.75:return preferred["keys"]
	return best.get("keys",[])

static func palette(index: int, left: Color, right: Color) -> Color:
	return left if index==0 else (right if index==1 else Color.WHITE)

static func sample(keys: Array, beat: float, left: Color, right: Color) -> Color:
	if keys.is_empty():return Color.BLACK
	var low:=0;var high:=keys.size()
	while low<high:
		var mid: int=(low+high)>>1
		if keys[mid].b<=beat:low=mid+1
		else:high=mid
	var previous: int=low-1
	var value := Color.BLACK
	var frequency := 0.0
	var start := 0.0
	var off := 0.0
	if previous>=0:
		var key: Dictionary=keys[previous]
		value=palette(key.c,left,right)*float(key.s);frequency=key.f;start=key.b;off=key.sb
	if low<keys.size() and keys[low].i==1:
		var next: Dictionary=keys[low]
		var fraction:=clampf((beat-start)/maxf(0.00001,float(next.b)-start),0,1)
		value=value.lerp(palette(next.c,left,right)*float(next.s),fraction)
		if next.f>0:frequency=next.f
	# Beat-domain strobe projection on a fixed stage; no wall-clock timers.
	if frequency>0 and fposmod((beat-start)*frequency,1.0)>=0.5:value=palette(keys[maxi(0,previous)].c,left,right)*off
	value.a=1.0
	return value
