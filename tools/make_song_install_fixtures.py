#!/usr/bin/env python3
"""Deterministic, offline, self-authored ZIP fixtures. No downloads or song assets.

Run from any directory: python3 tools/make_song_install_fixtures.py
Every audio sample is synthesized here. Hostile fixtures never execute payloads.
"""
from __future__ import annotations
import copy
import io
import json
import pathlib
import struct
import wave
import zipfile
import zlib

ROOT = pathlib.Path(__file__).resolve().parents[1]
OUT = ROOT / "tests" / "fixtures" / "song_install"
MANIFEST = []


def packed(value):
    return json.dumps(value, ensure_ascii=False, separators=(",", ":")).encode()


def wav():
    handle = io.BytesIO()
    with wave.open(handle, "wb") as audio:
        audio.setnchannels(1)
        audio.setsampwidth(2)
        audio.setframerate(8000)
        audio.writeframes(b"\x00\x00" * 80)  # 10 ms of self-generated silence.
    return handle.getvalue()


def png():
    def chunk(kind, data):
        return struct.pack(">I", len(data)) + kind + data + struct.pack(">I", zlib.crc32(kind + data))
    return b"\x89PNG\r\n\x1a\n" + chunk(b"IHDR", struct.pack(">IIBBBBB", 1, 1, 8, 2, 0, 0, 0)) + chunk(b"IDAT", zlib.compress(b"\0\x30\x80\xd0")) + chunk(b"IEND", b"")


INFO = {
    "_version": "2.1.0", "_songName": "Offline Original Fixture",
    "_songSubName": "Synthetic silence", "_songAuthorName": "Fixture generator",
    "_levelAuthorName": "Fixture generator", "_beatsPerMinute": 120,
    "_songFilename": "song.wav", "_coverImageFilename": "cover.png",
    "_previewStartTime": 0, "_previewDuration": 0.01, "_songTimeOffset": 0,
    "_environmentName": "DefaultEnvironment",
    "_customData": {"_requirements": [], "fixture_preserved": "Do not strip this field"},
    "_difficultyBeatmapSets": [{"_beatmapCharacteristicName": "Standard", "_difficultyBeatmaps": [
        {"_difficulty": "Easy", "_difficultyRank": 1, "_beatmapFilename": "Easy.dat", "_noteJumpMovementSpeed": 10, "_noteJumpStartBeatOffset": 0}
    ]}]
}
V2 = {"_version": "2.6.0", "_notes": [{"_time": 1, "_lineIndex": 0, "_lineLayer": 1, "_type": 0, "_cutDirection": 1}], "_obstacles": [], "_events": [], "_sliders": [], "_customData": {"original_fixture": True}}
V3 = {"version": "3.3.0", "colorNotes": [{"b": 1, "x": 0, "y": 1, "a": 0, "c": 0, "d": 1}], "bombNotes": [], "obstacles": [], "sliders": [], "burstSliders": [], "basicBeatmapEvents": []}


def files(info=None, beatmap=None):
    return [("Info.dat", packed(INFO if info is None else info)), ("Easy.dat", packed(V2 if beatmap is None else beatmap)), ("song.wav", wav()), ("cover.png", png()), ("LICENSE.txt", b"All fixtures are self-authored for offline testing. Audio is generated silence.\n")]


def archive(entries, compression=zipfile.ZIP_DEFLATED, streaming=False):
    class Unseekable(io.BytesIO):
        def seekable(self): return False
        def seek(self, *args): raise io.UnsupportedOperation("fixture uses data descriptors")
    buf = Unseekable() if streaming else io.BytesIO()
    with zipfile.ZipFile(buf, "w", compression=compression) as writer:
        for name, data, *options in entries:
            info = zipfile.ZipInfo(name, (2020, 1, 1, 0, 0, 0))
            info.compress_type = compression
            info.create_system = 3
            info.external_attr = ((0o40755 if name.endswith("/") else 0o100644) << 16) | (0x10 if name.endswith("/") else 0)
            if options:
                for key, value in options[0].items(): setattr(info, key, value)
            writer.writestr(info, data)
    return buf.getvalue()


def save(name, data, ok=False, code=None):
    (OUT / (name + ".zip")).write_bytes(data)
    MANIFEST.append({"fixture": name + ".zip", "ok": ok, "code": code})


def positions(data):
    end = data.rfind(b"PK\x05\x06")
    pos = struct.unpack_from("<I", data, end + 16)[0]
    records = []
    for _ in range(struct.unpack_from("<H", data, end + 10)[0]):
        local = struct.unpack_from("<I", data, pos + 42)[0]
        n, e, c = struct.unpack_from("<HHH", data, pos + 28)
        records.append((pos, local))
        pos += 46 + n + e + c
    return records, end


def mutate(data, central_offset, local_offset=None, fmt="I", value=0, entry=0):
    out = bytearray(data)
    records, _ = positions(out)
    central, local = records[entry]
    struct.pack_into("<" + fmt, out, central + central_offset, value)
    if local_offset is not None: struct.pack_into("<" + fmt, out, local + local_offset, value)
    return bytes(out)


def replace_payload(data, entry, replacement):
    records, end = positions(data)
    central, local = records[entry]
    name_size, extra_size = struct.unpack_from("<HH", data, local + 26)
    start = local + 30 + name_size + extra_size
    old_size = struct.unpack_from("<I", data, central + 20)[0]
    delta = len(replacement) - old_size
    out = bytearray(data[:start] + replacement + data[start+old_size:])
    for index, (old_central, old_local) in enumerate(records):
        new_central = old_central + delta
        new_local = old_local + (delta if index > entry else 0)
        struct.pack_into("<I", out, new_central + 42, new_local)
        if index == entry:
            struct.pack_into("<I", out, new_central + 20, len(replacement))
            struct.pack_into("<I", out, new_local + 18, len(replacement))
    struct.pack_into("<I", out, end + delta + 16, struct.unpack_from("<I", data, end + 16)[0] + delta)
    return bytes(out)


def payload(data, entry):
    central, local = positions(data)[0][entry]
    n, e = struct.unpack_from("<HH", data, local + 26)
    start = local + 30 + n + e
    size = struct.unpack_from("<I", data, central + 20)[0]
    return data[start:start+size]


def altered_info(**updates):
    info = copy.deepcopy(INFO)
    info.update(updates)
    return info


def make_v4_fixtures():
    info = {"version": "4.0.1", "song": {"title": "V4 Original Fixture", "subTitle": "Synthetic", "author": "Fixture generator"},
            "audio": {"songFilename": "song.wav", "bpm": 120, "audioDataFilename": "AudioData.dat", "previewStartTime": 0, "previewDuration": 0.01},
            "songPreviewFilename": "preview.wav", "coverImageFilename": "cover.png",
            "difficultyBeatmaps": [{"characteristic": "Standard", "difficulty": "Expert", "beatmapAuthors": {"mappers": ["Fixture generator"]}, "beatmapDataFilename": "Easy.dat", "lightshowDataFilename": "Lightshow.dat", "noteJumpMovementSpeed": 12, "noteJumpStartBeatOffset": 0}]}
    gameplay = {"version": "4.0.0", "colorNotes": [{"b": 12, "i": 1}, {}, {"b": 8, "i": 1}, {"b": 4}],
                "colorNotesData": [{"x": 0, "y": 1, "d": 1}, {"x": 3, "y": 2, "c": 1, "d": 6, "a": 15}],
                "bombNotes": [{"b": 8}], "bombNotesData": [{"x": 2, "y": 1}],
                "obstacles": [{"b": 2}], "obstaclesData": [{"d": 6, "x": 0, "y": 0, "w": 1, "h": 5}],
                "arcs": [{"hb": 4, "tb": 8, "ti": 1}], "arcsData": [{"m": 1.2, "tm": 1.4, "a": 2}],
                "chains": [{"hb": 8, "tb": 12, "i": 1}], "chainsData": [{"tx": 1, "ty": 0, "c": 4, "s": 0.8}]}
    audio = {"version": "4.0.0", "songFrequency": 44100, "songSampleCount": 176400,
             "bpmData": [{"si": 0, "ei": 88200, "sb": 0, "eb": 4}, {"si": 88200, "ei": 176400, "sb": 4, "eb": 12}]}
    lights = {"version": "4.0.0", "basicEvents": [{"b": 8}, {"b": 8, "i": 1}, {"b": 12, "i": 2}],
              "basicEventsData": [{"t": 0, "i": 0, "f": 0}, {"t": 0, "i": 5, "f": 1}, {"t": 8, "i": 1, "f": 1}]}
    folder = ROOT / "tests/fixtures/v4"
    folder.mkdir(parents=True, exist_ok=True)
    for name, data in [("Info.dat", info), ("Easy.dat", gameplay), ("AudioData.dat", audio), ("Lightshow.dat", lights)]:
        (folder / name).write_bytes(packed(data))
    def entries(i=info, g=gameplay, a=audio, l=lights):
        return files(i, g) + [("AudioData.dat", packed(a)), ("Lightshow.dat", packed(l)), ("preview.wav", wav())]
    save("valid_v4", archive(entries()), ok=True)
    hybrid = copy.deepcopy(info)
    hybrid["difficultyBeatmaps"][0].pop("lightshowDataFilename")
    save("valid_v4_v3_gameplay", archive(entries(hybrid, V3)), ok=True)
    save("valid_v4_v2_gameplay", archive(entries(hybrid, V2)), ok=True)
    save("valid_v4_no_lightshow", archive(entries(hybrid)), ok=True)
    mixed = copy.deepcopy(info)
    mixed["difficultyBeatmaps"].append({**mixed["difficultyBeatmaps"][0], "characteristic": "360Degree"})
    save("valid_v4_mixed_characteristics", archive(entries(mixed)), ok=True)
    for table, key in [("colorNotes", "i"), ("bombNotes", "i"), ("obstacles", "i"), ("arcs", "hi"), ("arcs", "ti"), ("arcs", "ai"), ("chains", "i"), ("chains", "ci")]:
        bad = copy.deepcopy(gameplay); bad[table][0][key] = 999
        save("reject_v4_index_" + table + "_" + key, archive(entries(g=bad)), code="beatmap")
    for label, value in [("negative", -1), ("fractional", 0.5), ("text", "0")]:
        bad = copy.deepcopy(gameplay); bad["colorNotes"][0]["i"] = value
        save("reject_v4_index_" + label, archive(entries(g=bad)), code="beatmap")
    bad = copy.deepcopy(gameplay); bad["chainsData"][0]["c"] = 999999
    save("reject_v4_chain_expansion", archive(entries(g=bad)), code="beatmap")
    bad = copy.deepcopy(gameplay); bad["arcs"][0]["tb"] = 1
    save("reject_v4_reversed_arc", archive(entries(g=bad)), code="beatmap")
    bad = copy.deepcopy(gameplay); bad["colorNotes"][0]["r"] = 15
    save("reject_v4_rotation_lane", archive(entries(g=bad)), code="unsupported_characteristic")
    bad = copy.deepcopy(gameplay); bad["version"] = "4.1.0"; bad["njsEvents"] = [{"b": 1}]
    save("reject_v4_dynamic_njs", archive(entries(g=bad)), code="unsupported_feature")
    bad = copy.deepcopy(audio); bad["bpmData"][1]["si"] = 0
    save("reject_v4_bpm_overlap", archive(entries(a=bad)), code="audio_data")
    bad = copy.deepcopy(audio); bad["songFrequency"] = 0
    save("reject_v4_frequency", archive(entries(a=bad)), code="audio_data")
    bad = copy.deepcopy(lights); bad["basicEvents"][0]["i"] = 88
    save("reject_v4_light_index", archive(entries(l=bad)), code="beatmap")
    shared = copy.deepcopy(info)
    shared["difficultyBeatmaps"].append({**shared["difficultyBeatmaps"][0], "difficulty": "Hard", "lightshowDataFilename": "SecondLight.dat"})
    save("reject_v4_shared_map_second_light", archive(entries(i=shared) + [("SecondLight.dat", packed(bad))]), code="beatmap")
    for label, modify in [
        ("audio_data_escape", lambda i: i["audio"].update(audioDataFilename="../AudioData.dat")),
        ("light_escape", lambda i: i["difficultyBeatmaps"][0].update(lightshowDataFilename="../Lightshow.dat")),
        ("audio_data_missing", lambda i: i["audio"].update(audioDataFilename="missing.dat")),
        ("light_missing", lambda i: i["difficultyBeatmaps"][0].update(lightshowDataFilename="missing.dat")),
        ("preview_missing", lambda i: i.update(songPreviewFilename="missing.wav")),
    ]:
        bad = copy.deepcopy(info); modify(bad)
        save("reject_v4_" + label, archive(entries(i=bad)), code="reference")
    bad = copy.deepcopy(info); bad["audio"]["bmp"] = bad["audio"].pop("bpm")
    save("reject_v4_bmp_typo", archive(entries(i=bad)), code="metadata")
    bad = copy.deepcopy(lights); bad["customData"] = {"requirements": ["Chroma"]}
    save("reject_v4_light_required_mod", archive(entries(l=bad)), code="required_mod")


def main():
    OUT.mkdir(parents=True, exist_ok=True)
    base = archive(files())
    (OUT / "cancellation_source.zip").write_bytes(archive([(".cancel-hidden.txt", b"self-authored cancellation marker")] + files()))
    (OUT / "write_failure_source.zip").write_bytes(archive(files() + [("write-failure-marker.txt", b"self-authored write test")]))
    stored = archive(files(), zipfile.ZIP_STORED)
    save("valid_root", base, True)
    save("valid_stored", stored, True)
    save("valid_v3", archive(files(beatmap=V3)), True)
    save("valid_no_map_version", archive(files(beatmap={k:v for k,v in V2.items() if k != "_version"})), True)
    save("valid_wrapped", archive([("Self-authored song/", b"")] + [("Self-authored song/" + n, b) for n,b in files()]), True)
    save("valid_streaming", archive(files(), streaming=True), True)
    save("valid_utf8", archive(files() + [("说明.txt", "自制测试文件".encode())]), True)
    save("valid_empty_text", archive(files() + [("empty.txt", b"")]), True)
    save("valid_hidden_file", archive([(".preserved.txt", b"self-authored hidden text")] + files()), True)
    save("valid_max_entries", archive(files() + [(f"extra-{i}.txt", b"") for i in range(507)]), True)
    save("valid_lower_info", archive([("info.dat" if n == "Info.dat" else n, b) for n,b in files()]), True)
    save("valid_nested", archive(files(altered_info(_songFilename="audio/song.wav"))[:2] + [("audio/song.wav", wav()), ("cover.png", png())]), True)
    save("valid_suggestions_preserved", archive(files(altered_info(_customData={"_suggestions": ["Optional cosmetic mod"], "opaque": [1,2,3]}))), True)
    for label, path in [("traversal", "../escape.txt"), ("absolute", "/tmp/escape.txt"), ("backslash", "..\\escape.txt"), ("uri", "https://evil.invalid/a.txt"), ("drive", "C:/escape.txt"), ("dot_component", "a/./b.txt"), ("empty_component", "a//b.txt"), ("trailing_dot", "a./b.txt"), ("trailing_space", "a /b.txt"), ("device_name", "NUL.txt"), ("control_name", "a\x01.txt")]:
        save("reject_" + label, archive(files() + [(path, b"unexecuted fixture")]), code="path")
    for ext in ["gd", "gdc", "exe", "dll", "so", "nro", "pck", "sh", "js", "svg", "tscn", "tres", "zip"]:
        save("reject_extension_" + ext, archive(files() + [("not_executed." + ext, b"fixture, not executable content")]), code="file_type")
    save("reject_duplicate_case", archive(files() + [("easy.DAT", b"{}")]), code="duplicate_path")
    save("reject_parent_case", archive(files() + [("a/a.txt", b"a"), ("A/b.txt", b"b")]), code="duplicate_path")
    save("reject_file_directory", archive(files() + [("a.txt", b"a"), ("a.txt/b.txt", b"b")]), code="path_conflict")
    save("reject_symlink", archive(files() + [("link.txt", b"../../outside.txt", {"external_attr": 0o120777 << 16})]), code="zip_link")
    save("reject_special_device", archive(files() + [("device.txt", b"", {"external_attr": 0o020644 << 16})]), code="zip_link")
    save("reject_executable_mode", archive(files() + [("text.txt", b"plain", {"external_attr": 0o100755 << 16})]), code="zip_link")
    save("reject_encrypted", mutate(base, 8, 6, "H", 1), code="zip_encrypted")
    save("reject_method", mutate(base, 10, 8, "H", 12), code="zip_method")
    save("reject_zip64_sentinel", mutate(base, 24, 22, value=0xffffffff), code="zip64")
    save("reject_zip64_extra", archive(files() + [("extra.txt", b"x", {"extra": struct.pack("<HHQ", 1, 8, 1)})]), code="zip_extra")
    save("reject_alt_path_extra", archive(files() + [("extra.txt", b"x", {"extra": struct.pack("<HH", 0x7075, 4) + b"test"})]), code="zip_extra")
    save("reject_file_size", mutate(base, 24, 22, value=64 * 1024 * 1024 + 1), code="file_size")
    huge_total = base
    for entry in range(3): huge_total = mutate(huge_total, 24, 22, value=64 * 1024 * 1024, entry=entry)
    save("reject_total_size", huge_total, code="total_size")
    save("reject_count", archive(files() + [(f"extra-{i}.txt", b"") for i in range(508)]), code="entry_count")
    save("reject_local_offset", mutate(base, 42, value=0x7fffffff), code="zip_offset")
    save("reject_local_mismatch", mutate(base, 24, value=42), code="zip_header")
    save("reject_crc_stored", mutate(stored, 16, 14, value=0), code="zip_integrity")
    save("reject_crc_deflate", mutate(base, 16, 14, value=0), code="zip_integrity")
    save("reject_deflate_trailing", replace_payload(base, 0, payload(base,0)+b"junk"), code="zip_integrity")
    crc = zlib.crc32(packed(INFO))
    save("reject_deflate_embedded_trailer", replace_payload(base,0,payload(base,0)+struct.pack("<II",crc,len(packed(INFO)))), code="zip_integrity")
    save("reject_deflate_truncated", replace_payload(base, 0, payload(base,0)[:-3]), code="zip_integrity")
    central, local = positions(base)[0][0]
    overlap = mutate(base, 42, value=local, entry=1)
    save("reject_overlapping_offset", overlap, code="zip_header")
    bad_name = bytearray(base); bad_name[local+30] ^= 1
    save("reject_local_name_mismatch", bytes(bad_name), code="zip_header")
    streaming = archive(files(), streaming=True)
    central, local = positions(streaming)[0][0]
    n,e = struct.unpack_from("<HH", streaming, local+26)
    descriptor = local+30+n+e+struct.unpack_from("<I",streaming,central+20)[0]
    bad_descriptor = bytearray(streaming); bad_descriptor[descriptor+4] ^= 1
    save("reject_stream_descriptor_crc", bytes(bad_descriptor), code="zip_descriptor")
    bad_extra = struct.pack("<HH",0x5455,50)+b"x"
    save("reject_extra_bounds", archive(files()+[("extra.txt",b"x",{"extra":bad_extra})]), code="zip_extra")
    bad_central_size = bytearray(base)
    _,eocd = positions(base)
    struct.pack_into("<I",bad_central_size,eocd+12,1)
    save("reject_central_length", bytes(bad_central_size), code="zip_directory")
    wrong_count = bytearray(base)
    struct.pack_into("<HH",wrong_count,eocd+8,4,4)
    save("reject_central_count", bytes(wrong_count), code="zip_directory")
    save("reject_forged_expansion", mutate(base, 24, 22, value=1), code="zip_integrity")
    empty = archive(files() + [("empty.txt", b"")])
    bad_empty = bytearray(empty)
    central, local = positions(empty)[0][-1]
    n, e = struct.unpack_from("<HH", bad_empty, local + 26)
    bad_empty[local + 30 + n + e:local + 32 + n + e] = b"\xff\xff"
    save("reject_corrupt_empty_deflate", bytes(bad_empty), code="zip_integrity")
    bomb = archive(files() + [("compressed.txt", b"A" * 1048576)])
    save("reject_hidden_expansion_bomb", mutate(bomb, 24, 22, value=1, entry=5), code="zip_integrity")
    data = bytearray(base); data[-22+4:-22+6] = struct.pack("<H",1)
    save("reject_multidisk", bytes(data), code="zip_multidisk")
    save("reject_truncated", base[:-7], code="zip_directory")
    save("reject_trailing", base + b"unaccounted bytes", code="zip_directory")
    noinfo = [(n,b) for n,b in files() if n != "Info.dat"]
    save("reject_missing_info", archive(noinfo), code="metadata")
    save("reject_two_infos", archive(files() + [("another/Info.dat", packed(INFO))]), code="metadata")
    save("reject_info_case", archive([("INFO.DAT" if n == "Info.dat" else n, b) for n,b in files()]), code="metadata")
    save("reject_deep_wrapper", archive([("a/b/"+n,b) for n,b in files()]), code="song_root")
    save("reject_multiple_roots", archive([("a/"+n,b) for n,b in files()] + [("outside.txt", b"out")]), code="song_root")
    save("reject_outside_empty_folder", archive([("a/"+n,b) for n,b in files()] + [("outside/", b"")]), code="song_root")
    for label, info in [
        ("v4_hidden_underscore", altered_info(_version="4.0.0")),
        ("info_both_versions", altered_info(version="4.0.0")),
    ]: save("reject_" + label, archive(files(info)), code="unsupported_version")
    save("reject_info_v4", archive(files({"version":"4.0.0"})), code="metadata")
    save("valid_empty_v4_map", archive(files(beatmap={"version":"4.0.0"})), ok=True)
    save("reject_map_v4_underscore", archive(files(beatmap={"_version":"4.0.0"})), code="unsupported_version")
    save("reject_map_both_versions", archive(files(beatmap={"_version":"2.0.0","version":"4.0.0"})), code="unsupported_version")
    save("reject_required_mod_info", archive(files(altered_info(_customData={"_requirements":["Noodle Extensions"]}))), code="required_mod")
    required_diff = copy.deepcopy(INFO)
    required_diff["_difficultyBeatmapSets"][0]["_difficultyBeatmaps"][0]["_customData"] = {"_requirements":["Mapping Extensions"]}
    save("reject_required_mod_difficulty", archive(files(required_diff)), code="required_mod")
    save("reject_required_mod_map", archive(files(beatmap={**V2,"_customData":{"_requirements":["Chroma"]}})), code="required_mod")
    save("reject_bad_requirements", archive(files(altered_info(_customData={"_requirements":"not an array"}))), code="required_mod")
    save("reject_audio_escape", archive(files(altered_info(_songFilename="../song.wav"))), code="reference")
    save("reject_audio_missing", archive(files(altered_info(_songFilename="missing.wav"))), code="reference")
    save("reject_audio_case", archive(files(altered_info(_songFilename="Song.wav"))), code="reference")
    save("reject_audio_format", archive(files(altered_info(_songFilename="track.flac"))), code="reference")
    many_difficulties = copy.deepcopy(INFO)
    many_difficulties["_difficultyBeatmapSets"][0]["_difficultyBeatmaps"] *= 513
    save("reject_difficulty_expansion", archive(files(many_difficulties)), code="metadata")
    overflow_map = [(n, b'{"_version":"2.6.0","_notes":[{"_time":1e999}]}' if n == "Easy.dat" else b) for n,b in files()]
    save("reject_nonfinite_map_number", archive(overflow_map), code="json")
    save("reject_bpm", archive(files(altered_info(_beatsPerMinute=0))), code="metadata")
    save("reject_metadata_type", archive(files(altered_info(_songAuthorName=12))), code="metadata")
    badref = copy.deepcopy(INFO)
    badref["_difficultyBeatmapSets"][0]["_difficultyBeatmaps"][0]["_beatmapFilename"] = "../outside.dat"
    save("reject_map_escape", archive(files(badref)), code="reference")
    rotated = copy.deepcopy(INFO); rotated["_difficultyBeatmapSets"][0]["_beatmapCharacteristicName"] = "360Degree"
    save("reject_rotation", archive(files(rotated)), code="unsupported_characteristic")
    save("reject_bad_beatmap_array", archive(files(beatmap={**V2,"_notes":{}})), code="beatmap")
    save("reject_bad_beatmap_element", archive(files(beatmap={**V2,"_notes":[1]})), code="beatmap")
    save("reject_json_parse", archive([("Info.dat",b"{broken")] + files()[1:]), code="json")
    save("reject_json_depth", archive([("Info.dat",b'{"x":' + b'['*60 + b'0' + b']'*60 + b'}')] + files()[1:]), code="json_depth")
    save("reject_json_size", archive([("Info.dat",b" "*(8*1024*1024+1))] + files()[1:]), code="json_size")
    save("reject_json_complexity", archive([("Info.dat", b'{"many":[' + b'0,'*250001 + b'0]}')] + files()[1:]), code="json_complexity")
    make_v4_fixtures()
    (OUT / "manifest.json").write_text(json.dumps(MANIFEST, indent=2)+"\n")
    (OUT / "expected_info.json").write_bytes(packed(INFO))
    (OUT / "README.txt").write_text("All archives are generated offline by tools/make_song_install_fixtures.py.\nNo network calls, copyrighted music, downloaded maps, scripts, or executables are used.\nThe audio is 10 ms of synthetic silence and the cover is a self-generated 1x1 PNG.\nHostile files contain inert data and must only be passed to the safe installer.\nmanifest.json lists expected results; sparse oversized input is created at test runtime.\n")
    print(f"Wrote {len(MANIFEST)} self-authored ZIP fixtures to {OUT}")

if __name__ == "__main__": main()
