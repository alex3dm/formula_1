import io
import json
import os
from pathlib import Path
import tempfile
import unittest
from unittest.mock import patch
from tests.support import require_module

EPOCH = "2021-09-26T00:00:00Z"


class OSMHistoryTests(unittest.TestCase):
    def setUp(self):
        self.history = require_module("tools.osm_history")

    def test_selects_latest_version_before_epoch_not_current(self):
        versions = [dict(id=1, version=1, timestamp="2020-01-01T00:00:00Z", lat=1),
                    dict(id=1, version=2, timestamp="2024-01-01T00:00:00Z", lat=9)]
        self.assertEqual(self.history.select_at(versions, EPOCH)["lat"], 1)
        with self.assertRaises(ValueError):
            self.history.select_at(versions[1:], EPOCH)
        with self.assertRaises(ValueError):
            self.history.select_at([dict(id=1, timestamp="2020-01-01T00:00:00Z", visible=False)], EPOCH)

    def test_fetch_uses_historical_node_coordinates_and_offline_cache(self):
        responses = {
            "/way/12/history.json": {"elements": [dict(type="way", id=12, version=1, timestamp="2020-01-01T00:00:00Z", nodes=[1, 2, 1])]},
            "/nodes.json?nodes=1,2": {"elements": [dict(type="node", id=1, version=1, timestamp="2020-01-01T00:00:00Z", lon=1, lat=2),
                                                   dict(type="node", id=2, version=2, timestamp="2024-01-01T00:00:00Z", lon=9, lat=9)]},
            "/node/2/history.json": {"elements": [dict(type="node", id=2, version=1, timestamp="2020-01-01T00:00:00Z", lon=2, lat=3),
                                                  dict(type="node", id=2, version=2, timestamp="2024-01-01T00:00:00Z", lon=9, lat=9)]},
        }
        def response(request, **kwargs):
            key = request.full_url.split("/api/0.6")[-1]
            return io.BytesIO(json.dumps(responses[key]).encode())
        with tempfile.TemporaryDirectory(dir=os.environ.get("SOCHI_TMPDIR")) as directory:
            with patch("urllib.request.urlopen", side_effect=response):
                result = self.history.fetch_osm_way_at(12, EPOCH, Path(directory))
            way = next(e for e in result["elements"] if e["type"] == "way")
            self.assertEqual(way["geometry"], [dict(lon=1, lat=2), dict(lon=2, lat=3), dict(lon=1, lat=2)])
            self.assertTrue(list(Path(directory).glob("*.json")))
            with patch("urllib.request.urlopen", side_effect=AssertionError("must use offline cache")):
                self.assertEqual(self.history.fetch_osm_way_at(12, EPOCH, Path(directory)), result)
