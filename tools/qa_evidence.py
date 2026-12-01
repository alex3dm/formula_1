"""Extract tracked physical-route evidence from a real integration log."""
import argparse
import hashlib
import json
import math
from pathlib import Path
import sys

ROOT=Path(__file__).resolve().parents[1]
if str(ROOT) not in sys.path:
    sys.path.insert(0,str(ROOT))
from tools.track.circuits import circuit_spec


def extract(log_text, *, track_id="sochi-2021"):
    circuit_spec(track_id)
    reports={}
    for line in log_text.splitlines():
        for prefix,key in (('QA LAP: ','main'),('QA PIT: ','pit')):
            if line.startswith(prefix):
                report=json.loads(line[len(prefix):])
                if not isinstance(report,dict):
                    raise ValueError('Malformed physical route report')
                if report.get('track_id','sochi-2021')==track_id and key not in reports:
                    reports[key]=report
    if set(reports)!={'main','pit'}:
        raise ValueError('Integration log must contain QA LAP and QA PIT for '+track_id)
    if not all(report.get('completed') and not report.get('failures') and not report.get('resets')
               and not report.get('fell_through') for report in reports.values()):
        raise ValueError('Refusing to record an incomplete/failed route')
    return reports


def build(log_text,glb,manifest):
    glb=Path(glb); manifest=Path(manifest)
    manifest_data=json.loads(manifest.read_text())
    track_id=manifest_data.get('circuit_id')
    spec=circuit_spec(track_id)
    if (manifest_data.get('schema_version')!=1 or manifest_data.get('units')!='m'
            or manifest_data.get('generator_owner')!=spec.owner
            or manifest_data.get('official_length_m')!=spec.official_length_m
            or not isinstance(manifest_data.get('measured_length_m'),(int,float))
            or not math.isfinite(manifest_data['measured_length_m']) or manifest_data['measured_length_m']<=0):
        raise ValueError('Invalid or mismatched metric manifest identity')
    return {
        'generator_owner':spec.owner,
        'track_id':track_id,
        'method':'actual TestVehicle controls and physics, --headless --fixed-fps 60; not a GPU benchmark',
        'axis_length_m':manifest_data['measured_length_m'],
        'official_length_m':manifest_data['official_length_m'],
        'glb_sha256':hashlib.sha256(glb.read_bytes()).hexdigest(),
        'manifest_sha256':hashlib.sha256(manifest.read_bytes()).hexdigest(),
        'car_sha256':hashlib.sha256((ROOT/'godot/assets/cars/mclaren_mp45.glb').read_bytes()).hexdigest(),
        'routes':extract(log_text,track_id=track_id),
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
        data=build(args.log.read_text(),args.glb,args.manifest)
        if output.exists():
            previous=json.loads(output.read_text())
            if previous.get('generator_owner')!=data['generator_owner'] or previous.get('track_id','sochi-2021')!=data['track_id']:
                raise ValueError('Refusing to overwrite foreign evidence')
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
