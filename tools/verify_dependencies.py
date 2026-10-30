"""Export the reviewed Open Saber inputs from its pinned Git submodule."""
from pathlib import Path, PurePosixPath
import hashlib
import json
import os
import subprocess

REPO = Path(__file__).resolve().parents[1]
PROFILE_ROOT = REPO / 'extensions/integrations/opensaber/profiles/switch'
PROFILE = PROFILE_ROOT / 'source-selection.json'


def git(*args, cwd=None, data=None):
    cwd = REPO if cwd is None else cwd
    return subprocess.run(['git', '-C', str(cwd), *args], input=data,
                          stdout=subprocess.PIPE, stderr=subprocess.PIPE, check=True,
                          env={**os.environ, 'GIT_NO_LAZY_FETCH': '1'}).stdout


def export(destination):
    definition = json.loads((PROFILE.parent / 'profile.json').read_text())
    if definition != {'format_version': 1, 'id': 'switch', 'upstream_path': 'third_party/opensaber',
                      'source_selection': 'source-selection.json', 'compatibility': 'compatibility.json',
                      'patch_series': 'patch-series.json', 'application': 'apps/switch/app.toml'}:
        raise ValueError('Invalid integration profile')
    profile = json.loads(PROFILE.read_text())
    if profile['format_version'] != 1:
        raise ValueError('Unsupported upstream source selection format')
    pin = profile['expected_upstream_commit']
    rel = profile['upstream_path']
    if rel != 'third_party/opensaber':
        raise ValueError('Unexpected upstream submodule path')
    UPSTREAM = REPO / rel
    if git('config', '-f', '.gitmodules', '--get', 'submodule.opensaber.path').decode().strip() != rel:
        raise ValueError('Submodule path differs from source profile')
    if git('config', '-f', '.gitmodules', '--get', 'submodule.opensaber.url').decode().strip() != profile['upstream_url']:
        raise ValueError('Submodule URL differs from source profile')
    entries = git('ls-files', '--stage', '-z', '--', rel).split(b'\0')
    expected = f'160000 {pin} 0\t{rel}'.encode()
    if entries != [expected, b'']:
        raise ValueError('Upstream index gitlink does not match the source profile')
    if not UPSTREAM.is_dir() or not (UPSTREAM / '.git').exists():
        raise ValueError('Upstream submodule is not initialized')
    if git('rev-parse', 'HEAD', cwd=UPSTREAM).decode().strip() != pin:
        raise ValueError('Upstream submodule HEAD does not match its gitlink')
    if git('status', '--porcelain=v1', '-z', '--untracked-files=all',
           '--ignore-submodules=none', cwd=UPSTREAM):
        raise ValueError('Upstream submodule has tracked or untracked changes')
    tree = {}
    for entry in git('ls-tree', '-rz', '--full-tree', pin, cwd=UPSTREAM).split(b'\0'):
        if not entry:
            continue
        meta, name = entry.split(b'\t', 1)
        mode, kind, oid = meta.decode().split()
        if mode == '160000':
            raise ValueError('Nested submodule requires explicit handling')
        tree[name.decode()] = (mode, kind, oid)
    selected = []
    seen = set()
    for item in profile['files']:
        name = item['path']
        path = PurePosixPath(name)
        if (not name or path.is_absolute() or str(path) != name or
                any(part in ('.', '..', '.git') for part in path.parts) or name in seen):
            raise ValueError('Unsafe or duplicate upstream path')
        seen.add(name)
        mode, kind, oid = tree[name]
        if kind != 'blob' or mode != item['mode'] or mode not in ('100644', '100755'):
            raise ValueError('Unexpected upstream object type or mode: ' + name)
        selected.append((item, oid))
    raw = git('cat-file', '--batch', cwd=UPSTREAM,
              data=''.join(oid + '\n' for _, oid in selected).encode())
    pos = 0
    for item, oid in selected:
        end = raw.index(b'\n', pos)
        obj, kind, size = raw[pos:end].decode().split()
        if obj != oid or kind != 'blob':
            raise ValueError('Missing selected upstream object: ' + item['path'])
        size = int(size)
        data = raw[end + 1:end + 1 + size]
        pos = end + 1 + size
        if len(data) != size or raw[pos:pos + 1] != b'\n':
            raise ValueError('Truncated upstream Git object')
        pos += 1
        if data.startswith(b'version https://git-lfs.github.com/spec/v1\n'):
            raise ValueError('Git LFS input requires explicit handling: ' + item['path'])
        if hashlib.sha256(data).hexdigest() != item['sha256']:
            raise ValueError('Upstream source hash mismatch: ' + item['path'])
        target = destination.joinpath(*PurePosixPath(item['path']).parts)
        target.parent.mkdir(parents=True, exist_ok=True)
        target.write_bytes(data)
        os.chmod(target, 0o755 if item['mode'] == '100755' else 0o644)
    if pos != len(raw):
        raise ValueError('Unexpected trailing Git object data')
    if git('status', '--porcelain=v1', '-z', '--untracked-files=all',
           '--ignore-submodules=none', cwd=UPSTREAM):
        raise ValueError('Upstream submodule changed during export')


def verify_release():
    """Require committed, clean release inputs and the committed submodule pin."""
    import tempfile

    profile = json.loads(PROFILE.read_text())
    rel = profile['upstream_path']
    pin = profile['expected_upstream_commit']
    expected = f'160000 commit {pin}\t{rel}'.encode()
    if git('ls-tree', '-z', 'HEAD', '--', rel).split(b'\0') != [expected, b'']:
        raise ValueError('Release requires the committed HEAD gitlink to match the source profile')
    paths = ['.gitmodules', rel, 'apps/switch', 'extensions', 'content',
             'tests', 'tools']
    if git('status', '--porcelain=v1', '-z', '--untracked-files=all',
           '--ignore-submodules=none', '--', *paths):
        raise ValueError('Release inputs contain uncommitted changes')
    with tempfile.TemporaryDirectory(prefix='opensaber-release-source-') as tmp:
        export(Path(tmp) / 'source')
    contract = json.loads((REPO / 'extensions/integrations/opensaber/profiles/switch/patch-series.json').read_text())
    implementation = REPO / 'extensions/integrations/opensaber/profiles/switch/patches/switch.py'
    if hashlib.sha256(implementation.read_bytes()).hexdigest() != contract['implementation_sha256']:
        raise ValueError('Release patch implementation does not match its contract')
