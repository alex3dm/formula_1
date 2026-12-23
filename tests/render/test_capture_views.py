"""Real-render regressions: python3 -m unittest tests.render.test_capture_views."""
import json
import math
from pathlib import Path
import subprocess
import tempfile
import unittest

from tools.verify import _engine, check_process


ROOT = Path(__file__).resolve().parents[2]
CAMERAS = ROOT / "docs/references/monza-2026-visual/game/cameras.json"


class CaptureViewsTests(unittest.TestCase):
    def setUp(self):
        self.godot = _engine("GODOT", "godot", "/Applications/Godot.app/Contents/MacOS/Godot")
        temp = tempfile.TemporaryDirectory()
        self.addCleanup(temp.cleanup)
        self.directory = Path(temp.name)
        self.output = self.directory / "images"
        self.output.mkdir()
        self.marker = self.output / "capture_manifest.json"
        self.poses = json.loads(CAMERAS.read_text())

    def capture(self, views=None, track="monza-2026", script="res://tools/capture_views.gd"):
        args = []
        if views is not None:
            camera_file = self.directory / "poses.json"
            camera_file.write_text(json.dumps({**self.poses, "views": views}))
            args = ["--cameras", str(camera_file)]
        return subprocess.run(
            [self.godot, "--path", str(ROOT / "godot"), "--script", str(script),
             "--", "--track", track, *args, "--output-dir", str(self.output)],
            capture_output=True, text=True, timeout=120,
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

    def test_zone_capture_preserves_unlisted_png_and_previous_manifest(self):
        previous = self.capture(self.poses["views"][:1])
        self.assertEqual(check_process(previous.returncode, previous.stdout, previous.stderr), [])
        before = self.marker.read_bytes()
        foreign = self.output / "start-cockpit.png"
        foreign.write_bytes(b"personal cockpit reference")

        result = self.capture()

        self.assertTrue(foreign.read_bytes() == b"personal cockpit reference", "unlisted PNG was replaced")
        self.assertNotEqual(result.returncode, 0)
        self.assertEqual(self.marker.read_bytes(), before)
        self.assertFalse((self.output / "start-top.png").exists())

    def test_owned_views_can_be_recaptured_after_a_subset(self):
        all_views = self.poses["views"]
        for views in (all_views, all_views[:1], all_views):
            result = self.capture(views)
            self.assertEqual(check_process(result.returncode, result.stdout, result.stderr), [])
            reported = json.loads(self.marker.read_text())["captures"]
            self.assertEqual([shot["file"] for shot in reported], [shot["file"] for shot in views])

    def test_retry_after_a_misplaced_vehicle_protects_files_never_captured(self):
        probe = self.directory / "enable_recovery.gd"
        probe.write_text('''extends "res://tools/capture_views.gd"
func _capture_zones(car: CharacterBody3D, rig: Node, views: Array, report: Dictionary, output: String) -> bool:
\tcar.get_parent().set("track_return_enabled", true)
\treturn await super._capture_zones(car, rig, views, report, output)
''')
        failed = self.capture(script=probe)
        self.assertEqual(failed.returncode, 1)
        self.assertIn("Vehicle outside pit capture zone for pit-top.png", failed.stdout + failed.stderr)
        self.assertTrue((self.output / "start-top.png").is_file())
        foreign = self.output / "pit-top.png"
        self.assertFalse(foreign.exists())
        before = self.marker.read_bytes()
        foreign.write_bytes(b"personal pit reference")

        retry = self.capture()

        self.assertTrue(foreign.read_bytes() == b"personal pit reference", "retry replaced an unowned file")
        self.assertNotEqual(retry.returncode, 0)
        self.assertEqual(self.marker.read_bytes(), before)

    def test_pit_views_show_the_vehicle_inside_the_pit_lane(self):
        track_assets = ROOT / "godot/assets/track"
        for track, manifest, station in (
            ("monza-2026", track_assets / "monza_2026/track_manifest.json", 400),
            ("sochi-2021", track_assets / "track_manifest.json", 540),
        ):
            with self.subTest(track=track):
                self.output = self.directory / track
                result = self.capture(track=track)
                self.assertEqual(check_process(result.returncode, result.stdout, result.stderr), [])
                captures = json.loads((self.output / "capture_manifest.json").read_text())["captures"]
                pit = {shot["file"]: shot for shot in captures if shot["file"].startswith("pit-")}
                self.assertEqual(set(pit), {"pit-top.png", "pit-chase.png", "pit-cockpit.png"})
                samples = json.loads(manifest.read_text())["pit_samples"]
                section = min(samples, key=lambda s: abs(s["s_m"] - station))
                for name, shot in pit.items():
                    with self.subTest(view=name):
                        self.assertIn("vehicle_position_m", shot)
                        pos = shot["vehicle_position_m"]
                        offset = [v - c for v, c in zip(pos, section["position"])]
                        lateral = sum(d * left for d, left in zip(offset, section["left"]))
                        self.assertGreaterEqual(lateral, -section["right_width_m"])
                        self.assertLessEqual(lateral, section["left_width_m"])
                        self.assertLess(math.hypot(offset[0], offset[2]), 10, "vehicle left its pit zone")
