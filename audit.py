"""Map emitted lines to their owner and index the authoring files once."""
import argparse
from collections import Counter
import csv
from difflib import SequenceMatcher
from hashlib import sha256
from pathlib import Path
import re

from assemble import AI, HOOKS, MODULES, PARTS, POLICY, ROOT, SECTIONS, SOURCE, check_source, engineer_counts_overlay, gunship_overlay

FUNCTION = re.compile(r'(?:function\s+([.:\w]+)\s*\(|(\w+)\s*=\s*function\s*\()')
MEMBER = re.compile(r'\b(\w+)\.(Nemesis\w+)')
IMPORT = re.compile(r"""\bimport\s*\(\s*['"]([^'"]+)['"]\s*\)""")
CALL = re.compile(r'[.:](\w+)\s*\(')


def save(folder, name, fields, rows):
    with (folder / (name + '.csv')).open('w', encoding='utf-8', newline='') as handle:
        writer = csv.writer(handle)
        writer.writerow(fields)
        writer.writerows(rows)


def mapped_lines(folder, path):
    """One entry per emitted line. A mid-line splice reports both owners."""
    owners = []
    source = SOURCE / path

    def append(file, start, lines):
        name = file.relative_to(ROOT).as_posix()
        owners.extend((name, start + i) for i in range(lines))

    def expand(file):
        for line_no, line in enumerate(file.read_text().splitlines(), start=1):
            if line in ('-- @NEMESIS GUNZONE', '-- @NEMESIS ENGINEER_COUNTS'):
                # Equal lines retain their exact inherited location. The few
                # generated/replaced lines belong to this generation directive.
                parent = SOURCE / AI / file.name
                template = parent.read_text()
                if line == '-- @NEMESIS GUNZONE':
                    begin = template.index('function ManageGunships(iTeam, iAirSubteam)\n')
                    end = template.index('\nfunction UpdateScoutingShortlist(iTeam)\n', begin)
                    emit = gunship_overlay
                else:
                    begin = template.index('function ConsiderDestroyingLowTechEngineers(')
                    end = template.index('\nfunction RecordUnitAsCaptureTarget(', begin)
                    emit = engineer_counts_overlay
                original = template[begin:end].splitlines()
                generated = (emit(template) + '\n').splitlines()
                marker = (file.relative_to(ROOT).as_posix(), line_no)
                locations = [marker] * len(generated)
                parent_name = parent.relative_to(ROOT).as_posix()
                first = template[:begin].count('\n') + 1
                for block in SequenceMatcher(None, original, generated, autojunk=False).get_matching_blocks():
                    for offset in range(block.size):
                        locations[block.b + offset] = (parent_name, first + block.a + offset)
                owners.extend(locations)
            elif line.startswith('-- @NEMESIS PART '):
                part = PARTS / file.stem / (line.split()[-1] + '.lua')
                append(part, 1, len(part.read_text().splitlines()))
            else:
                append(file, line_no, 1)

    if path.parent == AI and path.stem[3:] in MODULES and path.stem != 'M28Micro':
        prefix = source.read_text().partition(POLICY)[0]
        append(source, 1, prefix.count('\n'))
        if not prefix.endswith('\n'):
            # Both ranges share a line where a legacy file ends without a newline.
            yield path, len(owners)+1, len(owners)+1, source.relative_to(ROOT).as_posix(), len(owners)+1
        expand(SOURCE / HOOKS / path.name)
    else:
        expand(source)
    actual = len((folder / path).read_text().splitlines())
    if len(owners) != actual:
        raise ValueError(f'Line map mismatch for {path}, expected {actual}, found {len(owners)}')
    start = 0
    for index, (name, line_no) in enumerate(owners):
        if index == 0 or owners[index-1] == (name, line_no-1):
            continue
        yield path, start+1, index, *owners[start]
        start = index
    if owners:
        yield path, start+1, len(owners), *owners[start]


def index(out):
    """Static navigation hints only. FA Lua allows indirect and dynamic lookups."""
    references, imports, functions = [], [], []
    calls = Counter()
    for base in (SOURCE, PARTS):
        for path in sorted(base.rglob('*.lua')):
            location = path.relative_to(ROOT).as_posix()
            context = 'module'
            for number, raw in enumerate(path.read_text().splitlines(), 1):
                line = raw.partition('--')[0]
                function = FUNCTION.search(line)
                if function:
                    context = function[1] or function[2]
                    functions.append((context, location, number))
                for match in MEMBER.finditer(line):
                    assignment = re.match(r'(?:\s*,\s*[\w.]+)*\s*=(?!=)', line[match.end():])
                    references.append((match[2], match[1], 'set' if assignment else 'read',
                                       location, number, context, line.strip()[:240]))
                for name in CALL.findall(line):
                    calls[location, name] += 1
                imports.extend((location, number, target) for target in IMPORT.findall(line))
    save(out, 'Policy references', ['Field', 'Object', 'Use', 'Source', 'Line',
                                    'Nearest function', 'Code'], sorted(references))
    save(out, 'Functions', ['Name', 'Source', 'Line'], sorted(functions))
    save(out, 'Calls', ['Source', 'Function', 'Static call sites'],
         [(p, name, n) for (p, name), n in sorted(calls.items())])
    save(out, 'Imports', ['Source', 'Line', 'Target'], imports)


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('readable', type=Path)
    parser.add_argument('output', type=Path)
    args = parser.parse_args()
    check_source(args.readable)
    inventory, ranges = [], []
    for path in sorted(args.readable.rglob('*')):
        if path.is_file():
            file = path.relative_to(args.readable)
            if file.suffix == '.lua':
                ranges.extend(mapped_lines(args.readable, file))
            inventory.append((file, path.stat().st_size, sha256(path.read_bytes()).hexdigest()))
    args.output.mkdir(parents=True)
    save(args.output, 'Module inventory', ['File', 'Bytes', 'SHA256'], inventory)
    save(args.output, 'Source map', ['Emitted Lua', 'First line', 'Last line',
                                     'Authoring file', 'First source line'], sorted(ranges))
    index(args.output)
    print(f'Mapped {len(ranges)} Lua ranges across {len(inventory)} shipped files')


if __name__ == '__main__':
    main()
