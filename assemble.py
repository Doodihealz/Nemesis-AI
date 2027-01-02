"""Assemble both Nemesis layouts into a fresh directory without editing the game."""
import argparse
import hashlib
import os
from pathlib import Path
import re
import shutil
import subprocess
import sys
import tempfile
import zipfile

ROOT = Path(__file__).resolve().parent
SOURCE = ROOT / 'source/nemesis-ai'
PARTS = ROOT / 'parts'
HOOKS = Path('hook/mods/m28-variant/lua/AI')
AI = Path('lua/AI')
POLICY = '-- @NEMESIS POLICY'
PART = re.compile(r'^-- @NEMESIS PART (\w+)$', re.MULTILINE)

# Each hook also supplies the standalone tail. Micro inserts three functions
# at their original lexical positions instead, preserving local bindings.
MODULES = frozenset('ACU Air Building Chat Conditions Economy Engineer Events '
                    'Factory Land Logic Map Micro Navy Orders Team'.split())
SECTIONS = {
    'M28Air': ('Novax', 'Czar', 'Expansion'),
    'M28Land': ('ZoneCombat', 'Recovery', 'Battery', 'Relief'),
    'M28Building': ('MissileLaunch',),
    'M28Engineer': ('Construction', 'Adjacency', 'Paragon'),
    'M28Micro': ('DodgeBomb', 'DodgeShot', 'AllIn', 'Tactics'),
}


class BuildError(ValueError):
    """A broken authoring or output contract, with a path for the maintainer."""


def regular_files(folder):
    if folder.is_symlink() or not folder.is_dir():
        raise BuildError(f'Expected a directory at {folder}')
    files = set()
    for path in folder.rglob('*'):
        if path.is_symlink() or not (path.is_file() or path.is_dir()):
            raise BuildError(f'Unsupported link or special file at {path}')
        if path.is_file():
            files.add(path.relative_to(folder))
    return files


def require_files(actual, expected, kind):
    if actual != expected:
        missing = sorted(map(str, expected - actual))
        extra = sorted(map(str, actual - expected))
        raise BuildError(f'{kind} missing {missing}, unexpected {extra}')


def expand(path, sections, parts):
    text = path.read_text(encoding='utf-8')
    if tuple(PART.findall(text)) != sections:
        raise BuildError(f'{path} must contain these parts in order {sections}')

    def include(marker):
        part = parts / path.stem / (marker[1] + '.lua')
        body = part.read_text(encoding='utf-8')
        if not body.strip() or not body.endswith('\n') or '@NEMESIS' in body:
            raise BuildError(f'{part} needs a non-empty, newline-terminated Lua body without markers')
        return body[:-1]  # the marker line supplies the final newline

    return PART.sub(include, text)


def gunship_overlay(template):
    """One generated override; retain inherited ordering for a shared wing."""
    begin = 'function ManageGunships(iTeam, iAirSubteam)\n'
    after = '\nfunction UpdateScoutingShortlist(iTeam)\n'
    if template.count(begin) != 1 or template.count(after) != 1:
        raise BuildError('M28Air gunship function boundaries changed')
    first = template.index(begin)
    last = template.index(after)
    body = template[first:last]
    if hashlib.sha256(body.encode()).hexdigest() != 'd3937f7a074399b92320dd488415c9e17851c189f4f51b954a2cb9e05b100438':
        raise BuildError('M28Air inherited gunship function changed')
    if not body.endswith('    M28Profiler.FunctionProfiler(sFunctionRef, M28Profiler.refProfilerEnd)\nend\n'):
        raise BuildError('M28Air gunship end changed')
    def change(old, new):
        nonlocal body
        if body.count(old) != 1:
            raise BuildError('M28Air gunship patch anchor changed: ' + old[:90])
        body = body.replace(old, new)
    change(begin, 'ManageGunships = function(iTeam, iAirSubteam)\n'
           '    if not DedicatedWing(iAirSubteam) then return standardGunships(iTeam, iAirSubteam) end\n')
    change('{iCurEnemyPlateauOrZero, iCurEnemyPlateauOrZero}',
           '{iCurEnemyPlateauOrZero, iCurEnemyZone}')
    change("'; iCurEnemyPlateauOrZero='..iCurEnemyPlateauOrZero..'; iMassValueOfTargets='",
           "'; iCurEnemyZone='..iCurEnemyZone..'; iMassValueOfTargets='")
    change('if (oUnit[M28UnitInfo.reftAssignedPlateauAndLandZoneByTeam][iTeam][2] == tPlateauAndZone[2] and oUnit[M28UnitInfo.reftAssignedPlateauAndLandZoneByTeam][iTeam][1] == tPlateauAndZone[1]) then',
           'local assigned = oUnit[M28UnitInfo.reftAssignedPlateauAndLandZoneByTeam]\n'
           '                        assigned = assigned and assigned[iTeam]\n'
           '                        if tPlateauAndZone[1] > 0 and assigned and assigned[2] == tPlateauAndZone[2] and assigned[1] == tPlateauAndZone[1] then')
    change('elseif tPlateauAndZone[1] == 0 and oUnit[M28UnitInfo.reftAssignedWaterZoneByTeam][iTeam] == tPlateauAndZone[2] then',
           'elseif tPlateauAndZone[1] == 0 and oUnit[M28UnitInfo.reftAssignedWaterZoneByTeam] and oUnit[M28UnitInfo.reftAssignedWaterZoneByTeam][iTeam] == tPlateauAndZone[2] then')
    # Both locals originate in the base module. The copied function must remain
    # in the air overlay's lexical scope, where the live sortie wrapper is set.
    return ('    -- Generated preferred-zone correction; inherited function stays intact.\n'
            '    local standardGunships = ManageGunships\n'
            '    local NavUtils = M28Utilities.NavUtils\n' + body + '\n')


def engineer_counts_overlay(template):
    """Share the corrected inherited engineer limits with the mixed layout."""
    begin = 'function ConsiderDestroyingLowTechEngineers('
    after = '\nfunction RecordUnitAsCaptureTarget('
    if template.count(begin) != 1 or template.count(after) != 1:
        raise BuildError('M28Engineer population function boundaries changed')
    first = template.index(begin)
    last = template.index(after, first)
    body = template[first:last]
    if hashlib.sha256(body.encode()).hexdigest() != '9049319b1bbd9c68ed59cd62aac6860cc049e4f4834ead057303780fac8eac21':
        raise BuildError('M28Engineer inherited population function changed')
    signature, remainder = body.split('\n', 1)
    return ('-- Generated shared engineer population correction.\n'
            'local inheritedEngineerCleanup = ConsiderDestroyingLowTechEngineers\n' + signature + '\n'
            '    if not oJustBuilt.GetAIBrain or not oJustBuilt:GetAIBrain().NemesisAI then\n'
            '        return inheritedEngineerCleanup(oJustBuilt, iOptionalMaxNumberToKill, toOptionalEngineersToConsderKilling, bDontReturnNumberKilled)\n'
            '    end\n' + remainder + '\n')


def render(source=SOURCE, parts=PARTS):
    """Return the exact emitted files after checking the entire insertion contract."""
    files = regular_files(source)
    manifest = (ROOT / 'runtime-files.txt').read_text(encoding='utf-8').splitlines()
    require_files(files, {Path(p) for p in manifest}, 'Runtime inventory')
    expected = {HOOKS / f'M28{name}.lua' for name in MODULES}
    require_files({p for p in files if HOOKS in p.parents}, expected, 'Overlay set')
    required_parts = {Path(module) / (name + '.lua')
                      for module, names in SECTIONS.items() for name in names}
    require_files(regular_files(parts), required_parts, 'Part set')
    outputs = {}
    for hook in sorted(expected):
        target = AI / hook.name
        sections = SECTIONS.get(hook.stem, ())
        overlay = expand(source / hook, sections, parts)
        if hook.stem == 'M28Air':
            marker = '-- @NEMESIS GUNZONE'
            if overlay.count(marker) != 1:
                raise BuildError('M28Air needs exactly one scoped gunship marker')
            overlay = overlay.replace(marker, gunship_overlay((source / target).read_text()))
        if hook.stem == 'M28Engineer':
            marker = '-- @NEMESIS ENGINEER_COUNTS'
            if overlay.count(marker) != 1:
                raise BuildError('M28Engineer needs exactly one population marker')
            overlay = overlay.replace(marker, engineer_counts_overlay((source / target).read_text()))
        if not overlay.strip():
            raise BuildError(f'Empty policy in {hook}')
        outputs[hook] = overlay
        if hook.stem == 'M28Micro':
            outputs[target] = expand(source / target, sections, parts)
        else:
            template = (source / target).read_text(encoding='utf-8')
            if template.count(POLICY) != 1 or not template.rstrip().endswith(POLICY):
                raise BuildError(f'{target} needs exactly one final {POLICY} line')
            # Preserve the exact prefix. Some inherited modules end mid-line
            # and rely on their overlay's leading newline or opening comment.
            prefix = template.partition(POLICY)[0]
            if not (prefix.endswith('\n') or overlay.startswith(('\n', '--'))):
                raise BuildError(f'Unsafe join between {target} and {hook}')
            outputs[target] = prefix + overlay
    for path in files:
        if path.suffix == '.lua':
            text = outputs[path] if path in outputs else (source / path).read_text(encoding='utf-8')
            if '@NEMESIS' in text:
                raise BuildError(f'Unresolved marker in {path}')
    return outputs


def check_source(folder):
    """Validate the readable output, including all placements and unmodified files."""
    expected = render()
    files = regular_files(SOURCE)
    require_files(regular_files(folder), files, 'Readable mod')
    for path in sorted(files):
        content = (expected[path].encode() if path in expected else (SOURCE / path).read_bytes())
        if (folder / path).read_bytes() != content:
            raise BuildError(f'Generated file differs from source in {path}')


def compile_check(folder, vm):
    """The engine uses FA Lua, so parse without executing any game callbacks."""
    paths = sorted(folder.rglob('*.lua'))
    if not paths:
        raise BuildError(f'No Lua files in {folder}')
    for path in paths:
        chunk = path.read_bytes().removeprefix(b'\xef\xbb\xbf')
        result = subprocess.run([vm, '/dev/stdin'], input=b'if false then\n' + chunk + b'\nend\n',
                                capture_output=True, timeout=30)
        if result.returncode:
            detail = (result.stderr + result.stdout).decode(errors='replace')
            raise BuildError(f'FA Lua rejected {path} (line numbers offset by one)\n{detail}')
    print(f'Compiled {len(paths)} Lua files in {folder.parent.name}', flush=True)


def require_fresh(output):
    if output.exists() or output.is_symlink():
        raise BuildError(f'Refusing to replace existing output {output}')
    for folder in (SOURCE, PARTS):
        if output.resolve().is_relative_to(folder.resolve()):
            raise BuildError(f'Output inside authoring tree {folder}')


def write_runtime(runtime, archive):
    """One installed directory, with reproducible metadata and no build notes."""
    files = sorted(regular_files(runtime) - {Path('LEAN_COPY.txt')})
    with zipfile.ZipFile(archive, 'x') as package:
        for file in files:
            info = zipfile.ZipInfo('nemesis-ai/' + file.as_posix())
            info.external_attr = 0o100644 << 16
            package.writestr(info, (runtime / file).read_bytes(),
                             compress_type=zipfile.ZIP_DEFLATED, compresslevel=7)
    with zipfile.ZipFile(archive) as package:
        if len(package.namelist()) != len(files) or package.testzip() is not None:
            raise BuildError('Invalid runtime ZIP')
        for file in files:
            if package.read('nemesis-ai/' + file.as_posix()) != (runtime / file).read_bytes():
                raise BuildError(f'Archive failed read-back at {file}')


def assemble(output, vm=None, lean_tool=None, test=False, release=False):
    """Publish the directory only after every requested check succeeds."""
    require_fresh(output)
    if release and not (test and lean_tool):
        raise BuildError('Release requires tests and the lean tool')
    if test and not vm:
        raise BuildError('Testing requires the native VM')
    if vm and not shutil.which(str(vm)):
        raise BuildError(f'Cannot execute FA Lua interpreter {vm}')
    if lean_tool and not lean_tool.is_file():
        raise BuildError(f'Cannot find Remastered lean tool {lean_tool}')
    if release:
        subprocess.run([sys.executable, '-B', ROOT / 'test_build.py'], check=True)
    updated = render()
    output.parent.mkdir(parents=True, exist_ok=True)
    with tempfile.TemporaryDirectory(prefix='.assemble-', dir=output.parent) as tmp:
        stage = Path(tmp) / 'release'
        readable = stage / 'ai/nemesis-ai'
        shutil.copytree(SOURCE, readable)
        for name, text in updated.items():
            (readable / name).write_text(text, encoding='utf-8', newline='\n')
        check_source(readable)
        if vm:
            compile_check(readable, vm)
        if test:
            run_checks(readable)
        if lean_tool:
            runtime = stage / 'mods/nemesis-ai'
            for flags in ([], ['--check']):
                subprocess.run([sys.executable, '-B', lean_tool, *flags, readable, runtime],
                               check=True)
            require_files(regular_files(runtime), regular_files(readable) | {Path('LEAN_COPY.txt')},
                          'Runtime mod')
            if vm:
                compile_check(runtime, vm)
            if test:
                run_checks(runtime, lean=True)
            for empty in ('new_mods', 'old_mods'):
                if (stage / empty).is_dir():
                    (stage / empty).rmdir()
        if release:
            subprocess.run([sys.executable, '-B', ROOT / 'audit.py', readable, stage / 'index'],
                           check=True)
            write_runtime(runtime, stage / 'Nemesis-Runtime.zip')
        require_fresh(output)
        stage.rename(output)


def run_checks(folder, lean=False):
    flags = ['--lean'] if lean else []
    subprocess.run([sys.executable, '-B', ROOT / 'tests/run.py', folder, *flags], check=True)


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('output', type=Path, help='a new directory outside source and parts')
    parser.add_argument('--compile', action='store_true', help='parse all emitted Lua using VM')
    parser.add_argument('--lean', action='store_true', help='build a playable copy using O/tools/lean_mod.py')
    parser.add_argument('--test', action='store_true', help='compile and exercise all requested layouts')
    parser.add_argument('--release', action='store_true',
                        help='test the pipeline, build and test both layouts, index and package')
    args = parser.parse_args()
    if args.release:
        args.lean = args.test = True
    if not __debug__:
        parser.error('Use normal Python mode so all checks are active')
    if (args.compile or args.test) and not os.environ.get('VM'):
        parser.error('Set VM to the FA Lua interpreter')
    if (args.lean or args.test) and not os.environ.get('O'):
        parser.error('Set O to the FA Remastered root')
    vm = os.environ['VM'] if args.compile or args.test else None
    tool = Path(os.environ['O']) / 'tools/lean_mod.py' if args.lean else None
    try:
        assemble(args.output.absolute(), vm, tool, args.test, args.release)
    except (BuildError, OSError, subprocess.SubprocessError) as exc:
        parser.exit(1, f'Build failed. {exc}\n')
    print('Assembled', args.output)


if __name__ == '__main__':
    main()
