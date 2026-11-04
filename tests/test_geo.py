import math
import unittest
from tests.support import require_module


class GeoTests(unittest.TestCase):
    def setUp(self):
        self.geo = require_module("tools.track.geo")

    def test_origin_is_zero(self):
        self.assertEqual(self.geo.to_enu(39.968, 43.410, 0, (39.968, 43.410, 0)), (0, 0, 0))

    def test_one_meter_east_and_up_have_correct_axes(self):
        p = self.geo.to_enu(math.degrees(1 / 6378137.0), 0, 0, (0, 0, 0))
        self.assertAlmostEqual(p[0], 1.0, places=6)
        self.assertAlmostEqual(p[1], 0.0, places=6)
        self.assertEqual(self.geo.to_enu(0, 0, 3, (0, 0, 0)), (0, 0, 3))

    def test_rejects_nan_and_invalid_ranges(self):
        for lon, lat, h in [(math.nan, 43, 0), (39, math.inf, 0), (181, 43, 0), (39, 91, 0)]:
            with self.subTest((lon, lat, h)), self.assertRaises(ValueError):
                self.geo.to_enu(lon, lat, h, (39, 43, 0))
