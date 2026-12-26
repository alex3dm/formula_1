"""Original Monza shells/dressing on accepted OSM, with estimated dimensions.

Only the environment layer is replaced. Historic oval ribbons are visual:
they never become a second race route or a ground-level collision wall.
"""
import json
import math
from pathlib import Path
import random

import bpy
from mathutils import Vector
from mathutils.kdtree import KDTree

from tools.blender.environment import _frame, _inside
from tools.blender.infrastructure import _wall_box, load_infrastructure
from tools.blender.materials import MONZA_PALETTE
from tools.blender import monza_straight
from tools.blender.monza_terrain import build_monza_ground
from tools.blender.scene_helpers import collection, mesh_object, owned_material, replace_generated, scene_owner, tag
from tools.prepare_monza import ordered_route
from tools.track.model import SURFACE_SPACING_M, sample_sections
from tools.track.monza_heightmap import HEIGHTMAP_PATH, load_heightmap

ROOT = Path(__file__).resolve().parents[2]
ESTIMATES = ['monza-environment-estimates-2026']
TREES_PER_GROVE = 24


def load_layout(root: Path = ROOT) -> dict:
    root = Path(root)
    layout = json.loads((root/'data/monza_2026/environment.json').read_text())
    layout['heightmap'] = load_heightmap(root / HEIGHTMAP_PATH)
    config = json.loads((root/'data/monza_2026/reconstruction.json').read_text())
    raw = json.loads((root/'data/raw/monza_2026/osm-environment.json').read_text())
    ways = {e['id']:e for e in raw['elements'] if e['type']=='way'}
    layout['oval_paths'] = []
    for wid in layout['old_oval_way_ids']:
        way = ways[wid]
        points = ordered_route(raw,[dict(way_id=wid,reverse=False)],tuple(config['origin_wgs84']),closed=False)
        layout['oval_paths'].append(dict(way_id=wid,points_enu=points,
            region='north' if sum(p[1] for p in points)/len(points)>500 else 'south',
            banked=way.get('tags',{}).get('surface')=='concrete',
            bridge=way.get('tags',{}).get('bridge')=='yes'))
    return layout


class _Batch:
    def __init__(self):
        self.vertices, self.faces, self.materials = [], [], []
        self.indices = []

    def add(self, material, vertices, faces):
        if material not in self.materials:
            self.materials.append(material)
        index = self.materials.index(material)
        base = len(self.vertices)
        self.vertices.extend(tuple(p) for p in vertices)
        self.faces.extend(tuple(base+i for i in f) for f in faces)
        self.indices.extend([index]*len(faces))

    def quad(self, material, a,b,c,d):
        face = (0,1,2,3)
        if material in ('RoadWhite','ParkGrass','SeatRed','SeatPale','RoofMetal') and (b-a).cross(c-a).z<0:
            face = tuple(reversed(face))
        self.add(material,[a,b,c,d],[face])

    def bar(self, material, a,b,width,height):
        if (b-a).length > 1e-7:
            self.add(material,*_wall_box(a,b,width,height))

    def finish(self, scene, name, group='ENVIRONMENT_NEAR', landmark=None, sources=None):
        if not self.faces:
            return None
        obj = mesh_object(scene,group,name,self.vertices,self.faces,'environment')
        for logical in self.materials:
            color,roughness,metallic,_ = MONZA_PALETTE[logical]
            obj.data.materials.append(owned_material(scene,logical,color,roughness,metallic))
        for face,index in zip(obj.data.polygons,self.indices):
            face.material_index = index
        obj['source_ids'] = sources or ESTIMATES
        obj['placement_confidence'] = 'estimated'
        if landmark:
            obj['landmark_id'] = landmark
        return obj


def _building(scene, item, roads, pit, garage):
    batch = _Batch()
    points = [Vector(p) for p in item.footprint_enu]
    if sum(a.x*b.y-b.x*a.y for a,b in zip(points,points[1:]+points[:1]))<0:
        points.reverse()
    center,u,v = _frame(points)
    height = item.height_m
    if item.id == 'monza_pit_building':
        monza_straight.pit_building(batch, item, pit)
    elif item.id == 'monza_building_194458105':
        monza_straight.race_club(batch, item, pit)
    elif item.id == 'monza_building_219396377':
        monza_straight.podium(batch, item, pit, garage)
    elif item.id == 'monza_main_grandstand':
        monza_straight.centrale(batch, item, roads)
    elif item.kind == 'grandstand':
        xs = [(p-center).dot(u) for p in points]
        ys = [(p-center).dot(v) for p in points]
        lo,hi = min(xs),max(xs)
        front = min(roads,key=lambda s:(Vector(s.center)-center).length_squared)
        sign = 1 if (Vector(front.center)-center).dot(v)>0 else -1
        near,far = (max(ys),min(ys)) if sign==1 else (min(ys),max(ys))
        # The source footprint foundation stays exact; only its shell is authored.
        batch.add('BarrierConcrete',points,[tuple(range(len(points)))])
        def p(x,y,z):
            return center+u*x+v*y+Vector((0,0,z))
        for i in range(12):
            y0 = near+(far-near)*i/12
            y1 = near+(far-near)*(i+1)/12
            z = .75+(i+1)*height*.63/12
            batch.quad('SeatPale' if i%5==0 else 'SeatRed',
                       p(lo,y0,z),p(hi,y0,z),p(hi,y1,z),p(lo,y1,z))
            batch.quad('BarrierConcrete',p(lo,y0,z-.4),p(hi,y0,z-.4),p(hi,y0,z),p(lo,y0,z))
        roof_near = near+(far-near)*.12
        batch.quad('RoofMetal',p(lo,roof_near,height),p(hi,roof_near,height),
                   p(hi,far,height-.35),p(lo,far,height-.35))
        for i in range(max(2,math.ceil((hi-lo)/8))+1):
            x = lo+(hi-lo)*i/max(2,math.ceil((hi-lo)/8))
            for y in (far,near+(far-near)*.4):
                batch.bar('FenceSteel',p(x,y,0),p(x+.08,y,0),.22,height-.3)
        batch.quad('PitFacade',p(lo,far,0),p(hi,far,0),p(hi,far,height*.73),p(lo,far,height*.73))
    else:
        for a,b in zip(points,points[1:]+points[:1]):
            count = max(1,math.ceil((b-a).length/5.5))
            for j in range(count):
                p,q = a.lerp(b,j/count),a.lerp(b,(j+1)/count)
                pier = p.lerp(q,.08)
                up = Vector((0,0,height))
                batch.quad('PitFacade',p,pier,pier+up,p+up)
                for z0,z1,material in ((.12,4.2,'PitDoor'),(4.2,5.3,'PitFacade'),
                                       (5.3,8.3,'PitGlass'),(8.3,9.3,'PitFacade'),
                                       (9.3,height-.7,'PitGlass'),(height-.7,height,'PitFacade')):
                    z0,z1 = min(z0,height*.9),min(z1,height)
                    if z1>z0:
                        batch.quad(material,pier+Vector((0,0,z0)),q+Vector((0,0,z0)),
                                   q+Vector((0,0,z1)),pier+Vector((0,0,z1)))
                for z in (4.2,8.3):
                    if z<height:
                        batch.bar('RoofMetal',p+Vector((0,0,z)),q+Vector((0,0,z)),.28,.12)
        top = [p+Vector((0,0,height)) for p in points]
        batch.add('RoofMetal',top,[tuple(range(len(top)))])
    return batch.finish(scene,item.id,landmark=item.id,sources=item.source_ids)


def _road_index(roads):
    tree = KDTree(len(roads))
    for i,s in enumerate(roads):
        tree.insert((s.center[0],s.center[1],0),i)
    tree.balance()
    return tree


def _segment_distance(x, y, points, *, closed=False):
    pairs = zip(points,points[1:]+points[:1] if closed else points[1:])
    nearest = math.inf
    for a,b in pairs:
        dx,dy = b[0]-a[0],b[1]-a[1]
        length = dx*dx+dy*dy
        t = max(0,min(1,((x-a[0])*dx+(y-a[1])*dy)/length)) if length else 0
        nearest = min(nearest,math.hypot(x-a[0]-t*dx,y-a[1]-t*dy))
    return nearest


def _oval(scene, paths, layout, roads, ground):
    objects = []
    index = _road_index(roads)
    incoming = {path['points_enu'][-1]: Vector(path['points_enu'][-2]) for path in paths}
    outgoing = {path['points_enu'][0]: Vector(path['points_enu'][1]) for path in paths}
    width = layout['oval_width_m']
    bank = math.tan(math.radians(layout['oval_bank_deg']))
    # The low underside is at the clearance, including the banked outer edge.
    bottom = layout['bridge_clearance_m']
    for path in paths:
        batch, supports = _Batch(), _Batch()
        raw = [Vector(p) for p in path['points_enu']]
        points = []
        for a,b in zip(raw,raw[1:]):
            for i in range(max(1,math.ceil((b-a).length/3))):
                points.append(a.lerp(b,i/max(1,math.ceil((b-a).length/3))))
        points.append(raw[-1])
        rows = []
        for i,p in enumerate(points):
            if i == 0 or i == len(points) - 1:
                # Adjacent OSM ways share a point and must also share the exact
                # cross-section, including the orientation of the sloped deck.
                before = incoming.get(path['points_enu'][0], p) if i == 0 else raw[-2]
                after = outgoing.get(path['points_enu'][-1], p) if i == len(points) - 1 else raw[1]
                tangent = ((p-before).normalized() + (after-p).normalized()).normalized()
            else:
                tangent = (points[i+1]-points[i-1]).normalized()
            left = Vector((-tangent.y,tangent.x,0))
            # Straight ruins return to ground away from the three old bridges.
            raised = path['banked'] or path['bridge']
            base = ground.height_m(p.x, p.y)
            if raised:
                _, near, distance = index.find((p.x, p.y, 0))
                if distance < 20:
                    base = max(base, roads[near].center[2] + .14)
            low = base + (bottom+.35 if raised else .04)
            cross = bank if path['banked'] else 0
            rows.append((p-left*width/2+Vector((0,0,low)),
                         p+left*width/2+Vector((0,0,low+width*cross))))
        for i,(a,b) in enumerate(zip(rows,rows[1:])):
            inner,outer = a
            next_inner,next_outer = b
            batch.quad('OvalConcrete',inner,next_inner,next_outer,outer)
            if path['banked'] or path['bridge']:
                down = Vector((0,0,.35))
                batch.quad('OvalConcrete',outer-down,next_outer-down,next_inner-down,inner-down)
                for x,y in ((inner,next_inner),(outer,next_outer)):
                    batch.quad('OvalConcrete',x-down,y-down,y,x)
                batch.bar('BarrierConcrete',outer,next_outer,.25,.65)
                if i%5==0:
                    p = (inner+outer)/2
                    _,_,distance = index.find((p.x,p.y,0))
                    # No footings/columns anywhere in either modern road.
                    if distance>18:
                        for side in (inner,outer):
                            base = Vector((side.x, side.y, ground.height_m(side.x, side.y) - .04))
                            if side.z - .35 > base.z:
                                supports.bar('BarrierConcrete',base,base+Vector((.3,0,0)),.4,side.z-.35-base.z)
        lid = 'monza_underpass' if path['way_id']==34404729 else 'monza_old_oval_'+path['region']
        if lid == 'monza_underpass':
            crossing = ground.crossing
            center = Vector(crossing.center)
            forward, left = Vector(crossing.tangent), Vector(crossing.left)
            for sign, half_road_width in ((1, crossing.left_width_m), (-1, crossing.right_width_m)):
                outer = center + left * sign * (half_road_width + 2.7)
                a, b = [outer + forward * station for station in (-7.0, 7.0)]
                a.z = ground.height_m(a.x, a.y) - .10
                b.z = ground.height_m(b.x, b.y) - .10
                supports.bar('OvalConcrete', a, b, .48, center.z + 4.12 - min(a.z, b.z))
        obj = batch.finish(scene,'Oval_'+str(path['way_id']),landmark=lid,
                           sources=['monza-osm-environment-2026',*ESTIMATES])
        if obj:
            obj['osm_way_id'] = path['way_id']
            objects.append(obj)
        obj = supports.finish(scene,'OvalPiers_'+str(path['way_id']),landmark=lid)
        if obj:
            objects.append(obj)
    return objects


def _grove_mesh(scene, variant, heights):
    rng = random.Random(2026+variant)
    batch = _Batch()
    # Dense but bounded, reusable broadleaf patches, not isolated decorative
    # circles of trees in an otherwise empty lawn.
    for i in range(TREES_PER_GROVE):
        base = Vector(((i%6-2.5)*6.5+rng.uniform(-1.3,1.3),
                       (i//6-1.5)*6.5+rng.uniform(-1.3,1.3),0))
        h = rng.uniform(*heights)
        trunk = h*.47
        batch.bar('ForestBark',base,base+Vector((.08,0,0)),.45,trunk)
        material = 'ForestLeaf' if (i+variant)%3 else 'ForestLeafLight'
        ring_count = 8
        rows = []
        for level,(radius,z) in enumerate(((1.6,.35),(3.5,.48),(3.9,.66),(2.8,.86),(.35,1))):
            rows.append([base+Vector((radius*math.cos(j*math.tau/ring_count)*(1+.12*math.sin(j*3+i)),
                                     radius*math.sin(j*math.tau/ring_count),h*z))
                         for j in range(ring_count)])
        for a,b in zip(rows,rows[1:]):
            for j in range(ring_count):
                k = (j+1)%ring_count
                batch.quad(material,a[j],a[k],b[k],b[j])
        batch.add(material,rows[0],[tuple(reversed(range(ring_count)))])
        batch.add(material,rows[-1],[tuple(range(ring_count))])
    obj = batch.finish(scene,f'ForestTemplate_{variant}','ENVIRONMENT_FAR')
    mesh = obj.data
    bpy.data.objects.remove(obj,do_unlink=True)
    return mesh


def _forest(scene, track, landmarks, layout, roads, ground):
    target = math.ceil(layout['tree_count']/TREES_PER_GROVE)
    if not target:
        return []
    rng = random.Random(layout['planting_seed'])
    index = _road_index(roads)
    bounds = layout['forest_bounds_enu']
    templates = [_grove_mesh(scene,i,layout['tree_height_m']) for i in range(4)]
    objects, centers = [], []
    # Include all saved oval centerline samples, not a fictitious second ring.
    for attempt in range(target*100):
        if attempt%4:
            section = rng.choice(roads)
            p = Vector(section.center)+Vector(section.left)*rng.choice((-1,1))*rng.uniform(44,110)
            x,y = p.x,p.y
        else:
            x,y = rng.uniform(bounds[0],bounds[2]),rng.uniform(bounds[1],bounds[3])
        if not (bounds[0]<x<bounds[2] and bounds[1]<y<bounds[3]):
            continue
        _,_,distance = index.find((x,y,0))
        if distance<43 or any(math.hypot(x-a,y-b)<38 for a,b in centers):
            continue
        if any(_segment_distance(x,y,path['points_enu'])<35 for path in layout['oval_paths']):
            continue
        if any(_inside((x,y),item.footprint_enu) or
               _segment_distance(x,y,item.footprint_enu,closed=True)<30
               for item in landmarks):
            continue
        obj = bpy.data.objects.new(f'Forest_{len(objects):03d}',templates[len(objects)%4])
        collection(scene,'ENVIRONMENT_FAR').objects.link(obj)
        obj.location = (x, y, ground.height_m(x, y))
        obj.rotation_euler.z = rng.uniform(0,math.tau)
        tag(obj,'environment',scene_owner(scene))
        obj['forest_chunk'] = True
        obj['source_ids'] = ESTIMATES
        obj['placement_confidence'] = 'estimated'
        objects.append(obj)
        centers.append((x,y))
        if len(objects)>=target:
            break
    if len(objects)<target:
        raise ValueError('Cannot plant requested Monza forest without intruding on exclusion areas')
    return objects


def _dressing(scene, track, layout):
    objects = []
    main = sample_sections(track.main,1)
    for path,sections in (('Main',sample_sections(track.main, SURFACE_SPACING_M)),
                          ('Pit',sample_sections(track.pit, SURFACE_SPACING_M))):
        count = len(sections) if path=='Main' else len(sections)-1
        for start in range(0,count,256):
            batch = _Batch()
            for i in range(start,min(start+256,count)):
                a,b = sections[i],sections[(i+1)%len(sections)]
                for sign in (-1,1):
                    row = []
                    for s in (a,b):
                        c,left = Vector(s.center)+Vector((0,0,.009)),Vector(s.left)*sign
                        w = s.left_width_m if sign==1 else s.right_width_m
                        row.append((c+left*(w-.22),c+left*(w-.08)))
                    batch.quad('RoadWhite',row[0][0],row[1][0],row[1][1],row[0][1])
            objects.append(batch.finish(scene,f'Monza{path}Edges_{start:05d}','TRACK_VISUAL'))
    length = track.main.length_m
    def section(distance):
        distance %= length
        return min(main,key=lambda s:abs(s.s_m-distance))
    batch = _Batch()
    for label,distance in (('start',track.spawn['start_line_s_m']),('control',track.spawn['control_line_s_m'])):
        s = section(distance)
        c,l,t = Vector(s.center)+Vector((0,0,.012)),Vector(s.left),Vector(s.tangent)
        a,b = c+l*s.left_width_m,c-l*s.right_width_m
        batch.quad('RoadWhite',a-t*.18,b-t*.18,b+t*.18,a+t*.18)
    for i in range(20):
        s = section(track.spawn['start_line_s_m']-10-(i//2)*8)
        c = Vector(s.center)+Vector(s.left)*(2.5 if i%2 else -2.5)+Vector((0,0,.013))
        l,t = Vector(s.left),Vector(s.tangent)
        for a,b in ((c-l-t*2,c-l+t*2),(c+l-t*2,c+l+t*2),(c-l+t*2,c+l+t*2)):
            side = Vector((0,0,1)).cross((b-a).normalized())*.055
            batch.quad('RoadWhite',a-side,b-side,b+side,a+side)
    objects.append(batch.finish(scene,'MonzaLinesGrid','TRACK_VISUAL'))
    # Original geometry-only 150/100/50 metre boards, not reference pixels.
    segments = {0:'abcdef',1:'bc',5:'afgcd'}
    bars = {'a':(-.22,.78,.22,.78),'b':(.22,.78,.22,.42),'c':(.22,.42,.22,.06),
            'd':(-.22,.06,.22,.06),'e':(-.22,.42,-.22,.06),'f':(-.22,.78,-.22,.42),
            'g':(-.22,.42,.22,.42)}
    batch = _Batch()
    for turn in (track.turns[i] for i in (0,3,5,7,10)):
        for distance in (150,100,50):
            s = section(turn.s_m-distance)
            c = Vector(s.center)+Vector(s.left)*(s.left_width_m+3.6)+Vector((0,0,1.3))
            l,t,up = Vector(s.left),Vector(s.tangent),Vector((0,0,1))
            batch.quad('RoadWhite',c-l*1.1,c+l*1.1,c+l*1.1+up,c-l*1.1+up)
            for digit,ch in enumerate(str(distance)):
                origin = c+l*(.7-digit*.65)-t*.012
                for bar in segments[int(ch)]:
                    x0,z0,x1,z1 = bars[bar]
                    a,b = origin+l*x0+up*z0,origin+l*x1+up*z1
                    offset = (b-a).normalized().cross(t)*.035
                    batch.quad('BoardBlack',a-offset,b-offset,b+offset,a+offset)
            batch.bar('FenceSteel',c-up*1.3,c-up*1.3+t*.06,.08,1.3)
    objects.append(batch.finish(scene,'MonzaBrakeBoards'))
    s = section(track.spawn['start_line_s_m'])
    c,l,t = Vector(s.center),Vector(s.left),Vector(s.tangent)
    batch = _Batch()
    for sign in (-1,1):
        p = c+l*(s.left_width_m+2)*sign
        batch.bar('FenceSteel',p,p+t*.5,.5,7)
    batch.bar('FenceSteel',c-l*(s.right_width_m+2)+Vector((0,0,7)),
              c+l*(s.left_width_m+2)+Vector((0,0,7)),.7,.65)
    for i in range(5):
        p = c+l*(-2+i)+Vector((0,0,6.3))-t*.4
        batch.bar('BoardBlack',p-l*.35,p+l*.35,.4,.55)
        batch.bar('KerbRed',p-l*.14-t*.24+Vector((0,0,.16)),
                  p+l*.14-t*.24+Vector((0,0,.16)),.04,.25)
    objects.append(batch.finish(scene,'MonzaStartGantry',landmark='monza_start_gantry'))
    return [o for o in objects if o]


def build_monza_environment(scene, track, landmarks, layout: dict, infrastructure=None) -> list[bpy.types.Object]:
    if scene_owner(scene) != 'monza_2026' or track.circuit_id != 'monza-2026':
        raise ValueError('Monza environment requires its own scene and accepted track')
    if layout.get('historical_epoch') != '2026-11-29' or layout['bridge_clearance_m']<4:
        raise ValueError('Wrong layout epoch or insufficient estimated clearance')
    if infrastructure is None:
        infrastructure = load_infrastructure(ROOT / 'data/monza_2026/infrastructure.json', track)
    replace_generated(scene,'environment')
    main = sample_sections(track.main,5)
    roads = main+sample_sections(track.pit,5)
    pit = sample_sections(track.pit, SURFACE_SPACING_M)
    garage = next((item for item in landmarks if item.id == 'monza_pit_building'), None)
    ground, objects = build_monza_ground(scene, track, landmarks, layout, infrastructure)
    objects.extend(_building(scene,item,main if item.id == 'monza_main_grandstand' else roads,pit,garage)
                   for item in landmarks)
    objects.extend(_oval(scene,layout['oval_paths'],layout,roads,ground))
    objects.extend(_forest(scene,track,landmarks,layout,roads,ground))
    objects.extend(_dressing(scene,track,layout))
    scene.view_layers[0].update()
    return [o for o in objects if o]
