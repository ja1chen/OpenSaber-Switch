#!/usr/bin/env python3
"""Synthetic tracking and game checks. Logs stay in ignored current intermediates."""
import argparse
import json
import os
from pathlib import Path
import re
import shutil
import sys
import socket
import struct
import threading
import subprocess
import time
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
mapping_fixture = current / 'camera-game-fixtures.json'
if not a.skip_swift:
    env = dict(os.environ)
    env['SABERCAM_GAME_FIXTURES'] = str(mapping_fixture)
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
                'GripGeometryTests', 'KnuckleGripTests', 'HandStabilizationTests', 'AdaptivePointFilterTests', 'HeadTrackingCoreTests',
                'HeadPointStabilizerTests', 'HeadPipelineLifecycleTests', 'CameraPositionTests', 'CameraPositionContinuityTests', 'CameraHandPositionTests', 'CameraHandAuthorityTests', 'CameraPreviewOverlayTests', 'CameraCapturePlanTests', 'CameraBodySpaceTests', 'CameraGameMappingTests', 'CameraIdentityStabilityTests', 'CameraPositionLatencyTests', 'FaceScaleTrackerTests', 'IMUAttitudeTests', 'LatestFrameWorkerTests', 'PhoneBroadcasterTests', 'PhoneOrientationTests')
    missing = [suite for suite in expected if not any(suite in name for name, _ in cases)]
    payload = {'checks': len(cases), 'failures': failures + missing}
    print('CAMERA_STABILITY_RESULT', json.dumps(payload), flush=True)
    if result.returncode or payload['failures'] or payload['checks'] < 154:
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
    env = dict(os.environ, SABERCAM_GAME_FIXTURES=str(mapping_fixture), SDL_JOYSTICK_HIDAPI='0', SDL_JOYSTICK_IOKIT='0', SDL_JOYSTICK_MFI='0', HOME=tmp, XDG_DATA_HOME=tmp+'/data', XDG_CONFIG_HOME=tmp+'/config', XDG_CACHE_HOME=tmp+'/cache')
    for test, marker in [('camera_input.gd', 'CAMERA_INPUT_RESULT'), ('camera_body_space.gd', 'CAMERA_BODY_SPACE_RESULT'), ('camera_integration.gd', 'CAMERA_INTEGRATION_RESULT'), ('camera_hold.gd', 'CAMERA_HOLD_RESULT'), ('camera_fusion.gd', 'CAMERA_FUSION_RESULT'), ('saber_cam_receiver.gd', 'SABER_CAM_RECEIVER_RESULT'), ('saber_cam_game.gd', 'SABER_CAM_GAME_RESULT'), ('camera_reach.gd', 'CAMERA_REACH_RESULT')]:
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
    if sys.platform == 'darwin' and shutil.which('dns-sd'):
        # Register and query a service on lo0 only; the Godot test never connects to a device.
        test_port = 49152 + int.from_bytes(os.urandom(2),'big') % 16000
        bonjour_env = dict(env, SABERCAM_BONJOUR_PORT=str(test_port))
        service = subprocess.Popen(['dns-sd','-i','lo0','-R','Saber Cam Local Test','_sabercam._tcp','local.',str(test_port)],
            stdout=subprocess.DEVNULL,stderr=subprocess.DEVNULL)
        log = current / 'sabercam-bonjour-system.log'
        try:
            time.sleep(1)
            if service.poll() is not None: raise SystemExit('Local Bonjour test registration failed')
            result = subprocess.run([a.godot,'--headless','--path',str(a.project.resolve()),'--script',
                str(root/'tests/camera/saber_cam_bonjour_system.gd')],env=bonjour_env,capture_output=True,text=True,timeout=20)
            content = result.stdout+result.stderr; log.write_text(content)
            lines = [line.split(' ',1)[1].strip() for line in content.splitlines() if line.startswith('SABER_CAM_BONJOUR_RESULT ')]
            if result.returncode or len(lines) != 1 or 'SCRIPT ERROR' in content: raise SystemExit(f'Bonjour system test failed; see {log}')
            payload = json.loads(lines[0])
            if payload.get('checks',0) <= 0 or payload.get('failures'): raise SystemExit(f'Bonjour system test reported failures: {payload}')
            print('SABER_CAM_BONJOUR_RESULT',json.dumps(payload),flush=True)
        finally:
            service.terminate()
            try: service.wait(timeout=3)
            except subprocess.TimeoutExpired: service.kill(); service.wait()
    if not a.skip_swift:
        # The actual Swift listener and Godot discovery/client run on loopback.
        # A local DNS-SD responder replaces the network; no physical device is contacted.
        ready_file = Path(tmp) / 'phone-port'
        break_file = Path(tmp) / 'restart-phone'
        done_file = Path(tmp) / 'reconnected'
        udp = socket.socket(socket.AF_INET, socket.SOCK_DGRAM)
        udp.bind(('127.0.0.1', 0)); udp.settimeout(0.1)
        shutdown = threading.Event()
        def name(labels):
            result = b''
            for label in labels:
                part = label.encode('utf-8'); result += bytes([len(part)]) + part
            return result + b'\x00'
        service = name(['_sabercam', '_tcp', 'local'])
        instance = name(['Saber Cam', '_sabercam', '_tcp', 'local'])
        target = name(['phone', 'local'])
        def record(owner, kind, data):
            return owner + struct.pack('!HHIH', kind, 1, 10, len(data)) + data
        def respond():
            while not shutdown.is_set():
                try: query, source = udp.recvfrom(9000)
                except socket.timeout: continue
                except OSError: break
                try:
                    port = int(ready_file.read_text())
                    if len(query) < 17 or not 0 < port < 65536: continue
                    question = query[12:]
                    records = (record(service, 12, instance) +
                               record(instance, 33, struct.pack('!HHH', 0, 0, port) + target) +
                               record(target, 1, socket.inet_aton('127.0.0.1')))
                    response = query[:2] + struct.pack('!HHHHH', 0x8400, 1, 1, 0, 2) + question + records
                    udp.sendto(response, source)
                except (ValueError, OSError): continue
        responder = threading.Thread(target=respond, daemon=True); responder.start()
        swift_env = dict(env, SABERCAM_TEST_READY_FILE=str(ready_file),
                         SABERCAM_TEST_BREAK_FILE=str(break_file), SABERCAM_TEST_DONE_FILE=str(done_file))
        if 'DEVELOPER_DIR' not in swift_env and Path('/Applications/Xcode.app/Contents/Developer').is_dir():
            swift_env['DEVELOPER_DIR'] = '/Applications/Xcode.app/Contents/Developer'
        host_env = dict(swift_env, SABERCAM_TEST_MDNS_PORT=str(udp.getsockname()[1]))
        swift_log = current / 'sabercam-interop-swift.log'
        host_log = current / 'sabercam-interop-host.log'
        swift = None
        try:
            with swift_log.open('w') as output:
                swift = subprocess.Popen(['swift','test','--package-path',str(root/'extensions/inputs/camera/tracking'),
                    '--scratch-path',str(current/'camera-tracking-swift'),'--filter','PhoneBroadcasterTests/testGodotReceiverInteropWhenRequested'],
                    env=swift_env,stdout=output,stderr=subprocess.STDOUT)
                deadline = time.monotonic()+25
                while not ready_file.exists() and time.monotonic() < deadline and swift.poll() is None: time.sleep(0.05)
                if not ready_file.exists(): raise SystemExit('Swift phone listener did not start; see '+str(swift_log))
                host = subprocess.run([a.godot,'--headless','--path',str(a.project.resolve()),'--script',
                    str(root/'tests/camera/saber_cam_interop_host.gd')],env=host_env,capture_output=True,text=True,timeout=45)
                host_output = host.stdout+host.stderr; host_log.write_text(host_output)
                if host.returncode: raise SystemExit('Interop host failed; see '+str(host_log))
                swift.wait(timeout=10)
            lines = [line.split(' ',1)[1].strip() for line in host_output.splitlines() if line.startswith('SABER_CAM_INTEROP_RESULT ')]
            cases = re.findall(r"Test Case '([^']+)' (passed|failed) ",swift_log.read_text())
            if swift.returncode or len(lines) != 1 or len(cases) != 1 or cases[0][1] != 'passed' or 'SCRIPT ERROR' in host_output:
                raise SystemExit(f'Interop failed; see {host_log} and {swift_log}')
            payload = json.loads(lines[0])
            if payload.get('checks',0) <= 0 or payload.get('failures'):
                raise SystemExit(f'Interop reported failures: {payload}')
            print('SABER_CAM_INTEROP_RESULT',json.dumps(payload),flush=True)
        finally:
            if swift is not None and swift.poll() is None: swift.terminate(); swift.wait(timeout=5)
            shutdown.set(); udp.close(); responder.join(timeout=2)
