"""Extract tracked physical-route evidence from a real integration log."""
import argparse
import hashlib
import json
from pathlib import Path
import sys

ROOT=Path(__file__).resolve().parents[1]


def extract(log_text):
    reports={}
    for line in log_text.splitlines():
        for prefix,key in (('QA LAP: ','main'),('QA PIT: ','pit')):
            if line.startswith(prefix) and key not in reports:
                reports[key]=json.loads(line[len(prefix):])
    if set(reports)!={'main','pit'}:
        raise ValueError('Integration log must contain one QA LAP and one QA PIT report')
    if not all(report.get('completed') and not report.get('failures') and not report.get('resets')
               and not report.get('fell_through') for report in reports.values()):
        raise ValueError('Refusing to record an incomplete/failed route')
    return reports


def build(log_text,glb,manifest):
    glb=Path(glb); manifest=Path(manifest)
    manifest_data=json.loads(manifest.read_text())
    return {
        'generator_owner':'sochi_2021',
        'method':'actual TestVehicle controls and physics, --headless --fixed-fps 60; not a GPU benchmark',
        'axis_length_m':manifest_data['measured_length_m'],
        'official_length_m':manifest_data['official_length_m'],
        'glb_sha256':hashlib.sha256(glb.read_bytes()).hexdigest(),
        'manifest_sha256':hashlib.sha256(manifest.read_bytes()).hexdigest(),
        'routes':extract(log_text),
    }


def main(argv=None):
    parser=argparse.ArgumentParser(description=__doc__)
    parser.add_argument('--log',type=Path,required=True)
    parser.add_argument('--output',type=Path,required=True)
    parser.add_argument('--glb',type=Path,default=ROOT/'godot/assets/track/sochi_2021.glb')
    parser.add_argument('--manifest',type=Path,default=ROOT/'godot/assets/track/track_manifest.json')
    args=parser.parse_args(argv)
    try:
        output=args.output.absolute()
        if output.exists():
            previous=json.loads(output.read_text())
            if previous.get('generator_owner')!='sochi_2021':
                raise ValueError('Refusing to overwrite foreign evidence')
        data=build(args.log.read_text(),args.glb,args.manifest)
        output.write_text(json.dumps(data,ensure_ascii=False,indent=2))
    except (OSError,ValueError,KeyError,json.JSONDecodeError) as exc:
        print('QA EVIDENCE BLOCKED: '+str(exc),file=sys.stderr)
        return 1
    print(json.dumps({'output':str(output),'glb_sha256':data['glb_sha256'],
                      'manifest_sha256':data['manifest_sha256'],
                      'main_distance_m':data['routes']['main']['distance_m'],
                      'pit_distance_m':data['routes']['pit']['distance_m']},indent=2))
    return 0


if __name__=='__main__':
    raise SystemExit(main())
