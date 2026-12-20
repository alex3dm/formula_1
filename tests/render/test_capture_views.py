"""Real-render regressions: python3 -m unittest tests.render.test_capture_views."""
import json
from pathlib import Path
import subprocess
import tempfile
import unittest

from tools.verify import _engine, check_process


ROOT = Path(__file__).resolve().parents[2]
CAMERAS = ROOT / "docs/references/monza-2026-visual/game/cameras.json"


class FixedCaptureTests(unittest.TestCase):
    def setUp(self):
        self.godot = _engine("GODOT", "godot", "/Applications/Godot.app/Contents/MacOS/Godot")
        temp = tempfile.TemporaryDirectory()
        self.addCleanup(temp.cleanup)
        self.directory = Path(temp.name)
        self.output = self.directory / "images"
        self.output.mkdir()
        self.marker = self.output / "capture_manifest.json"
        self.poses = json.loads(CAMERAS.read_text())

    def capture(self, views):
        camera_file = self.directory / "poses.json"
        camera_file.write_text(json.dumps({**self.poses, "views": views}))
        return subprocess.run(
            [self.godot, "--path", str(ROOT / "godot"), "--script", "res://tools/capture_views.gd",
             "--", "--track", "monza-2026", "--cameras", str(camera_file), "--output-dir", str(self.output)],
            capture_output=True, text=True, timeout=60,
        )

    def test_existing_unlisted_image_is_preserved_before_any_capture(self):
        first, second = self.poses["views"][:2]
        foreign = self.output / second["file"]
        foreign.write_bytes(b"personal reference")
        previous = json.dumps({"generator_owner": "monza_2026", "track_id": "monza-2026", "captures": []})
        self.marker.write_text(previous)

        result = self.capture([first, second])

        self.assertNotEqual(result.returncode, 0)
        self.assertEqual(foreign.read_bytes(), b"personal reference")
        self.assertFalse((self.output / first["file"]).exists())
        self.assertEqual(self.marker.read_text(), previous)

    def test_repeat_capture_reports_rendered_dimensions(self):
        shot = {**self.poses["views"][0], "width": 640, "height": 480}
        for _ in range(2):
            result = self.capture([shot])
            self.assertEqual(check_process(result.returncode, result.stdout, result.stderr), [])
            entry, = json.loads(self.marker.read_text())["captures"]
            self.assertEqual((entry["width"], entry["height"]), (1920, 1080))
            self.assertTrue((self.output / entry["file"]).read_bytes().startswith(b"\xff\xd8"))
