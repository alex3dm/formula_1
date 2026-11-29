"""Real snapshot preparation and deliberately tiny topology-only fixtures."""
import copy
import json
from pathlib import Path
import shutil
import tempfile
import unittest
from unittest.mock import patch

from tests.support import require_module
from tools.track.geo import to_enu
from tools.track.model import load_track

ROOT = Path(__file__).resolve().parents[1]


class PrepareMonzaTests(unittest.TestCase):
    def setUp(self):
        self.module = require_module("tools.prepare_monza")
        self.raw = json.loads((ROOT / "tests/fixtures/monza_route_fragments.json").read_text())
        self.sequence = [{"way_id": 10, "reverse": False}, {"way_id": 20, "reverse": True}]
        self.origin = (9.28, 45.615, 0)

    def test_ordered_fragments_preserve_nodes(self):
        points = self.module.ordered_route(self.raw, self.sequence, self.origin, closed=True)
        self.assertEqual(len(points), 5)
        self.assertEqual(points[0], points[-1])
        self.assertEqual(points[0], (0, 0, 0))
        self.assertAlmostEqual(points[1][1], 111.14, delta=0.03)
        self.assertGreater(points[2][0], 77)
        self.assertLess(abs(points[3][1]), 0.01)
        opened = self.module.ordered_route(self.raw, self.sequence[:1], self.origin, closed=False)
        self.assertEqual(opened, points[:3])
        self.assertNotEqual(opened[0], opened[-1])

    def test_route_rejects_gap_or_stale_node(self):
        variants = []
        broken = copy.deepcopy(self.raw)
        broken["elements"][-1]["nodes"] = [4, 3, 1]
        variants.append(broken)
        future = copy.deepcopy(self.raw)
        future["elements"][0]["timestamp"] = "2026-12-01T00:00:00Z"
        variants.append(future)
        missing = copy.deepcopy(self.raw)
        missing["elements"] = missing["elements"][1:]
        variants.append(missing)
        swapped = copy.deepcopy(self.raw)
        swapped["elements"][1]["lon"], swapped["elements"][1]["lat"] = 45.616, 9.28
        variants.append(swapped)
        for raw in variants:
            with self.subTest(raw=raw), self.assertRaises(ValueError):
                self.module.ordered_route(raw, self.sequence, self.origin, closed=True)
        with self.assertRaises(ValueError):
            self.module.ordered_route(self.raw, self.sequence[:1], self.origin, closed=True)

    def test_prepare_monza_is_offline_and_deterministic(self):
        with tempfile.TemporaryDirectory() as directory:
            root = Path(directory)
            shutil.copytree(ROOT / "data/monza_2026", root / "data/monza_2026")
            shutil.copytree(ROOT / "data/raw/monza_2026", root / "data/raw/monza_2026")
            with patch("urllib.request.urlopen", side_effect=AssertionError("Preparation must be offline")):
                prepared = self.module.prepare(root)
                first = {name: (root / "data/monza_2026" / name).read_bytes()
                         for name in ("track.json", "landmarks.json")}
                self.module.prepare(root)
            self.assertEqual(first, {name: (root / "data/monza_2026" / name).read_bytes() for name in first})
            self.assertEqual((prepared["circuit_id"], prepared["official_length_m"],
                              len(prepared["turns"])), ("monza-2026", 5793, 11))
            track = load_track(root / "data/monza_2026/track.json")
            self.assertFalse(track.pit.closed)
            raw = json.loads((root / "data/raw/monza_2026/osm-main.json").read_text())
            origin = tuple(prepared["origin_wgs84"])
            original = [to_enu(n["lon"], n["lat"], 0, origin)[:2] for n in raw["elements"] if n["type"] == "node"]
            accepted = {tuple(s["position_enu"][:2]) for s in prepared["main"]["stations"]}
            self.assertTrue(set(original) <= accepted, "Do not drop or scale accepted OSM points")
            self.assertGreater(track.main.length_m, 5797)
            self.assertLess(track.main.length_m, 5810)

    def test_start_and_control_annotations_follow_accepted_fia_markers(self):
        directory = tempfile.TemporaryDirectory()
        self.addCleanup(directory.cleanup)
        root = Path(directory.name)
        shutil.copytree(ROOT / "data/monza_2026", root / "data/monza_2026")
        shutil.copytree(ROOT / "data/raw/monza_2026", root / "data/raw/monza_2026")
        prepared = self.module.prepare(root)
        config = json.loads((ROOT / "data/monza_2026/reconstruction.json").read_text())
        self.assertEqual(prepared["spawn"]["control_line_s_m"], 0)
        self.assertNotEqual(prepared["spawn"]["start_line_s_m"], 0)
        self.assertGreater(prepared["spawn"]["start_line_s_m"], 75)
        self.assertEqual(config["start_light_node_id"], 1828499259)
        self.assertIn("estimated", config["line_evidence"].lower())
        self.assertEqual(prepared["spawn"]["confidence"], "estimated")
