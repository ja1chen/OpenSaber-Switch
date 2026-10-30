#!/usr/bin/env python3
"""Synthetic tracking and game checks. Logs stay in ignored current intermediates."""
import argparse
import json
import os
from pathlib import Path
import re
import subprocess
import tempfile

root = Path(__file__).resolve().parents[2]
p = argparse.ArgumentParser()
p.add_argument('--project', type=Path, default=root / 'build/intermediate/current/camera-tests-project')
p.add_argument('--godot', default=os.environ.get('GODOT', str(root / '.local-tools/godot-4.8-dev7/Godot.app/Contents/MacOS/Godot')))
p.add_argument('--skip-swift', action='store_true', help='Run only Godot checks after a verified Swift run')
a = p.parse_args()
if a.project.resolve() == (root / 'build/intermediate/current/camera-project').resolve():
    raise SystemExit('Use an isolated composed/imported camera-tests-project; tests must not block desktop refresh.')
if not (a.project / 'project.godot').is_file():
    raise SystemExit('Compose and import an isolated test project first; see docs/CAMERA-TRACKING.md.')
current = root / 'build/intermediate/current'
current.mkdir(parents=True, exist_ok=True)
if not a.skip_swift:
    env = dict(os.environ)
    xcode = Path('/Applications/Xcode.app/Contents/Developer')
    if 'DEVELOPER_DIR' not in env and xcode.is_dir(): env['DEVELOPER_DIR'] = str(xcode)
    log = current / 'camera-swift-tests.log'
    with log.open('w') as output:
        result = subprocess.run(['swift', 'test', '--package-path', str(root / 'extensions/inputs/camera/tracking'),
            '--scratch-path', str(current / 'camera-tracking-swift')], env=env, stdout=output, stderr=subprocess.STDOUT)
    content = log.read_text()
    cases = re.findall(r"Test Case '([^']+)' (passed|failed) ", content)
    failures = [name for name, outcome in cases if outcome != 'passed']
    expected = ('CameraAdapterTests', 'LiveTrackingStabilityTests', 'SaberVisibilityTests', 'GripAnchorStabilityTests',
                'GripGeometryTests', 'HandStabilizationTests', 'AdaptivePointFilterTests', 'HeadTrackingCoreTests',
                'HeadPointStabilizerTests', 'HeadPipelineLifecycleTests', 'CameraPositionTests', 'IMUAttitudeTests', 'LatestFrameWorkerTests')
    missing = [suite for suite in expected if not any(suite in name for name, _ in cases)]
    payload = {'checks': len(cases), 'failures': failures + missing}
    print('CAMERA_STABILITY_RESULT', json.dumps(payload), flush=True)
    if result.returncode or payload['failures'] or payload['checks'] < 81:
        raise SystemExit(f'Swift checks failed; see {log}')
    # Virtual SDL devices only: physical HID, MFi and IOKit drivers are disabled by the test source.
    prefix = current / 'camera-deps/sdl3'
    if not (prefix / 'lib/libSDL3.0.dylib').exists():
        raise SystemExit('Build the local dependency with bash tools/prepare_camera_sdl.sh first.')
    env['DYLD_LIBRARY_PATH'] = str(prefix / 'lib')
    log = current / 'camera-controller-tests.log'
    with log.open('w') as output:
        result = subprocess.run(['swift', 'test', '--package-path', str(root / 'apps/macos/camera'),
            '--scratch-path', str(current / 'camera-swift'), '-Xlinker', '-rpath', '-Xlinker', str(prefix / 'lib')], env=env, stdout=output, stderr=subprocess.STDOUT)
    cases = re.findall(r"Test Case '([^']+)' (passed|failed) ", log.read_text())
    payload = {'checks': len(cases), 'failures': [name for name, outcome in cases if outcome != 'passed']}
    print('CAMERA_CONTROLLER_RESULT', json.dumps(payload), flush=True)
    if result.returncode or payload['checks'] < 3 or payload['failures']:
        raise SystemExit(f'Controller checks failed; see {log}')
with tempfile.TemporaryDirectory(prefix='camera-tests-', dir=current) as tmp:
    env = dict(os.environ, SDL_JOYSTICK_HIDAPI='0', SDL_JOYSTICK_IOKIT='0', SDL_JOYSTICK_MFI='0', HOME=tmp, XDG_DATA_HOME=tmp+'/data', XDG_CONFIG_HOME=tmp+'/config', XDG_CACHE_HOME=tmp+'/cache')
    for test, marker in [('camera_input.gd', 'CAMERA_INPUT_RESULT'), ('camera_integration.gd', 'CAMERA_INTEGRATION_RESULT'), ('camera_hold.gd', 'CAMERA_HOLD_RESULT'), ('camera_fusion.gd', 'CAMERA_FUSION_RESULT')]:
        command = [a.godot, '--headless', '--path', str(a.project.resolve()), '--script', str(root / 'tests/camera' / test)]
        log = current / ('camera-test-' + Path(test).stem + '.log')
        with log.open('w') as output:
            try:
                result = subprocess.run(command, env=env, stdout=output, stderr=subprocess.STDOUT, timeout=90)
            except subprocess.TimeoutExpired:
                raise SystemExit(f'{test} timed out; see {log}')
        content = log.read_text()
        lines = [line[len(marker):].strip() for line in content.splitlines() if line.startswith(marker)]
        if result.returncode or len(lines) != 1 or 'SCRIPT ERROR' in content:
            raise SystemExit(f'{test} failed; see {log}')
        payload = json.loads(lines[0])
        if payload.get('failures') or payload.get('checks', 0) <= 0:
            raise SystemExit(f'{test} reported failures: {payload}')
        print(marker, json.dumps(payload), flush=True)
