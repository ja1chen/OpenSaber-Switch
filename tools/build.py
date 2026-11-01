#!/usr/bin/env python3
"""Portable game-source build/repack entry points; Python 3.10+.
No download, device access, keys, installation or security configuration changes.
"""
from pathlib import Path
import argparse, hashlib, json, os, shutil, subprocess, sys, tempfile

ROOT = Path(__file__).resolve().parents[1]
APP_TITLE = "OpenSaber"
# JPEG copy of the upstream 256px Open Saber logo, shared by NRO and NSP.
APP = ROOT / "apps/switch"
APP_ICON = APP / "packaging/icon.jpg"
sys.path.insert(0, str(APP / "packaging"))
import verify_nro as v
from patch_arm_pack035 import unpack, pack
from app_config import load_switch_app
BASE_SHA = "1789cf568196bbf3df0c295e7052ebffe589fa1ced2b97d69bf7935cb88db6d4"
PROGRAM_SHA = "f73ed63b78cab30003117f082759b08b61707e0a50b32d1ed6cbfea7cb9f5132"
FONT = "switch_adapter/fonts/NotoSansCJKsc-Regular.otf"
FONT_SHA = "67d4725c08cb4cd127f4afb3b0cdfef5fb048b30ee1fd44ff8fea1083a9a9485"

def verify_test_result(name, text):
    markers={"input_flow":"Y_INPUT_RESULT", "ui_font":"TITLE_UI_RESULT", "accel_game":"ACCEL_GAME_RESULT", "arm_integration":"ARM_INTEGRATION_RESULT", "particle_lifecycle":"PARTICLE_LIFECYCLE_RESULT", "dependency_delta":"DEPENDENCY_DELTA"}
    markers["user_data_paths"]="USER_DATA_PATHS_RESULT"
    markers["tv_layout"]="TV_LAYOUT_RESULT"
    markers["motion_diagnostics"]="MOTION_DIAGNOSTICS_RESULT"
    markers["gyro_pose"]="GYRO_POSE_RESULT"
    markers["motion_pipeline"]="MOTION_PIPELINE_RESULT"
    markers["motion_history"]="MOTION_HISTORY_RESULT"
    markers["center_walls"]="CENTER_WALLS_RESULT"
    markers["presentation_controls"]="PRESENTATION_CONTROLS_RESULT"
    markers["home_browser"]="HOME_BROWSER_RESULT"
    markers["menu_navigation"]="MENU_NAVIGATION_RESULT"
    markers["recent_played"]="RECENT_PLAYED_RESULT"
    markers["song_preview"]="SONG_PREVIEW_RESULT"
    markers["recenter_frames"]="RECENTER_FRAMES_RESULT"
    markers["auto_tilt"]="AUTO_TILT_RESULT"
    markers["render_preparation"]="RENDER_PREPARATION_RESULT"
    markers["stage_lighting"]="STAGE_LIGHTING_RESULT"
    markers["menu_preview"]="MENU_PREVIEW_RESULT"
    markers["startup_intro"]="STARTUP_INTRO_RESULT"
    markers["v4_beatmap"]="V4_BEATMAP_RESULT"
    markers["stage_rotation"]="STAGE_ROTATION_RESULT"
    markers["title_return"]="TITLE_RETURN_RESULT"
    markers["timing_diagnostics"]="TIMING_DIAGNOSTICS_RESULT"
    markers["song_timing"]="SONG_TIMING_RESULT"
    markers["v4_light_budget"]="V4_LIGHT_BUDGET_RESULT"
    markers["stage_colors"]="STAGE_COLORS_RESULT"
    markers["safe_song_install"]="SAFE_SONG_INSTALL_RESULT"
    marker=markers[name]
    lines=[line[len(marker):].strip() for line in text.splitlines() if line.startswith(marker)]
    v.require(len(lines)==1,"Missing or duplicate test result: "+name)
    result=json.loads(lines[0])
    v.require(not result.get("failures"),"Test assertion failures: "+name)
    if name=="dependency_delta":
        v.require(len(result.get("scripts_loaded",[]))==29,"Incomplete dependency delta check")
    else:
        v.require(result.get("checks",0)>0,"No checks executed: "+name)
    return result

def run(cmd, env=None, dry=False):
    print("COMMAND", json.dumps([str(x) for x in cmd]), flush=True)
    if not dry: subprocess.run([str(x) for x in cmd], env=env, check=True)

def godot_path(arg):
    candidate = arg or os.environ.get("GODOT") or shutil.which("godot")
    if not candidate: raise SystemExit("Set GODOT to the official 4.8-dev7 executable, or pass --godot.")
    return str(Path(shutil.which(candidate) or candidate).expanduser().resolve())

def godot_env(home):
    # Separate test state, never use or overwrite a local user's game settings.
    home.mkdir(parents=True, exist_ok=True)
    env = dict(os.environ)
    env.update(HOME=str(home), XDG_DATA_HOME=str(home/"data"), XDG_CONFIG_HOME=str(home/"config"), XDG_CACHE_HOME=str(home/"cache"))
    return env

def require_host(godot, env, dry):
    if dry: return
    version = subprocess.check_output([godot,"--version"],env=env,text=True).strip()
    compatibility=json.loads((ROOT/"extensions/integrations/opensaber/profiles/switch/compatibility.json").read_text())
    if compatibility.get("format_version")!=1 or version != compatibility.get("host_godot"):
        raise SystemExit("Wrong Godot version: "+version+"; require the Switch integration profile host.")
    print("HOST", version)

def parse_base(path):
    raw = v.read_bounded(path)
    v.require(v.sha256(raw) == BASE_SHA, "Repack requires the exact pinned base NRO; its SHA-256 does not match.")
    parsed = v.parse_nro(raw, require_pinned_program=False)
    v.require(v.sha256(parsed["program"]) == PROGRAM_SHA, "Native program identity mismatch")
    return parsed

def adapter_source(name):
    _,overlay=load_switch_app(ROOT)
    matches=[ROOT/item["source"] for item in overlay if item["target"]=="switch_adapter/"+name]
    v.require(len(matches)==1, "Missing or duplicate adapter source: "+name)
    return matches[0]

def test_installer(godot, tmp, out, dry=False):
    # macOS /var is a symlink; keep the installer's real-path safety check intact.
    tmp=tmp.resolve()
    # Run the untrusted-archive suite in a distinct project, without the
    # game's autoloads, network UI or actual user settings/songs.
    installer_project=tmp/"installer";installer_project.mkdir()
    (installer_project/"adapter").mkdir()
    for script in ("safe_song_install.gd","beatmap_v4.gd"):
        shutil.copy2(adapter_source(script),installer_project/"adapter"/script)
    shutil.copytree(ROOT/"tests/fixtures/song_install",installer_project/"tests/fixtures/song_install")
    shutil.copy2(ROOT/"tests/contracts/test_safe_song_install.gd",installer_project/"tests/test_safe_song_install.gd")
    (installer_project/"project.godot").write_text('[application]\nconfig/name="OfflineSafeSongInstallerTest"\n')
    command=[godot,"--headless","--path",str(installer_project),"--script","res://tests/test_safe_song_install.gd"]
    if dry:run(command,dry=True)
    else:
        log_path=out/"safe_song_install.log"
        with log_path.open("w") as log:
            result=subprocess.run(command,env=godot_env(tmp/"installer-home"),stdout=log,stderr=subprocess.STDOUT,text=True,timeout=300)
        if result.returncode:raise SystemExit("Failed safe_song_install; inspect "+str(out))
        verify_test_result("safe_song_install",log_path.read_text())
        print("PASSED safe_song_install (host only)")

def main():
    if not __debug__: raise SystemExit("Do not run Python with -O.")
    ap = argparse.ArgumentParser(description=__doc__)
    sub = ap.add_subparsers(dest="cmd",required=True)
    current=ROOT/"build/intermediate/current"
    p=sub.add_parser("compose");p.add_argument("--output",type=Path,default=current/"project");p.add_argument("--dry-run",action="store_true")
    p=sub.add_parser("export");p.add_argument("--project",type=Path,default=current/"project");p.add_argument("--output",type=Path,default=current/"game.pck");p.add_argument("--godot");p.add_argument("--dry-run",action="store_true")
    p=sub.add_parser("repack");p.add_argument("--base-nro",type=Path,required=True);p.add_argument("--pck",type=Path,required=True);p.add_argument("--output",type=Path,required=True);p.add_argument("--version",required=True,help="NRO display version, nonempty UTF-8 under 16 bytes");p.add_argument("--release",action="store_true",help="require committed, clean release inputs")
    p=sub.add_parser("assemble");p.add_argument("--program-nro",type=Path,required=True);p.add_argument("--pck",type=Path,required=True);p.add_argument("--output",type=Path,required=True);p.add_argument("--version",required=True,help="NRO display version, nonempty UTF-8 under 16 bytes");p.add_argument("--release",action="store_true",help="require committed, clean release inputs")
    p=sub.add_parser("test");p.add_argument("--pck",type=Path,required=True);p.add_argument("--godot");p.add_argument("--log-dir",type=Path,help="new isolated directory inside build/intermediate/current");p.add_argument("--dry-run",action="store_true")
    p=sub.add_parser("inspect");p.add_argument("nro",type=Path)
    args=ap.parse_args()
    if args.cmd=="compose":
        v.require(not args.output.exists(), "Compose output must be a NEW directory")
        font=APP/"assets/fonts/NotoSansCJKsc-Regular.otf"
        v.require(font.is_file(), "Extract the CJK font asset ZIP beside the source ZIP first")
        run([sys.executable,ROOT/"tools/compose.py",args.output.resolve()],dry=args.dry_run)
    elif args.cmd=="export":
        project=args.project.resolve();out=args.output.resolve()
        v.require(not out.exists(), "Choose a new PCK output; no overwrite")
        godot=godot_path(args.godot)
        with tempfile.TemporaryDirectory(prefix="saber-export-") as tmp:
            env=godot_env(Path(tmp)/"home");require_host(godot,env,args.dry_run)
            raw=Path(tmp)/"exported.pck"
            run([godot,"--headless","--path",project,"--editor","--import"],env,args.dry_run)
            run([godot,"--headless","--path",project,"--export-pack","Switch PCK",raw],env,args.dry_run)
            if args.dry_run:
                print("POST_EXPORT: inject exact raw CJK OTF and redistribution notices, verify PCK, write exclusive output",out);return
            original=v.read_bounded(raw);files=unpack(original)
            # Godot exports an imported font resource, but load_dynamic_font
            # deliberately reads the original raw OTF. Generic export omits it.
            font=(project/FONT).read_bytes()
            v.require(len(font)==16437296 and v.sha256(font)==FONT_SHA, "Unexpected complete CJK face; deliberately update the pin if changing fonts")
            files[FONT]=font
            intro_path="switch_adapter/intro/clip.frames"
            if (project/intro_path).is_file():
                intro=(project/intro_path).read_bytes()
                v.require(intro.startswith(b"OSINTRO1") and len(intro)<=16*1024*1024,"Invalid bounded intro archive")
                files[intro_path]=intro
            from license_bundle import collect as collect_licenses
            files.update(collect_licenses(ROOT))
            final=pack(original,files);v.verify_pck(final)
            v.require(unpack(final)==files,"PCK post-export roundtrip mismatch")
            out.parent.mkdir(parents=True,exist_ok=True);v.write_new(out,final)
            print(json.dumps({"pck_sha256":v.sha256(final),"entries":len(files),"raw_cjk_bytes":len(font),"hardware_verified":False},indent=2))
    elif args.cmd in ("repack","assemble"):
        if args.release:
            from verify_dependencies import verify_release
            verify_release()
        v.require(not args.output.exists() and not args.output.is_symlink(),"Refusing to overwrite NRO")
        v.c_text(args.version,16,"version")
        pck=v.read_bounded(args.pck);files=unpack(pck)
        v.require(FONT in files and len(files[FONT])==16437296,"PCK lacks raw complete CJK font; use export command")
        if args.cmd=="repack":
            base=parse_base(args.base_nro);program=base["program"];nacp=base["assets"]["nacp"]
        else:
            program=v.read_bounded(args.program_nro)
            v.require(len(program)>=0x80 and program[0x10:0x14]==b"NRO0","Not a plain elf2nro program")
            import struct
            v.require(struct.unpack_from("<I",program,0x18)[0]==len(program),"Program NRO has an asset trailer or invalid size")
            nacp=(APP/"packaging/control.nacp").read_bytes()
        icon=APP_ICON.read_bytes()
        nacp=v.edit_nacp(nacp,APP_TITLE,None,args.version)
        result=v.assemble(program,icon,nacp,v.build_romfs(pck))
        parsed=v.parse_nro(result,require_pinned_program=False)
        v.require(parsed["program"]==program and parsed["pck"]==pck and parsed["assets"]["nacp"]==nacp and parsed["assets"]["icon"]==icon,"Assembly roundtrip differs")
        args.output.parent.mkdir(parents=True,exist_ok=True);v.write_new(args.output,result)
        report={"nro_sha256":v.sha256(result),"pck_sha256":v.sha256(pck),"program_sha256":v.sha256(program),"hardware_verified":False,"version":args.version,"title":APP_TITLE,"icon_sha256":v.sha256(icon)}
        print(f"Built {args.output} ({args.version})")
        print(f"NRO SHA-256: {report['nro_sha256']}")
        print(f"PCK SHA-256: {report['pck_sha256']}")
        print(f"Program SHA-256: {report['program_sha256']}")
        print("Native program source: " + ("standalone NRO" if args.cmd == "assemble" else "pinned base NRO"))
        print("Hardware verified: false")
    elif args.cmd=="inspect":
        raw=v.read_bounded(args.nro);p=v.parse_nro(raw,require_pinned_program=False)
        v.verify_pck(p["pck"])
        print(json.dumps({"nro_sha256":v.sha256(raw),"program_sha256":v.sha256(p["program"]),"pck_sha256":v.sha256(p["pck"]),"metadata":v.metadata(p["assets"]["nacp"]),"icon_sha256":v.sha256(p["assets"]["icon"]),"hardware_verified":False},indent=2))
    elif args.cmd=="test":
        godot=godot_path(args.godot);pck=args.pck.resolve();v.verify_pck(v.read_bounded(pck))
        if args.log_dir is not None:
            sys.path.insert(0,str(ROOT/"native"))
            from workspace import require_current
            out=require_current(args.log_dir,"test log directory")
            v.require(not out.exists(),"Choose a new isolated test log directory")
        else: out=ROOT/"build/intermediate/current/test-logs"
        out.mkdir(parents=True,exist_ok=True)
        tests=[("user_data_paths",[]),("input_flow",[]),("ui_font",[]),("accel_game",[]),("arm_integration",["--","--wide","--dynamic"]),("particle_lifecycle",[]),("dependency_delta",[]),("tv_layout",[]),("motion_diagnostics",[]),("gyro_pose",[]),("motion_pipeline",[]),("motion_history",[]),("center_walls",[]),("presentation_controls",[]),("recenter_frames",[]),("auto_tilt",[]),("home_browser",[]),("menu_navigation",[]),("recent_played",[]),("song_preview",[]),("render_preparation",[]),("stage_lighting",[]),("menu_preview",[]),("startup_intro",[]),("v4_beatmap",[]),("stage_rotation",[]),("title_return",[]),("timing_diagnostics",[]),("song_timing",[]),("v4_light_budget",[]),("stage_colors",[])]
        with tempfile.TemporaryDirectory(prefix="saber-test-") as tmp:
            empty=Path(tmp)/"empty";empty.mkdir();env=godot_env(Path(tmp)/"home");require_host(godot,env,args.dry_run)
            for name,extra in tests:
                env=godot_env(Path(tmp)/"home"/name)
                command=[godot,"--headless","--path",str(empty),"--main-pack",str(pck),"--script",str(ROOT/"tests/contracts/controls038"/(name+".gd")),*extra]
                if args.dry_run:run(command,dry=True);continue
                result=subprocess.run(command,env=env,capture_output=True,text=True,timeout=180)
                (out/(name+".log")).write_text(result.stdout+result.stderr)
                if result.returncode:raise SystemExit("Failed "+name+"; inspect "+str(out))
                verify_test_result(name,result.stdout+result.stderr)
                print("PASSED",name,"(host only)")
            test_installer(godot,Path(tmp),out,args.dry_run)

if __name__=="__main__":main()
