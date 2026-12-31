"""Run the FA Remastered UI in a private profile against an assembled Nemesis."""
import argparse
import os
from pathlib import Path
import shutil
import subprocess
import tempfile

here = Path(__file__).resolve().parent
game = Path(os.environ['O']).resolve()
faf = Path(os.environ.get('F', Path.home() / '.local/share/FA Remastered')) / 'faf-init'
parser = argparse.ArgumentParser(description=__doc__)
parser.add_argument('mod', type=Path, help='assembled nemesis-ai directory')
args = parser.parse_args()


def check(home, name, nemesis, variant, live=False):
    temporary = home / name
    temporary.mkdir()
    session = (here / 'session.lua').read_text()
    # Remove inactive mods from the session, keeping both installed on disk.
    active = [f'GameConfig.GameMods[{i}]' for i, enabled in enumerate((variant, nemesis), 1) if enabled]
    session += '\nGameConfig.GameMods = {' + ', '.join(active) + '}\n'
    (temporary / 'session.lua').write_text(session)
    test = f'local nemesis, m28 = {str(nemesis).lower()}, {str(variant).lower()}\n'
    (temporary / 'test.lua').write_text(test + (here / ('delegation.lua' if live else 'orders.lua')).read_text())
    env = dict(os.environ, HOME=str(temporary), LD_LIBRARY_PATH=str(game / 'runtime'),
               MOHO64_FIXES_DIR=str(game / 'data/fixes'))
    for key in ('DISPLAY', 'WAYLAND_DISPLAY'):
        env.pop(key, None)
    for key in ('CACHE', 'CONFIG', 'DATA'):
        path = temporary / key
        path.mkdir()
        env['XDG_' + key + '_HOME'] = str(path)
    command = [
        game / 'build-ui/moho64ui', '--init', game / 'faf-data/bin/init_faf.lua',
        '--folder', f'LOCAL_APPDATA={faf}', '--mods-folder', home / 'mods',
        '--maps', game / 'build-ui/maps', '--prefs', temporary / 'game.prefs',
        '--import-prefs', 'none', '--stage', 'setup', '--frames', '1800' if live else '130',
        '--size', '1200x720', '--session', temporary / 'session.lua',
        '--game-lua', temporary / 'test.lua', '--no-sound', '--no-world',
        '--log', temporary / 'ui.log', '--quiet',
    ]
    proc = subprocess.run(command, cwd=temporary, env=env, text=True,
                          stdout=subprocess.PIPE, stderr=subprocess.STDOUT, timeout=60)
    logfile = temporary / 'ui.log'
    log = logfile.read_text(errors='replace') if logfile.exists() else ''
    counts = 'callbacks=6 bits=0' if nemesis else 'callbacks=6 bits=3' if variant else 'callbacks=0 bits=0'
    expected = 'CLICK_TEST_PASS' if live else 'ORDER_TEST_PASS ' + counts
    if proc.returncode or expected not in log:
        issues = [line for line in log.splitlines() if line.startswith(('warning:', 'error:'))]
        raise SystemExit(f'{name} failed\n{proc.stdout[-700:]}\n' + '\n'.join(issues[-18:]))
    print('PASS', name, expected, flush=True)


with tempfile.TemporaryDirectory() as tmp:
    root = Path(tmp)
    shutil.copytree(args.mod, root / 'mods/nemesis-ai')
    shutil.copytree(game / 'mods/m28-variant', root / 'mods/m28-variant')
    check(root, 'Nemesis', True, False)
    check(root, 'Both', True, True)
    check(root, 'M28', False, True)
    check(root, 'Neither', False, False)
    check(root, 'Player', True, False, live=True)
    check(root, 'PlayerMixed', True, True, live=True)
