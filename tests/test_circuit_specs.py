"""Circuit identity is checked independently of interchangeable metric paths."""
import copy
import hashlib
import io
import inspect
import json
from pathlib import Path
import tempfile
import unittest
from unittest.mock import patch

from tests.support import require_module, synthetic_track
from tools.track.model import load_track, validate_track
from tools.fetch_sources import audit_sources, fetch_snapshot


class CircuitSpecsTests(unittest.TestCase):
    def setUp(self):
        self.temp = tempfile.TemporaryDirectory()
        self.addCleanup(self.temp.cleanup)
        self.root = Path(self.temp.name)

    def load(self, data):
        path = self.root / "track.json"
        path.write_text(json.dumps(data))
        return load_track(path)

    def test_circuit_identity_is_not_weakened(self):
        try:
            track = self.load(synthetic_track("monza-2026"))
        except ValueError as exc:
            self.fail(f"A valid metric Monza fixture must be accepted: {exc}")
        self.assertEqual(validate_track(track), [])
        self.assertEqual((track.official_length_m, len(track.turns)), (5793, 11))
        self.assertEqual(track.main.length_m, 5793)
        self.assertEqual(len(self.load(synthetic_track()).turns), 18)
        mutations = {
            "historical_epoch": "2021-09-26", "official_length_m": 5848,
            "origin_wgs84": [39.968, 43.410, 0], "direction": "counterclockwise",
            "circuit_id": "unknown",
        }
        for key, value in mutations.items():
            data = synthetic_track("monza-2026")
            data[key] = value
            with self.subTest(key=key), self.assertRaises(ValueError):
                self.load(data)
        data = synthetic_track("monza-2026")
        data["turns"].append(copy.deepcopy(data["turns"][-1]))
        with self.assertRaises(ValueError):
            self.load(data)

    def test_unknown_circuit_is_rejected_before_using_paths(self):
        specs = require_module("tools.track.circuits")
        with self.assertRaises(ValueError):
            specs.circuit_spec("../sochi-2021")
        spec = specs.circuit_spec("monza-2026")
        self.assertEqual((spec.owner, spec.scene_name, spec.asset_name),
                         ("monza_2026", "MONZA_2026", "monza_2026.glb"))
        with self.assertRaises(AttributeError):
            spec.epoch = "2027-01-01"

    def test_sources_use_selected_epoch(self):
        self.assertIn("circuit_id", inspect.signature(audit_sources).parameters,
                      "Source audit must accept an explicit trusted circuit")
        raw = b'{"elements":[{"type":"way","id":1}]}'
        (self.root / "raw.json").write_bytes(raw)
        catalog = {"schema_version": 1, "sources": [{
            "id": "monza-osm", "usage": "geometry", "review_status": "approved",
            "license": "ODbL-1.0", "license_url": "https://opendatacommons.org/licenses/odbl/1-0/",
            "url": "https://www.openstreetmap.org/way/1", "local_path": "raw.json",
            "sha256": hashlib.sha256(raw).hexdigest(), "evidence": "Approved fixture",
            "historical_epoch": "2026-11-29",
        }]}
        self.assertEqual(audit_sources(catalog, self.root, circuit_id="monza-2026"), [])
        self.assertTrue(audit_sources(catalog, self.root))
        catalog["sources"][0]["historical_epoch"] = "2021-09-26"
        self.assertTrue(audit_sources(catalog, self.root, circuit_id="monza-2026"))

    def test_dated_query_is_checked_even_when_cache_exists(self):
        self.assertIn("circuit_id", inspect.signature(fetch_snapshot).parameters,
                      "Downloads must validate the selected circuit epoch")
        query = '[out:json][date:"2026-11-29T00:00:00Z"];way(1);out meta;'
        raw = b'{"elements":[{"type":"way","id":1}]}'
        path = self.root / "cache.json"
        with patch("urllib.request.urlopen", return_value=io.BytesIO(raw)):
            self.assertEqual(fetch_snapshot("https://example.test", query, path,
                                           circuit_id="monza-2026")["elements"][0]["id"], 1)
        with self.assertRaises(RuntimeError):
            fetch_snapshot("https://example.test", query, path)
        with self.assertRaises(RuntimeError):
            fetch_snapshot("http://example.test", query, path, circuit_id="monza-2026")
