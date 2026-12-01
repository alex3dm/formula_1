"""Real-render benchmark launcher and auditable frame statistics (not headless)."""
import argparse
import hashlib
import json
import math
from pathlib import Path
import statistics
import sys

ROOT=Path(__file__).resolve().parents[1]
if str(ROOT) not in sys.path:
    sys.path.insert(0,str(ROOT))
from tools.verify import _engine, check_process, run_logged_process
from tools.track.circuits import circuit_spec


def frame_statistics(frame_times_us):
    values=sorted(frame_times_us)
    if not values or any(not math.isfinite(v) or v<=0 for v in values):
        raise ValueError('Positive, finite actual frame intervals are required')
    median=statistics.median(values)/1000
    p95=values[math.ceil(len(values)*.95)-1]/1000
    stalls=[value for value in values if value>100000]
    return dict(frames=len(values),median_ms=median,p95_ms=p95,median_fps=1000/median,
                p95_equivalent_fps=1000/p95,percentile_definition='nearest-rank',
                mean_fps=len(values)*1000000/sum(values),max_ms=values[-1]/1000,
                stalls_over_100ms=len(stalls),stall_time_seconds=sum(stalls)/1000000)


def report_errors(report, *, expected_track_id="sochi-2021"):
    errors=[]
    try:
        spec=circuit_spec(expected_track_id)
    except ValueError:
        return ['unknown expected track']
    requirements={
        'track identity':report.get('track_id','sochi-2021')==expected_track_id,
        'generator_owner':report.get('generator_owner')==spec.owner,
        'completed':report.get('completed') is True,
        'warmup':report.get('warmup_seconds',0)>=60,
        'duration':report.get('measurement_seconds',0)>=600,
        'resolution':report.get('internal_resolution')==[1920,1080],
        'real display':report.get('display_server') not in (None,'headless'),
        'mobile renderer':report.get('renderer')=='mobile',
        'driving failures':report.get('failures')==[],
        'no resets':report.get('resets')==0,
        'no fall':report.get('fell_through') is False,
        'physical laps':report.get('completed_laps',0)>=2,
        'physical distance':report.get('distance_m',0)>10000,
        'peak process memory':isinstance(report.get('peak_process_memory_bytes'),(int,float)) and report['peak_process_memory_bytes']>0,
        'real-time physics':report.get('time_scale')==1.0 and report.get('physics_ticks_per_second')==60,
        'VSync enabled':isinstance(report.get('vsync_mode'),int) and report['vsync_mode']!=0,
        'uncapped frame limit':report.get('max_fps')==0,
        'final window drawable':isinstance(report.get('final_window_state'),dict)
            and report['final_window_state'].get('can_draw') is True,
    }
    errors.extend(name for name,valid in requirements.items() if not valid)
    segments=report.get('camera_segments',[])
    if len(segments)!=3 or [s.get('mode') for s in segments]!=[0,1,2]:
        errors.append('all three camera segments are required')
    for segment in segments:
        if segment.get('seconds',0)<199.9:
            errors.append('each camera requires 200 seconds')
        try:
            frame_statistics(segment.get('frame_times_us',[]))
            if abs(sum(segment['frame_times_us'])/1000000-segment.get('seconds',0))>0.00001:
                errors.append('camera duration does not match captured frame intervals')
        except ValueError:
            errors.append('camera contains no valid frame timings')
    return errors


def run_engine(command, *, cwd, log, timeout):
    """Write as the child runs; a timeout must not swallow its last diagnostics."""
    return run_logged_process(command,cwd=cwd,log=log,timeout=timeout)


def main(argv=None):
    parser=argparse.ArgumentParser(description=__doc__)
    parser.add_argument('--track',choices=('sochi-2021','monza-2026'),default='sochi-2021')
    parser.add_argument('--seconds',type=float,default=600)
    parser.add_argument('--warmup',type=float,default=60)
    parser.add_argument('--report',type=Path,required=True)
    args=parser.parse_args(argv)
    spec=circuit_spec(args.track)
    if not args.report.is_absolute() or args.seconds<=0 or args.warmup<0:
        parser.error('Use positive seconds, nonnegative warmup and an absolute report path')
    try:
        godot=_engine('GODOT','godot','/Applications/Godot.app/Contents/MacOS/Godot')
    except FileNotFoundError as exc:
        print(exc,file=sys.stderr)
        return 1
    command=[godot,'--path','godot','--script','res://tools/benchmark_route.gd','--',
             '--track',args.track,'--seconds',str(args.seconds),'--warmup',str(args.warmup),'--report',str(args.report)]
    log=args.report.with_suffix('.log')
    if args.report.is_file():
        previous=json.loads(args.report.read_text())
        if previous.get('generator_owner')!=spec.owner or previous.get('track_id','sochi-2021')!=args.track:
            parser.error('Refusing to overwrite a foreign report')
    elif log.exists():
        parser.error('Existing log without an owned report; choose a new output name')
    args.report.parent.mkdir(parents=True,exist_ok=True)
    result=run_engine(command,cwd=ROOT,log=log,timeout=args.seconds+args.warmup+180)
    errors=check_process(result.returncode,result.stdout,result.stderr)
    if errors or not args.report.is_file():
        print('BENCHMARK: FAILED '+str(errors)+'; '+str(log),file=sys.stderr)
        return 1
    report=json.loads(args.report.read_text())
    # This launcher has exactly one child. Kernel high-water RSS, not Godot's
    # allocator counters or a guessed multiple of current memory.
    try:
        import resource
        rss=resource.getrusage(resource.RUSAGE_CHILDREN).ru_maxrss
        report['peak_process_memory_bytes']=rss*(1 if sys.platform=='darwin' else 1024)
        report['peak_memory_method']='kernel RUSAGE_CHILDREN ru_maxrss; single Godot child, full process lifetime'
    except ImportError:
        report['peak_process_memory_bytes']=None
        report['peak_memory_method']='unavailable on this launcher platform'
    base=Path('godot/assets/track') if args.track=='sochi-2021' else Path('godot/assets/track')/spec.owner
    for relative in [str(base/spec.asset_name),str(base/'track_manifest.json'),'godot/assets/cars/mclaren_mp45.glb']:
        report.setdefault('asset_sha256',{})[relative]=hashlib.sha256((ROOT/relative).read_bytes()).hexdigest()
    frames=[]
    for segment in report['camera_segments']:
        segment['statistics']=frame_statistics(segment['frame_times_us'])
        frames.extend(segment['frame_times_us'])
    report['statistics']=frame_statistics(frames)
    errors=report_errors(report,expected_track_id=args.track)
    report['full_protocol_passed']=not errors
    report['protocol_errors']=errors
    args.report.write_text(json.dumps(report,ensure_ascii=False,indent=2))
    print(json.dumps({k:report[k] for k in ['statistics','peak_process_memory_bytes','full_protocol_passed','protocol_errors']},indent=2))
    # Short real smoke runs are valid tooling checks, never a passed 600s report.
    return 1 if errors else 0


if __name__=='__main__':
    raise SystemExit(main())
