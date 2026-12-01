import hashlib
import json
from pathlib import Path
import unittest
from tests.support import require_module

ROOT=Path(__file__).resolve().parents[1]


class EvidenceTests(unittest.TestCase):
    def test_monza_evidence_matches_delivered_assets(self):
        path=ROOT/'docs/references/monza-2026-route-evidence.json'
        self.assertTrue(path.is_file(),'actual Monza physical evidence is missing')
        evidence=json.loads(path.read_text())
        self.assertEqual(evidence['track_id'],'monza-2026')
        self.assertEqual(evidence['generator_owner'],'monza_2026')
        for relative,key in (('godot/assets/track/monza_2026/monza_2026.glb','glb_sha256'),
                             ('godot/assets/track/monza_2026/track_manifest.json','manifest_sha256'),
                             ('godot/assets/cars/mclaren_mp45.glb','car_sha256')):
            self.assertEqual(evidence[key],hashlib.sha256((ROOT/relative).read_bytes()).hexdigest())
        self.assertEqual(evidence['routes']['main']['visited_turns'],list(range(1,12)))
        for route in evidence['routes'].values():
            self.assertEqual(route['track_id'],'monza-2026')
            self.assertTrue(route['completed'])
            self.assertFalse(route['failures'])
            self.assertEqual(route['resets'],0)
            self.assertFalse(route['fell_through'])
        self.assertGreater(evidence['routes']['main']['distance_m'],5700)
        self.assertGreater(evidence['routes']['pit']['distance_m'],735)
        self.assertLess(evidence['routes']['pit']['distance_m'],750)

    def _route(self, track=None):
        result={'completed':True,'failures':[],'resets':0,'fell_through':False,
                'distance_m':5800,'visited_turns':list(range(1,12))}
        if track is not None:
            result['track_id']=track
        return result

    def _log(self, main_track=None, pit_track=None):
        return 'QA LAP: '+json.dumps(self._route(main_track))+'\nQA PIT: '+json.dumps(self._route(pit_track))+'\n'

    def test_benchmark_and_evidence_cannot_mix_tracks(self):
        module=require_module('tools.qa_evidence')
        with self.assertRaises(ValueError):
            module.extract(self._log('sochi-2021','monza-2026'))
        mixed=self._log('sochi-2021','sochi-2021')+self._log('monza-2026','monza-2026')
        selected=module.extract(mixed,track_id='monza-2026')
        self.assertEqual(selected['main']['track_id'],'monza-2026')
        self.assertEqual(selected['pit']['track_id'],'monza-2026')
        self.assertEqual(set(module.extract(self._log())),{'main','pit'})
        with self.assertRaises(ValueError):
            module.extract(self._log(),track_id='monza-2026')
        evidence=module.build(mixed,ROOT/'godot/assets/track/monza_2026/monza_2026.glb',
                              ROOT/'godot/assets/track/monza_2026/track_manifest.json')
        self.assertEqual(evidence['track_id'],'monza-2026')
        self.assertEqual(evidence['generator_owner'],'monza_2026')
        self.assertEqual(evidence['routes']['main']['track_id'],'monza-2026')

    def test_tracked_physical_route_evidence_matches_delivered_assets(self):
        evidence=json.loads((ROOT/'docs/references/qa-physical-routes.json').read_text())
        for relative,key in (('godot/assets/track/sochi_2021.glb','glb_sha256'),
                             ('godot/assets/track/track_manifest.json','manifest_sha256')):
            actual=hashlib.sha256((ROOT/relative).read_bytes()).hexdigest()
            self.assertEqual(evidence.get(key),actual,f'{key} is stale; regenerate QA evidence')
        main=evidence['routes']['main']
        pit=evidence['routes']['pit']
        self.assertTrue(main['completed'] and pit['completed'])
        self.assertEqual(main['visited_turns'],list(range(1,19)))
        self.assertEqual(main['resets'],0)
        self.assertFalse(main['fell_through'])
        self.assertGreater(main['distance_m'],5800)
        self.assertGreater(pit['distance_m'],1060)
        self.assertEqual(evidence.get('official_length_m'),5848.0)
