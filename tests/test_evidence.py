import hashlib
import json
from pathlib import Path
import unittest

ROOT=Path(__file__).resolve().parents[1]


class EvidenceTests(unittest.TestCase):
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
