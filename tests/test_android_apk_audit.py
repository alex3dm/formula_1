"""Negative APK fixtures are not signed Android builds or device evidence."""
import hashlib
import json
import os
from pathlib import Path
import re
import shutil
import struct
import subprocess
import tempfile
import unittest
from unittest.mock import patch
import warnings
import zipfile

from tests.support import require_module


ROOT = Path(__file__).resolve().parents[1]
CERTIFICATE = 'a1'*32
MONZA_SHADERS = ('shaders/monza_grass_ground.gdshader', 'shaders/monza_grass_wind.gdshader')
BADGING = """package: name='com.race.timeattack.tv' versionCode='1' versionName='0.1.0-tv1'
sdkVersion:'24'
targetSdkVersion:'36'
application-label:'Race: Time Attack'
application: label='Race: Time Attack' icon='res/mipmap/icon.png'
leanback-launchable-activity: name='com.race.timeattack.tv.GodotAppLauncher' label='Race: Time Attack' icon=''
uses-gl-es: '0x30000'
native-code: 'armeabi-v7a' 'arm64-v8a'
"""
PERMISSIONS = """package: com.race.timeattack.tv
uses-permission: name='android.permission.INTERNET'
"""
XMLTREE = '''N: android=http://schemas.android.com/apk/res/android
  E: manifest (line=1)
    A: package="com.race.timeattack.tv" (Raw: "com.race.timeattack.tv")
    E: uses-sdk (line=2)
      A: android:minSdkVersion(0x0101020c)=(type 0x10)0x18
      A: android:targetSdkVersion(0x01010270)=(type 0x10)0x24
    E: uses-feature (line=3)
      A: android:glEsVersion(0x01010281)=(type 0x11)0x30000
      A: android:required(0x0101028e)=(type 0x12)0xffffffff
    E: uses-feature (line=4)
      A: android:name(0x01010003)="android.hardware.touchscreen" (Raw: "android.hardware.touchscreen")
      A: android:required(0x0101028e)=(type 0x12)0x0
    E: uses-feature (line=5)
      A: android:name(0x01010003)="android.hardware.gamepad" (Raw: "android.hardware.gamepad")
      A: android:required(0x0101028e)=(type 0x12)0x0
    E: uses-feature (line=6)
      A: android:name(0x01010003)="android.software.leanback" (Raw: "android.software.leanback")
      A: android:required(0x0101028e)=(type 0x12)0xffffffff
    E: application (line=7)
      A: android:banner(0x010103f2)=@0x7f080001
      E: meta-data (line=8)
        A: android:name(0x01010003)="org.godotengine.rendering.method" (Raw: "org.godotengine.rendering.method")
        A: android:value(0x01010024)="gl_compatibility" (Raw: "gl_compatibility")
      E: activity (line=9)
        A: android:name(0x01010003)="com.race.timeattack.tv.GodotApp" (Raw: "com.race.timeattack.tv.GodotApp")
        A: android:screenOrientation(0x0101001e)=(type 0x10)0x0
      E: activity-alias (line=10)
        A: android:name(0x01010003)="com.race.timeattack.tv.GodotAppLauncher" (Raw: "com.race.timeattack.tv.GodotAppLauncher")
        A: android:targetActivity(0x01010202)="com.race.timeattack.tv.GodotApp" (Raw: "com.race.timeattack.tv.GodotApp")
        A: android:exported(0x01010010)=(type 0x12)0xffffffff
        E: intent-filter (line=11)
          E: action (line=12)
            A: android:name(0x01010003)="android.intent.action.MAIN" (Raw: "android.intent.action.MAIN")
          E: category (line=13)
            A: android:name(0x01010003)="android.intent.category.LEANBACK_LAUNCHER" (Raw: "android.intent.category.LEANBACK_LAUNCHER")
'''
SIGNATURE = f'Verifies\nVerified using v2 scheme (APK Signature Scheme v2): true\nNumber of signers: 1\nSigner #1 certificate SHA-256 digest: {CERTIFICATE}\n'
RESOURCES = '''Package name=com.race.timeattack.tv id=7f
  resource 0x7f080001 drawable/tv_banner
    () (file) res/drawable/tv_banner.png type=PNG
'''


def command_line(*args):
    return struct.pack('<I', len(args))+b''.join(struct.pack('<I', len(a.encode()))+a.encode() for a in args)


def miniature_entries():
    return {'AndroidManifest.xml': b'binary-xml-fixture', 'resources.arsc': b'resources-fixture',
            'classes.dex': b'dex-fixture', 'lib/armeabi-v7a/libgodot_android.so': b'arm32-fixture',
            'lib/arm64-v8a/libgodot_android.so': b'arm64-fixture',
            'assets/project.binary': b'ECFG-fixture', 'assets/assets.sparsepck': b'sparse-index-fixture',
            'assets/_cl_': command_line('--fullscreen', '--xr_mode_regular'),
            'assets/assets/track/track_manifest.json': b'{"circuit_id":"sochi-2021"}',
             'assets/assets/track/monza_2026/track_manifest.json': b'{"circuit_id":"monza-2026"}',
             'assets/assets/legal/third_party_notices.txt': b'legal-fixture',
             **{'assets/'+name: (ROOT/'godot'/name).read_bytes() for name in MONZA_SHADERS},
            'assets/scenes/race_app.tscn.remap': b'[remap]\npath="res://.godot/exported/1/export-11111111111111111111111111111111-race_app.scn"',
            'assets/assets/track/sochi_2021.glb.import': b'[remap]\npath="res://.godot/imported/sochi_2021.glb-22222222222222222222222222222222.scn"',
            'assets/assets/track/monza_2026/monza_2026.glb.import': b'[remap]\npath="res://.godot/imported/monza_2026.glb-44444444444444444444444444444444.scn"',
            'assets/scripts/race_tracks.gdc': b'catalog-fixture',
            'assets/assets/cars/mclaren_mp45.glb.import': b'[remap]\npath="res://.godot/imported/mclaren_mp45.glb-33333333333333333333333333333333.scn"',
            'assets/.godot/exported/1/export-11111111111111111111111111111111-race_app.scn': b'app-fixture',
            'assets/.godot/imported/sochi_2021.glb-22222222222222222222222222222222.scn': b'track-fixture',
            'assets/.godot/imported/monza_2026.glb-44444444444444444444444444444444.scn': b'monza-fixture',
            'assets/.godot/imported/mclaren_mp45.glb-33333333333333333333333333333333.scn': b'car-fixture',
            'res/drawable/tv_banner.png': (ROOT/'godot/assets/branding/tv_banner.png').read_bytes()}


class AndroidApkAuditTests(unittest.TestCase):
    def module(self):
        return require_module('tools.audit_android_apk')

    def make_apk(self, path, entries=None):
        with zipfile.ZipFile(path, 'w') as archive:
            for name, content in (miniature_entries() if entries is None else entries).items():
                archive.writestr(name, content)

    def fixture_tools(self, directory):
        sdk, godot = directory/'sdk', directory/'Godot'
        tools = sdk/'build-tools/36.1.0'
        tools.mkdir(parents=True)
        for path in (tools/'apksigner', tools/'aapt2', tools/'zipalign', godot):
            path.write_text('fixture, never executed')
            path.chmod(0o755)
        return sdk, godot

    def external_tools(self, *, signature=SIGNATURE, probe='pass', badging=BADGING, xmltree=XMLTREE, version_stderr=False):
        def run(command, **kwargs):
            text, code, stderr = '', 0, ''
            executable, args = Path(command[0]).name, list(command[1:])
            if executable == 'apksigner':
                if args == ['version']:
                    text = '0.9\n'
                elif args[:3] == ['verify', '--verbose', '--print-certs']:
                    text, code = signature, (1 if signature == 'DOES NOT VERIFY' else 0)
                else:
                    raise AssertionError(command)
            elif executable == 'aapt2':
                if args == ['version']:
                    text = 'Android Asset Packaging Tool (aapt) 2.19-fixture\n'
                    if version_stderr:
                        text, stderr = '', text
                elif args[:2] == ['dump', 'badging']:
                    text = badging
                elif args[:2] == ['dump', 'permissions']:
                    text = PERMISSIONS
                elif args[:2] == ['dump', 'xmltree'] and args[-2:] == ['--file', 'AndroidManifest.xml']:
                    text = xmltree
                elif args[:2] == ['dump', 'resources']:
                    text = RESOURCES
                else:
                    raise AssertionError(command)
            elif executable == 'zipalign' and args[:5] == ['-c', '-P', '16', '-v', '4']:
                text = 'Verification successful\n'
            elif executable == 'Godot':
                if args == ['--version']:
                    text = '4.7.2.stable.official.ed1daf0bf\n'
                elif '--script' in args:
                    if probe != 'missing_report':
                        report = Path(args[args.index('--report')+1])
                        payload = str(Path(args[args.index('--path')+1]).resolve())
                        report.write_text(json.dumps({'payload_loaded': True, 'android_tv': True,
                            'sparse_index_loaded': True, 'effective_renderer': 'gl_compatibility',
                            'application_name': 'Race: Time Attack', 'viewport': [1920, 1080],
                            'main_scene': 'res://scenes/race_menu.tscn' if probe == 'wrong_main_scene_report' else 'res://scenes/race_app.tscn',
                            'fullscreen': True, 'phase': 'roll_in', 'physics_frames': 8,
                            'mesh_count': 80, 'material_count': 50, 'texture_count': 32,
                            'track_ids': ['sochi-2021'] if probe == 'missing_monza_report' else ['sochi-2021', 'monza-2026'],
                            'track_runtime': {track: {'track_id': track, 'phase': 'roll_in', 'physics_frames': 8}
                                              for track in (('sochi-2021',) if probe == 'missing_monza_runtime'
                                                            else ('sochi-2021', 'monza-2026'))},
                            'payload_root': payload, 'android_runtime': 'not_run'}))
                    text = 'ANDROID PAYLOAD: PASSED\n' if probe != 'missing_marker' else 'zero exit, no payload proof\n'
                    if probe == 'error':
                        text += 'SCRIPT ERROR: missing material\n'
                else:
                    raise AssertionError(command)
            else:
                raise AssertionError(command)
            return subprocess.CompletedProcess(command, code, text, stderr)
        return run

    def test_build_tools_36_1_namespace_boolean_integer_and_badging_format(self):
        module = self.module()
        xml = (ROOT/'tests/fixtures/android_manifest_aapt2_36_1.txt').read_text()
        badging = BADGING.replace("sdkVersion:'24'", "minSdkVersion:'24'")
        self.assertEqual(module.manifest_errors(badging, xml, PERMISSIONS), [])
        for wrong in (xml.replace('=24\n', '=23\n'),
                      xml.replace('glEsVersion(0x01010281)=0x00030000', 'glEsVersion(0x01010281)=0x00020000'),
                      xml.replace('required(0x0101028e)=false', 'required(0x0101028e)=true'),
                      xml.replace('android.intent.category.LEANBACK_LAUNCHER', 'android.intent.category.LAUNCHER')):
            self.assertTrue(module.manifest_errors(badging, wrong, PERMISSIONS))

    def test_tool_version_on_stderr_is_preserved_in_report(self):
        module = self.module()
        with tempfile.TemporaryDirectory() as directory:
            root = Path(directory)
            sdk, godot = self.fixture_tools(root)
            apk = root/'fixture.apk'
            self.make_apk(apk)
            with patch.object(module.subprocess, 'run', side_effect=self.external_tools(version_stderr=True)):
                report = module.audit(apk, sdk=sdk, godot=godot, out=root/'audit')
            self.assertEqual(report['status'], 'passed', report)
            self.assertIn('Android Asset Packaging Tool', report['tool_versions']['aapt2'])

    def test_rejects_wrong_manifest_signature_or_abi(self):
        module = self.module()
        self.assertEqual(module.manifest_errors(BADGING, XMLTREE, PERMISSIONS), [])
        for badging, xml, permissions in (
                (BADGING.replace('com.race.timeattack.tv', 'wrong.id'), XMLTREE, PERMISSIONS),
                (BADGING.replace("targetSdkVersion:'36'", "targetSdkVersion:'35'"), XMLTREE, PERMISSIONS),
                (BADGING, XMLTREE.replace('LEANBACK_LAUNCHER', 'LAUNCHER'), PERMISSIONS),
                (BADGING, XMLTREE.replace('android.hardware.touchscreen', 'android.hardware.vulkan.version'), PERMISSIONS),
                (BADGING, XMLTREE.replace('gl_compatibility', 'mobile'), PERMISSIONS),
                (BADGING, XMLTREE, PERMISSIONS+"uses-permission: name='android.permission.CAMERA'\n")):
            self.assertTrue(module.manifest_errors(badging, xml, permissions))
        for mode in ('signature', 'certificate', 'arm32', 'empty_arm64', 'x86', 'missing_signer', 'fullscreen', 'banner'):
            with self.subTest(mode=mode), tempfile.TemporaryDirectory() as directory:
                root = Path(directory)
                sdk, godot = self.fixture_tools(root)
                entries = miniature_entries()
                signature = SIGNATURE
                if mode == 'signature':
                    signature = 'DOES NOT VERIFY'
                elif mode == 'certificate':
                    signature = 'Verifies\nNumber of signers: 1\n'
                elif mode == 'arm32':
                    del entries['lib/armeabi-v7a/libgodot_android.so']
                elif mode == 'empty_arm64':
                    entries['lib/arm64-v8a/libgodot_android.so'] = b''
                elif mode == 'x86':
                    entries['lib/x86/libgodot_android.so'] = b'forbidden'
                elif mode == 'missing_signer':
                    (sdk/'build-tools/36.1.0/apksigner').unlink()
                elif mode == 'fullscreen':
                    entries['assets/_cl_'] = command_line('--xr_mode_regular')
                elif mode == 'banner':
                    del entries['res/drawable/tv_banner.png']
                apk = root/'fixture.apk'
                self.make_apk(apk, entries)
                with patch.object(module.subprocess, 'run', side_effect=self.external_tools(signature=signature)):
                    report = module.audit(apk, sdk=sdk, godot=godot, out=root/'audit')
                self.assertEqual(report['status'], 'failed', report)
                self.assertFalse(report.get('payload_loaded', False))
                self.assertTrue(report['errors'])
                self.assertNotEqual(json.loads((root/'audit/report.json').read_text())['status'], 'passed')

    def test_rejects_missing_manifest_remap_and_forbidden_entries(self):
        check = self.module().payload_entry_errors
        names = list(miniature_entries())
        self.assertEqual(check(names), [])
        self.assertTrue(check(['assets/project.binary']))
        for missing in ('assets/assets/track/track_manifest.json', 'assets/assets.sparsepck',
                        'assets/scenes/race_app.tscn.remap', 'assets/assets/cars/mclaren_mp45.glb.import'):
            self.assertTrue(check([n for n in names if n != missing]), missing)
        for forbidden in ('assets/tests/test_race_app.gd', 'assets/tools/smoke_time_attack.gd',
                          'assets/.backups/profiles.json', 'assets/assets/cars/mercedes_w14.glb',
                          'assets/private.keystore', 'assets/.godot/editor/cache.cfg', 'assets/fallback.pck'):
            self.assertTrue(check(names+[forbidden]), forbidden)

    def test_inventory_rejects_raw_models_screenshots_and_unapproved_dependencies(self):
        check = self.module().payload_entry_errors
        names = list(miniature_entries())
        for name in ('race_touch_layout', 'race_touch_menu_layout', 'race_touch_state', 'race_touch_controls'):
            self.assertEqual(check(names+['assets/scripts/'+name+'.gdc']), [])
        for forbidden in ('assets/assets/cars/mclaren-mp45-formula-1/scene.gltf',
                          'assets/screenshots/menu.png', 'assets/assets/track/menu.png',
                          'assets/scripts/qa_lap.gdc', 'assets/scripts/race_touch_debugger.gdc',
                          'assets/.godot/imported/menu.png-0123456789abcdef0123456789abcdef.ctex'):
            with self.subTest(forbidden=forbidden):
                self.assertTrue(check(names+[forbidden]), forbidden+' must not be accepted as game payload')

    def test_missing_monza_payload_resource_is_rejected(self):
        check = self.module().payload_entry_errors
        names = list(miniature_entries())
        self.assertEqual(check(names), [])
        for missing in ('assets/assets/track/monza_2026/track_manifest.json',
                        'assets/assets/track/monza_2026/monza_2026.glb.import',
                        'assets/.godot/imported/monza_2026.glb-44444444444444444444444444444444.scn',
                        'assets/scripts/race_tracks.gdc'):
            with self.subTest(missing=missing):
                self.assertTrue(check([name for name in names if name != missing]))

    def test_monza_payload_does_not_allow_unlisted_media(self):
        module = self.module()
        names = list(miniature_entries())
        self.assertEqual(module.payload_entry_errors(names), [])
        inventory = json.loads((ROOT/'data/monza_2026/runtime_assets.json').read_text())
        self.assertEqual(inventory['circuit_id'], 'monza-2026')
        self.assertEqual(len(inventory['files']), 22)
        for resource in inventory['files']:
            path = resource.removeprefix('res://')
            self.assertTrue(module._approved_payload_entry(path), path)
            self.assertEqual(module.payload_entry_errors(names+['assets/'+path+'.import']), [])
            extension = 'scn' if path.endswith('.glb') else 's3tc.ctex'
            imported = '.godot/imported/'+Path(path).name+'-'+'5'*32+'.'+extension
            self.assertTrue(module._approved_payload_entry(imported), imported)
        for path in ('assets/track/monza_2026/private-reference.png',
                     'assets/track/monza_2026/monza_2026_monza_unlisted_color.png',
                     '.godot/imported/private-reference.png-'+'5'*32+'.ctex',
                     'assets/track/monza_2026/extra.glb',
                     'assets/track/monza_2026/reference.json'):
            self.assertFalse(module._approved_payload_entry(path), path)
            self.assertTrue(module.payload_entry_errors(names+['assets/'+path]))

    def test_inventory_allows_only_the_two_monza_grass_shaders(self):
        check = self.module().payload_entry_errors
        names = list(miniature_entries())
        self.assertEqual(check(names), [])
        self.assertTrue(check(names+['assets/shaders/unlisted_grass.gdshader']))
        for shader in MONZA_SHADERS:
            missing = 'assets/'+shader
            with self.subTest(missing=missing):
                self.assertIn('Payload: missing '+missing, check([name for name in names if name != missing]))

    def test_audit_rejects_a_missing_or_replaced_monza_grass_shader(self):
        module = self.module()
        for shader in MONZA_SHADERS:
            for change in ('missing', 'replaced'):
                with self.subTest(shader=shader, change=change), tempfile.TemporaryDirectory() as directory:
                    root = Path(directory)
                    sdk, godot = self.fixture_tools(root)
                    entries = miniature_entries()
                    name = 'assets/'+shader
                    if change == 'missing':
                        del entries[name]
                    else:
                        entries[name] = b'shader_type spatial;\n'.ljust(len(entries[name]))
                    apk = root/'fixture.apk'
                    self.make_apk(apk, entries)
                    with patch.object(module.subprocess, 'run', side_effect=self.external_tools()):
                        report = module.audit(apk, sdk=sdk, godot=godot, out=root/'audit')
                    self.assertEqual(report['status'], 'failed', report)
                    self.assertFalse(report['payload_loaded'])
                    self.assertIn(name, '\n'.join(report['errors']))

    def test_extract_rejects_traversal_duplicates_and_nonempty_destination(self):
        extract = self.module().extract_payload
        with tempfile.TemporaryDirectory() as directory:
            root = Path(directory)
            for index, names in enumerate((['assets/../../escape'], ['/assets/absolute'], ['assets/a', 'assets/a'],
                                            ['assets/A', 'assets/a'], ['assets/./a'], ['assets\\escape'])):
                with self.subTest(names=names):
                    apk, destination = root/f'bad-{index}.apk', root/f'payload-{index}'
                    with warnings.catch_warnings(), zipfile.ZipFile(apk, 'w') as archive:
                        warnings.simplefilter('ignore', UserWarning)
                        for name in names:
                            archive.writestr(name, 'bad')
                    with self.assertRaises(ValueError):
                        extract(apk, destination)
                    self.assertFalse((root/'escape').exists())
            apk = root/'good.apk'
            self.make_apk(apk)
            destination = root/'owned'
            destination.mkdir()
            (destination/'save.json').write_text('user-data')
            with self.assertRaisesRegex(ValueError, 'empty|exist'):
                extract(apk, destination)
            self.assertEqual((destination/'save.json').read_text(), 'user-data')
            extract(apk, root/'clean')
            self.assertTrue((root/'clean/project.binary').is_file())
            self.assertTrue((root/'clean/assets.sparsepck').is_file())
            self.assertFalse((root/'clean/AndroidManifest.xml').exists(), 'extract only actual APK assets')
            linked = root/'link.apk'
            with zipfile.ZipFile(linked, 'w') as archive:
                info = zipfile.ZipInfo('assets/link')
                info.create_system = 3
                info.external_attr = 0o120777 << 16
                archive.writestr(info, '../../escape')
            with self.assertRaisesRegex(ValueError, 'link'):
                extract(linked, root/'linked')

    def test_zero_exit_without_payload_marker_is_failure(self):
        module = self.module()
        for mode in ('missing_marker', 'missing_report', 'error', 'wrong_main_scene_report',
                     'missing_monza_report', 'missing_monza_runtime'):
            with self.subTest(mode=mode), tempfile.TemporaryDirectory() as directory:
                root = Path(directory)
                sdk, godot = self.fixture_tools(root)
                apk = root/'fixture.apk'
                self.make_apk(apk)
                with patch.object(module.subprocess, 'run', side_effect=self.external_tools(probe=mode)):
                    report = module.audit(apk, sdk=sdk, godot=godot, out=root/'audit')
                self.assertEqual(report['status'], 'failed', report)

    def test_success_binds_report_to_unchanged_apk_and_never_overwrites_output(self):
        module = self.module()
        with tempfile.TemporaryDirectory() as directory:
            root = Path(directory)
            sdk, godot = self.fixture_tools(root)
            apk = root/'fixture.apk'
            self.make_apk(apk)
            before = apk.read_bytes()
            with patch.object(module.subprocess, 'run', side_effect=self.external_tools()):
                report = module.audit(apk, sdk=sdk, godot=godot, out=root/'audit')
            self.assertEqual(report['status'], 'passed', report)
            self.assertEqual(report['apk_sha256'], hashlib.sha256(before).hexdigest())
            self.assertEqual(report['certificate_sha256'], CERTIFICATE)
            self.assertEqual(report['shader_sha256'], {
                name: hashlib.sha256((ROOT/'godot'/name).read_bytes()).hexdigest() for name in MONZA_SHADERS})
            self.assertEqual(report['abis'], ['armeabi-v7a', 'arm64-v8a'])
            self.assertEqual(report['android_runtime'], 'not_run')
            self.assertEqual(apk.read_bytes(), before)
            original = (root/'audit/report.json').read_bytes()
            with self.assertRaisesRegex((ValueError, FileExistsError), 'exist'):
                module.audit(apk, sdk=sdk, godot=godot, out=root/'audit')
            self.assertEqual((root/'audit/report.json').read_bytes(), original)

    def test_cli_missing_sdk_returns_nonzero_without_success_claim(self):
        self.module()
        with tempfile.TemporaryDirectory() as directory:
            root = Path(directory)
            apk = root/'fixture.apk'
            self.make_apk(apk)
            result = subprocess.run([os.sys.executable, str(ROOT/'tools/audit_android_apk.py'),
                                     '--apk', str(apk), '--sdk', str(root/'missing-sdk'),
                                     '--godot', str(root/'missing-godot'), '--out', str(root/'audit')],
                                    capture_output=True, text=True, timeout=10)
            self.assertNotEqual(result.returncode, 0)
            self.assertNotIn('APK AUDIT: PASSED', result.stdout+result.stderr)
            self.assertEqual(json.loads((root/'audit/report.json').read_text())['status'], 'failed')

    def test_real_exported_probe_rejects_lost_json_and_import_target(self):
        """Actual Godot resource ZIP fixture, NOT an APK or signature proof."""
        script = ROOT/'tools/android_payload_probe.gd'
        self.assertTrue(script.is_file(), 'external payload probe is missing')
        godot = os.environ.get('GODOT') or shutil.which('godot')
        if not godot and Path('/Applications/Godot.app/Contents/MacOS/Godot').is_file():
            godot = '/Applications/Godot.app/Contents/MacOS/Godot'
        if not godot:
            self.skipTest('Godot unavailable for SDK-free exported resource fixture')
        with tempfile.TemporaryDirectory() as directory:
            root = Path(directory)
            resource_zip = root/'synthetic-resources.zip'
            result = subprocess.run([godot, '--headless', '--path', str(ROOT/'godot'), '--export-pack',
                                     'Android TV', str(resource_zip)], capture_output=True, text=True, timeout=60)
            checker = require_module('tools.verify').check_process
            self.assertEqual(checker(result.returncode, result.stdout, result.stderr), [])
            for mode in ('intact', 'lost_json', 'lost_import', 'wrong_main_scene',
                         'lost_monza_json', 'lost_monza_map', 'lost_monza_import', 'lost_catalog'):
                with self.subTest(mode=mode):
                    payload = root/mode
                    payload.mkdir()
                    source_zip = resource_zip
                    if mode == 'wrong_main_scene':
                        source = root/'wrong-startup-source'
                        shutil.copytree(ROOT/'godot', source,
                            ignore=shutil.ignore_patterns('.godot', 'android', 'tests', 'tools', '.verification'))
                        project = source/'project.godot'
                        project.write_text(project.read_text().replace('run/main_scene="res://scenes/race_app.tscn"',
                            'run/main_scene="res://scenes/race_menu.tscn"'))
                        source_zip = root/'wrong-startup-resources.zip'
                        changed = subprocess.run([godot, '--headless', '--path', str(source), '--export-pack',
                            'Android TV', str(source_zip)], capture_output=True, text=True, timeout=60)
                        self.assertEqual(checker(changed.returncode, changed.stdout, changed.stderr), [])
                    with zipfile.ZipFile(source_zip) as archive:
                        inventory_errors = self.module().payload_entry_errors(
                            ['assets/'+name for name in archive.namelist()]+['assets/assets.sparsepck','assets/_cl_'])
                        self.assertEqual(inventory_errors, [], 'approved cold export dependency inventory must remain loadable')
                        archive.extractall(payload)
                    if mode == 'lost_json':
                        (payload/'assets/track/track_manifest.json').unlink()
                    elif mode == 'lost_import':
                        remap = (payload/'assets/track/sochi_2021.glb.import').read_text()
                        target = re.search(r'path="res://([^"]+)"', remap)[1]
                        (payload/target).unlink()
                    elif mode == 'lost_monza_json':
                        self.assertTrue((payload/'assets/track/monza_2026/track_manifest.json').is_file(),
                                        'intact export must contain Monza JSON before mutation')
                        (payload/'assets/track/monza_2026/track_manifest.json').unlink()
                    elif mode == 'lost_monza_map':
                        self.assertTrue((payload/'assets/track/monza_2026/monza_2026.glb.import').is_file(),
                                        'intact export must contain Monza import map before mutation')
                        (payload/'assets/track/monza_2026/monza_2026.glb.import').unlink()
                    elif mode == 'lost_monza_import':
                        self.assertTrue((payload/'assets/track/monza_2026/monza_2026.glb.import').is_file(),
                                        'intact export must contain Monza remap before target mutation')
                        remap = (payload/'assets/track/monza_2026/monza_2026.glb.import').read_text()
                        target = re.search(r'path="res://([^"]+)"', remap)[1]
                        (payload/target).unlink()
                    elif mode == 'lost_catalog':
                        targets = list((payload/'scripts').glob('race_tracks.gd*'))
                        self.assertTrue(targets)
                        for target in targets:
                            target.unlink()
                    report_path = root/(mode+'-report.json')
                    try:
                        result = subprocess.run([godot, '--headless', '--rendering-method', 'gl_compatibility',
                            '--path', str(payload), '--script', str(script), '--',
                            '--save-path', str(root/(mode+'-save.json')), '--report', str(report_path)],
                            cwd=payload, capture_output=True, text=True, timeout=25)
                    except subprocess.TimeoutExpired as exc:
                        self.fail('cold payload probe must reject missing dependency without hanging: '
                                  +mode+' '+str(exc.stdout)+' '+str(exc.stderr))
                    if mode == 'intact':
                        self.assertEqual(checker(result.returncode, result.stdout, result.stderr), [], result.stdout+result.stderr)
                        self.assertIn('ANDROID PAYLOAD: PASSED', result.stdout)
                        report = json.loads(report_path.read_text())
                        self.assertTrue(report['payload_loaded'])
                        self.assertEqual(report['main_scene'], 'res://scenes/race_app.tscn')
                        self.assertFalse(report['sparse_index_loaded'], 'ZIP fixture cannot claim real APK sparse evidence')
                        self.assertGreater(report['physics_frames'], 0)
                        self.assertEqual(report.get('track_ids'), ['sochi-2021', 'monza-2026'])
                        self.assertEqual(set(report.get('track_runtime', {})), {'sochi-2021', 'monza-2026'})
                    else:
                        self.assertNotEqual(result.returncode, 0, result.stdout+result.stderr)
                        self.assertNotIn('ANDROID PAYLOAD: PASSED', result.stdout)
                    self.assertFalse((payload/'project.godot').exists(), 'never run editor imports in extracted payload')
