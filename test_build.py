"""Fast, engine-independent build and failure-path tests. Run with python3 -B test_build.py."""
from pathlib import Path
import shutil
import subprocess
import sys
import tempfile
import unittest
import zipfile
from unittest.mock import patch

import assemble as build


class LayoutTests(unittest.TestCase):
    def setUp(self):
        scratch = tempfile.TemporaryDirectory()
        self.addCleanup(scratch.cleanup)
        self.base = Path(scratch.name)
        self.source = self.base / 'source'
        self.parts = self.base / 'parts'
        shutil.copytree(build.SOURCE, self.source)
        shutil.copytree(build.PARTS, self.parts)

    def reject(self, fragment):
        with self.assertRaisesRegex(build.BuildError, fragment):
            build.render(self.source, self.parts)

    def test_missing_asset(self):
        (self.source / 'LICENSE').unlink()
        self.reject('LICENSE')

    def test_unexpected_file(self):
        (self.source / 'debug.log').write_text('private')
        self.reject('debug.log')

    def test_link_input(self):
        (self.parts / 'linked').symlink_to(self.source)
        self.reject('link')

    def test_duplicate_marker(self):
        path = self.source / build.AI / 'M28ACU.lua'
        path.write_text(path.read_text() + build.POLICY)
        self.reject('M28ACU.lua')

    def test_reordered_micro(self):
        path = self.source / build.HOOKS / 'M28Micro.lua'
        path.write_text(path.read_text().replace('PART DodgeBomb', 'PART AllIn'))
        self.reject('parts in order')

    def test_unresolved_marker(self):
        path = self.source / 'mod_info.lua'
        path.write_text(path.read_text() + '\n-- @NEMESIS typo\n')
        self.reject('Unresolved marker')

    def test_empty_body(self):
        (self.parts / 'M28Micro/AllIn.lua').write_text('\n')
        self.reject('non-empty')

    def test_orphan_part(self):
        (self.parts / 'ghost.lua').write_text('do end\n')
        self.reject('ghost.lua')

    def test_all_sections_propagate(self):
        for module, names in build.SECTIONS.items():
            for name in names:
                file = self.parts / module / (name + '.lua')
                file.write_text(file.read_text() + '-- probe ' + name + '\n')
        rendered = build.render(self.source, self.parts)
        for module, names in build.SECTIONS.items():
            for name in names:
                for folder in (build.HOOKS, build.AI):
                    self.assertEqual(rendered[folder / (module + '.lua')].count('-- probe ' + name), 1)


    def test_engineer_population_parent_drift(self):
        path = self.source / build.AI / 'M28Engineer.lua'
        path.write_text(path.read_text().replace('iT1AndT2EngineersInZone >= 60', 'iT1AndT2EngineersInZone > 60'))
        self.reject('inherited population function changed')

    def test_missing_population_marker(self):
        path = self.source / build.HOOKS / 'M28Engineer.lua'
        path.write_text(path.read_text().replace('-- @NEMESIS ENGINEER_COUNTS', ''))
        self.reject('exactly one population marker')

    def test_gunship_parent_drift(self):
        path = self.source / build.AI / 'M28Air.lua'
        path.write_text(path.read_text().replace('function ManageGunships(iTeam, iAirSubteam)',
                                                'function ManageGunships(iTeam, other)'))
        self.reject('gunship function boundaries changed')

    def test_gunship_body_drift(self):
        path = self.source / build.AI / 'M28Air.lua'
        path.write_text(path.read_text().replace('{iCurEnemyPlateauOrZero, iCurEnemyPlateauOrZero}',
                                                '{iCurEnemyPlateauOrZero, 99}'))
        self.reject('gunship function changed')

    def test_gunship_marker_required(self):
        path = self.source / build.HOOKS / 'M28Air.lua'
        path.write_text(path.read_text().replace('-- @NEMESIS GUNZONE', '-- removed'))
        self.reject('scoped gunship marker')

    def test_gunship_prefix_and_scope(self):
        rendered = build.render(self.source, self.parts)
        target = build.AI / 'M28Air.lua'
        original = (self.source / target).read_text().partition(build.POLICY)[0]
        self.assertTrue(rendered[target].startswith(original))
        overlay = rendered[build.HOOKS / 'M28Air.lua']
        self.assertEqual(overlay.count('ManageGunships = function(iTeam, iAirSubteam)'), 1)
        self.assertLess(overlay.index('local function DedicatedWing'), overlay.index('local standardGunships'))
        self.assertIn('local NavUtils = M28Utilities.NavUtils', overlay)
        self.assertIn("CommitIdleAirSortie(iTeam, iAirSubteam, 'gunship', tGunshipsNearFront)", overlay)


class PublicationTests(unittest.TestCase):
    def setUp(self):
        scratch = tempfile.TemporaryDirectory()
        self.addCleanup(scratch.cleanup)
        self.output = Path(scratch.name) / 'new'

    def test_refuse_existing_output(self):
        runtime = self.output / 'mods/nemesis-ai'
        runtime.mkdir(parents=True)
        marker = runtime / 'mod_info.lua'
        marker.write_text('retain me')
        with self.assertRaisesRegex(build.BuildError, 'existing'):
            build.assemble(self.output)
        self.assertEqual(marker.read_text(), 'retain me')
        self.assertFalse((self.output / 'ai').exists())

    def test_refuse_dangling_link(self):
        self.output.symlink_to(self.output.parent / 'missing')
        with self.assertRaisesRegex(build.BuildError, 'existing'):
            build.assemble(self.output)

    def test_refuse_inside_source(self):
        with self.assertRaisesRegex(build.BuildError, 'inside'):
            build.assemble(build.SOURCE / 'my-test-copy')

    def test_no_partial_build(self):
        with patch.object(build, 'compile_check', side_effect=build.BuildError('injected')):
            with self.assertRaisesRegex(build.BuildError, 'injected'):
                build.assemble(self.output, vm=sys.executable)
        self.assertEqual(list(self.output.parent.iterdir()), [])

    def test_no_partial_test_failure(self):
        with patch.object(build, 'compile_check'), patch.object(
                build, 'run_checks', side_effect=build.BuildError('suite failed')):
            with self.assertRaisesRegex(build.BuildError, 'suite failed'):
                build.assemble(self.output, vm=sys.executable, test=True)
        self.assertEqual(list(self.output.parent.iterdir()), [])

    def test_optimized_python_rejected(self):
        for script in ('assemble.py', 'tests/run.py'):
            result = subprocess.run([sys.executable, '-B', '-O', build.ROOT / script, self.output],
                                    capture_output=True, text=True)
            self.assertNotEqual(result.returncode, 0)
            self.assertIn('Python', result.stderr)
        self.assertFalse(self.output.exists())

    def test_repeatable_runtime_archive(self):
        runtime = self.output.parent / 'runtime'
        runtime.mkdir()
        (runtime / 'mod_info.lua').write_text('fixture')
        (runtime / 'LEAN_COPY.txt').write_text('excluded note')
        second = self.output.parent / 'repeat'
        build.write_runtime(runtime, self.output)
        build.write_runtime(runtime, second)
        self.assertEqual(self.output.read_bytes(), second.read_bytes())
        with zipfile.ZipFile(second) as archive:
            self.assertEqual(archive.namelist(), ['nemesis-ai/mod_info.lua'])
            self.assertEqual(archive.read(archive.namelist()[0]), b'fixture')

    def test_detect_drift_after_assembly(self):
        build.assemble(self.output)
        mod = self.output / 'ai/nemesis-ai'
        path = mod / build.AI / 'M28Micro.lua'
        path.write_text(path.read_text().replace('function DodgeBomb(', 'function Drifted('))
        with self.assertRaisesRegex(build.BuildError, 'M28Micro'):
            build.check_source(mod)


if __name__ == '__main__':
    unittest.main(verbosity=2)
