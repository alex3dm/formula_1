"""Pure, source-derived exchange data; Blender's standard exporter rotates GLB."""
from bisect import bisect_right
import math
from tools.track.model import sample_sections
from tools.track.circuits import circuit_spec


def enu_to_godot(value):
    return [value[0],value[2],-value[1]]


def _position_at(path,distance):
    cumulative=[0.0]
    for a,b in zip(path.stations,path.stations[1:]):
        cumulative.append(cumulative[-1]+math.dist(a.position_enu,b.position_enu))
    i=min(bisect_right(cumulative,distance)-1,len(path.stations)-2)
    a,b=path.stations[i:i+2]
    t=(distance-cumulative[i])/(cumulative[i+1]-cumulative[i])
    return [x+(y-x)*t for x,y in zip(a.position_enu,b.position_enu)]


def _samples(path):
    return [dict(s_m=s.s_m,position=enu_to_godot(s.center),forward=enu_to_godot(s.tangent),
                 left=enu_to_godot(s.left),up=enu_to_godot(s.up),
                 left_width_m=s.left_width_m,right_width_m=s.right_width_m)
            for s in sample_sections(path,2)]


def build_manifest(track,landmarks,sources):
    expected=[]
    for item in landmarks:
        footprint=item.footprint_enu
        extents=[max(p[i] for p in footprint)-min(p[i] for p in footprint) for i in (0,1)]
        expected.append(dict(id=item.id,position=enu_to_godot(item.position_enu),
                             extents=[extents[0],item.height_m,extents[1]]))
    return dict(schema_version=1,generator_owner=circuit_spec(track.circuit_id).owner,circuit_id=track.circuit_id,
        historical_epoch=track.historical_epoch,units=track.units,official_length_m=track.official_length_m,
        measured_length_m=track.main.length_m,
        source_hashes={s['id']:s['sha256'] for s in sources.get('sources',[])
                       if s.get('review_status')=='approved' and s.get('sha256')},
        spawn_position=enu_to_godot(track.spawn['position_enu']),
        spawn_forward=enu_to_godot(track.spawn['forward_enu']),
        route_samples=_samples(track.main),pit_samples=_samples(track.pit),
        turns=[dict(id=t.id,s_m=t.s_m,position=enu_to_godot(_position_at(track.main,t.s_m))) for t in track.turns],
        landmarks=expected,
        line_annotations={k:track.spawn[k] for k in ('start_line_s_m','control_line_s_m') if k in track.spawn},
        reconstruction_status='estimated; source uncertainty documented; not a laser scan')
