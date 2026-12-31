"""Verify generated content, then check literal imports against both local mod trees."""
import os
from pathlib import Path
import re
import subprocess
import sys

sys.path.insert(0, str(Path(__file__).resolve().parents[1]))
from assemble import check_source

root = Path(sys.argv[1]).resolve()
game = Path(os.environ['O'])
if '--lean' in sys.argv:
    readable = root.parents[1] / 'ai/nemesis-ai'
    check_source(readable)
    subprocess.run([sys.executable, '-B', game / 'tools/lean_mod.py', '--check', readable, root],
                   check=True)
else:
    check_source(root)

trees = {'nemesis-ai': root, 'm28-variant': game / 'mods/m28-variant'}
literal = re.compile(r"""\bimport\s*\(\s*['"]/mods/(nemesis-ai|m28-variant)/([^'"]+)['"]\s*\)""",
                     re.IGNORECASE)
imports = set()
for file in sorted(root.rglob('*.lua')):
    for match in literal.finditer(file.read_text(encoding='utf-8')):
        mod, path = match.groups()
        if mod not in trees or '..' in Path(path).parts or Path(path).is_absolute() or not (trees[mod]/path).is_file():
            sys.exit(f'Unresolved literal import in {file.relative_to(root)} at {match.group()}')
        imports.add((mod, path))
print('Generated content verified,', len(imports), 'distinct local imports resolved')
