"""SDK-free checks of the shipping preset and the stock-template overlay."""
import copy
import fnmatch
import json
import os
from pathlib import Path
import shutil
import struct
import subprocess
import tempfile
import unittest
import xml.etree.ElementTree as ET
import zipfile

from tests.support import require_module


ROOT = Path(__file__).resolve().parents[1]
ANDROID = '{http://schemas.android.com/apk/res/android}'
# Stock 4.7.2-stable platform/android/java/app/src/main/AndroidManifest.xml.
# https://github.com/godotengine/godot/blob/4.7.2-stable/platform/android/java/app/src/main/AndroidManifest.xml
TEMPLATE_MANIFEST = '''<?xml version="1.0" encoding="utf-8"?>
<manifest xmlns:android="http://schemas.android.com/apk/res/android"
    xmlns:tools="http://schemas.android.com/tools"
    android:versionCode="1" android:versionName="1.0" android:installLocation="auto">
    <supports-screens android:smallScreens="true" android:normalScreens="true"
        android:largeScreens="true" android:xlargeScreens="true" />
    <uses-feature android:glEsVersion="0x00030000" android:required="true" />
    <application android:label="@string/godot_project_name_string" android:allowBackup="false"
        android:icon="@mipmap/icon" android:appCategory="game" android:isGame="true"
        android:hasFragileUserData="false" android:requestLegacyExternalStorage="false"
        tools:ignore="GoogleAppIndexingWarning">
        <profileable android:shell="true" android:enabled="true" tools:targetApi="29" />
        <activity android:name=".GodotApp" android:theme="@style/GodotAppSplashTheme"
            android:launchMode="singleInstancePerTask" android:excludeFromRecents="false"
            android:exported="false" android:supportsPictureInPicture="true"
            android:screenOrientation="landscape" android:windowSoftInputMode="adjustResize"
            android:configChanges="layoutDirection|locale|orientation|keyboardHidden|screenSize|smallestScreenSize|density|keyboard|navigation|screenLayout|uiMode"
            android:resizeableActivity="false" tools:ignore="UnusedAttribute" />
        <activity-alias android:name=".GodotAppLauncher" android:targetActivity=".GodotApp"
            android:exported="true">
            <intent-filter>
                <action android:name="android.intent.action.MAIN" />
                <category android:name="android.intent.category.DEFAULT" />
                <category android:name="android.intent.category.LAUNCHER" />
            </intent-filter>
        </activity-alias>
    </application>
</manifest>
'''

CONFIG_READER = '''extends SceneTree
func _initialize() -> void:
\tvar config := ConfigFile.new()
\tvar error := config.load(OS.get_cmdline_user_args()[0])
\tif error != OK:
\t\tquit(1)
\t\treturn
\tvar result := {}
\tfor section in config.get_sections():
\t\tresult[section] = {}
\t\tfor key in config.get_section_keys(section):
\t\t\tresult[section][key] = config.get_value(section,key)
\tprint("CONFIG_JSON: ",JSON.stringify(result))
\tquit(0)
'''

EXPORTED_CLOSURE_PROBE = '''extends SceneTree
func _initialize() -> void:
\tfor path in ["res://scripts/race_platform.gd","res://scripts/race_store.gd","res://scenes/time_attack.tscn"]:
\t\tif not ResourceLoader.exists(path) or load(path) == null:
\t\t\tprint("CLOSURE: missing runtime dependency ",path)
\t\t\tquit(1)
\t\t\treturn
\tif not OS.has_feature("android_tv"):
\t\tquit(1)
\t\treturn
\tprint("EXPORTED CLOSURE: PASSED")
\tquit(0)
'''


def preset_errors(config):
    """Test oracle: mutations must be rejected for the same reasons as source."""
    errors = []
    presets = [v for k, v in config.items() if k.startswith('preset.') and '.options' not in k]
    mobile = [p for p in presets if p.get('platform') in {'Android', 'iOS', 'visionOS'}]
    if len(mobile) != 1 or mobile[0].get('name') != 'Android TV':
        errors.append('sole mobile preset must be Android TV')
    preset = config.get('preset.0', {})
    options = config.get('preset.0.options', {})
    expected = {'package/unique_name': 'com.race.timeattack.tv', 'package/name': 'Race: Time Attack',
                'gradle_build/use_gradle_build': True, 'gradle_build/export_format': 0,
                'gradle_build/min_sdk': '24', 'gradle_build/target_sdk': '36',
                'package/signed': True, 'package/show_in_android_tv': True,
                'package/show_as_launcher_app': False, 'screen/immersive_mode': True,
                'architectures/armeabi-v7a': True, 'architectures/arm64-v8a': True,
                'architectures/x86': False, 'architectures/x86_64': False,
                'version/code': 1, 'version/name': '0.1.0-tv1', 'permissions/internet': True}
    for key, value in expected.items():
        if options.get(key) != value:
            errors.append('wrong '+key)
    if preset.get('platform') != 'Android' or preset.get('custom_features') != 'android_tv':
        errors.append('Android TV export feature missing')
    if preset.get('export_filter') != 'resources':
        errors.append('selected resource dependency closure required')
    resources = set(preset.get('export_files', []))
    for path in ('res://scenes/race_app.tscn', 'res://assets/track/sochi_2021.glb',
                 'res://assets/cars/mclaren_mp45.glb'):
        if path not in resources:
            errors.append('missing dynamic/entry resource '+path)
    includes = [s.strip() for s in preset.get('include_filter', '').split(',') if s.strip()]
    excludes = [s.strip() for s in preset.get('exclude_filter', '').split(',') if s.strip()]
    for path in ('assets/track/track_manifest.json', 'assets/legal/third_party_notices.txt'):
        if not any(fnmatch.fnmatchcase(path, pattern) for pattern in includes):
            errors.append('missing non-resource include '+path)
        if any(fnmatch.fnmatchcase(path, pattern) for pattern in excludes):
            errors.append('excluded required file '+path)
    for path in ('tests/test_race_app.gd', 'tools/smoke_time_attack.gd', 'android/build/config.gradle',
                 'assets/cars/mercedes_w14.glb', 'assets/cars/mercedes_w14_color.png', 'debug.keystore'):
        if not any(fnmatch.fnmatchcase(path, pattern) for pattern in excludes):
            errors.append('forbidden export not excluded: '+path)
    if any(fnmatch.fnmatchcase('.godot/imported/sochi_2021.glb-hash.scn', p) for p in excludes):
        errors.append('imported runtime resources must not be excluded')
    for key, value in options.items():
        if key.startswith('permissions/') and key != 'permissions/internet' and value:
            errors.append('unexpected permission '+key)
        if key.startswith('keystore/') and value:
            errors.append('keystore secret must remain local')
    for section in config.values():
        for value in section.values():
            for text in value if isinstance(value, list) else [value]:
                if isinstance(text, str) and (text.startswith(('/', '~', '\\')) or
                                             (len(text) > 2 and text[1:3] in (':/', ':\\'))):
                    errors.append('private absolute path '+text)
    return errors


class AndroidTvExportTests(unittest.TestCase):
    def godot(self):
        godot = os.environ.get('GODOT') or shutil.which('godot')
        if not godot and Path('/Applications/Godot.app/Contents/MacOS/Godot').is_file():
            godot = '/Applications/Godot.app/Contents/MacOS/Godot'
        if not godot:
            self.skipTest('Godot required to parse ConfigFile; SDK is not required')
        return godot

    def read_preset(self):
        path = ROOT/'godot/export_presets.cfg'
        self.assertTrue(path.is_file(), 'Android TV export preset is missing')
        godot = self.godot()
        with tempfile.TemporaryDirectory() as directory:
            script = Path(directory)/'read_config.gd'
            script.write_text(CONFIG_READER)
            result = subprocess.run([godot, '--headless', '--path', str(ROOT/'godot'), '--script', str(script),
                                     '--', str(path)], capture_output=True, text=True, timeout=20)
        self.assertEqual(require_module('tools.verify').check_process(result.returncode, result.stdout, result.stderr), [])
        rows = [s.removeprefix('CONFIG_JSON: ') for s in result.stdout.splitlines() if s.startswith('CONFIG_JSON: ')]
        self.assertEqual(len(rows), 1, result.stdout+result.stderr)
        return json.loads(rows[0])

    def test_sdk_free_export_keeps_gdscript_preload_dependencies(self):
        godot = self.godot()
        with tempfile.TemporaryDirectory() as directory:
            fixture = Path(directory)/'synthetic-resources.zip'
            exported = subprocess.run([godot, '--headless', '--path', str(ROOT/'godot'), '--export-pack',
                                       'Android TV', str(fixture)], capture_output=True, text=True, timeout=60)
            checker = require_module('tools.verify').check_process
            self.assertEqual(checker(exported.returncode, exported.stdout, exported.stderr), [])
            self.assertTrue(fixture.is_file(), 'SDK-free resource export must produce a real ZIP')
            payload = Path(directory)/'payload'
            payload.mkdir()
            with zipfile.ZipFile(fixture) as archive:
                archive.extractall(payload)  # Our own trusted resource fixture, not a supplied APK.
            script = Path(directory)/'closure.gd'
            script.write_text(EXPORTED_CLOSURE_PROBE)
            result = subprocess.run([godot, '--headless', '--rendering-method', 'gl_compatibility',
                                     '--path', str(payload), '--script', str(script)], cwd=payload,
                                    capture_output=True, text=True, timeout=20)
            self.assertEqual(checker(result.returncode, result.stdout, result.stderr), [], result.stdout+result.stderr)
            self.assertIn('EXPORTED CLOSURE: PASSED', result.stdout)

    def test_tv_preset_identity_abi_features_and_filters(self):
        config = self.read_preset()
        self.assertEqual(preset_errors(config), [])
        for key, value, diagnostic in (
                ('architectures/armeabi-v7a', False, 'architectures/armeabi-v7a'),
                ('architectures/arm64-v8a', False, 'architectures/arm64-v8a'),
                ('permissions/camera', True, 'unexpected permission'),
                ('gradle_build/android_source_template', '/private/key/template.zip', 'private absolute path')):
            with self.subTest(key=key):
                bad = copy.deepcopy(config)
                bad['preset.0.options'][key] = value
                self.assertTrue(any(diagnostic in e for e in preset_errors(bad)), diagnostic)
        bad = copy.deepcopy(config)
        bad['preset.0']['include_filter'] = 'assets/legal/third_party_notices.txt'
        self.assertTrue(any('track_manifest.json' in e for e in preset_errors(bad)))
        bad = copy.deepcopy(config)
        bad['preset.1'] = {'name': 'Phone', 'platform': 'Android', 'custom_features': ''}
        self.assertIn('sole mobile preset must be Android TV', preset_errors(bad))

    def test_overlay_preserves_template_and_is_idempotent(self):
        overlay = getattr(require_module('tools.prepare_android_tv'), 'apply_tv_overlay', None)
        self.assertTrue(callable(overlay), 'TV template overlay is missing')
        banner = ROOT/'godot/assets/branding/tv_banner.png'
        self.assertTrue(banner.is_file(), 'TV banner PNG is missing')
        with tempfile.TemporaryDirectory() as directory:
            build = Path(directory)/'build'
            manifest = build/'src/main/AndroidManifest.xml'
            manifest.parent.mkdir(parents=True)
            manifest.write_text(TEMPLATE_MANIFEST)
            sentinel = build/'src/debug/AndroidManifest.xml'
            sentinel.parent.mkdir(parents=True)
            sentinel.write_text('exporter-managed-debug-manifest')
            original = ET.fromstring(TEMPLATE_MANIFEST)
            original_app = original.find('application')
            overlay(build, banner)
            first = manifest.read_bytes()
            overlay(build, banner)
            self.assertEqual(manifest.read_bytes(), first, 'overlay must be byte-idempotent')
            actual = ET.parse(manifest).getroot()
            app = actual.find('application')
            self.assertEqual(app.get(ANDROID+'banner'), '@drawable/tv_banner')
            self.assertEqual({k: v for k, v in app.attrib.items() if k != ANDROID+'banner'}, original_app.attrib)
            self.assertEqual([ET.tostring(n) for n in app], [ET.tostring(n) for n in original_app])
            features = actual.findall('uses-feature')
            for name, required in (('android.hardware.touchscreen', 'false'),
                                   ('android.hardware.gamepad', 'false'), ('android.software.leanback', 'true')):
                found = [n for n in features if n.get(ANDROID+'name') == name]
                self.assertEqual(len(found), 1)
                self.assertEqual(found[0].get(ANDROID+'required'), required)
            self.assertTrue(any(n.get(ANDROID+'glEsVersion') == '0x00030000' for n in features))
            self.assertEqual((build/'src/main/res/drawable/tv_banner.png').read_bytes(), banner.read_bytes())
            self.assertEqual(sentinel.read_text(), 'exporter-managed-debug-manifest')

    def test_overlay_refuses_missing_template_or_invalid_banner_without_writes(self):
        overlay = getattr(require_module('tools.prepare_android_tv'), 'apply_tv_overlay', None)
        self.assertTrue(callable(overlay), 'TV template overlay is missing')
        with tempfile.TemporaryDirectory() as directory:
            build = Path(directory)/'build'
            manifest = build/'src/main/AndroidManifest.xml'
            manifest.parent.mkdir(parents=True)
            manifest.write_text(TEMPLATE_MANIFEST)
            banner = Path(directory)/'bad.png'
            banner.write_bytes(b'not a PNG')
            with self.assertRaisesRegex(ValueError, 'banner'):
                overlay(build, banner)
            self.assertEqual(manifest.read_text(), TEMPLATE_MANIFEST)
            with self.assertRaisesRegex((ValueError, FileNotFoundError), 'manifest|Manifest'):
                overlay(build/'absent', ROOT/'godot/assets/branding/tv_banner.png')

    def test_no_private_paths_keys_or_raw_assets(self):
        self.assertEqual(preset_errors(self.read_preset()), [])
        result = subprocess.run(['git', 'check-ignore', '--stdin'], cwd=ROOT, text=True, capture_output=True,
                                input='godot/android/build/gradlew\n.gradle/cache\ngodot/.godot/export_credentials.cfg\ndebug.keystore\nrelease.jks\n')
        self.assertEqual(result.returncode, 0, result.stderr)
        self.assertEqual(len(result.stdout.splitlines()), 5, 'SDK/template/key artifacts must be ignored')
        for name, dimensions in (('icon.svg', (512, 512)), ('tv_banner.svg', (320, 180))):
            path = ROOT/'godot/assets/branding'/name
            self.assertTrue(path.is_file(), name+' is missing')
            svg = ET.parse(path).getroot()
            self.assertEqual((int(svg.get('width')), int(svg.get('height'))), dimensions)
        banner = (ROOT/'godot/assets/branding/tv_banner.png').read_bytes()
        self.assertEqual(banner[:8], b'\x89PNG\r\n\x1a\n')
        self.assertEqual(struct.unpack('>II', banner[16:24]), (320, 180))

    def test_legal_asset_matches_root(self):
        self.assertEqual((ROOT/'godot/assets/legal/third_party_notices.txt').read_bytes(),
                         (ROOT/'THIRD_PARTY_NOTICES.md').read_bytes())
