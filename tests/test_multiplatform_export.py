"""SDK-free export contracts, not evidence of native platform builds."""
import copy
import fnmatch
import hashlib
import json
import re
from pathlib import Path
import subprocess
import tempfile
import unittest
import zipfile

from tests import test_android_tv_export as tv_export
from tests.support import read_godot_config
from tools.verify import check_process

ROOT = Path(__file__).resolve().parents[1]
NAMES = ("Android TV", "Android", "macOS", "Windows Desktop", "Linux")
MONZA_SHADERS = ("res://shaders/monza_grass_ground.gdshader",
                 "res://shaders/monza_grass_wind.gdshader")


def multiplatform_errors(config: dict) -> list[str]:
    errors = []
    presets = {section: value for section, value in config.items()
               if section.startswith("preset.") and not section.endswith(".options")}
    by_name = {value.get("name"): (section, value) for section, value in presets.items()}
    if len(presets) != 5 or set(by_name) != set(NAMES):
        errors.append("exactly five platform presets required")
    runtime = set(config.get("preset.0", {}).get("export_files", []))
    required = {"res://scenes/race_app.tscn", "res://scripts/race_tracks.gd",
                "res://assets/track/sochi_2021.glb", "res://assets/track/monza_2026/monza_2026.glb",
                "res://assets/cars/mclaren_mp45.glb", *MONZA_SHADERS}
    for name in NAMES:
        if name not in by_name:
            errors.append("missing preset " + name)
            continue
        section, preset = by_name[name]
        options = config.get(section + ".options", {})
        wanted_feature = {"Android TV": "android_tv", "Android": "android_touch"}.get(name, "")
        if preset.get("custom_features") != wanted_feature:
            errors.append(name + ": wrong feature")
        if preset.get("export_filter") != "resources" or set(preset.get("export_files", [])) != runtime:
            errors.append(name + ": runtime closure differs")
        for path in required - set(preset.get("export_files", [])):
            errors.append(name + ": missing resource " + path)
        includes = preset.get("include_filter", "").split(",")
        excludes = preset.get("exclude_filter", "").split(",")
        for path in ("assets/track/track_manifest.json", "assets/track/monza_2026/track_manifest.json",
                     "assets/legal/third_party_notices.txt"):
            if path not in includes or any(fnmatch.fnmatchcase(path, pattern) for pattern in excludes):
                errors.append(name + ": missing non-resource " + path)
        for path in ("tests/test_race_app.gd", "tools/smoke_time_attack.gd", "android/build/config.gradle",
                     "assets/cars/mercedes_w14.glb", "raw.blend", "secret.keystore", "release.jks"):
            if not any(fnmatch.fnmatchcase(path, pattern) for pattern in excludes):
                errors.append(name + ": forbidden export " + path)
        expected = {}
        if name in ("Android", "Android TV"):
            tv = name == "Android TV"
            expected = {
                "gradle_build/use_gradle_build": tv, "gradle_build/export_format": 0,
                # The stock non-Gradle template already declares 24/36; Godot
                # rejects explicit overrides unless Use Gradle Build is on.
                "gradle_build/min_sdk": "24" if tv else "",
                "gradle_build/target_sdk": "36" if tv else "",
                "architectures/armeabi-v7a": True, "architectures/arm64-v8a": True,
                "architectures/x86": False, "architectures/x86_64": False,
                "package/unique_name": "com.race.timeattack.tv" if tv else "com.race.timeattack.mobile",
                "package/name": "Race: Time Attack", "package/signed": True,
                "package/show_in_app_library": True, "package/show_in_android_tv": tv,
                "package/show_as_launcher_app": False, "permissions/internet": True,
            }
            if not tv:
                for key in ("custom_template/debug", "custom_template/release", "gradle_build/android_source_template"):
                    if options.get(key, ""):
                        errors.append("Android: must use stock non-Gradle template")
            for key, value in options.items():
                if key.startswith("permissions/") and key != "permissions/internet" and value:
                    errors.append(name + ": unexpected permission " + key)
        else:
            expected["binary_format/architecture"] = "universal" if name == "macOS" else "x86_64"
            if name == "macOS":
                expected.update({"application/bundle_identifier": "com.race.timeattack.desktop",
                                 "codesign/codesign": 1, "notarization/notarization": 0})
            else:
                expected["binary_format/embed_pck"] = False
            if name == "Windows Desktop":
                expected.update({"codesign/enable": False, "application/modify_resources": False})
        for key, value in expected.items():
            if options.get(key) != value:
                errors.append(name + ": wrong " + key)
        for key, value in options.items():
            if key.startswith("keystore/") and value:
                errors.append(name + ": secret in preset")
    for section in config.values():
        for value in section.values():
            for text in value if isinstance(value, list) else [value]:
                if isinstance(text, str) and (text.startswith(("/", "~", "\\")) or
                                              (len(text) > 2 and text[1:3] in (":/", ":\\"))):
                    errors.append("private absolute path")
    return errors


PROBE = '''extends SceneTree
func _initialize() -> void:
\tvar platform: Script = load("res://scripts/race_platform.gd")
\tif platform == null or not platform.has_method("is_touch"):
\t\tprint("PAYLOAD: platform mode missing")
\t\tquit(1)
\t\treturn
\tvar args := OS.get_cmdline_user_args()
\tvar wanted := args[0]
\tif platform.is_tv() != (wanted == "tv") or platform.is_touch() != (wanted == "touch"):
\t\tprint("PAYLOAD: wrong input mode")
\t\tquit(1)
\t\treturn
\tvar tracks: Script = load("res://scripts/race_tracks.gd")
\tif tracks == null or tracks.all().size() != 2 or tracks.get_track("monza-2026").is_empty():
\t\tquit(1)
\t\treturn
\tfor path in ["res://scenes/race_app.tscn","res://assets/track/sochi_2021.glb","res://assets/track/monza_2026/monza_2026.glb","res://assets/cars/mclaren_mp45.glb"]:
\t\tif load(path) == null:
\t\t\tquit(1)
\t\t\treturn
\tfor path in ["res://scripts/race_touch_state.gd","res://scripts/race_touch_controls.gd"]:
\t\tvar helper: Script = load(path)
\t\tif helper == null or not helper.can_instantiate():
\t\t\tquit(1)
\t\t\treturn
\tvar shader_hashes: Dictionary = JSON.parse_string(args[1])
\tfor path in shader_hashes:
\t\tif FileAccess.get_sha256(path) != shader_hashes[path] or not load(path) is Shader:
\t\t\tprint("PAYLOAD: missing or changed Monza shader " + path)
\t\t\tquit(1)
\t\t\treturn
\tfor path in ["res://assets/track/track_manifest.json","res://assets/legal/third_party_notices.txt"]:
\t\tif FileAccess.get_file_as_string(path).is_empty():
\t\t\tquit(1)
\t\t\treturn
\tfor pair in [["res://assets/track/track_manifest.json","sochi-2021"],["res://assets/track/monza_2026/track_manifest.json","monza-2026"]]:
\t\tvar manifest: Variant = JSON.parse_string(FileAccess.get_file_as_string(pair[0]))
\t\tif not manifest is Dictionary or manifest.get("schema_version") != 1 or manifest.get("circuit_id") != pair[1]:
\t\t\tquit(1)
\t\t\treturn
\tprint("PAYLOAD: PASSED")
\tquit(0)
'''


class MultiplatformExportTests(unittest.TestCase):
    def read_config(self):
        return read_godot_config(ROOT, ROOT / "godot/export_presets.cfg")

    def test_export_matrix_and_platform_options(self):
        self.assertEqual(multiplatform_errors(self.read_config()), [])

    def test_export_closure_contains_both_tracks(self):
        config = self.read_config()
        required = {"res://scripts/race_tracks.gd", "res://assets/track/sochi_2021.glb",
                    "res://assets/track/monza_2026/monza_2026.glb", *MONZA_SHADERS}
        for index in range(5):
            section = f"preset.{index}"
            with self.subTest(preset=config[section]["name"]):
                self.assertTrue(required <= set(config[section]["export_files"]))
                self.assertIn("assets/track/monza_2026/track_manifest.json",
                              config[section]["include_filter"].split(","))
                for resource in required:
                    bad = copy.deepcopy(config)
                    bad[section]["export_files"].remove(resource)
                    self.assertTrue(multiplatform_errors(bad))
                bad = copy.deepcopy(config)
                bad[section]["include_filter"] = "assets/track/track_manifest.json,assets/legal/third_party_notices.txt"
                self.assertTrue(multiplatform_errors(bad))
        # A uniformly broken closure must not pass merely because all presets match.
        bad = copy.deepcopy(config)
        for index in range(5):
            bad[f"preset.{index}"]["export_files"] = [
                resource for resource in bad[f"preset.{index}"]["export_files"]
                if resource != "res://assets/track/monza_2026/monza_2026.glb"]
        self.assertTrue(multiplatform_errors(bad))

    def test_runtime_filters_match_all_presets(self):
        config = self.read_config()
        self.assertEqual(multiplatform_errors(config), [])
        required = {"res://scenes/race_app.tscn", "res://assets/track/sochi_2021.glb",
                    "res://assets/track/monza_2026/monza_2026.glb", "res://scripts/race_tracks.gd",
                    "res://assets/cars/mclaren_mp45.glb", "res://scripts/race_platform.gd"}
        required.update({"res://scripts/race_touch_layout.gd", "res://scripts/race_touch_menu_layout.gd"})
        required.update({"res://scripts/race_touch_state.gd", "res://scripts/race_touch_controls.gd"})
        for index in range(5):
            self.assertTrue(required <= set(config[f"preset.{index}"]["export_files"]))

    def test_invalid_matrix_and_mobile_tv_mix_are_rejected(self):
        config = self.read_config()
        self.assertEqual(multiplatform_errors(config), [])
        mutations = [
            ("preset.1", "custom_features", "android_tv,android_touch"),
            ("preset.1.options", "gradle_build/use_gradle_build", True),
            ("preset.1.options", "gradle_build/min_sdk", "24"),
            ("preset.1.options", "package/unique_name", "com.race.timeattack.tv"),
            ("preset.1.options", "architectures/arm64-v8a", False),
            ("preset.1.options", "permissions/camera", True),
            ("preset.1.options", "custom_template/debug", "res://android/tv.apk"),
            ("preset.2.options", "binary_format/architecture", "arm64"),
            ("preset.3.options", "application/modify_resources", True),
            ("preset.4", "export_filter", "all_resources"),
            ("preset.4", "include_filter", ""),
            ("preset.4", "export_files", []),
            ("preset.4.options", "custom_template/debug", "/private/template"),
        ]
        for section, key, value in mutations:
            with self.subTest(section=section, key=key):
                bad = copy.deepcopy(config)
                bad[section][key] = value
                self.assertTrue(multiplatform_errors(bad))
        bad = copy.deepcopy(config)
        bad["preset.5"] = copy.deepcopy(bad["preset.0"])
        self.assertTrue(multiplatform_errors(bad))

    def test_cold_resource_payload_modes_and_dependency_mutations(self):
        godot = tv_export.AndroidTvExportTests().godot()
        shader_hashes = {
            path: hashlib.sha256((ROOT / "godot" / path.removeprefix("res://")).read_bytes()).hexdigest()
            for path in MONZA_SHADERS
        }
        with tempfile.TemporaryDirectory() as directory:
            base = Path(directory)
            script = base / "probe.gd"
            script.write_text(PROBE)
            for index, name in enumerate(NAMES):
                with self.subTest(preset=name):
                    archive = base / f"resources-{index}.zip"
                    exported = subprocess.run([godot, "--headless", "--path", str(ROOT / "godot"),
                                               "--export-pack", name, str(archive)],
                                              capture_output=True, text=True, timeout=90)
                    self.assertEqual(check_process(exported.returncode, exported.stdout, exported.stderr), [])
                    payload = base / f"payload-{index}"
                    payload.mkdir()
                    with zipfile.ZipFile(archive) as package:
                        package.extractall(payload)  # Trusted, self-produced resource fixture.
                    mode = {"Android TV": "tv", "Android": "touch"}.get(name, "desktop")
                    command = [godot, "--headless", "--rendering-method", "gl_compatibility",
                               "--path", str(payload), "--script", str(script), "--quit-after", "30", "--",
                               mode, json.dumps(shader_hashes)]
                    loaded = subprocess.run(command, cwd=payload, capture_output=True, text=True, timeout=25)
                    self.assertEqual(check_process(loaded.returncode, loaded.stdout, loaded.stderr), [])
                    self.assertIn("PAYLOAD: PASSED", loaded.stdout)
                    monza_map = payload / "assets/track/monza_2026/monza_2026.glb.import"
                    self.assertTrue(monza_map.is_file(), "Monza GLB import map missing from exported payload")
                    monza_target = payload / re.search(r'path="res://([^"]+)"', monza_map.read_text())[1]
                    catalog = list((payload / "scripts").glob("race_tracks.gd*"))
                    self.assertTrue(catalog, "trusted circuit catalog missing")
                    mutations = {"monza_import_map": [monza_map], "monza_import_target": [monza_target],
                                 "monza_manifest": [payload / "assets/track/monza_2026/track_manifest.json"],
                                 "track_catalog": catalog}
                    for shader in MONZA_SHADERS:
                        shader_name = Path(shader).name
                        targets = list((payload / "shaders").glob(shader_name + "*"))
                        self.assertTrue(targets, f"{shader} missing in exported payload")
                        mutations[shader_name] = targets
                    for dependency, targets in mutations.items():
                        with self.subTest(preset=name, dependency=dependency):
                            originals = {target: target.read_bytes() for target in targets}
                            for target in targets:
                                target.unlink()
                            broken = subprocess.run(command, cwd=payload, capture_output=True, text=True, timeout=25)
                            self.assertTrue(check_process(broken.returncode, broken.stdout, broken.stderr)
                                            or "PAYLOAD: PASSED" not in broken.stdout,
                                            dependency + ": lost dependency was not detected")
                            self.assertNotIn("PAYLOAD: PASSED", broken.stdout)
                            for target, data in originals.items():
                                target.write_bytes(data)
                    for shader in MONZA_SHADERS:
                        with self.subTest(preset=name, replaced_shader=shader):
                            target = payload / shader.removeprefix("res://")
                            original = target.read_bytes()
                            target.write_bytes(b"shader_type spatial;\n".ljust(len(original)))
                            try:
                                swapped = subprocess.run(command, cwd=payload, capture_output=True,
                                                         text=True, timeout=25)
                            finally:
                                target.write_bytes(original)
                            self.assertNotIn("PAYLOAD: PASSED", swapped.stdout)
                            self.assertTrue(check_process(swapped.returncode, swapped.stdout, swapped.stderr))
                    self.assertFalse((payload / "project.godot").exists(), "no editor import/source fallback")
                    if name in ("Android TV", "Android"):
                        for helper in ("race_platform", "race_touch_state", "race_touch_controls"):
                            targets = {target: target.read_bytes()
                                       for target in (payload / "scripts").glob(helper + ".gd*")}
                            self.assertTrue(targets, helper + ": exported helper missing")
                            for target in targets:
                                target.unlink()
                            broken = subprocess.run(command, cwd=payload, capture_output=True, text=True, timeout=25)
                            self.assertTrue(check_process(broken.returncode, broken.stdout, broken.stderr),
                                            helper + ": missing helper was not detected")
                            self.assertNotIn("PAYLOAD: PASSED", broken.stdout)
                            for target, data in targets.items():
                                target.write_bytes(data)


if __name__ == "__main__":
    unittest.main()
