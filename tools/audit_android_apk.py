"""Fail-closed, read-only audit of a supplied Godot 4.7.2 Android TV APK.

No SDK downloads, editor imports, signing, device connection or fallback PCK.
The Godot subprocess loads only resources extracted from this exact APK.
"""
import argparse
import hashlib
import json
import os
from pathlib import Path, PurePosixPath
import re
import stat
import struct
import subprocess
import sys
import xml.etree.ElementTree as ET
import zipfile

if __package__ in (None, ''):
    sys.path.insert(0, str(Path(__file__).resolve().parents[1]))
from tools.verify import check_process


PACKAGE = 'com.race.timeattack.tv'
ABIS = ('armeabi-v7a', 'arm64-v8a')
BUILD_TOOLS = '36.1.0'
RUNTIME_SCENES = frozenset(('race_app', 'race_menu', 'time_attack', 'main', 'track_root',
                            'test_vehicle', 'camera_rig', 'hud'))
RUNTIME_SCRIPTS = frozenset(('race_app', 'race_menu', 'main', 'test_vehicle', 'camera_rig', 'hud',
    'race_input', 'race_platform', 'race_name_keyboard',
    'race_tv_layout', 'race_touch_layout', 'race_touch_menu_layout',
    'race_touch_state', 'race_touch_controls',
    'race_records', 'race_store', 'race_file_io', 'race_route', 'race_session', 'race_tracks',
    'time_attack_controller', 'track_loader'))
RUNTIME_SHADERS = frozenset(('shaders/monza_grass_ground.gdshader', 'shaders/monza_grass_wind.gdshader'))
TRACK_TEXTURES = ('fencesteel_color', 'barrierconcrete_color', 'concrete_normal', 'roadwhite_color',
    'fencemesh_color', 'kerbred_color', 'facadeglass_color', 'facadesilver_color', 'roofwhite_color',
    'parkgrass_color', 'facadeblue_color', 'facadepaleblue_color', 'seatblue_color', 'parkpavinglight_color',
    'parkpaving_color', 'treebark_color', 'treeleaf_color', 'roadbase_color', 'asphalt_normal',
    'runoffblue_color', 'vergegreen_color')
# Frozen, reviewed Monza inventory. Never authorize paths by reading runtime JSON.
MONZA_TEXTURES = ('asphalt_normal', 'barrierconcrete_color', 'boardblack_color', 'concrete_normal',
    'fencesteel_color', 'forestbark_color', 'forestleaf_color', 'forestleaflight_color', 'kerbred_color',
    'ovalconcrete_color', 'parkgrass_color', 'pitdoor_color', 'pitfacade_color', 'pitglass_color',
    'roadbase_color', 'roadwhite_color', 'roofmetal_color', 'runoffasphalt_color',
    'runoffgravel_color', 'seatpale_color', 'seatred_color')
CAR_TEXTURES = ('wheels_mat_BaseColor.jpg', 'wheels_mat_Metallic-wheels_mat_Roughness.png', 'wheels_mat_Normal.png',
    'bottom_details_mat_BaseColor.jpg', 'bottom_details_mat_Metallic-bottom_details_mat_Roughness.png',
    'bottom_details_mat_Normal.png', 'body_mat_BaseColor.jpg', 'body_mat_Metallic-body_mat_Roughness.png',
    'body_mat_Normal.png', 'glass_details_mat_BaseColor-glass_details_mat_Alpha.png',
    'glass_details_mat_Metallic-glass_details_mat_Roughness.png', 'glass_details_mat_Emissive.jpg',
    'glass_details_mat_Normal.png', 'interior_mat_BaseColor.jpg',
    'interior_mat_Metallic-interior_mat_Roughness.png', 'interior_mat_Normal.png')
RUNTIME_ASSETS = frozenset(('assets/track/sochi_2021.glb', 'assets/cars/mclaren_mp45.glb',
    'assets/track/monza_2026/monza_2026.glb',
    *('assets/track/monza_2026/monza_2026_monza_'+name+'.png' for name in MONZA_TEXTURES),
    *('assets/track/sochi_2021_sochi_'+name+'.png' for name in TRACK_TEXTURES),
    *('assets/cars/mclaren_mp45_'+name for name in CAR_TEXTURES)))


def _approved_payload_entry(path):
    """A release-specific inventory contract, independent of source-tree files."""
    if not path or path.endswith('/'):
        return True  # Empty directory entries cannot carry extra content.
    if path in {'project.binary', 'assets.sparsepck', '_cl_', '.godot/global_script_class_cache.cfg',
                '.godot/uid_cache.bin', '.godot/extension_list.cfg',
                'assets/track/track_manifest.json', 'assets/track/monza_2026/track_manifest.json',
                'assets/legal/third_party_notices.txt'}:
        return True
    if path in {p+suffix for p in RUNTIME_ASSETS for suffix in ('', '.import', '.remap')}:
        return True
    if path in {'scripts/'+name+suffix for name in RUNTIME_SCRIPTS for suffix in ('.gd', '.gdc', '.gd.remap')}:
        return True
    if path in RUNTIME_SHADERS:
        return True
    if path in {'scenes/'+name+suffix for name in RUNTIME_SCENES for suffix in ('.tscn', '.tscn.remap')}:
        return True
    imported = re.fullmatch(r'\.godot/imported/(.+)-[0-9a-f]{32}\.(scn|(?:s3tc\.|etc2\.|bptc\.|astc\.)?ctex)', path)
    if imported:
        return any(PurePosixPath(p).name == imported[1] and
                   (p.endswith('.glb') == (imported[2] == 'scn')) for p in RUNTIME_ASSETS)
    exported = re.fullmatch(r'\.godot/exported/\d+/export-[0-9a-f]{32}-(.+)\.scn', path)
    return bool(exported and exported[1] in RUNTIME_SCENES)


def _xmltree(text):
    """Read aapt2's indented tree, preserving attribute/intent-filter ownership."""
    root = ET.Element('dump')
    stack = [(-1, root)]
    for line in text.splitlines():
        element = re.match(r'^(\s*)E: ([\w-]+)(?:\s|$)', line)
        if element:
            indent = len(element[1].expandtabs(4))
            while stack[-1][0] >= indent:
                stack.pop()
            node = ET.SubElement(stack[-1][1], element[2])
            stack.append((indent, node))
            continue
        attribute = re.match(r'^\s*A: ([^\s(=]+)(?:\(0x[0-9a-fA-F]+\))?=(.*)$', line)
        if attribute:
            name = attribute[1]
            namespace = 'http://schemas.android.com/apk/res/android:'
            if name.startswith(namespace):
                name = 'android:'+name.removeprefix(namespace)
            value = attribute[2].strip()
            if value.startswith('"'):
                value = json.JSONDecoder().raw_decode(value)[0]
            elif re.fullmatch(r'\(type 0x[0-9a-fA-F]+\)0x[0-9a-fA-F]+', value):
                value = str(int(value.split(')0x', 1)[1], 16))
            elif re.fullmatch(r'0x[0-9a-fA-F]+', value):
                value = str(int(value, 16))
            stack[-1][1].set(name, value)
    return root


def _true(node, attribute, default=True):
    return node.get(attribute, '1' if default else '0') not in ('0', 'false')


def _activity_name(name):
    return PACKAGE+name if name.startswith('.') else PACKAGE+'.'+name if '.' not in name else name


def manifest_errors(badging: str, xmltree: str, permissions: str) -> list[str]:
    errors = []
    checks = ((r"(?m)^package: name='com\.race\.timeattack\.tv'(?:\s|$)", 'package ID'),
              (r"(?m)^(?:sdkVersion|minSdkVersion):'24'$", 'min SDK 24'),
              (r"(?m)^targetSdkVersion:'36'$", 'target SDK 36'),
              (r"(?m)^application-label:'Race: Time Attack'$", 'application label'))
    for pattern, description in checks:
        if not re.search(pattern, badging):
            errors.append('Manifest: wrong/missing '+description)
    try:
        manifest = _xmltree(xmltree).find('manifest')
    except (ValueError, IndexError):
        manifest = None
    if manifest is None or manifest.get('package') != PACKAGE:
        return errors+['Manifest: malformed XML tree or package mismatch']
    sdk = manifest.find('uses-sdk')
    if sdk is None or sdk.get('android:minSdkVersion') != '24' or sdk.get('android:targetSdkVersion') != '36':
        errors.append('Manifest: compiled min/target SDK mismatch')
    features = manifest.findall('uses-feature')
    for name, required in (('android.hardware.touchscreen', False), ('android.hardware.gamepad', False),
                           ('android.software.leanback', True)):
        found = [n for n in features if n.get('android:name') == name]
        if len(found) != 1 or _true(found[0], 'android:required') != required:
            errors.append('Manifest: wrong/missing feature '+name)
    if not any(n.get('android:glEsVersion') == '196608' and _true(n, 'android:required') for n in features):
        errors.append('Manifest: GLES 3 required feature missing')
    if any(n.get('android:name', '').startswith('android.hardware.vulkan.') and _true(n, 'android:required') for n in features):
        errors.append('Manifest: Vulkan must not be required')
    app = manifest.find('application')
    if app is None:
        return errors+['Manifest: application missing']
    if not _true(app, 'android:enabled'):
        errors.append('Manifest: application disabled')
    if not re.fullmatch(r'@0x[0-9a-fA-F]+', app.get('android:banner', '')):
        errors.append('Manifest: application banner resource missing')
    metadata = {n.get('android:name'): n.get('android:value') for n in app.findall('meta-data')}
    if metadata.get('org.godotengine.rendering.method') != 'gl_compatibility':
        errors.append('Manifest: native Godot renderer must be gl_compatibility')
    activities = {_activity_name(n.get('android:name', '')): n for n in app.findall('activity')}
    launchers = []
    for candidate in [*app.findall('activity'), *app.findall('activity-alias')]:
        for intent in candidate.findall('intent-filter'):
            actions = {n.get('android:name') for n in intent.findall('action')}
            categories = {n.get('android:name') for n in intent.findall('category')}
            if 'android.intent.action.MAIN' in actions and 'android.intent.category.LEANBACK_LAUNCHER' in categories:
                launchers.append(candidate)
            if 'android.intent.category.HOME' in categories:
                errors.append('Manifest: game must not replace the system HOME launcher')
    if len(launchers) != 1:
        errors.append('Manifest: exactly one MAIN + LEANBACK_LAUNCHER intent-filter required')
    else:
        launcher = launchers[0]
        target = activities.get(_activity_name(launcher.get('android:targetActivity', launcher.get('android:name', ''))))
        if not _true(launcher, 'android:exported', False) or not _true(launcher, 'android:enabled') or target is None:
            errors.append('Manifest: TV launcher is not exported/enabled or targets no activity')
        elif not _true(target, 'android:enabled') or target.get('android:screenOrientation') != '0':
            errors.append('Manifest: launcher target must be enabled landscape activity')
    used = set(re.findall(r"(?m)^uses-permission(?:-sdk-\d+)?: (?:name=)?'([^']+)'", permissions))
    if used != {'android.permission.INTERNET'}:
        errors.append('Manifest: expected only loopback INTERNET permission; got '+', '.join(sorted(used)))
    return errors


def payload_entry_errors(names: list[str]) -> list[str]:
    errors = []
    entries = set(names)
    for name in ('assets/project.binary', 'assets/assets.sparsepck', 'assets/_cl_',
                 'assets/assets/track/track_manifest.json',
                 'assets/assets/track/monza_2026/track_manifest.json',
                 'assets/assets/legal/third_party_notices.txt',
                 *('assets/'+path for path in sorted(RUNTIME_SHADERS))):
        if name not in entries:
            errors.append('Payload: missing '+name)
    for resource in ('scenes/race_app.tscn', 'assets/track/sochi_2021.glb',
                     'assets/track/monza_2026/monza_2026.glb', 'assets/cars/mclaren_mp45.glb'):
        if not any('assets/'+resource+suffix in entries for suffix in ('', '.remap', '.import')):
            errors.append('Payload: missing resource/remap '+resource)
        elif resource.endswith('.glb') and 'assets/'+resource not in entries:
            target = r'assets/\.godot/imported/'+re.escape(PurePosixPath(resource).name)+r'-[0-9a-f]{32}\.scn'
            if not any(re.fullmatch(target, name) for name in entries):
                errors.append('Payload: missing imported model target '+resource)
    if not any('assets/scripts/race_tracks'+suffix in entries for suffix in ('.gd', '.gdc', '.gd.remap')):
        errors.append('Payload: missing trusted circuit catalog')
    for name in names:
        if not name.startswith('assets/'):
            continue
        relative = name.removeprefix('assets/')
        lower = relative.lower()
        parts = PurePosixPath(lower).parts
        if (any(p in {'tests', 'tools', 'android', '.backups', '.verification', '.git', 'raw', '.gradle', 'screenshots'} for p in parts)
                or lower.startswith(('.godot/editor/', 'assets/cars/mercedes', 'assets/cars/mclaren-mp45-formula-1/'))
                or lower.endswith(('.blend', '.blend1', '.bak', '.log', '.keystore', '.jks', '.pck', '.zip'))
                or lower in {'project.godot', 'override.cfg'} or not _approved_payload_entry(relative)):
            errors.append('Payload: forbidden entry '+name)
    return errors


def _zip_entries(archive):
    entries = archive.infolist()
    seen = set()
    total = 0
    for info in entries:
        name = info.filename
        parts = name.rstrip('/').split('/')
        if not name or name.startswith('/') or '\\' in name or ':' in name or any(p in {'', '.', '..'} for p in parts):
            raise ValueError('Unsafe ZIP path: '+name)
        key = name.rstrip('/').casefold()
        if key in seen:
            raise ValueError('Duplicate/case-colliding ZIP entry: '+name)
        seen.add(key)
        mode = info.external_attr >> 16
        if stat.S_ISLNK(mode):
            raise ValueError('ZIP symlink is forbidden: '+name)
        total += info.file_size
        if total > 2*1024**3 or info.file_size > 1024**3:
            raise ValueError('ZIP exceeds audit extraction size limit')
    return entries


def extract_payload(apk: Path, destination: Path) -> None:
    destination = Path(destination)
    if destination.is_symlink() or (destination.exists() and (not destination.is_dir() or any(destination.iterdir()))):
        raise ValueError('Payload destination must not exist or must be an empty directory')
    with zipfile.ZipFile(apk) as archive:
        entries = _zip_entries(archive)  # Validate every ZIP entry before any write.
        destination.mkdir(parents=True, exist_ok=True)
        for info in entries:
            if not info.filename.startswith('assets/') or info.is_dir():
                continue
            path = destination/info.filename.removeprefix('assets/')
            if not path.resolve().is_relative_to(destination.resolve()):
                raise ValueError('Payload path escaped extraction directory')
            path.parent.mkdir(parents=True, exist_ok=True)
            with archive.open(info) as source, path.open('xb') as target:
                while chunk := source.read(1024*1024):
                    target.write(chunk)


def _sha256(path):
    with Path(path).open('rb') as stream:
        return hashlib.file_digest(stream, 'sha256').hexdigest()


def _run(command, *, cwd, out, label, timeout=60):
    try:
        result = subprocess.run([str(p) for p in command], cwd=cwd, capture_output=True, text=True, timeout=timeout)
    except subprocess.TimeoutExpired as exc:
        decode = lambda s: s.decode(errors='replace') if isinstance(s, bytes) else (s or '')
        result = subprocess.CompletedProcess(command, 124, decode(exc.stdout), decode(exc.stderr)+'\nERROR: tool timeout')
    except OSError as exc:
        result = subprocess.CompletedProcess(command, 1, '', str(exc))
    (out/(label+'.stdout.log')).write_text(result.stdout)
    (out/(label+'.stderr.log')).write_text(result.stderr)
    (out/(label+'.process.json')).write_text(json.dumps({'command': [str(p) for p in command],
        'returncode': result.returncode, 'stdout': label+'.stdout.log', 'stderr': label+'.stderr.log'}, indent=2))
    errors = check_process(result.returncode, result.stdout, result.stderr)
    if errors:
        raise ValueError(label+': '+'; '.join(errors))
    return result.stdout+('\n' if result.stdout and result.stderr else '')+result.stderr


def _command_line(data):
    if len(data) < 4 or len(data) > 1024**2:
        raise ValueError('APK command line missing or oversized')
    count, offset, args = struct.unpack_from('<I', data)[0], 4, []
    if count > 1000:
        raise ValueError('APK command line count invalid')
    for _ in range(count):
        if offset+4 > len(data):
            raise ValueError('APK command line truncated')
        size = struct.unpack_from('<I', data, offset)[0]
        offset += 4
        if offset+size > len(data):
            raise ValueError('APK command line argument truncated')
        args.append(data[offset:offset+size].decode('utf-8'))
        offset += size
    if offset != len(data) or '--fullscreen' not in args:
        raise ValueError('APK immersive --fullscreen flag missing or command line malformed')
    if any(a.split('=')[0] in {'--remote-fs', '--remote-debug', '--main-pack', '--path', '--script', '--editor'} for a in args):
        raise ValueError('APK must be self-contained, without remote/source/pack overrides')
    return args


def audit(apk: Path, *, sdk: Path, godot: Path, out: Path) -> dict:
    apk, sdk, godot, out = (Path(p).absolute() for p in (apk, sdk, godot, out))
    out.mkdir(parents=True, exist_ok=False)  # Never overwrite another run, even an empty one.
    report = {'status': 'failed', 'errors': [], 'payload_loaded': False, 'android_runtime': 'not_run',
              'apk': str(apk), 'logs': str(out), 'package_id': PACKAGE, 'abis': [], 'tool_versions': {}}
    try:
        if not apk.is_file() or apk.stat().st_size == 0:
            raise ValueError('APK is missing or empty')
        before = _sha256(apk)
        report['apk_sha256'] = before
        with zipfile.ZipFile(apk) as archive:
            entries = _zip_entries(archive)
            errors = payload_entry_errors([n.filename for n in entries])
            native = {PurePosixPath(n.filename).parts[1] for n in entries
                      if n.filename.startswith('lib/') and n.filename.endswith('.so')}
            if native != set(ABIS):
                errors.append('APK must contain exactly ARM32/ARM64 native libraries')
            for abi in ABIS:
                name = 'lib/'+abi+'/libgodot_android.so'
                if name not in archive.namelist() or archive.getinfo(name).file_size == 0:
                    errors.append('APK has no nonempty '+name)
            if errors:
                raise ValueError('; '.join(errors))
            project = Path(__file__).resolve().parents[1]/'godot'
            shader_hashes = {}
            for path in sorted(RUNTIME_SHADERS):
                entry = archive.getinfo('assets/'+path)
                expected = (project/path).read_bytes()
                if entry.file_size != len(expected) or archive.read(entry) != expected:
                    raise ValueError('Payload: '+entry.filename+' differs from the checkout shader')
                shader_hashes[path] = hashlib.sha256(expected).hexdigest()
            report['shader_sha256'] = shader_hashes
            report['abis'] = list(ABIS)
            report['command_line'] = _command_line(archive.read('assets/_cl_'))
            banner = archive.read('res/drawable/tv_banner.png')
            if len(banner) < 33 or banner[:8] != b'\x89PNG\r\n\x1a\n' or struct.unpack('>II', banner[16:24]) != (320, 180):
                raise ValueError('APK TV banner must be nonempty PNG 320x180')
            (out/'inventory.json').write_text(json.dumps([{'name': n.filename, 'size': n.file_size} for n in entries], indent=2))
        tools = sdk/'build-tools'/BUILD_TOOLS
        for path in (tools/'apksigner', tools/'aapt2', tools/'zipalign', godot):
            if not path.is_file() or not os.access(path, os.X_OK):
                raise ValueError('Required executable missing: '+str(path))
        for neighbor in (godot.with_suffix('.pck'), Path(str(godot)+'.pck')):
            if neighbor.exists():
                raise ValueError('Refusing Godot sibling PCK fallback: '+str(neighbor))
        engine_version = _run([godot, '--version'], cwd=out, out=out, label='godot-version').strip()
        if not engine_version.startswith('4.7.2.stable.'):
            raise ValueError('Payload requires matching Godot 4.7.2-stable, got '+engine_version)
        report['tool_versions']['godot'] = engine_version
        for name in ('apksigner', 'aapt2'):
            report['tool_versions'][name] = _run([tools/name, 'version'], cwd=out, out=out, label=name+'-version').strip()
        report['tool_versions']['build_tools'] = BUILD_TOOLS
        signature = _run([tools/'apksigner', 'verify', '--verbose', '--print-certs', apk], cwd=out, out=out, label='signature')
        certificates = re.findall(r'(?im)^Signer #\d+ certificate SHA-256 digest: ([0-9a-f:]+)\s*$', signature)
        if (not re.search(r'(?m)^Verifies\s*$', signature) or len(certificates) != 1
                or not re.search(r'(?m)^Number of signers: 1\s*$', signature)
                or not re.fullmatch(r'[0-9a-fA-F]{64}', certificates[0].replace(':', ''))):
            raise ValueError('APK signature proof or single certificate SHA-256 missing')
        report['certificate_sha256'] = certificates[0].replace(':', '').lower()
        badging = _run([tools/'aapt2', 'dump', 'badging', apk], cwd=out, out=out, label='badging')
        xmltree = _run([tools/'aapt2', 'dump', 'xmltree', apk, '--file', 'AndroidManifest.xml'], cwd=out, out=out, label='manifest')
        permissions = _run([tools/'aapt2', 'dump', 'permissions', apk], cwd=out, out=out, label='permissions')
        errors = manifest_errors(badging, xmltree, permissions)
        if errors:
            raise ValueError('; '.join(errors))
        resources = _run([tools/'aapt2', 'dump', 'resources', apk], cwd=out, out=out, label='resources')
        banner_id = _xmltree(xmltree).find('manifest/application').get('android:banner')[1:].lower()
        blocks = re.split(r'(?m)^\s*(?=resource 0x)', resources)
        if not any(re.match(r'resource '+re.escape(banner_id)+r'\s+(?:\S+:)?drawable/tv_banner(?:\s|$)', block)
                   and 'res/drawable/tv_banner.png' in block for block in blocks):
            raise ValueError('Manifest banner does not resolve to the shipped tv_banner PNG')
        alignment = _run([tools/'zipalign', '-c', '-P', '16', '-v', '4', apk], cwd=out, out=out, label='zipalign')
        if 'Verification successful' not in alignment:
            raise ValueError('zipalign success proof missing')
        payload = out/'payload'
        extract_payload(apk, payload)
        probe_report = out/'payload-report.json'
        probe = Path(__file__).with_name('android_payload_probe.gd').resolve()
        output = _run([godot, '--headless', '--rendering-method', 'gl_compatibility', '--path', payload,
                       '--script', probe, '--', '--save-path', out/'probe-save.json', '--report', probe_report],
                      cwd=payload, out=out, label='payload', timeout=45)
        if not re.search(r'(?m)^ANDROID PAYLOAD: PASSED\s*$', output) or not probe_report.is_file():
            raise ValueError('Payload success marker/report missing')
        loaded = json.loads(probe_report.read_text())
        expected = {'payload_loaded': True, 'sparse_index_loaded': True, 'android_tv': True,
                    'track_ids': ['sochi-2021', 'monza-2026'],
                    'main_scene': 'res://scenes/race_app.tscn',
                    'effective_renderer': 'gl_compatibility', 'application_name': 'Race: Time Attack',
                    'viewport': [1920, 1080], 'fullscreen': True, 'phase': 'roll_in',
                    'payload_root': str(payload.resolve()), 'android_runtime': 'not_run'}
        if any(loaded.get(k) != v for k, v in expected.items()) or any(
                not isinstance(loaded.get(k), (int, float)) or loaded[k] <= 0
                for k in ('physics_frames', 'mesh_count', 'material_count', 'texture_count')):
            raise ValueError('Payload report does not prove exported TV settings/resources/physics')
        circuits = loaded.get('track_runtime')
        if not isinstance(circuits, dict) or set(circuits) != {'sochi-2021', 'monza-2026'}:
            raise ValueError('Payload report must prove both exported circuit runtimes')
        for track_id, state in circuits.items():
            if (not isinstance(state, dict) or state.get('track_id') != track_id
                    or state.get('phase') != 'roll_in' or not isinstance(state.get('physics_frames'), (int, float))
                    or state['physics_frames'] <= 0):
                raise ValueError('Payload report has invalid circuit runtime: '+track_id)
        if _sha256(apk) != before:
            raise ValueError('APK changed during audit; hashes/signature no longer bind the same bytes')
        report.update(status='passed', payload_loaded=True, payload_report=str(probe_report))
    except (OSError, ValueError, KeyError, zipfile.BadZipFile, struct.error) as exc:
        report['errors'].append(str(exc))
    (out/'report.json').write_text(json.dumps(report, ensure_ascii=False, indent=2)+'\n')
    return report


def main(argv=None):
    parser = argparse.ArgumentParser(description=__doc__)
    for name in ('apk', 'sdk', 'godot', 'out'):
        parser.add_argument('--'+name, required=True, type=Path)
    args = parser.parse_args(argv)
    try:
        report = audit(args.apk, sdk=args.sdk, godot=args.godot, out=args.out)
    except (OSError, ValueError) as exc:
        print('APK AUDIT: FAILED — '+str(exc), file=sys.stderr)
        return 1
    if report['status'] != 'passed':
        print('APK AUDIT: FAILED — '+'; '.join(report['errors']), file=sys.stderr)
        return 1
    print('APK AUDIT: PASSED (payload load on desktop; Android runtime not run)')
    print('Report: '+str(args.out.absolute()/'report.json'))
    return 0


if __name__ == '__main__':
    raise SystemExit(main())
