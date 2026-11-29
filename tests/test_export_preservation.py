import hashlib
import os
from pathlib import Path
import shutil
import subprocess
import tempfile
import unittest

ROOT=Path(__file__).resolve().parents[1]


def executable(env, name, mac):
    value=os.environ.get(env) or shutil.which(name)
    if not value and Path(mac).is_file():
        value=mac
    return value


class ExportPreservationTests(unittest.TestCase):
    def test_monza_export_preserves_sochi_and_game_assembly(self):
        blender=executable('BLENDER','blender','/Applications/Blender.app/Contents/MacOS/Blender')
        godot=executable('GODOT','godot','/Applications/Godot.app/Contents/MacOS/Godot')
        if not blender or not godot:
            self.skipTest('Blender/Godot unavailable; Monza export preservation was not verified')
        with tempfile.TemporaryDirectory(prefix='monza-preserve-') as directory:
            project=Path(directory)/'godot'
            shutil.copytree(ROOT/'godot',project,ignore=shutil.ignore_patterns('.godot','.backups'))
            protected=[p for group in ('scenes','scripts') for p in (project/group).rglob('*') if p.is_file()]
            protected.extend(project/'assets/track'/name for name in ('sochi_2021.glb','track_manifest.json'))
            before={str(p.relative_to(project)):hashlib.sha256(p.read_bytes()).hexdigest() for p in protected}
            exported=subprocess.run(
                [blender,'--background','blender/monza_2026.blend','--python-exit-code','1',
                 '--python','tools/blender/export_track.py','--','--track','data/monza_2026/track.json',
                 '--landmarks','data/monza_2026/landmarks.json','--sources','data/monza_2026/sources.json',
                 '--output-dir',str(project/'assets/track/monza_2026')],
                cwd=ROOT,capture_output=True,text=True,timeout=240)
            self.assertEqual(exported.returncode,0,exported.stdout+exported.stderr)
            self.assertTrue((project/'assets/track/monza_2026/monza_2026.glb').is_file())
            imported=subprocess.run([godot,'--headless','--path',str(project),'--import'],
                                    cwd=ROOT,capture_output=True,text=True,timeout=180)
            self.assertEqual(imported.returncode,0,imported.stdout+imported.stderr)
            after={str(p.relative_to(project)):hashlib.sha256(p.read_bytes()).hexdigest() for p in protected}
            self.assertEqual(before,after,'Monza export/import must leave Sochi and shared gameplay untouched')

    def test_real_export_and_reimport_leave_game_assembly_unchanged(self):
        blender=executable('BLENDER','blender','/Applications/Blender.app/Contents/MacOS/Blender')
        godot=executable('GODOT','godot','/Applications/Godot.app/Contents/MacOS/Godot')
        if not blender or not godot:
            self.skipTest('Blender/Godot unavailable; real export/import preservation was not verified')
        with tempfile.TemporaryDirectory(prefix='sochi-preserve-') as directory:
            project=Path(directory)/'godot'
            shutil.copytree(ROOT/'godot',project,ignore=shutil.ignore_patterns('.godot','.backups'))
            owned={str(p.relative_to(project)):hashlib.sha256(p.read_bytes()).hexdigest()
                   for group in ('scenes','scripts') for p in (project/group).iterdir() if p.is_file()}
            export=subprocess.run(
                [blender,'--background','blender/sochi_2021.blend','--python-exit-code','1',
                 '--python','tools/blender/export_track.py','--','--track','data/sochi_2021.json',
                 '--landmarks','data/landmarks_2021.json','--sources','data/sources.json',
                 '--output-dir',str(project/'assets/track')],
                cwd=ROOT,capture_output=True,text=True,timeout=240)
            self.assertEqual(export.returncode,0,export.stdout+export.stderr)
            self.assertIn('exported',export.stdout)
            imported=subprocess.run([godot,'--headless','--path',str(project),'--import'],
                                    cwd=ROOT,capture_output=True,text=True,timeout=180)
            self.assertEqual(imported.returncode,0,imported.stdout+imported.stderr)
            after={str(p.relative_to(project)):hashlib.sha256(p.read_bytes()).hexdigest()
                   for group in ('scenes','scripts') for p in (project/group).iterdir() if p.is_file()}
            self.assertEqual(owned,after,'real export/import must not alter wrapper, controller or cameras')
            self.assertTrue((project/'assets/track/sochi_2021.glb').is_file())
            self.assertTrue((project/'assets/track/track_manifest.json').is_file())
