import hashlib
import io
import json
import os
from pathlib import Path
import tempfile
import unittest
from unittest.mock import patch
from urllib.error import HTTPError
from tests.support import require_module


class SourceTests(unittest.TestCase):
    def setUp(self):
        self.sources = require_module("tools.fetch_sources")
        self.temp = tempfile.TemporaryDirectory(dir=os.environ.get("SOCHI_TMPDIR"))
        self.addCleanup(self.temp.cleanup)
        self.root = Path(self.temp.name)
        self.path = self.root / "raw.json"
        self.query = '[out:json][date:"2021-09-26T00:00:00Z"];way(1);out geom;'

    def test_http_502_preserves_cache_and_does_not_create_valid_source(self):
        old = b'{"elements":[{"type":"way","id":1}]}'
        self.path.write_bytes(old)
        error = HTTPError("https://example.test", 502, "busy", {}, io.BytesIO(b"busy"))
        with patch("urllib.request.urlopen", side_effect=error), self.assertRaises(RuntimeError):
            self.sources.fetch_snapshot("https://example.test", self.query, self.path, refresh=True)
        self.assertEqual(self.path.read_bytes(), old)
        self.path.unlink()
        with patch("urllib.request.urlopen", side_effect=error), self.assertRaises(RuntimeError):
            self.sources.fetch_snapshot("https://example.test", self.query, self.path)
        self.assertFalse(self.path.exists())

    def test_success_cached_and_invalid_payload_rejected(self):
        raw = b'{"version":0.6,"elements":[{"type":"way","id":1}]}'
        with patch("urllib.request.urlopen", return_value=io.BytesIO(raw)):
            result = self.sources.fetch_snapshot("https://example.test", self.query, self.path)
        self.assertEqual(result["elements"][0]["id"], 1)
        with patch("urllib.request.urlopen", side_effect=AssertionError("cache must be offline")):
            self.assertEqual(self.sources.fetch_snapshot("https://example.test", self.query, self.path), result)
        with patch("urllib.request.urlopen", return_value=io.BytesIO(b'{"remark":"runtime error","elements":[]}')):
            with self.assertRaises(RuntimeError):
                self.sources.fetch_snapshot("https://example.test", self.query, self.root / "bad.json")
        self.assertFalse((self.root / "bad.json").exists())

    def catalog(self):
        self.path.write_text('{"elements":[]}')
        return {"schema_version": 1, "sources": [dict(id="osm", url="https://example.test", license="ODbL-1.0",
                license_url="https://opendatacommons.org/licenses/odbl/1-0/", usage="geometry",
                historical_epoch="2021-09-26", local_path="raw.json", sha256=hashlib.sha256(self.path.read_bytes()).hexdigest(),
                review_status="approved", evidence="Historical OSM query, ODbL attribution and database source retained")]}

    def test_blocked_license_prevents_geometry_use(self):
        catalog = self.catalog()
        self.assertEqual(self.sources.audit_sources(catalog, self.root), [])
        catalog["sources"][0]["review_status"] = "blocked"
        self.assertTrue(self.sources.audit_sources(catalog, self.root))

    def test_source_hash_path_escape_and_epoch_checked(self):
        for key, value in [("sha256", "wrong"), ("local_path", "../outside.json"), ("historical_epoch", "2024-01-01")]:
            catalog = self.catalog()
            catalog["sources"][0][key] = value
            with self.subTest(key):
                self.assertTrue(self.sources.audit_sources(catalog, self.root))

    def test_failed_http_response_is_closed(self):
        stream = io.BytesIO(b"busy")
        error = HTTPError("https://example.test", 502, "busy", {}, stream)
        with patch("urllib.request.urlopen", side_effect=error), self.assertRaises(RuntimeError):
            self.sources.fetch_snapshot("https://example.test", self.query, self.path)
        self.assertTrue(stream.closed)
