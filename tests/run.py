"""Run every required suite against one emitted mod. No writes to the install."""
import argparse
import os
from pathlib import Path
import subprocess
import sys

HERE = Path(__file__).resolve().parent
SUITES = ('defense', 'fortification', 'harvest', 'scouting', 'breach', 'recovery', 'paragon', 'interceptor', 'adjacency', 'retrofit', 'shelter', 'basilisk', 'battery', 'parity', 'airzone', 'blast', 'core', 'duel', 'hydro', 'dock', 'maintenance', 'flows', 'salvo', 'tml', 'strike', 'upstream', 'gunsafe', 'converge', 'wingcheck', 'wip', 'relief', 'transfers', 'acu_retry', 'outposts', 'idle_crew', 'mex_guard', 'surplus', 'intel_safety', 'contact_zone', 'acu_cover', 'invalid_attack', 'runtime_recovery', 'defense_origin', 'factions')


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('mod', type=Path)
    parser.add_argument('--lean', action='store_true', help='check a matched optimized release')
    args = parser.parse_args()
    if not __debug__:
        parser.error('Run without Python optimization so test assertions are enabled')
    if not os.environ.get('O') or not os.environ.get('VM'):
        parser.error('Set O and VM to the game root and FA Lua interpreter')
    root = args.mod.resolve()
    if not (root / 'mod_info.lua').is_file():
        parser.error(f'Missing mod_info.lua in {root}')
    found = {path.stem for path in HERE.glob('*.py')} - {'run'}
    if set(SUITES) != found:
        parser.error(f'Check suite registration for {sorted(found ^ set(SUITES))}')
    print('Testing', 'lean' if args.lean else 'readable', flush=True)
    failures = []
    for name in SUITES:
        print('==', name, flush=True)
        extra = ['--lean'] if args.lean and name == 'parity' else []
        command = [sys.executable, '-B', HERE / (name + '.py'), root, *extra]
        try:
            result = subprocess.run(command, cwd=HERE.parent, timeout=90)
        except subprocess.TimeoutExpired:
            failures.append(name + ' timed out')
        else:
            if result.returncode:
                failures.append(name)
    if failures:
        sys.exit('Failed suites ' + ', '.join(failures))
    print('Passed all', len(SUITES), 'suites')


if __name__ == '__main__':
    main()
