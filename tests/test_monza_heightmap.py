from contextlib import redirect_stderr
import gzip
import io
import json
from pathlib import Path
import tempfile
import unittest

from tests.support import require_module


ROOT = Path(__file__).resolve().parents[1]


class MonzaHeightmapTests(unittest.TestCase):
    def setUp(self):
        self.module = require_module("tools.track.monza_heightmap")
        directory = tempfile.TemporaryDirectory()
        self.addCleanup(directory.cleanup)
        self.path = Path(directory.name) / "terrain-grid.json.gz"
        self.data = {
            "schema_version": 1,
            "origin_wgs84": [9.28, 45.615, 0],
            "min_east_m": 10,
            "min_north_m": 20,
            "step_m": 5,
            "columns": 2,
            "rows": 2,
            "reference_elevation_m": 153.42,
            "z_cm": [100, 300, 500, 700],
        }

    def load_grid(self):
        self.path.write_bytes(gzip.compress(json.dumps(self.data).encode(), mtime=0))
        return self.module.load_heightmap(self.path)

    def test_sample_respects_east_and_north(self):
        grid = self.load_grid()
        self.assertAlmostEqual(grid.sample(11.25, 23.75), 4.5)
        self.assertEqual(grid.sample(15, 20), 3)
        self.assertEqual(grid.sample(10, 25), 5)
        self.assertEqual(grid.sample(15, 25), 7)
        self.assertEqual(grid.reference_elevation_m, 153.42)

    def test_rejects_bad_grid_and_out_of_bounds(self):
        grid = self.load_grid()
        for x, y in ((9.99, 22), (12, 25.01), (float("nan"), 21)):
            with self.subTest(x=x, y=y), self.assertRaises(ValueError):
                grid.sample(x, y)
        for key, value in (
            ("schema_version", 2),
            ("rows", 3),
            ("columns", 1),
            ("step_m", 0),
            ("origin_wgs84", [45.615, 9.28]),
            ("reference_elevation_m", float("inf")),
            ("z_cm", [100, None, 500, 700]),
            ("z_cm", [100, 300, 500, "700"]),
        ):
            previous = self.data[key]
            with self.subTest(key=key, value=value), self.assertRaises(ValueError):
                self.data[key] = value
                self.load_grid()
            self.data[key] = previous

    def test_delivered_grid_covers_park_and_uses_control_line_datum(self):
        grid = self.module.load_heightmap(ROOT / "data/raw/monza_2026/terrain-grid.json.gz")
        track = json.loads((ROOT / "data/monza_2026/track.json").read_text())
        self.assertEqual(grid.origin_wgs84, tuple(track["origin_wgs84"]))
        self.assertEqual((grid.columns, grid.rows), (401, 553))
        self.assertEqual(grid.step_m, 5)
        control = track["main"]["stations"][0]["position_enu"]
        self.assertAlmostEqual(grid.sample(*control[:2]), 0, delta=.02)
        self.assertNotEqual(grid.sample(-340, -620), grid.sample(1660, 2140))

    def test_extraction_does_not_replace_an_unrelated_file(self):
        extractor = require_module("tools.fetch_monza_heightmap")
        sentinel = b"unrelated user file"
        self.path.write_bytes(sentinel)
        with redirect_stderr(io.StringIO()), self.assertRaises(SystemExit) as failure:
            extractor.main(["--output", str(self.path)])
        self.assertEqual(failure.exception.code, 2)
        self.assertEqual(self.path.read_bytes(), sentinel)
