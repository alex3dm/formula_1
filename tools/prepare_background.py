"""Historical nearby building outlines and explicitly estimated shell heights."""
from datetime import datetime
import argparse
import json
import math
from pathlib import Path
from tools.fetch_sources import _atomic_write
from tools.track.geo import to_enu

EPOCH='2021-09-26T00:00:00Z'


def prepare_background(bundle,origin):
    result=[]
    seen=set()
    cutoff=datetime.fromisoformat(EPOCH)
    for snapshot in bundle.get('snapshots',[]):
        if snapshot.get('historical_epoch')!=EPOCH:
            raise ValueError('Background geometry requires the accepted historical epoch')
        ways=[e for e in snapshot['elements'] if e.get('type')=='way']
        if len(ways)!=1:
            raise ValueError('One independently reconstructed closed way is required')
        way=ways[0]
        if way['id'] in seen or way['nodes'][0]!=way['nodes'][-1] or len(way['nodes'])<4:
            raise ValueError('Duplicate or open historical building')
        seen.add(way['id'])
        if datetime.fromisoformat(way['timestamp'])>cutoff or way.get('visible') is False:
            raise ValueError('Post-epoch/deleted building is not accepted')
        nodes={e['id']:e for e in snapshot['elements'] if e.get('type')=='node'}
        points=[]
        for nid in way['nodes'][:-1]:
            node=nodes[nid]
            if datetime.fromisoformat(node['timestamp'])>cutoff or node.get('visible') is False:
                raise ValueError('Node geometry must independently exist at the epoch')
            points.append([*to_enu(node['lon'],node['lat'],0,origin)[:2],0])
        area=abs(sum(a[0]*b[1]-b[0]*a[1] for a,b in zip(points,points[1:]+points[:1])))/2
        if area<1:
            raise ValueError('Degenerate building outline')
        tags=way.get('tags',{})
        if 'building' not in tags:
            raise ValueError('Historical object is not tagged as a building')
        reported=tags.get('height') or tags.get('building:height')
        if reported is not None:
            height=float(str(reported).removesuffix(' m').strip())
            evidence='historical OSM height tag retained; not a survey; facade/roof details estimated'
        else:
            levels=float(tags.get('building:levels',1))
            height=levels*3.2+2.0
            evidence=f'Height estimated: {levels:g} historical levels × 3.2 m + 2 m roof allowance; one level assumed if untagged. Not surveyed'
        if not math.isfinite(height) or height<=0:
            raise ValueError('Invalid historical/estimated building height')
        center=[(min(p[i] for p in points)+max(p[i] for p in points))/2 for i in (0,1)]+[0]
        result.append(dict(id=f'background-osm-{way["id"]}',kind='background',position_enu=center,
            footprint_enu=points,height_m=height,source_ids=['osm-background-2021','landmark-estimates-2021'],
            confidence='estimated',reference_urls=[f'https://www.openstreetmap.org/way/{way["id"]}/history'],
            evidence=evidence+'. Historical node XY in natural metres, provisional base Z=0. No branding or reference pixels'))
    return result


def main():
    parser=argparse.ArgumentParser(description=__doc__)
    parser.add_argument('--input',type=Path,required=True)
    parser.add_argument('--output',type=Path,required=True)
    args=parser.parse_args()
    try:
        if args.output.exists() or args.output.is_symlink():
            raise FileExistsError('Existing source bundle will not be overwritten')
        root=Path(__file__).resolve().parents[1]
        origin=tuple(json.loads((root/'data/reconstruction_2021.json').read_text())['origin_wgs84'])
        source=json.loads(args.input.read_text())
        prepared=prepare_background(source,origin)
        if not prepared:
            raise ValueError('No accepted historical background geometry')
        bundle=dict(schema_version=1,historical_epoch='2021-09-26',copyright='OpenStreetMap contributors',
            license='https://opendatacommons.org/licenses/odbl/1-0/',snapshots=source['snapshots'],
            evidence='Historical way and independently dated node versions. Current discovery coordinates are not included as 2021 geometry; heights/facades remain estimates where not tagged.')
        _atomic_write(args.output,json.dumps(bundle,ensure_ascii=False,indent=2).encode())
        print(json.dumps(dict(output=str(args.output),historical_buildings=len(prepared)),ensure_ascii=False))
    except (OSError,ValueError,KeyError) as exc:
        parser.exit(1,'BACKGROUND SOURCE BLOCKED: '+str(exc)+'\n')


if __name__=='__main__':
    main()
