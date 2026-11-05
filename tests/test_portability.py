import json
import os
from pathlib import Path
import shutil
import subprocess
import tempfile
import unittest
from tests.support import require_module

ROOT=Path(__file__).resolve().parents[1]


class PortabilityTests(unittest.TestCase):
    def test_resource_paths_match_exact_filename_case(self):
        audit=getattr(require_module('tools.verify'),'resource_path_errors',None)
        self.assertTrue(callable(audit),'resource path auditor is missing')
        with tempfile.TemporaryDirectory() as directory:
            root=Path(directory)
            (root/'scenes').mkdir()
            (root/'scenes/Track.tscn').write_text('[gd_scene format=3]\n')
            (root/'project.godot').write_text('run/main_scene="res://scenes/track.tscn"\n')
            self.assertTrue(audit(root),'wrong case must fail even on macOS')
            (root/'project.godot').write_text('run/main_scene="res://scenes/Track.tscn"\n')
            self.assertEqual(audit(root),[])
            (root/'project.godot').write_text('run/main_scene="res://../outside.tscn"\n')
            self.assertTrue(audit(root),'resource paths cannot escape the game root')
            (root/'scenes/Track with spaces.tscn').write_text('[gd_scene format=3]\n')
            (root/'project.godot').write_text('run/main_scene="res://scenes/Track with spaces.tscn"\n')
            self.assertEqual(audit(root),[])
            (root/'project.godot').write_text('run/main_scene="res://scenes/Track with Spaces.tscn"\n')
            self.assertTrue(audit(root),'case after a space must not be silently ignored')

    def test_delivered_game_has_no_absolute_or_broken_resource_paths(self):
        audit=getattr(require_module('tools.verify'),'resource_path_errors',None)
        self.assertTrue(callable(audit),'resource path auditor is missing')
        self.assertEqual(audit(ROOT/'godot'),[])
        manifest=json.loads((ROOT/'godot/assets/track/track_manifest.json').read_text())
        self.assertNotIn('/Users/',json.dumps(manifest))

    def test_clean_checkout_without_godot_cache_has_no_generated_resource_errors(self):
        audit=getattr(require_module('tools.verify'),'resource_path_errors',None)
        self.assertTrue(callable(audit),'resource path auditor is missing')
        with tempfile.TemporaryDirectory(prefix='sochi-clean-') as directory:
            project=Path(directory)/'godot'
            shutil.copytree(ROOT/'godot',project,ignore=shutil.ignore_patterns('.godot','.backups'))
            self.assertEqual(audit(project),[],
                'audit must not require ignored generated .godot/imported paths')

    def test_project_runs_from_cyrillic_path_with_spaces(self):
        godot=os.environ.get('GODOT') or shutil.which('godot')
        if not godot and Path('/Applications/Godot.app/Contents/MacOS/Godot').is_file():
            godot='/Applications/Godot.app/Contents/MacOS/Godot'
        if not godot:
            self.skipTest('Godot unavailable; platform import/run was not verified')
        preferred=Path(tempfile.gettempdir())/'opencode'
        with tempfile.TemporaryDirectory(prefix='sochi-portability-',dir=preferred if preferred.is_dir() else None) as directory:
            project=Path(directory)/'Тест трассы с пробелами'
            shutil.copytree(ROOT/'godot',project,ignore=shutil.ignore_patterns('.godot','.backups'))
            commands=[['--headless','--path',str(project),'--import'],
                      ['--headless','--fixed-fps','60','--path',str(project),'--script','res://tests/run_all.gd','--','--suite','import'],
                      ['--headless','--fixed-fps','60','--path',str(project),'--quit-after','120']]
            for arguments in commands:
                result=subprocess.run([godot,*arguments],capture_output=True,text=True,timeout=120)
                errors=require_module('tools.verify').check_process(result.returncode,result.stdout,result.stderr)
                self.assertEqual(errors,[],result.stdout+'\n'+result.stderr)
                if '--script' in arguments:
                    self.assertIn('GODOT TESTS: PASSED',result.stdout)
