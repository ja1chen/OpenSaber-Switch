"""Read the fixed Switch application and overlay configuration without dependencies."""
from pathlib import Path
import ast
import json

try:
    import tomllib
except ModuleNotFoundError:  # Python 3.10: the application file uses flat literals only.
    tomllib = None


def load_switch_app(root: Path):
    data = (root / 'apps/switch/app.toml').read_text()
    if tomllib:
        app = tomllib.loads(data)
    else:
        app = {}
        for line in data.splitlines():
            line = line.strip()
            if not line or line.startswith('#'):
                continue
            key, separator, value = line.partition('=')
            key = key.strip()
            if not separator or not key.isidentifier() or key in app:
                raise ValueError('Invalid application configuration')
            app[key] = ast.literal_eval(value.strip())
    expected = {'format_version': 1, 'id': 'switch', 'platform': 'switch',
                'inputs': ['joycon'], 'modes': ['motion_saber', 'calibration'],
                'integration_profile': 'extensions/integrations/opensaber/profiles/switch',
                'overlay_manifest': 'apps/switch/overlay.json'}
    if app != expected:
        raise ValueError('Invalid Switch app configuration')
    overlay = json.loads((root / app['overlay_manifest']).read_text())
    if overlay.get('format_version') != 1 or not isinstance(overlay.get('overlay'), list):
        raise ValueError('Invalid Switch overlay manifest')
    return app, overlay['overlay']
