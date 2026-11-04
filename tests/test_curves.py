import math
import unittest
from tests.support import require_module


class CurveTests(unittest.TestCase):
    def test_interpolation_preserves_survey_nodes_and_stays_within_half_meter(self):
        curves = require_module("tools.track.curves")
        points = [(0, 0, 0), (0, 20, 0), (20, 20, 0), (20, 0, 0), (0, 0, 0)]
        refined, original_indices = curves.refine_centerline(points, closed=True, spacing_m=0.25, envelope_m=0.5)
        self.assertEqual([refined[i] for i in original_indices], points)
        self.assertEqual(refined[0], refined[-1])
        max_error = 0
        for a, b in zip(original_indices, original_indices[1:]):
            p, q = refined[a], refined[b]
            for v in refined[a:b + 1]:
                # Rectangle sides are axis-aligned: independent line-distance calculation.
                error = abs(v[0] - p[0]) if p[0] == q[0] else abs(v[1] - p[1])
                max_error = max(max_error, error)
        self.assertGreater(max_error, 0.001)
        self.assertLessEqual(max_error, 0.5)
        self.assertLessEqual(max(math.dist(a, b) for a, b in zip(refined, refined[1:])), 0.25 + 1e-9)

    def test_open_interpolation_keeps_two_ends_and_rejects_bad_spacing(self):
        curves = require_module("tools.track.curves")
        points = [(0, 0, 0), (0, 10, 0), (10, 10, 0)]
        refined, _ = curves.refine_centerline(points, closed=False, spacing_m=1, envelope_m=0.5)
        self.assertEqual((refined[0], refined[-1]), (points[0], points[-1]))
        with self.assertRaises(ValueError):
            curves.refine_centerline(points, closed=False, spacing_m=0, envelope_m=0.5)
