import json
import math
import os
from pathlib import Path
import tempfile
import unittest
from tests.support import require_module, synthetic_track


class TrackTests(unittest.TestCase):
    def setUp(self):
        self.model = require_module("tools.track.model")
        self.temp = tempfile.TemporaryDirectory(dir=os.environ.get("SOCHI_TMPDIR"))
        self.addCleanup(self.temp.cleanup)
        self.path = Path(self.temp.name) / "synthetic.json"

    def load(self, data=None):
        self.path.write_text(json.dumps(data if data is not None else synthetic_track()))
        return self.model.load_track(self.path)

    def test_valid_closed_fixture_and_open_pit(self):
        t = self.load()
        self.assertEqual(self.model.validate_track(t), [])
        self.assertEqual(t.official_length_m, 5848)
        self.assertEqual([turn.id for turn in t.turns], list(range(1, 19)))
        self.assertAlmostEqual(t.main.length_m, 5848)
        self.assertFalse(t.pit.closed)

    def test_rejects_open_main_and_missing_widths(self):
        for kind in ("open", "width"):
            data = synthetic_track()
            if kind == "open":
                data["main"]["closed"] = False
            else:
                del data["main"]["stations"][1]["left_width_m"]
            with self.subTest(kind), self.assertRaises(ValueError):
                self.load(data)

    def test_consecutive_duplicates_rejected_but_closed_endpoint_allowed(self):
        data = synthetic_track()
        data["main"]["stations"].insert(1, dict(data["main"]["stations"][0]))
        with self.assertRaises(ValueError):
            self.load(data)

    def test_closed_endpoint_profiles_must_match(self):
        data = synthetic_track()
        data["main"]["stations"][-1]["bank_deg"] = 10
        with self.assertRaises(ValueError):
            self.load(data)

    def test_wrong_direction_detected(self):
        data = synthetic_track()
        data["main"]["stations"].reverse()
        with self.assertRaises(ValueError):
            self.load(data)

    def test_current_short_layout_is_not_accepted_as_2021(self):
        data = synthetic_track()
        data["historical_epoch"] = "2024-01-01"
        with self.assertRaises(ValueError):
            self.load(data)

    def test_short_loop_with_false_2021_label_is_rejected(self):
        data = synthetic_track()
        for station in data["main"]["stations"]:
            station["position_enu"] = [v * 0.4 for v in station["position_enu"]]
        for turn in data["turns"]:
            turn["s_m"] *= 0.4
        with self.assertRaises(ValueError):
            self.load(data)

    def test_origin_outside_sochi_is_rejected_even_for_local_meter_positions(self):
        data = synthetic_track()
        data["origin_wgs84"] = [43.410, 39.968, 0]
        with self.assertRaises(ValueError):
            self.load(data)

    def test_estimated_height_requires_provenance(self):
        data = synthetic_track()
        data["main"]["stations"][1]["source_ids"] = []
        with self.assertRaises(ValueError):
            self.load(data)

    def test_nonfinite_and_out_of_region_positions_rejected(self):
        for position in ([math.nan, 1, 0], [200000, 1324, 0]):
            data = synthetic_track()
            data["main"]["stations"][1]["position_enu"] = position
            with self.subTest(position), self.assertRaises(ValueError):
                self.load(data)

    def test_sampling_has_no_duplicate_seam_and_preserves_open_ends(self):
        t = self.load()
        sections = self.model.sample_sections(t.main, 2)
        self.assertEqual(len(sections), 2924)
        self.assertNotEqual(sections[0].center, sections[-1].center)
        self.assertEqual(self.model.sample_sections(t.pit, 2)[-1].center, (10, 50, 0))
        left, right = self.model.edge_points(sections[0])
        self.assertAlmostEqual(math.dist(left, right), 14.0)
        with self.assertRaises(ValueError):
            self.model.sample_sections(t.main, 0)

    def test_banked_edge_heights_are_independent_of_width_center(self):
        data = synthetic_track()
        for station in data["main"]["stations"]:
            station["bank_deg"] = 30
        section = self.model.sample_sections(self.load(data).main, 2)[10]
        left, right = self.model.edge_points(section)
        self.assertAlmostEqual(left[2], 3.5)
        self.assertAlmostEqual(right[2], -3.5)
