"""Small, offline overlay for Godot's generated 4.7.2 Android build template.

Does not install tools, accept licenses, run Gradle or modify exporter-managed
debug/release manifests. Reinstalling the stock template requires reapplying it.
"""
import argparse
from pathlib import Path
import shutil
import struct
import sys
import xml.etree.ElementTree as ET


ANDROID = '{http://schemas.android.com/apk/res/android}'
ET.register_namespace('android', ANDROID[1:-1])
ET.register_namespace('tools', 'http://schemas.android.com/tools')


def apply_tv_overlay(build_dir: Path, banner: Path) -> None:
    # Resolve the caller's base (e.g. macOS /var -> /private/var), but not any
    # descendants: links inside the template must not redirect our writes.
    build_dir, banner = Path(build_dir).resolve(), Path(banner)
    manifest = build_dir/'src/main/AndroidManifest.xml'
    if not manifest.is_file():
        raise FileNotFoundError('Stock template manifest is missing: '+str(manifest))
    destination = build_dir/'src/main/res/drawable/tv_banner.png'
    for path in (manifest, destination):
        if any(p.is_symlink() for p in (path, *path.parents) if build_dir in p.parents):
            raise ValueError('Refusing a symlink in generated template path: '+str(path))
    data = banner.read_bytes()
    if len(data) < 33 or data[:16] != b'\x89PNG\r\n\x1a\n\x00\x00\x00\rIHDR' or struct.unpack('>II', data[16:24]) != (320, 180):
        raise ValueError('TV banner must be a 320x180 PNG')
    parser = ET.XMLParser(target=ET.TreeBuilder(insert_comments=True))
    tree = ET.parse(manifest, parser=parser)
    root = tree.getroot()
    applications = root.findall('application')
    if root.tag != 'manifest' or len(applications) != 1 or applications[0].find('activity') is None:
        raise ValueError('Expected stock Android manifest with one application and activity')
    applications[0].set(ANDROID+'banner', '@drawable/tv_banner')
    for name, required in (('android.hardware.touchscreen', 'false'),
                           ('android.hardware.gamepad', 'false'), ('android.software.leanback', 'true')):
        features = [n for n in root.findall('uses-feature') if n.get(ANDROID+'name') == name]
        if len(features) > 1:
            raise ValueError('Duplicate manifest feature: '+name)
        if features:
            feature = features[0]
        else:
            feature = ET.Element('uses-feature', {ANDROID+'name': name})
            root.insert(list(root).index(applications[0]), feature)
        feature.set(ANDROID+'required', required)
    destination.parent.mkdir(parents=True, exist_ok=True)
    shutil.copyfile(banner, destination)
    tree.write(manifest, encoding='utf-8', xml_declaration=True)


def main(argv=None):
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('--build-dir', required=True, type=Path)
    parser.add_argument('--banner', required=True, type=Path)
    args = parser.parse_args(argv)
    try:
        apply_tv_overlay(args.build_dir, args.banner)
    except (OSError, ValueError, ET.ParseError) as exc:
        print('ANDROID TV OVERLAY: FAILED — '+str(exc), file=sys.stderr)
        return 1
    print('ANDROID TV OVERLAY: applied (no build or SDK installation performed)')
    return 0


if __name__ == '__main__':
    raise SystemExit(main())
