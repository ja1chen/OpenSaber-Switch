"""Collect redistribution notices for embedding in the game's PCK.

This preserves supplied terms; it does not certify that every asset is cleared.
"""
from pathlib import Path


def collect(root: Path) -> dict[str, bytes]:
    paths = [
        Path('THIRD_PARTY_NOTICES.md'),
        Path('third_party/opensaber/LICENSE'),
        Path('apps/switch/assets/fonts/OFL.txt'),
        Path('apps/switch/assets/fonts/FONT-PROVENANCE.json'),
        Path('content/legacy-assets/FONT-COPYRIGHT'),
        Path('content/licenses/OpenSaberPlus-MIT.txt'),
        Path('extensions/inputs/joycon/vendor/probe-v040/LICENSE'),
        Path('native/source-locks/godot-nx.json'),
        Path('native/source-locks/mesa-switch.json'),
    ]
    if (root / 'LICENSE').is_file():
        paths.append(Path('LICENSE'))
    # Copy notice texts and the public CA bundle, not audit metadata or caches.
    for path in sorted((root / 'docs/licenses').rglob('*')):
        if not path.is_file() or path.is_symlink():
            continue
        relative = path.relative_to(root)
        if any(part.startswith('.') or part == 'sources' for part in relative.parts):
            continue
        if path.name == 'SHA256SUMS.txt' or path.suffix == '.json':
            continue
        if path.suffix in ('', '.txt', '.md', '.rst', '.html', '.crt', '.NEWLIB') or path.is_relative_to(root / 'docs/licenses/native/mesa26/licenses'):
            paths.append(relative)
    result = {'licenses/' + p.as_posix(): (root / p).read_bytes() for p in paths}
    result['licenses/README.txt'] = (
        'OpenSaber Switch redistribution notices\n\n'
        'THIRD_PARTY_NOTICES.md maps component sources, licenses and unresolved '
        'provenance. Original copyright and license texts follow repository paths '
        'inside this directory. Inclusion does not certify rights to every asset.\n'
        'This software uses Godot Engine and FreeType. This software is based in '
        'part on the work of the Independent JPEG Group.\n'
    ).encode('utf-8')
    return result
