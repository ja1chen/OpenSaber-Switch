#!/usr/bin/env python3
"""Compose from pinned Open Saber, with small reviewed compatibility patches.
Never edit the generated project or upstream tree. Original game logic stays upstream.
"""
import pathlib,shutil,re,json,hashlib,sys,tempfile
from verify_dependencies import export as export_upstream
from app_config import load_switch_app
if not __debug__: raise SystemExit('Do not run Python with -O.')
REPO=pathlib.Path(__file__).resolve().parents[1]
PATCHES=REPO/'extensions/integrations/opensaber/profiles/switch/patches'
sys.path.insert(0,str(PATCHES))
upstream_tmp=tempfile.TemporaryDirectory(prefix='opensaber-source-')
UP=pathlib.Path(upstream_tmp.name)/'BeepSaber-64200ad3572b634ae57159e234e87b5e3e5d96eb'
export_upstream(UP)
compatibility=json.loads((REPO/'extensions/integrations/opensaber/profiles/switch/compatibility.json').read_text())
assert compatibility['format_version']==1 and compatibility['platform']=='switch', 'Invalid Switch compatibility profile.'
for field in ('native_engine_source','native_module_baseline','runtime_bridge'):
 assert (REPO/compatibility[field]).is_file(), 'Missing compatibility input: '+field
GAME_VERSION=compatibility['game_version']
assert 0 < len(GAME_VERSION.encode('utf-8')) < 16, 'Game version must fit the Switch NACP version field'
FINAL=(REPO/(sys.argv[1] if len(sys.argv)>1 else 'build/intermediate/current/project')).absolute()
assert not FINAL.exists() and not FINAL.is_symlink(), 'Use a new generated project directory; do not overwrite work.'
final_resolved=FINAL.resolve()
if REPO.resolve() in final_resolved.parents:
 current=(REPO/'build/intermediate/current').resolve()
 assert current in final_resolved.parents, 'Repository output must be inside build/intermediate/current.'
for protected in ((REPO/'third_party').resolve(), (REPO/'.git').resolve()):
 assert final_resolved != protected and protected not in final_resolved.parents, 'Output must not be inside source or Git directories.'
FINAL.parent.mkdir(parents=True,exist_ok=True)
staging_tmp=tempfile.TemporaryDirectory(prefix='.compose-',dir=FINAL.parent)
OUT=pathlib.Path(staging_tmp.name)/'project'
EXCLUDE=('addons/','android/','bin/','doc/','game/data/maps/','game/scripts/SongUploader/','game/scripts/webxr/','game/ui/BeatSageUI/','game/ui/YouTubeUI/','OQ_Toolkit/OQ_ARVROrigin/','game/scripts/HighscoreTable/HighscoreTableTest.gd','game/scripts/HighscoreTable/HighscoreTableTest.tscn','openxr_action_map.tres')
EXT={'.gd','.godot','.tscn','.tres','.material','.theme','.phymat','.obj','.mtl','.gdshader','.png','.jpg','.svg','.glb','.ogg','.wav','.ttf','.otf','.json','.dat'}
for p in UP.rglob('*'):
 rel=p.relative_to(UP).as_posix()
 if not p.is_file() or rel.startswith(EXCLUDE) or p.name.startswith('.') or 'HTTPRequestPool' in rel or rel=='export_presets.cfg': continue
 if p.suffix not in EXT and p.name!='LICENSE':continue
 q=OUT/rel;q.parent.mkdir(parents=True,exist_ok=True);shutil.copy2(p,q)
# The isolated Godot 3 material retains the pre-rename texture spelling.
# Preserve that original material by supplying the same upstream emission image
# at its legacy path, rather than replacing any active scene or artwork.
shutil.copy2(OUT/'game/BeepCube/BeepCubeEmission.png', OUT/'game/data/BeepCube_Emission.png')
from switch import apply as apply_switch_patches
changes=apply_switch_patches(OUT, REPO, GAME_VERSION, EXCLUDE)

shutil.copy2(REPO/'content/licenses/OpenSaberPlus-MIT.txt',OUT/'LICENSE-OpenSaberPlus.txt')
# Own adapter files and frozen, already-reviewed motion foundation.
app,overlay=load_switch_app(REPO)
seen=set()
for entry in overlay:
 source=pathlib.PurePosixPath(entry['source']); target=pathlib.PurePosixPath(entry['target'])
 assert not source.is_absolute() and not target.is_absolute() and '..' not in source.parts and '..' not in target.parts, 'Invalid overlay path.'
 assert target.parts[0]=='switch_adapter' and target.as_posix() not in seen, 'Duplicate or invalid overlay target.'
 seen.add(target.as_posix());src=REPO.joinpath(*source.parts);dst=OUT.joinpath(*target.parts)
 assert src.is_file() and not src.is_symlink() and REPO in src.resolve().parents, 'Invalid overlay source.'
 assert not dst.exists() and not dst.is_symlink(), 'Overlay collision.'
 dst.parent.mkdir(parents=True,exist_ok=True);shutil.copy2(src,dst)
for p in (REPO/'extensions/inputs/joycon/vendor/probe-v040').glob('*.gd'):shutil.copy2(p,OUT/p.name)
for name in ['first_light','ember_drift','neon_tide']:
 dst=OUT/'songs'/name;shutil.copytree(REPO/'content/legacy-assets'/name,dst)
 info=json.loads((dst/'Info.dat').read_text());info['_coverImageFilename']='cover.png';(dst/'Info.dat').write_text(json.dumps(info,ensure_ascii=False,indent=2))
 shutil.copy2(UP/'game/data/beepsaber_logo.png',dst/'cover.png')
 clean=REPO/'content/clean-audio'/name/info['_songFilename']
 if (REPO/'content/clean-audio').exists():
  assert clean.is_file(),clean
  shutil.copy2(clean,dst/info['_songFilename'])
  with (dst/'ORIGIN.txt').open('a') as f:f.write('\nSwitch 0.3 clean mix: stochastic hi-hats removed, random-noise snare replaced by a tonal backbeat. BPM, melody and exact duration unchanged. Reproduce: tools/generate_clean_audio.py. Not subjectively auditioned.\n')

export=(REPO/'apps/switch/export_presets.cfg').read_text();export=export.replace('exclude_filter="','exclude_filter="catalog_*.gd,restored_controls.gd,catalog-fixtures/*,');export=re.sub(r'^include_filter=.*$', 'include_filter="songs/*/*.dat,songs/*/ORIGIN.txt,switch_adapter/intro/clip.frames,LICENSE-OpenSaberPlus.txt"',export,flags=re.M);(OUT/'export_presets.cfg').write_text(export)
# Exported imports get new UIDs. Keep the reviewed path references and avoid
# dozens of stale imported-audio/texture UID warnings during native startup.
for p in OUT.rglob('*'):
 if p.suffix in ['.tscn','.tres','.material'] and p.read_bytes().startswith(b'['):
  s=p.read_text()
  s=re.sub(r'\[ext_resource[^\n]*',lambda m:re.sub(r' uid="uid://[^"]+"','',m[0]),s)
  p.write_text(s)
# Fail closed on retained external network entry points.
for p in OUT.rglob('*.gd'):
 code='\n'.join(l for l in p.read_text().splitlines() if not l.lstrip().startswith('#'))
 # Local network adapters are default-off and explicitly enabled. The original
 # uploader and loopback test wrapper are excluded.
 rel=p.relative_to(OUT).as_posix()
 allowed_transport = rel in ('switch_adapter/lan_import_transport.gd','switch_adapter/bounded_import_transport.gd','switch_adapter/saber_cam_receiver.gd')
 assert not re.search(r'\b(UDPServer|WebSocketPeer)\b',code),p
 if not allowed_transport: assert not re.search(r'\b(TCPServer|StreamPeerTCP)\b',code),p
 if p.relative_to(OUT).as_posix() != 'switch_adapter/catalog_http.gd':
  assert not re.search(r'\bHTTPRequest\b',code),p
(OUT/'COMPOSITION.json').write_text(json.dumps({'upstream_commit':UP.name.split('-')[-1],'patched_files':changes,'network_policy':'explicit BeatSaver HTTPS allowlist; default-off bounded RFC1918 local upload and opt-in Saber Cam DNS-SD discovery, no wildcard listener, original unsafe downloader/uploader excluded', 'version':'0.3.5-dev','song_source':'rev3 original authored fixtures','hardware_verified':False},indent=2))
assert not FINAL.exists() and not FINAL.is_symlink(), 'Output appeared during composition.'
OUT.rename(FINAL)
print('COMPOSED',FINAL,'patched',len(changes))
