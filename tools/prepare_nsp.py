"""Prepare Builder4 inputs from the exact audited native NRO. No device access.

This is a pinned recovery path, not a general NRO-to-NSO converter. Restored
segments and the complete compressed NSO must match the historical ELF audit.
The builder runs on Switch for the final header operation; this host tool does
not obtain keys or produce an installable game NSP.
"""
from pathlib import Path
import ctypes
import ctypes.util
import hashlib
import json
import re
import shutil
import struct
import subprocess
import sys
import os

ROOT = Path(__file__).resolve().parents[1]
SOURCE = ROOT / "nsp-builder4"
PROGRAM_SHA = "f73ed63b78cab30003117f082759b08b61707e0a50b32d1ed6cbfea7cb9f5132"
NSO_SHA = "622cdb5ec988d4764ff27c584a17325657cc819abbdb4ab0c8cf86ae87f71985"
SEGMENTS = (
    (0, 30690032, 30690032, "0e773b948b5e8548092783064d86fa764b0131dda56269633927de7e97a63b56"),
    (0x1D45000, 9325452, 9325452, "5852a6c843746db8e29cbb1c95f1da55bbe163f57c2bd9686edf9ea32a4b25ed"),
    (0x262A000, 1487408, 3417736, "6c1c60abffd19fe75310f12790a75b01fea7b8b61923e0c13acc76b47c36e662"),
)


def require(value, message):
    if not value:
        raise ValueError(message)


def sha(data):
    return hashlib.sha256(data).hexdigest()


def restore_nso(program, lz4_library=None):
    require(sha(program) == PROGRAM_SHA, "Native NRO differs from the audited release")
    library = lz4_library or ctypes.util.find_library("lz4")
    require(library, "liblz4 is required; pass --lz4-library to an existing library")
    lz4 = ctypes.CDLL(str(library))
    lz4.LZ4_compressBound.argtypes = [ctypes.c_int]
    lz4.LZ4_compressBound.restype = ctypes.c_int
    lz4.LZ4_compress_default.argtypes = [ctypes.c_void_p, ctypes.c_void_p, ctypes.c_int, ctypes.c_int]
    lz4.LZ4_compress_default.restype = ctypes.c_int
    lz4.LZ4_decompress_safe.argtypes = [ctypes.c_void_p, ctypes.c_void_p, ctypes.c_int, ctypes.c_int]
    lz4.LZ4_decompress_safe.restype = ctypes.c_int
    out = bytearray(0x100)
    out[:4] = b"NSO0"
    struct.pack_into("<I", out, 0xC, 0x3F)
    out[0x40:0x60] = program[0x40:0x60]
    for i, (offset, size, memory_size, expected) in enumerate(SEGMENTS):
        raw = bytearray(program[offset:offset + size])
        # elf2nro overwrites this reserved area. The exact original bytes are
        # checked below against the archived ELF's independently recorded hash.
        if i == 0:
            raw[0x10:0x80] = bytes(0x70)
        require(sha(raw) == expected, f"Restored ELF segment {i} mismatch")
        dest = ctypes.create_string_buffer(lz4.LZ4_compressBound(size))
        n = lz4.LZ4_compress_default(bytes(raw), dest, size, len(dest))
        require(n > 0, "LZ4 compression failed")
        compressed = dest.raw[:n]
        check = ctypes.create_string_buffer(size)
        require(lz4.LZ4_decompress_safe(compressed, check, n, size) == size
                and check.raw == raw, "LZ4 segment roundtrip failed")
        struct.pack_into("<4I", out, 0x10 + i * 16, len(out), offset, size,
                         memory_size - size if i == 2 else 1)
        struct.pack_into("<I", out, 0x60 + i * 4, n)
        out[0xA0 + i * 32:0xC0 + i * 32] = hashlib.sha256(raw).digest()
        out.extend(compressed)
    require(sha(out) == NSO_SHA, "Complete NSO differs from official historical conversion")
    return bytes(out)


def prepare(nro, output, version, lz4_library=None):
    import build as portable
    v = portable.v
    sys.path.insert(0, str(SOURCE / "tools"))
    from validate_npdm import validate_npdm
    require(re.fullmatch(r"[A-Za-z0-9][A-Za-z0-9.-]{0,14}", version), "Invalid display version")
    require(not output.exists() and not output.is_symlink(), "Choose a new output directory")
    parsed = v.parse_nro(v.read_bounded(nro), require_pinned_program=False)
    require(v.metadata(parsed["assets"]["nacp"])["version"] == version, "NRO/version mismatch")
    pck = parsed["pck"]
    v.verify_pck(pck)
    files = portable.unpack(pck)
    require(sha(files[portable.FONT]) == portable.FONT_SHA, "Complete raw CJK font mismatch")
    nso = restore_nso(parsed["program"], lz4_library)
    npdm = (SOURCE / "inputs/exefs/main.npdm").read_bytes()
    require(validate_npdm(npdm, 0x0100D07A5ABE0000)["pass"], "NPDM structural validation failed")
    nacp = v.edit_nacp((SOURCE / "inputs/control/control.nacp").read_bytes(),
                       portable.APP_TITLE, None, version)
    payload = {
        "control/control.nacp": nacp,
        "control/icon_AmericanEnglish.dat": portable.APP_ICON.read_bytes(),
        "exefs/main": nso,
        "exefs/main.npdm": npdm,
        "romfs/game.pck": pck,
    }
    output.mkdir(parents=True)
    for name in ("builder", "tools"):
        shutil.copytree(SOURCE / name, output / name,
                        ignore=shutil.ignore_patterns("build-*", "__pycache__", "*.pyc"))
    for name, data in payload.items():
        path = output / "inputs" / name
        path.parent.mkdir(parents=True, exist_ok=True)
        path.write_bytes(data)
    manifest = [{"path": name, "size": len(data), "sha256": sha(data)} for name, data in payload.items()]
    (output / "evidence").mkdir()
    (output / "evidence/PAYLOAD.json").write_text(json.dumps(manifest, indent=2) + "\n")
    lines = ["#include <stdint.h>", "typedef struct {const char *path; uint64_t size; unsigned char sha[32];} Payload;", "static const Payload payload[]={"]
    for item in manifest:
        values = ",".join("0x" + item["sha256"][i:i + 2] for i in range(0, 64, 2))
        lines.append("{ " + json.dumps(item["path"]) + ", " + str(item["size"]) + ", {" + values + "}},")
    lines += ["};", "#define PAYLOAD_COUNT (sizeof(payload)/sizeof(payload[0]))"]
    (output / "builder/payload_manifest.h").write_text("\n".join(lines) + "\n")
    (output / "builder/release_config.h").write_text(
        '#define SABER_BUILDER_VERSION ' + json.dumps(version) + '\n'
        '#define SABER_NSP_FILENAME ' + json.dumps(f"Open-Saber-Switch-{version}.nsp") + '\n')
    (output / "builder.nacp").write_bytes(v.edit_nacp(nacp, "Open Saber NSP Builder4", None, version))
    report = {"status": "inputs_prepared", "version": version, "title": portable.APP_TITLE,
              "icon_sha256": sha(payload["control/icon_AmericanEnglish.dat"]), "nro_sha256": sha(nro.read_bytes()),
              "native_nso_sha256": sha(nso), "native_matches_historical_elf2nso": True,
              "pck_sha256": sha(pck), "raw_cjk_sha256": sha(files[portable.FONT]),
              "hardware_verified": False, "installable_nsp_created": False,
              "requires_switch_for_final_nsp": True, "payload": manifest}
    (output / "PREPARATION.json").write_text(json.dumps(report, indent=2) + "\n")
    return report


def build_builder(project, devkitpro, output):
    """Compile the on-console packer; never generates or installs a game NSP."""
    import build as portable
    project, devkitpro, output = project.resolve(), devkitpro.resolve(), output.resolve()
    require(not output.exists() and not output.is_symlink(), "Builder output already exists")
    require(not output.with_suffix(".build.json").exists(), "Builder report already exists")
    partial = output.with_name(output.name + ".partial")
    require(not partial.exists() and not partial.is_symlink(), "Partial builder output already exists")
    required = [devkitpro / "devkitA64/bin/aarch64-none-elf-gcc", devkitpro / "tools/bin/elf2nro"]
    for tool in required:
        require(tool.is_file() and os.access(tool, os.X_OK), f"Missing build tool: {tool}")
    report = json.loads((project / "PREPARATION.json").read_text())
    require(report["native_nso_sha256"] == NSO_SHA, "Unrecognized native payload")
    for item in report["payload"]:
        data = (project / "inputs" / item["path"]).read_bytes()
        require(len(data) == item["size"] and sha(data) == item["sha256"], "Prepared input changed")
    require(portable.v.metadata((project / "builder.nacp").read_bytes())["version"] == report["version"],
            "Builder NACP version mismatch")
    embedded = project / "embedded"
    require(not embedded.exists(), "Embedded staging already exists; use a new prepared project")
    env = {**os.environ, "DEVKITPRO": str(devkitpro)}
    subprocess.run([sys.executable, str(project / "builder/build.py"), "nx"], env=env, check=True)
    shutil.copytree(project / "inputs", embedded / "payload")
    output.parent.mkdir(parents=True, exist_ok=True)
    subprocess.run([str(required[1]), str(project / "builder/build-nx/saber-nsp-builder.elf"),
                    str(partial), "--nacp=" + str(project / "builder.nacp"),
                    "--icon=" + str(project / "inputs/control/icon_AmericanEnglish.dat"),
                    "--romfsdir=" + str(embedded)], env=env, check=True)
    raw = partial.read_bytes()
    require(raw[0x10:0x14] == b"NRO0", "Builder NRO magic")
    start = struct.unpack_from("<I", raw, 0x18)[0]
    require(raw[start:start + 4] == b"ASET", "Builder assets missing")
    no, ns, ro, rs = struct.unpack_from("<4Q", raw, start + 24)
    require(raw[start + no:start + no + ns] == (project / "builder.nacp").read_bytes(), "NACP changed")
    require(start + ro + rs == len(raw), "Builder RomFS bounds")
    rom = raw[start + ro:]
    hd, dh, dhs, dt, dts, fh, fhs, ft, fts, data_start = struct.unpack_from("<10Q", rom)
    require(hd == 80 and dt + dts <= len(rom) and ft + fts <= len(rom), "RomFS table bounds")

    def directory(offset, seen=None):
        seen = set() if seen is None else seen
        require(offset not in seen and offset + 24 <= dts, "RomFS directory cycle/bounds")
        seen.add(offset)
        parent, sibling, child, file, link, size = struct.unpack_from("<6I", rom, dt + offset)
        require(offset + 24 + size <= dts, "RomFS directory name bounds")
        name = rom[dt + offset + 24:dt + offset + 24 + size].decode()
        require("/" not in name and name not in (".", ".."), "RomFS directory name")
        return "" if offset == 0 else directory(parent, seen) + name + "/"

    actual, offset = {}, 0
    while offset < fts:
        require(offset + 32 <= fts, "RomFS file record bounds")
        parent, sibling, pos, size, link, nl = struct.unpack_from("<IIQQII", rom, ft + offset)
        require(offset + 32 + nl <= fts and data_start + pos + size <= len(rom), "RomFS file bounds")
        name = rom[ft + offset + 32:ft + offset + 32 + nl].decode()
        require("/" not in name and name not in (".", ".."), "RomFS file name")
        name = directory(parent) + name
        require(name not in actual, "Duplicate RomFS path")
        actual[name] = {"size": size, "sha256": sha(rom[data_start + pos:data_start + pos + size])}
        offset = (offset + 32 + nl + 3) & ~3
    expected = {"payload/" + p["path"]: {"size": p["size"], "sha256": p["sha256"]}
                for p in report["payload"]}
    require(actual == expected and offset == fts, "Embedded payload differs from prepared inputs")
    result = {"version": report["version"], "nro_sha256": sha(raw), "bytes": len(raw),
              "embedded_payload_verified": True, "full_game_embedded": True,
              "hardware_verified": False, "installable_nsp_created": False}
    portable.v.write_new(output, raw)
    output.with_suffix(".build.json").write_text(json.dumps(result, indent=2) + "\n")
    partial.unlink()
    return result
