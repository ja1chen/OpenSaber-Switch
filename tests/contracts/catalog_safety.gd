extends SceneTree
const Policy = preload("res://switch_adapter/catalog_policy.gd")
const Cover = preload("res://switch_adapter/cover_policy.gd")
const Transport = preload("res://switch_adapter/catalog_http.gd")
var checks := 0
var failures: Array[String] = []
var replies: Array[Dictionary] = []
var mock_calls := 0
const HASH := "0123456789abcdef0123456789abcdef01234567"
func check(value: bool, label: String) -> void:
	checks += 1
	if not value: failures.append(label)
func _initialize() -> void:
	_run.call_deferred()
func _run() -> void:
	var song := {"name":"Own test song", "metadata":{"songName":"Own song", "duration":48}, "uploader":{"id":7}, "versions":[{"hash":HASH,"state":"Published","diffs":[{"difficulty":"Normal","characteristic":"Standard"}],"downloadURL":"https://cdn.beatsaver.com/"+HASH+".zip","coverURL":"https://cdn.beatsaver.com/"+HASH+".jpg","previewURL":"https://cdn.beatsaver.com/"+HASH+".mp3"}]}
	check(Policy.sanitize_song(song).size()>0,"accept self-authored valid metadata")
	for origin in Policy.CDN_ORIGINS:
		check(Policy.allows_url(origin+"/"+HASH+".jpg","cover"),"verified official cover origin "+origin)
		check(not Policy.allows_url(origin+".invalid/"+HASH+".jpg","cover"),"reject CDN authority lookalike "+origin)
	var own_image := Image.create(2,3,false,Image.FORMAT_RGB8)
	own_image.fill(Color.GREEN)
	var jpeg := own_image.save_jpg_to_buffer()
	var png := own_image.save_png_to_buffer()
	var webp := own_image.save_webp_to_buffer(true)
	check(Cover.allows(jpeg,"jpg") and Policy.safe_jpeg(jpeg),"own bounded JPEG")
	check(Cover.allows(png,"png"),"own bounded PNG")
	check(Cover.allows(webp,"webp"),"own bounded lossless WebP")
	check(Cover.allows(own_image.save_webp_to_buffer(false),"webp"),"own bounded lossy WebP")
	check(not Cover.allows(png,"jpg"),"type confusion refused")
	var oversized := png.duplicate()
	oversized[16]=0;oversized[17]=1;oversized[18]=0;oversized[19]=0
	check(not Cover.allows(oversized,"png"),"PNG dimensions rejected before decode")
	var bmp := PackedByteArray()
	bmp.resize(54)
	bmp[0]=66;bmp[1]=77;bmp.encode_u32(14,40);bmp.encode_s32(18,2);bmp.encode_s32(22,-3)
	check(Cover.allows(bmp,"bmp"),"BMP top-down bounded header")
	bmp.encode_s32(18,100000)
	check(not Cover.allows(bmp,"bmp"),"BMP dimensions rejected before decode")
	check(not Cover.allows(PackedByteArray([255,216,255,192,0,8,8,255,255,255,255,1]),"jpeg"),"JPEG oversized SOF refused")
	check(not Cover.allows(PackedByteArray([255,216,255,224,255,255,1,1,1,1,1,1]),"jpeg"),"JPEG truncated segment refused")
	for length in range(0,mini(png.size(),40)):
		check(not Cover.allows(png.slice(0,length),"png") if length<33 else true,"truncated PNG %d"%length)
	for kind in ["archive","cover","preview"]:
		var extension: String = {"archive":"zip","cover":"jpg","preview":"mp3"}[kind]
		check(Policy.allows_url("https://cdn.beatsaver.com/"+HASH+"."+extension,kind),"official CDN "+kind)
	for bad in ["http://cdn.beatsaver.com/", "https://cdn.beatsaver.com.evil.invalid/", "https://cdn.beatsaver.com@evil.invalid/", "https://cdn.beatsaver.com:443/", "https://127.0.0.1/", "file:///", "https://cdn.beatsaver.com/%2e%2e/", "https://cdn.beatsaver.com/../", "https://cdn.beatsaver.com/\\"]:
		check(not Policy.allows_url(bad+HASH+".zip","archive"),"reject "+bad)
	for suffix in ["?redirect=evil", "#fragment", "\n", ".exe"]:
		check(not Policy.allows_url("https://cdn.beatsaver.com/"+HASH+".zip"+suffix,"archive"),"reject suffix "+suffix)
	check(Policy.request_url("text_search",0,"a&b").contains("q=a%26b"),"encoded search")
	check(Policy.request_url("uploader",0,"1/../../bad")=="","uploader validation")
	check(Policy.request_url("list",-1,"plays")=="","negative page")
	check(Policy.request_url("list",0,"unknown")=="","unknown list")
	var page := Policy.parse_page(JSON.stringify({"docs":[song,{},null]}).to_utf8_buffer())
	check(page.ok and page.docs.size()==1 and page.skipped==2,"malformed entries skipped")
	check(not Policy.parse_page("<!DOCTYPE html>".to_utf8_buffer()).ok,"HTML not JSON")
	var clone := song.duplicate(true)
	clone.versions[0].state = "Feedback"
	check(Policy.sanitize_song(clone).is_empty(),"unpublished version refused")
	clone = song.duplicate(true)
	clone.versions[0].coverURL = "https://example.invalid/a.jpg"
	check(Policy.sanitize_song(clone).is_empty(),"unknown cover not fetched")
	clone = song.duplicate(true)
	clone.versions[0].downloadURL = "https://cdn.beatsaver.com/"+"a".repeat(40)+".zip"
	check(Policy.sanitize_song(clone).is_empty(),"URLs match selected version identity")
	var transport := Transport.new()
	root.add_child(transport)
	transport.request_completed.connect(func(result:int,code:int,_headers:PackedStringArray,body:PackedByteArray): replies.append({"result":result,"code":code,"body":body}))
	var url := Policy.request_url("list",0,"plays")
	check(transport.request(url)==ERR_UNAUTHORIZED,"network default off")
	await process_frame
	check(replies.size()==1 and replies[0].result!=0,"disabled reports error")
	replies.clear()
	transport.mock_responder = func(_url:String,_purpose:String):
		mock_calls += 1
		return {"body":"{\"docs\":[]}".to_utf8_buffer()}
	check(transport.request(url)==OK,"offline mock accepted")
	await process_frame
	check(mock_calls==1 and replies.size()==1 and replies[0].code==200,"mock without network approval")
	replies.clear()
	transport.request(url)
	transport.cancel_request()
	await process_frame
	check(replies.is_empty(),"cancel suppresses stale completion")
	transport.request(url)
	transport.request(url)
	await process_frame
	check(replies.size()==1,"only newest generation completes")
	replies.clear()
	transport.mock_responder = func(_url:String,_purpose:String): return {"code":302,"body":PackedByteArray()}
	transport.request(url)
	await process_frame
	check(replies.size()==1 and replies[0].result!=0,"redirect not followed")
	replies.clear()
	transport.mock_responder = func(_url:String,_purpose:String): return {"code":429,"body":PackedByteArray()}
	transport.request(url)
	await process_frame
	check(replies.size()==1 and transport.last_error.contains("try again"),"rate limit actionable")
	transport.purpose = "archive"
	for target in ["user://outside.zip","user://OpenSaber/temp/catalog-../x.zip","user://OpenSaber/temp/catalog-a/other.zip"]:
		transport.download_file = target
		check(transport.request("https://cdn.beatsaver.com/"+HASH+".zip")==ERR_INVALID_PARAMETER,"archive target "+target)
	transport.cancel_request()
	transport.queue_free()
	print(JSON.stringify({"suite":"catalog-policy-transport-offline","checks":checks,"failures":failures,"network_requests":0}))
	quit(0 if failures.is_empty() else 1)
