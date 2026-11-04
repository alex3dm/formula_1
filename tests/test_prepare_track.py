"""The preparation step must retain OSM measurements, not fit an official length."""
import unittest
from tests.support import require_module


class PreparationTests(unittest.TestCase):
    def setUp(self):
        self.prepare = require_module("tools.prepare_track")

    def test_rotate_closed_path_inserts_start_without_scaling(self):
        positions = [(0, 0, 0), (0, 10, 0), (10, 10, 0), (10, 0, 0), (0, 0, 0)]
        rotated, offset = self.prepare.rotate_closed(positions, 1, 0.5)
        self.assertEqual(rotated, [(5, 10, 0), (10, 10, 0), (10, 0, 0), (0, 0, 0), (0, 10, 0), (5, 10, 0)])
        self.assertEqual(offset, 15)
        with self.assertRaises(ValueError):
            self.prepare.rotate_closed(positions[:-1], 1, 0.5)

    def test_missing_or_post_epoch_node_is_not_accepted(self):
        raw = {"historical_epoch": "2021-09-26T00:00:00Z", "elements": [
            {"type": "node", "id": 1, "timestamp": "2024-01-01T00:00:00Z", "lon": 39.96, "lat": 43.41},
            {"type": "way", "id": 12, "nodes": [1, 2, 1], "timestamp": "2020-01-01T00:00:00Z"}]}
        with self.assertRaises(ValueError):
            self.prepare.way_positions(raw, (39.968, 43.410, 0))

    def test_swapped_geographic_coordinates_do_not_become_sochi(self):
        raw = {"historical_epoch": "2021-09-26T00:00:00Z", "elements": [
            {"type": "node", "id": 1, "timestamp": "2020-01-01T00:00:00Z", "lon": 43.410, "lat": 39.968},
            {"type": "way", "id": 12, "nodes": [1], "timestamp": "2020-01-01T00:00:00Z"}]}
        with self.assertRaises(ValueError):
            self.prepare.way_positions(raw, (39.968, 43.410, 0))

    def test_race_start_is_distinct_from_control_line_and_does_not_rotate_route(self):
        points=[(0,0,0),(0,100,0)]
        spawn=self.prepare.annotate_spawn(points,start_line_s_m=40,control_line_s_m=0)
        self.assertEqual(spawn['position_enu'],[0,40,0])
        self.assertEqual(spawn['forward_enu'],[0,1,0])
        self.assertEqual(spawn['start_line_s_m'],40)
        self.assertEqual(spawn['control_line_s_m'],0)
        self.assertEqual(points,[(0,0,0),(0,100,0)])

    def test_start_and_control_annotations_reject_invalid_distances(self):
        for start,control in ((-1,0),(101,0),(float('nan'),0),(40,-1),(40,200)):
            with self.subTest(start=start,control=control),self.assertRaises(ValueError):
                self.prepare.annotate_spawn([(0,0,0),(0,100,0)],start_line_s_m=start,control_line_s_m=control)
