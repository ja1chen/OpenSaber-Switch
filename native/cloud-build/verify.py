#!/usr/bin/env python3
"""Audit cloud build inputs/output identity. Never executes a Switch binary."""
from pathlib import Path
import argparse
import hashlib
import json
import os
import re
import struct
import subprocess
import zipfile

ROOT = Path(__file__).resolve().parents[2]
HERE = Path(__file__).resolve().parent
COMMIT = "1467fbb330a5085e09f7abdbe308d6dd0e117957"
IMAGE = "sha256:82575ea78651b530b2e232bb3799cfd1fe331514e053d5f724bb4b28191fb79d"
MARKERS = (b"NATIVE_STARTUP_FIX_1", b"gles.scene.default_shader.bind.skipped_unused", b"get_render_status")
REQUIRED_MODULES = ("CSG", "NOISE", "FREETYPE", "TEXT_SERVER_ADV", "GDSCRIPT", "GODOT_PHYSICS_3D")
BUILD_FLAGS = {"platform": "nx", "arch": "arm64", "target": "template_release", "production": True,
               "optimize": "size", "lto": "full", "debug_symbols": False, "rendering_device": False, "opengl3": True}


def require(ok, message):
    if not ok:
        raise ValueError(message)


def digest(path):
    with path.open("rb") as stream:
        return hashlib.file_digest(stream, "sha256").hexdigest()


def source_check():
    overlay = json.loads((ROOT / "native/OVERLAY-SHA256.json").read_text())
    for name, expected in overlay.items():
        for folder in ("overlay", "engine"):
            path = ROOT / "native" / folder / name
            require(path.is_file() and digest(path) == expected, f"Source mismatch: {folder}/{name}")
    return {"overlay_files": len(overlay), "source_overlay_sha256": digest(ROOT / "native/OVERLAY-SHA256.json"), "failures": []}


def toolchain_check():
    devkit = Path(os.environ["DEVKITPRO"])
    expected = json.loads((HERE / "toolchain-reference.json").read_text())
    verified = {}
    for name, sha in expected["critical_library_sha256"].items():
        path = devkit / "portlibs/switch/lib" / name
        require(path.is_file() and digest(path) == sha, f"Pinned portlib mismatch: {name}")
        verified[name] = sha
    version = subprocess.check_output([str(devkit / "devkitA64/bin/aarch64-none-elf-g++"), "-dumpfullversion"], text=True).strip()
    require(version == "15.2.0", f"Unexpected compiler version: {version}")
    import SCons
    require(SCons.__version__ == "4.10.1", f"Unexpected SCons version: {SCons.__version__}")
    return {"compiler": version, "scons": SCons.__version__, "verified_portlibs": verified,
            "pinned_image_reference": IMAGE, "note": "Critical library/compiler check; image identity must also be established by the operator.", "failures": []}


def export_config(path):
    # SCons' full environment may include host variables. Export build options only.
    raw = json.loads((ROOT / "native/engine/.scons_env.json").read_text())
    selected = {key: raw[key] for key in BUILD_FLAGS}
    selected.update({key: value for key, value in raw.items() if re.fullmatch(r"module_\w+_enabled", key) and isinstance(value, bool)})
    require(all(selected[key] == value for key, value in BUILD_FLAGS.items()), "Unexpected native build configuration")
    with path.open("x") as stream:
        json.dump(selected, stream, indent=2)
        stream.write("\n")
    return {"exported": path.name, "scope": "Actual SCons build options; excludes host environment", "failures": []}


def collect(out):
    source = source_check()
    required = ["native-program.nro", "godot.nx.template_release.arm64.elf", "modules_enabled.gen.h",
                "register_module_types.gen.cpp", "readelf.txt", "build.log", "build-exit.json",
                "toolchain.txt", "toolchain-check.json", "scons-env.json", "SOURCE-OVERLAY-SHA256.json",
                "Godot-LICENSE.txt", "Godot-COPYRIGHT.txt"]
    require(not (out / "MANIFEST.json").exists(), "Refusing to overwrite manifest")
    for name in required:
        path = out / name
        require(path.is_file() and not path.is_symlink() and path.stat().st_size > 0, f"Missing output: {name}")
    require(json.loads((out / "build-exit.json").read_text())["build_exit"] == 0, "Build did not succeed")
    require(json.loads((out / "toolchain-check.json").read_text())["failures"] == [], "Toolchain check failed")
    require(digest(out / "SOURCE-OVERLAY-SHA256.json") == source["source_overlay_sha256"], "Return overlay differs from inputs")
    config = json.loads((out / "scons-env.json").read_text())
    require(all(config.get(key) == value for key, value in BUILD_FLAGS.items()), "Build options differ from candidate")
    modules = (out / "modules_enabled.gen.h").read_text()
    generated = (out / "register_module_types.gen.cpp").read_text()
    for module in REQUIRED_MODULES:
        require(re.search(r"^#define MODULE_" + module + r"_ENABLED\s*$", modules, re.M), f"Required module missing: {module}")
        require(config.get(f"module_{module.lower()}_enabled") is True, f"Required module not enabled in SCons: {module}")
    for module in ("csg", "noise", "freetype", "text_server_adv", "gdscript", "godot_physics_3d"):
        require(f"initialize_{module}_module" in generated, f"Missing module registration: {module}")
    # Preserve the full baseline module set, not only the short must-have list.
    baseline = (ROOT / "native/evidence/modules_enabled.gen.h").read_text()
    enabled = set(re.findall(r"^#define (MODULE_\w+_ENABLED)", modules, re.M))
    expected = set(re.findall(r"^#define (MODULE_\w+_ENABLED)", baseline, re.M))
    require(enabled == expected, f"Module set differs: removed={sorted(expected-enabled)}, added={sorted(enabled-expected)}")
    elf = (out / "godot.nx.template_release.arm64.elf").read_bytes()
    require(len(elf) >= 64 and elf[:6] == b"\x7fELF\x02\x01" and struct.unpack_from("<H", elf, 18)[0] == 183, "Expected little-endian AArch64 ELF64")
    nro = (out / "native-program.nro").read_bytes()
    require(len(nro) >= 0x80 and nro[0x10:0x14] == b"NRO0", "Invalid program NRO")
    require(struct.unpack_from("<I", nro, 0x18)[0] == len(nro), "NRO has assets/trailer or invalid length")
    for marker in MARKERS:
        require(marker in elf and marker in nro, f"New build marker absent: {marker.decode()}")
    require(b"gles.scene.default_shader.bind.begin\x00" not in nro, "Old constructor binding marker remains")
    build_id = re.search(r"Build ID:\s*(\w+)", (out / "readelf.txt").read_text())
    require(build_id is not None, "Missing ELF build ID")
    manifest = {"candidate": "engine-start1", "game_candidate": "0.3.10-start1", "godot_commit": COMMIT,
                "toolchain_image_reference": IMAGE, "source": source, "build_id": build_id.group(1),
                "input_manifest_sha256": digest(ROOT / "INPUT-SHA256.txt"),
                "build_script_sha256": digest(ROOT / "native/build_native.sh"),
                "module_set_matches_baseline": True, "failures": [], "hardware_verified": False,
                "performance_verified": False, "files": {name: {"bytes": (out/name).stat().st_size, "sha256": digest(out/name)} for name in required}}
    (out / "MANIFEST.json").write_text(json.dumps(manifest, indent=2) + "\n")
    names = sorted(required + ["MANIFEST.json"])
    (out / "SHA256SUMS.txt").write_text("".join(f"{digest(out/name)}  {name}\n" for name in names))
    zip_path = out.parent / "OpenSaber-engine-start1-return.zip"
    with zipfile.ZipFile(zip_path, "x", compression=zipfile.ZIP_DEFLATED) as archive:
        for name in names + ["SHA256SUMS.txt"]:
            archive.write(out/name, f"engine-start1/{name}")
    return {"return_zip": str(zip_path), "sha256": digest(zip_path), "failures": [], "hardware_verified": False, "performance_verified": False}


def main():
    parser = argparse.ArgumentParser()
    mode = parser.add_mutually_exclusive_group(required=True)
    mode.add_argument("--source-only", action="store_true")
    mode.add_argument("--toolchain", action="store_true")
    mode.add_argument("--collect", type=Path)
    mode.add_argument("--export-config", type=Path)
    args = parser.parse_args()
    try:
        if args.source_only:
            result = source_check()
        elif args.toolchain:
            result = toolchain_check()
        elif args.export_config:
            result = export_config(args.export_config.resolve())
        else:
            result = collect(args.collect.resolve())
    except (ValueError, OSError, KeyError, ImportError, subprocess.CalledProcessError) as exc:
        print(json.dumps({"failures": [str(exc)], "hardware_verified": False}))
        raise SystemExit(1)
    print(json.dumps(result, indent=2))


if __name__ == "__main__":
    main()
