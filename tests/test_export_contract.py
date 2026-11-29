import json
from pathlib import Path
import tempfile
from types import SimpleNamespace
import unittest
from tests.support import require_module,synthetic_track
from tools.track.model import load_track


class ExportContractTests(unittest.TestCase):
    def setUp(self):
        self.contract=require_module('tools.export_contract')

    def test_enu_basis_and_one_metre_are_not_rotated_twice(self):
        for value,expected in (((1,0,0),(1,0,0)),((0,1,0),(0,0,-1)),((0,0,1),(0,1,0))):
            self.assertEqual(tuple(self.contract.enu_to_godot(value)),expected)

    def test_monza_manifest_retains_its_own_identity(self):
        with tempfile.TemporaryDirectory() as directory:
            path = Path(directory) / "monza.json"
            path.write_text(json.dumps(synthetic_track("monza-2026")))
            track = load_track(path)
        manifest = self.contract.build_manifest(track, [], {"sources":[]})
        self.assertEqual(manifest["generator_owner"], "monza_2026")
        self.assertEqual(manifest["circuit_id"], "monza-2026")
        self.assertEqual(manifest["official_length_m"], 5793)
        self.assertEqual([t["id"] for t in manifest["turns"]], list(range(1, 12)))

    def test_manifest_uses_accepted_track_and_landmark_data(self):
        with tempfile.TemporaryDirectory() as directory:
            p=Path(directory)/'track.json'
            p.write_text(json.dumps(synthetic_track()))
            track=load_track(p)
        landmark=SimpleNamespace(id='fixture',position_enu=(12,23,0),
            footprint_enu=[(10,20,0),(14,20,0),(14,26,0),(10,26,0)],height_m=8)
        catalog={'sources':[{'id':'fixture','sha256':'f'*64,'review_status':'approved'}]}
        manifest=self.contract.build_manifest(track,[landmark],catalog)
        self.assertEqual(manifest['units'],'m')
        self.assertEqual(manifest['official_length_m'],5848)
        self.assertAlmostEqual(manifest['measured_length_m'],5848,places=6)
        self.assertEqual(manifest['landmarks'][0],{'id':'fixture','position':[12,0,-23],'extents':[4,8,6]})
        self.assertEqual(manifest['source_hashes'],{'fixture':'f'*64})
        self.assertEqual([t['id'] for t in manifest['turns']],list(range(1,19)))
        route=manifest['route_samples']
        self.assertGreater(len(route),100)
        self.assertNotEqual(route[0]['position'],route[-1]['position'])
        self.assertGreater(len(manifest['pit_samples']),1)
        self.assertEqual(manifest['spawn_position'],list(self.contract.enu_to_godot(track.spawn['position_enu'])))
