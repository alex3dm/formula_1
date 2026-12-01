import unittest
import os
from pathlib import Path
import shutil
import subprocess
import tempfile
import select
import time
from tests.support import require_module


class VerificationTests(unittest.TestCase):
    def test_resource_checks_honor_gdignore_without_hiding_game_errors(self):
        checker = require_module('tools.verify').resource_path_errors
        with tempfile.TemporaryDirectory() as directory:
            root = Path(directory)
            scripts = root/'scripts'
            scripts.mkdir()
            (scripts/'game.gd').write_text('const SCENE = "res://missing-game.tscn"\n')
            vendor = root/'android/build'
            vendor.mkdir(parents=True)
            (vendor/'.gdignore').write_text('\n')
            (vendor/'instrumented.tscn').write_text('[ext_resource path="res://vendor-fixture.gd"]\n')
            (vendor/'gradle-report.json').write_text('{"sdk":"/Users/vendor/Android/sdk"}')
            errors = checker(root)
            self.assertEqual(len(errors), 1, errors)
            self.assertIn('scripts/game.gd', errors[0])
            self.assertIn('missing-game.tscn', errors[0])
            (vendor/'.gdignore').unlink()
            errors = checker(root)
            self.assertTrue(any('instrumented.tscn' in e for e in errors))
            self.assertTrue(any('host-absolute path' in e for e in errors))

    def test_racing_save_has_one_writer_across_processes(self):
        godot=os.environ.get('GODOT') or shutil.which('godot')
        if not godot and Path('/Applications/Godot.app/Contents/MacOS/Godot').is_file():
            godot='/Applications/Godot.app/Contents/MacOS/Godot'
        if not godot:
            self.skipTest('Godot unavailable')
        root=Path(__file__).resolve().parents[1]
        with tempfile.TemporaryDirectory() as directory:
            save=Path(directory)/'save.json'
            command=[godot,'--headless','--path','godot','--script','res://tests/fixtures/race_lock_probe.gd','--',str(save)]
            first=subprocess.Popen([*command,'--hold'],cwd=root,stdout=subprocess.PIPE,stderr=subprocess.STDOUT)
            try:
                output=b''
                deadline=time.monotonic()+15
                while b'WRITER READY' not in output:
                    remaining=deadline-time.monotonic()
                    self.assertGreater(remaining,0,output.decode(errors='replace'))
                    self.assertTrue(select.select([first.stdout],[],[],remaining)[0],'writer startup timed out')
                    chunk=os.read(first.stdout.fileno(),4096)
                    self.assertTrue(chunk,output.decode(errors='replace'))
                    output+=chunk
                before=save.read_bytes()
                second=subprocess.run(command,cwd=root,capture_output=True,text=True,timeout=15)
                self.assertEqual(second.returncode,2,second.stdout+second.stderr)
                self.assertIn('WRITER BLOCKED',second.stdout)
                self.assertEqual(save.read_bytes(),before,'rejected process must not change the save')
            finally:
                first.terminate()
                first.communicate(timeout=10)
            reopened=subprocess.run(command,cwd=root,capture_output=True,text=True,timeout=15)
            self.assertEqual(reopened.returncode,0,reopened.stdout+reopened.stderr)
            self.assertIn('WRITER READY',reopened.stdout)
            self.assertEqual(save.read_bytes(),before,'process exit must release ownership without losing profiles')

    def test_required_racing_suites_cannot_be_omitted(self):
        verify=require_module('tools.verify')
        required=getattr(verify,'REQUIRED_GODOT_SUITES',())
        self.assertIn('race_flow',required)
        self.assertIn('track_loading',required,'selected circuit coverage must not silently disappear')
        self.assertIn('track_menu',required,'circuit menu coverage must not silently disappear')
        self.assertIn('track_app',required,'circuit app coverage must not silently disappear')
        self.assertIn('multitrack_routes',required,'physical second-circuit coverage must not silently disappear')
        for name in ('tv_input','tv_menu','tv_keyboard','tv_app','tv_rendering','touch_input','touch_state','touch_ui','touch_menu','touch_app'):
            self.assertIn(name,required,'TV coverage must not silently disappear')
        complete='\n'.join(f'SUITE {name}: PASSED (1 checks)' for name in required)
        complete+='\nGODOT TESTS: PASSED (12 checks)'
        self.assertEqual(verify.check_test_result('godot',0,complete,'',required_suites=required),[])
        for missing in required:
            text='\n'.join(f'SUITE {name}: PASSED (1 checks)' for name in required if name!=missing)
            text+='\nGODOT TESTS: PASSED (12 checks)'
            with self.subTest(missing=missing):
                self.assertTrue(verify.check_test_result('godot',0,text,'',required_suites=required))

    def _assert_smoke_requires_explicit_save_path(self, mode):
        godot=os.environ.get('GODOT') or shutil.which('godot')
        if not godot and Path('/Applications/Godot.app/Contents/MacOS/Godot').is_file():
            godot='/Applications/Godot.app/Contents/MacOS/Godot'
        if not godot:
            self.skipTest('Godot unavailable')
        root=Path(__file__).resolve().parents[1]
        for args in ([],['--save-path','relative-player-save.json']):
            with self.subTest(args=args):
                result=subprocess.run([godot,'--headless','--path','godot','--script','res://tools/smoke_time_attack.gd','--',*mode,*args],cwd=root,capture_output=True,text=True,timeout=15)
                self.assertNotEqual(result.returncode,0)
                self.assertIn('SMOKE: --save-path must be an absolute path',result.stdout+result.stderr)
                self.assertEqual(require_module('tools.verify').check_process(0,result.stdout,result.stderr),[],
                                 'intentional argument rejection must not hide cold-start script errors')

    def test_graphical_smoke_requires_explicit_save_path(self):
        self._assert_smoke_requires_explicit_save_path([])

    def test_tv_smoke_requires_isolated_save(self):
        self._assert_smoke_requires_explicit_save_path(['--tv-preview'])

    def test_touch_smoke_requires_isolated_save(self):
        self._assert_smoke_requires_explicit_save_path(['--touch-preview'])

    def test_smoke_track_argument_is_validated_without_writing_save(self):
        godot=os.environ.get('GODOT') or shutil.which('godot')
        if not godot and Path('/Applications/Godot.app/Contents/MacOS/Godot').is_file():
            godot='/Applications/Godot.app/Contents/MacOS/Godot'
        if not godot:
            self.skipTest('Godot unavailable')
        root=Path(__file__).resolve().parents[1]
        with tempfile.TemporaryDirectory() as directory:
            save=Path(directory)/'isolated'/'save.json'
            for args,want,code in (([],'sochi-2021',0),
                                   (['--track','monza-2026'],'monza-2026',0),
                                   (['--track','unknown-track'],'unknown-track',2)):
                with self.subTest(track=want):
                    result=subprocess.run([godot,'--headless','--fixed-fps','60',
                        '--quit-after','4','--path','godot','--script',
                        'res://tools/smoke_time_attack.gd','--','--save-path',str(save),*args],
                        cwd=root,capture_output=True,text=True,timeout=20)
                    self.assertEqual(result.returncode,code,result.stdout+result.stderr)
                    self.assertIn(('SMOKE TRACK: ' if code == 0 else 'SMOKE: unknown track: ')+want,
                                  result.stdout+result.stderr)
                    self.assertFalse(save.exists(),'opening circuit picker must not write a player save')
                    self.assertEqual(require_module('tools.verify').check_process(0,result.stdout,result.stderr),[])

    def test_touch_auto_capture_rejects_headless_or_reused_paths(self):
        godot = os.environ.get('GODOT') or shutil.which('godot')
        if not godot and Path('/Applications/Godot.app/Contents/MacOS/Godot').is_file():
            godot = '/Applications/Godot.app/Contents/MacOS/Godot'
        if not godot:
            self.skipTest('Godot unavailable')
        root = Path(__file__).resolve().parents[1]
        with tempfile.TemporaryDirectory() as directory:
            save = Path(directory) / 'save.json'
            command = [godot, '--headless', '--path', 'godot', '--script',
                       'res://tools/smoke_time_attack.gd', '--', '--touch-preview',
                       '--save-path', str(save), '--capture-dir', str(Path(directory) / 'images'),
                       '--auto-capture']
            result = subprocess.run(command, cwd=root, capture_output=True, text=True, timeout=15)
            self.assertNotEqual(result.returncode, 0)
            self.assertIn('requires a display', result.stdout + result.stderr)
            self.assertFalse(save.exists(), 'rejected capture must not create/open a save')
            self.assertEqual(require_module('tools.verify').check_process(0, result.stdout, result.stderr), [])
            for suffix in ('', '.bak', '.tmp', '.bak.tmp'):
                previous = Path(str(save) + suffix)
                previous.write_text('existing-isolated-save')
                result = subprocess.run(command, cwd=root, capture_output=True, text=True, timeout=15)
                self.assertNotEqual(result.returncode, 0)
                self.assertIn('requires a fresh isolated save', result.stdout + result.stderr)
                self.assertEqual(previous.read_text(), 'existing-isolated-save')
                self.assertEqual(require_module('tools.verify').check_process(0, result.stdout, result.stderr), [])
                previous.unlink()

    def test_touch_smoke_requires_valid_replay_report(self):
        godot = os.environ.get('GODOT') or shutil.which('godot')
        if not godot and Path('/Applications/Godot.app/Contents/MacOS/Godot').is_file():
            godot = '/Applications/Godot.app/Contents/MacOS/Godot'
        if not godot:
            self.skipTest('Godot unavailable')
        root = Path(__file__).resolve().parents[1]
        source = '''extends SceneTree
func _initialize() -> void:
\tvar smoke: Script = load("res://tools/smoke_time_attack.gd")
\tif not smoke.has_method("touch_capture_report"):
\t\tprint("TOUCH REPORT: missing pure replay contract")
\t\tquit(1)
\t\treturn
\tvar fixtures: Script = load("res://tests/fixtures/race_fixtures.gd")
\tvar raw := {"game":{"completed":true},"save":fixtures.document_with_history(),
\t\t"snapshots":[{"phase":"running","lap_number":2.0,"elapsed_lap_ms":1234.0}]}
\tvar captures: Array[String] = ["fixture-capture.png"]
\tvar empty_captures: Array[String] = []
\tvar good: Dictionary = smoke.touch_capture_report(captures,"unit-replay.json",raw)
\tif not good.ok:
\t\tquit(1)
\t\treturn
\tfor invalid in [{},{"game":{"completed":false},"save":raw.save,"snapshots":raw.snapshots},
\t\t{"game":{"completed":true},"save":{},"snapshots":[]},
\t\t{"game":{"completed":true},"save":raw.save,"snapshots":[{"lap_number":2.5,"elapsed_lap_ms":1}]}]:
\t\tif smoke.touch_capture_report(empty_captures,"",invalid).ok:
\t\t\tprint("TOUCH REPORT: invalid replay accepted")
\t\t\tquit(1)
\t\t\treturn
\tprint("TOUCH REPORT: "+JSON.stringify(good.report))
\tquit(0)
'''
        with tempfile.TemporaryDirectory() as directory:
            script = Path(directory) / 'touch-report.gd'
            script.write_text(source)
            result = subprocess.run([godot, '--headless', '--path', 'godot', '--script', str(script)],
                                    cwd=root, capture_output=True, text=True, timeout=15)
        self.assertEqual(result.returncode, 0, result.stdout + result.stderr)
        self.assertEqual(require_module('tools.verify').check_process(0, result.stdout, result.stderr), [])
        import json
        report = json.loads(next(line.removeprefix('TOUCH REPORT: ') for line in result.stdout.splitlines()
                                 if line.startswith('TOUCH REPORT: ')))
        self.assertTrue(report['desktop_touch_preview'])
        for key in ('android_runtime', 'native_ime', 'native_exports', 'universal_intel_runtime',
                    'windows_runtime', 'linux_runtime'):
            self.assertEqual(report[key], 'not_run')
        self.assertEqual(report['multitouch_source'], 'synthetic_indices')
        self.assertEqual(report['captures'], ['fixture-capture.png'])
        self.assertEqual(report['source_report'], 'unit-replay.json')
        self.assertTrue(report['finish_data_replayed'])

    def test_process_timeout_preserves_partial_diagnostics(self):
        run=getattr(require_module('tools.verify'),'run_logged_process',None)
        self.assertTrue(callable(run),'logged process runner is missing')
        with tempfile.TemporaryDirectory() as directory:
            log=Path(directory)/'partial.log'
            result=run([os.sys.executable,'-c','import time; print("CURRENT SUITE: fixture",flush=True); time.sleep(5)'],
                       cwd=directory,log=log,timeout=1.0)
            self.assertNotEqual(result.returncode,0)
            self.assertIn('CURRENT SUITE: fixture',log.read_text())
            self.assertIn('timeout',log.read_text().lower())

    def test_verifier_rejects_zero_checks_and_error_logs(self):
        validator=getattr(require_module('tools.verify'),'check_test_result',None)
        self.assertTrue(callable(validator),'test-result validator is missing')
        for text in ('GODOT TESTS: PASSED (0 checks)','no suites ran',
                     'GODOT TESTS: PASSED (12 checks)\nSCRIPT ERROR: fixture',
                     'GODOT TESTS: FAILED (1 failures / 12 checks)'):
            self.assertTrue(validator('godot',0,text,''),text)
        self.assertEqual(validator('godot',0,'GODOT TESTS: PASSED (12 checks)',''),[])
        self.assertEqual(validator('python',0,'','Ran 2 tests in 0.1s\n\nOK\n'),[])
        self.assertTrue(validator('python',0,'','Ran 0 tests in 0.1s\n\nOK\n'))
        self.assertEqual(validator('blender',0,'BLENDER TESTS: PASSED (3 tests)',''),[])
        self.assertTrue(validator('godot',0,'GODOT TESTS: PASSED (12 checks)','',required_suites=['integration']))

    def test_cli_all_cannot_succeed_when_engine_is_missing(self):
        root=Path(__file__).resolve().parents[1]
        env=dict(os.environ,BLENDER=str(root/'nonexistent-blender-fixture'),GODOT=str(root/'nonexistent-godot-fixture'))
        result=subprocess.run([os.sys.executable,'tools/verify.py','--all'],cwd=root,env=env,capture_output=True,text=True,timeout=10)
        self.assertNotEqual(result.returncode,0,'--all did nothing and falsely returned success')

    def test_zero_exit_with_script_error_is_failure(self):
        checker=require_module('tools.verify').check_process
        for stdout,stderr in (('SCRIPT ERROR: fixture',''),('','Parse Error: fixture'),
                              ('','ERROR: Failed loading resource: fixture'),('Import failed','')):
            with self.subTest(stdout=stdout,stderr=stderr):
                self.assertTrue(checker(0,stdout,stderr))

    def test_nonzero_exit_and_clean_success_are_distinguished(self):
        checker=require_module('tools.verify').check_process
        self.assertTrue(checker(1,'',''))
        self.assertEqual(checker(0,'GODOT TESTS: PASSED (12 checks)',''),[])

    def test_broken_suite_exits_failure_instead_of_hanging(self):
        godot=os.environ.get('GODOT') or shutil.which('godot')
        if not godot and Path('/Applications/Godot.app/Contents/MacOS/Godot').is_file():
            godot='/Applications/Godot.app/Contents/MacOS/Godot'
        if not godot:
            self.skipTest('Godot executable unavailable for runner integration characterization')
        root=Path(__file__).resolve().parents[1]
        preferred=Path(tempfile.gettempdir())/'opencode'
        with tempfile.TemporaryDirectory(prefix='sochi-bad-suite-',dir=preferred if preferred.is_dir() else None) as directory:
            project=Path(directory)
            (project/'tests').mkdir()
            for relative in ('project.godot','tests/run_all.gd','tests/test_helpers.gd','scripts/race_input.gd','scripts/race_platform.gd'):
                (project/relative).parent.mkdir(parents=True,exist_ok=True)
                shutil.copy2(root/'godot'/relative,project/relative)
            (project/'tests/test_import.gd').write_text('extends RefCounted\nfunc run(:\n')
            try:
                result=subprocess.run([godot,'--headless','--path',str(project),'--script','res://tests/run_all.gd','--','--suite','import'],
                                      capture_output=True,text=True,timeout=8)
            except subprocess.TimeoutExpired:
                self.fail('Broken suite hung instead of returning a nonzero test result')
            self.assertNotEqual(result.returncode,0)
            self.assertIn('GODOT TESTS: FAILED',result.stdout)
            self.assertNotIn('GODOT TESTS: PASSED',result.stdout)

    def test_empty_registered_godot_suite_is_not_counted_as_a_pass(self):
        godot=os.environ.get('GODOT') or shutil.which('godot')
        if not godot and Path('/Applications/Godot.app/Contents/MacOS/Godot').is_file():
            godot='/Applications/Godot.app/Contents/MacOS/Godot'
        if not godot:
            self.skipTest('Godot unavailable')
        root=Path(__file__).resolve().parents[1]
        with tempfile.TemporaryDirectory() as directory:
            project=Path(directory)
            (project/'tests').mkdir()
            for relative in ('project.godot','tests/run_all.gd','tests/test_helpers.gd','scripts/race_input.gd','scripts/race_platform.gd'):
                (project/relative).parent.mkdir(parents=True,exist_ok=True)
                shutil.copy2(root/'godot'/relative,project/relative)
            (project/'tests/test_import.gd').write_text('extends RefCounted\nfunc run(_tree, _t):\n\tpass\n')
            result=subprocess.run([godot,'--headless','--path',str(project),'--script','res://tests/run_all.gd','--','--suite','import'],
                                  capture_output=True,text=True,timeout=8)
            self.assertNotEqual(result.returncode,0,'known+loaded bookkeeping is not a real test')
            self.assertIn('zero checks',result.stdout)
