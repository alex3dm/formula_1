from copy import deepcopy
from pathlib import Path
import contextlib
import io
import json
import hashlib
import os
import shutil
import subprocess
import sys
import tempfile
import unittest
from unittest.mock import patch
from tests.support import require_module


class BenchmarkTests(unittest.TestCase):
    def test_frame_statistics_use_median_and_nearest_rank_p95(self):
        summarize=getattr(require_module('tools.benchmark'),'frame_statistics',None)
        self.assertTrue(callable(summarize),'frame statistics implementation is missing')
        stats=summarize([10000,20000,30000,40000,50000])
        self.assertEqual(stats['median_ms'],30.0)
        self.assertEqual(stats['p95_ms'],50.0)
        self.assertAlmostEqual(stats['median_fps'],1000/30)
        for bad in ([],[0],[float('nan')],[-1]):
            with self.subTest(values=bad),self.assertRaises(ValueError):
                summarize(bad)

    def test_long_stall_is_visible_even_when_median_and_p95_look_fast(self):
        summarize=getattr(require_module('tools.benchmark'),'frame_statistics',None)
        self.assertTrue(callable(summarize))
        stats=summarize([10000]*100+[1000000])
        self.assertEqual(stats['median_ms'],10.0)
        self.assertEqual(stats['p95_ms'],10.0)
        self.assertAlmostEqual(stats.get('mean_fps',0.0),50.5)
        self.assertEqual(stats.get('max_ms'),1000.0)
        self.assertEqual(stats.get('stalls_over_100ms'),1)
        self.assertEqual(stats.get('stall_time_seconds'),1.0)

    def test_report_cannot_call_short_headless_or_failed_drive_a_full_benchmark(self):
        validate=getattr(require_module('tools.benchmark'),'report_errors',None)
        self.assertTrue(callable(validate),'benchmark report validator is missing')
        # A deliberately synthetic report tests validation, not GPU performance.
        report={'generator_owner':'sochi_2021','completed':True,'warmup_seconds':60.0,'measurement_seconds':600.0,
                'internal_resolution':[1920,1080],'display_server':'macOS','renderer':'mobile',
                'failures':[],'resets':0,'fell_through':False,'completed_laps':2,'distance_m':13000,
                'peak_process_memory_bytes':300000000,'time_scale':1.0,
                'vsync_mode':1,'max_fps':0,'physics_ticks_per_second':60,
                'final_window_state':{'can_draw':True,'focused':True},
                'camera_segments':[{'mode':i,'seconds':200.0,'frame_times_us':[100000000,100000000]} for i in range(3)]}
        self.assertEqual(validate(report),[])
        for key,value in [('completed',False),('warmup_seconds',59.0),('measurement_seconds',5.0),
                          ('internal_resolution',[1280,720]),('display_server','headless'),('renderer','gl_compatibility'),
                          ('resets',1),('fell_through',True),('failures',['stuck']),('completed_laps',0),('distance_m',0),
                          ('peak_process_memory_bytes',None),('time_scale',2.0),
                          ('vsync_mode',0),('max_fps',60),('physics_ticks_per_second',30),
                          ('final_window_state',{'can_draw':False,'focused':True}),
                          ('final_window_state',{})]:
            bad=deepcopy(report);bad[key]=value
            with self.subTest(key=key):
                self.assertTrue(validate(bad))
        for segments in ([],report['camera_segments'][:2],
                         [{'mode':i,'seconds':200,'frame_times_us':[]} for i in range(3)]):
            bad=deepcopy(report);bad['camera_segments']=segments
            self.assertTrue(validate(bad))
        bad=deepcopy(report)
        bad['camera_segments'][1]['frame_times_us']=[16000,17000]
        self.assertTrue(validate(bad),'declared camera duration must match actual captured intervals')

    def test_real_render_entry_point_exists(self):
        self.assertTrue((Path(__file__).resolve().parents[1]/'godot/tools/benchmark_route.gd').is_file(),
                        'real-render benchmark tool is missing')

    def test_timeout_retains_engine_output_instead_of_losing_diagnostics(self):
        run=getattr(require_module('tools.benchmark'),'run_engine',None)
        self.assertTrue(callable(run),'timeout-safe engine runner is missing')
        with tempfile.TemporaryDirectory() as directory:
            log=Path(directory)/'engine.log'
            result=run([sys.executable,'-c','import time; print("ENGINE STARTED",flush=True); time.sleep(5)'],
                       cwd=directory,log=log,timeout=1.0)
            self.assertNotEqual(result.returncode,0)
            self.assertIn('ENGINE STARTED',log.read_text())
            self.assertIn('timeout',log.read_text().lower())

    def test_headless_launch_cannot_generate_a_gpu_report(self):
        godot=os.environ.get('GODOT') or shutil.which('godot')
        if not godot and Path('/Applications/Godot.app/Contents/MacOS/Godot').is_file():
            godot='/Applications/Godot.app/Contents/MacOS/Godot'
        if not godot:
            self.skipTest('Godot unavailable')
        root=Path(__file__).resolve().parents[1]
        with tempfile.TemporaryDirectory() as directory:
            report=Path(directory)/'must-not-exist.json'
            result=subprocess.run([godot,'--headless','--path',str(root/'godot'),'--script','res://tools/benchmark_route.gd',
                                   '--','--seconds','600','--report',str(report)],capture_output=True,text=True,timeout=8)
            self.assertNotEqual(result.returncode,0)
            self.assertIn('requires real rendering',result.stdout+result.stderr)
            self.assertNotIn('Parse Error',result.stdout+result.stderr)
            self.assertFalse(report.exists())

    def _protocol_report(self):
        return {'generator_owner':'sochi_2021','completed':True,'warmup_seconds':60.0,'measurement_seconds':600.0,
                'internal_resolution':[1920,1080],'display_server':'macOS','renderer':'mobile',
                'failures':[],'resets':0,'fell_through':False,'completed_laps':2,'distance_m':13000,
                'peak_process_memory_bytes':300000000,'time_scale':1.0,
                'vsync_mode':1,'max_fps':0,'physics_ticks_per_second':60,
                'final_window_state':{'can_draw':True,'focused':True},
                'camera_segments':[{'mode':i,'seconds':200.0,'frame_times_us':[100000000,100000000]} for i in range(3)]}

    def test_benchmark_and_evidence_cannot_mix_tracks(self):
        validate=require_module('tools.benchmark').report_errors
        mixed=self._protocol_report()
        mixed['track_id']='monza-2026'
        self.assertTrue(validate(mixed),'Sochi owner/report must not accept explicit Monza identity')
        monza=deepcopy(mixed)
        monza['generator_owner']='monza_2026'
        self.assertEqual(validate(monza,expected_track_id='monza-2026'),[])
        self.assertTrue(validate(mixed,expected_track_id='monza-2026'),'Monza cannot use Sochi ownership')
        self.assertTrue(validate(monza),'default Sochi cannot accept a Monza report')
        legacy=self._protocol_report()
        self.assertEqual(validate(legacy),[])
        self.assertTrue(validate(legacy,expected_track_id='monza-2026'),'unidentified legacy data is only Sochi')
        short=deepcopy(monza)
        short['measurement_seconds']=1
        self.assertTrue(validate(short,expected_track_id='monza-2026'))

    def test_selected_benchmark_hashes_current_car_and_short_run_is_not_full(self):
        module=require_module('tools.benchmark')
        root=Path(__file__).resolve().parents[1]
        with tempfile.TemporaryDirectory() as directory:
            output=Path(directory)/'short.json'
            commands=[]
            def external_engine(command, **kwargs):
                commands.append(command)
                report=self._protocol_report()
                report.update(track_id='monza-2026',generator_owner='monza_2026',
                              warmup_seconds=0.0,measurement_seconds=1.0)
                report['camera_segments']=[{'mode':i,'seconds':0.34,'frame_times_us':[170000,170000]} for i in range(3)]
                output.write_text(json.dumps(report))
                return subprocess.CompletedProcess(command,0,'short synthetic tool fixture','')
            with patch.object(module,'run_engine',side_effect=external_engine), contextlib.redirect_stdout(io.StringIO()):
                try:
                    code=module.main(['--track','monza-2026','--seconds','1','--warmup','0','--report',str(output)])
                except SystemExit as exc:
                    self.fail('selected-circuit benchmark CLI must accept --track: '+str(exc))
            self.assertEqual(code,1,'short run is never a full-protocol pass')
            report=json.loads(output.read_text())
            self.assertFalse(report['full_protocol_passed'])
            self.assertEqual(report['track_id'],'monza-2026')
            self.assertEqual(commands[0][commands[0].index('--track')+1],'monza-2026')
            for relative in ('godot/assets/track/monza_2026/monza_2026.glb',
                             'godot/assets/track/monza_2026/track_manifest.json',
                             'godot/assets/cars/mclaren_mp45.glb'):
                self.assertEqual(report['asset_sha256'][relative],
                                 hashlib.sha256((root/relative).read_bytes()).hexdigest())
            self.assertNotIn('godot/assets/track/sochi_2021.glb',report['asset_sha256'])

    def test_monza_benchmark_cannot_overwrite_sochi_report(self):
        module=require_module('tools.benchmark')
        with tempfile.TemporaryDirectory() as directory:
            output=Path(directory)/'owned-sochi.json'
            original=json.dumps(self._protocol_report())
            output.write_text(original)
            with contextlib.redirect_stderr(io.StringIO()), self.assertRaises(SystemExit):
                module.main(['--track','monza-2026','--report',str(output)])
            self.assertEqual(output.read_text(),original)

    def test_render_tools_validate_selected_track_before_output(self):
        godot=os.environ.get('GODOT') or shutil.which('godot')
        if not godot and Path('/Applications/Godot.app/Contents/MacOS/Godot').is_file():
            godot='/Applications/Godot.app/Contents/MacOS/Godot'
        if not godot:
            self.skipTest('Godot unavailable')
        root=Path(__file__).resolve().parents[1]
        with tempfile.TemporaryDirectory() as directory:
            output=Path(directory)/'unused-output'
            cases=(('benchmark_route.gd',['--track','unknown','--report',str(output)],'unknown track'),
                   ('capture_views.gd',['--track','unknown','--output-dir',str(output)],'Unknown track'),
                   ('capture_views.gd',['--track','monza-2026','--output-dir',str(output)],'real renderer'))
            for tool,args,diagnostic in cases:
                with self.subTest(tool=tool,args=args):
                    result=subprocess.run([godot,'--headless','--path','godot','--script','res://tools/'+tool,'--',*args],
                                          cwd=root,capture_output=True,text=True,timeout=10)
                    self.assertNotEqual(result.returncode,0)
                    self.assertIn(diagnostic,result.stdout+result.stderr)
                    self.assertNotIn('Parse Error',result.stdout+result.stderr)
                    self.assertFalse(output.exists())
