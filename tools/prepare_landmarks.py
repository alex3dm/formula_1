"""Offline historical building footprints; no satellite tracing or length fitting."""
import json
from pathlib import Path
from tools.track.geo import to_enu
from tools.fetch_sources import _atomic_write

ROOT = Path(__file__).resolve().parents[1]


def assemble_ring(parts):
    remaining = [list(p) for p in parts]
    if not remaining or any(len(p)<2 for p in remaining):
        raise ValueError('Empty outer ways')
    result = remaining.pop(0)
    while result[-1]!=result[0]:
        for i,part in enumerate(remaining):
            if part[0]==result[-1]:
                result.extend(part[1:])
            elif part[-1]==result[-1]:
                result.extend(reversed(part[:-1]))
            else:
                continue
            remaining.pop(i)
            break
        else:
            raise ValueError('Disconnected outer ways')
    if remaining or len(result)<4:
        raise ValueError('Multiple or degenerate outer rings need explicit handling')
    return result


def main():
    origin = tuple(json.loads((ROOT/'data/reconstruction_2021.json').read_text())['origin_wgs84'])
    definitions = [
        ('bolshoy','bolshoy',[54521221],49,'Historical OSM building:height=49; roof curvature estimated'),
        ('adler-arena','adler',[54521223],25,'Historical OSM height=25; facade and roof details estimated'),
        ('iceberg','iceberg',[54521975],34,'Historical OSM height=34; blue panel rhythm and roof waves estimated'),
        ('shayba','shayba',[207619048],22.8,'Historical OSM height=22.8 m; cladding estimated'),
        ('ice-cube','adler',[54521222],20,'Height estimated from four OSM levels, not surveyed'),
        ('fisht','fisht',[254228869,254228865,254228868,254228863],69.3,
         'Estimated 69.3 m maximum; post-2016 open roof, no 2014 central closure. Original twin-wing approximation'),
        ('pit-building','pit',[250086800],18,'Paddock Club historic footprint; estimated total shell height/facade. Garage/apron extent remains to be refined'),
        ('main-grandstand','grandstand',[207638109],22,'Historical grandstand footprint; estimated stand/canopy heights and tiers'),
        ('olympic-cauldron','cauldron',[260879188],50,'Historical Singing Fountains outline; torch position within basin, curved shell and 50 m height are estimates'),
    ]
    landmarks=[]
    for sid,kind,ids,height,evidence in definitions:
        parts=[]
        for wid in ids:
            data=json.loads((ROOT/f'data/raw/osm-building-{wid}-20210926.json').read_text())
            if data['historical_epoch']!='2021-09-26T00:00:00Z':
                raise ValueError('Not the accepted historical snapshot')
            way=data['elements'][-1]
            parts.append([(p['lon'],p['lat']) for p in way['geometry']])
        ring=assemble_ring(parts)[:-1]
        footprint=[(*to_enu(lon,lat,0,origin)[:2],0) for lon,lat in ring]
        center=[(min(p[i] for p in footprint)+max(p[i] for p in footprint))/2 for i in (0,1)]+[0]
        landmarks.append(dict(id=sid,kind=kind,position_enu=center,footprint_enu=footprint,height_m=height,
            source_ids=['osm-buildings-2021','landmark-estimates-2021'],
            confidence='estimated',reference_urls=[f'https://www.openstreetmap.org/way/{wid}/history' for wid in ids],evidence=evidence))
    park=json.loads((ROOT/'data/raw/osm-park-20210926.json').read_text())
    for snapshot in park['snapshots']:
        way=snapshot['elements'][-1]
        ring=[(p['lon'],p['lat']) for p in way['geometry']]
        if ring[0]!=ring[-1]:
            raise ValueError('Historical lawn must be closed')
        footprint=[(*to_enu(lon,lat,0,origin)[:2],-.17) for lon,lat in ring[:-1]]
        center=[(min(p[i] for p in footprint)+max(p[i] for p in footprint))/2 for i in (0,1)]+[-.17]
        landmarks.append(dict(id='lawn-'+str(way['id']),kind='grass',position_enu=center,
            footprint_enu=footprint,height_m=.005,source_ids=['osm-park-2021','landmark-estimates-2021'],
            confidence='estimated',reference_urls=[f'https://www.openstreetmap.org/way/{way["id"]}/history'],
             evidence='Historical lawn footprint. Decorative base −0.17 m, flat height and plant placements are estimates, not surveyed terrain or 2021 tree positions.'))
    background=ROOT/'data/raw/osm-backgrounds-20210926.json'
    if background.is_file():
        from tools.prepare_background import prepare_background
        landmarks.extend(prepare_background(json.loads(background.read_text()),origin))
    bundle=dict(schema_version=1,historical_epoch='2021-09-26',
                snapshots=[json.loads((ROOT/f'data/raw/osm-building-{wid}-20210926.json').read_text())
                           for wid in dict.fromkeys(wid for definition in definitions for wid in definition[2])],
                fisht_relation=json.loads((ROOT/'data/raw/osm-fisht-relation-20210926.json').read_text()))
    _atomic_write(ROOT/'data/raw/osm-buildings-20210926.json',json.dumps(bundle,ensure_ascii=False,indent=2).encode())
    document=dict(schema_version=1,historical_epoch='2021-09-26',landmarks=landmarks,
                  evidence='Historical OSM footprints + original estimated shells. No proprietary reference pixels or logos. XY natural scale; local bases Z=0 provisional.')
    path=ROOT/'data/landmarks_2021.json'
    _atomic_write(path,json.dumps(document,ensure_ascii=False,indent=2).encode())
    for item in landmarks:
        points=item['footprint_enu']
        extents=[round(max(p[i] for p in points)-min(p[i] for p in points),3) for i in (0,1)]+[item['height_m']]
        print(item['id'],len(points),'source points; world extents',extents)


if __name__=='__main__':
    main()
