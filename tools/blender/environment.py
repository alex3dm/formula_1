"""Owned, source-positioned Olympic Park shells and near-track detail."""
from dataclasses import dataclass
import json
import math
import random
from pathlib import Path
import bpy
from mathutils import Vector
from tools.blender.scene_helpers import mesh_object, replace_generated
from tools.blender.infrastructure import _material
from tools.blender.materials import PALETTE
from tools.blender.infrastructure import _wall_box
from tools.track.model import sample_sections, SURFACE_SPACING_M
from tools.track.circuits import circuit_spec


@dataclass
class Landmark:
    id: str
    position_enu: tuple[float,float,float]
    footprint_enu: list[tuple[float,float,float]]
    height_m: float
    source_ids: list[str]
    confidence: str
    reference_urls: list[str]
    kind: str = 'pavilion'


def _validate(item):
    if not item.id or not item.source_ids or item.confidence not in ('estimated','verified') or not item.reference_urls:
        raise ValueError('Landmark needs identity, sources, confidence and references')
    if not math.isfinite(item.height_m) or item.height_m<=0 or len(item.footprint_enu)<3:
        raise ValueError('Invalid landmark dimensions')
    for p in [item.position_enu,*item.footprint_enu]:
        if len(p)!=3 or not all(isinstance(v,(int,float)) and math.isfinite(v) for v in p):
            raise ValueError('Invalid landmark coordinates')
    area = sum(a[0]*b[1]-b[0]*a[1] for a,b in zip(item.footprint_enu,item.footprint_enu[1:]+item.footprint_enu[:1]))
    if abs(area)<1e-6:
        raise ValueError('Degenerate landmark footprint')


def load_landmarks(path: Path, *, circuit_id: str = "sochi-2021") -> list[Landmark]:
    try:
        data = json.loads(Path(path).read_text())
        if data['schema_version']!=1 or data['historical_epoch']!=circuit_spec(circuit_id).epoch:
            raise ValueError('Requires the selected circuit historical landmark schema')
        result = []
        for record in data['landmarks']:
            fields = {k:record[k] for k in Landmark.__dataclass_fields__ if k!='kind'}
            item = Landmark(**fields, kind=record.get('kind','pavilion'))
            _validate(item)
            if item.id in {r.id for r in result}:
                raise ValueError('Duplicate landmark ID')
            result.append(item)
        return result
    except (KeyError,TypeError) as exc:
        raise ValueError(f'Invalid landmark structure: {exc}') from exc


class _Batch:
    def __init__(self):
        self.groups = {}

    def add(self, material, vertices, faces):
        vs, fs = self.groups.setdefault(material, ([],[]))
        base = len(vs)
        vs.extend([tuple(v) for v in vertices])
        fs.extend(tuple(base+i for i in f) for f in faces)

    def quad(self, material, a,b,c,d):
        face=(0,1,2,3)
        if material in ('RoadBase','RoadWhite','VergeGreen','ParkPaving','ParkPavingLight','ParkGrass','RoofWhite') and (b-a).cross(c-a).z<0:
            face=tuple(reversed(face))
        self.add(material,[a,b,c,d],[face])

    def bar(self, material, a,b,width,height):
        if (b-a).length>1e-7:
            self.add(material,*_wall_box(a,b,width,height))

    def finish(self, scene, name, group, landmark_id=None):
        objects = []
        for key,(vertices,faces) in self.groups.items():
            if key=='RoofWhite' and any(kind in name for kind in ('bolshoy','fisht')):
                # Batching appends face-local corners. A smooth flag alone
                # cannot average normals between disconnected duplicate verts.
                # Weld exact coordinates only: no smoothing/position fitting.
                indices={}
                joined=[]
                remap=[]
                for point in vertices:
                    point=tuple(point)
                    if point not in indices:
                        indices[point]=len(joined)
                        joined.append(point)
                    remap.append(indices[point])
                vertices=joined
                faces=[tuple(remap[i] for i in face) for face in faces]
            obj = mesh_object(scene,group,name+'_'+key,vertices,faces,'environment')
            color,roughness,metallic,_ = PALETTE[key]
            obj.data.materials.append(_material(key,color,roughness,metallic))
            # Face-local projection: vertical facades must not have collapsed UVs.
            for p in obj.data.polygons:
                for i in p.loop_indices:
                    v = obj.data.vertices[obj.data.loops[i].vertex_index].co
                    uv = (v.x/4,v.y/4) if abs(p.normal.z)>.6 else ((v.x*p.normal.y-v.y*p.normal.x)/4,v.z/4)
                    obj.data.uv_layers.active.data[i].uv = uv
                if key=='RoofWhite' and any(k in name for k in ('bolshoy','fisht')):
                    p.use_smooth = True
            obj.data.update()
            if landmark_id:
                obj['landmark_id'] = landmark_id
            obj['source_ids'] = ['project-original-textures']
            objects.append(obj)
        return objects


def _ring_wall(batch, outline, heights, material):
    for i,a in enumerate(outline):
        j = (i+1)%len(outline)
        b = outline[j]
        batch.quad(material,a,b,b+Vector((0,0,heights[j])),a+Vector((0,0,heights[i])))


def _frame(points):
    center = sum(points,Vector())/len(points)
    xx = sum((p.x-center.x)**2 for p in points)
    yy = sum((p.y-center.y)**2 for p in points)
    xy = sum((p.x-center.x)*(p.y-center.y) for p in points)
    angle = .5*math.atan2(2*xy,xx-yy)
    u = Vector((math.cos(angle),math.sin(angle),0))
    v = Vector((-u.y,u.x,0))
    return center,u,v


def _landmark(batch, item):
    points = [Vector(p) for p in item.footprint_enu]
    area = sum(a.x*b.y-b.x*a.y for a,b in zip(points,points[1:]+points[:1]))
    if area<0:
        points.reverse()
    center,u,v = _frame(points)
    h = item.height_m
    n = len(points)
    if item.kind=='grass':
        batch.add('ParkGrass',[p+Vector((0,0,h)) for p in points],[tuple(range(n))])
        batch.add('ParkGrass',points,[tuple(reversed(range(n)))])
        return
    if item.kind=='fisht':
        # The post-2016 stadium is OPEN: paired white high side wings, low ends.
        umax = max(abs((p-center).dot(u)) for p in points)*.96
        vmax = max(abs((p-center).dot(v)) for p in points)
        _ring_wall(batch,points,[h*.22]*n,'BarrierConcrete')
        low=[p+Vector((0,0,h*.22)) for p in points]
        _ring_wall(batch,low,[h*.10]*n,'FacadeGlass')
        xmin,xmax=min(p.x for p in points),max(p.x for p in points)
        ymin,ymax=min(p.y for p in points),max(p.y for p in points)
        for sign in (-1,1):
            rows=[]
            for i in range(49):
                along=-.98+1.96*i/48
                row=[]
                for j in range(13):
                    t=j/12
                    across=sign*vmax*(.30+.66*t)*math.sqrt(1-along**4)
                    p=center+u*(umax*along)+v*across
                    # Estimated shell is contained in the accepted footprint AABB;
                    # source vertices/foundation are never moved or rescaled.
                    p.x=max(xmin+.2,min(xmax-.2,p.x))
                    p.y=max(ymin+.2,min(ymax-.2,p.y))
                    # High inner rim descends across the wing toward the outer
                    # facade. The previous almost-constant cross-section left
                    # the whole shell hovering far above its low podium.
                    across_arch=.25+.75*math.cos(math.pi*t/2)**.7
                    p.z=center.z+h*(.22+.78*math.sqrt(1-along**2)*across_arch)
                    row.append(p)
                rows.append(row)
            for a,b in zip(rows,rows[1:]):
                for j in range(12):
                    batch.quad('RoofWhite',a[j],b[j],b[j+1],a[j+1])
                lower_a=a[-1].copy()
                lower_b=b[-1].copy()
                lower_a.z=min(lower_a.z-.05,center.z+h*.32)
                lower_b.z=min(lower_b.z-.05,center.z+h*.32)
                batch.quad('FacadeGlass',lower_a,lower_b,b[-1],a[-1])
        # A distant visible pitch, not an interior reconstruction.
        field = [center+u*x+v*y+Vector((0,0,.1)) for x,y in ((-52.5,-34),(52.5,-34),(52.5,34),(-52.5,34))]
        # Small synthetic fixtures keep the pitch within their own outline.
        if max((p-center).length for p in points)>70:
            batch.add('ParkGrass',field,[(0,1,2,3)])
    elif item.kind=='bolshoy':
        _ring_wall(batch,points,[h*.22]*n,'FacadeGlass')
        rings = []
        for k in range(13):
            r = math.cos(k*math.pi/26)
            z = h*(.22+.78*math.sin(k*math.pi/26))
            rings.append([center+(p-center)*r+Vector((0,0,z)) for p in points])
        for a,b in zip(rings,rings[1:]):
            for i in range(n):
                j=(i+1)%n
                batch.quad('RoofWhite',a[i],a[j],b[j],b[i])
        top = center+Vector((0,0,h))
        for i in range(n):
            batch.add('RoofWhite',[rings[-1][i],rings[-1][(i+1)%n],top],[(0,1,2)])
        for i in range(n):
            a=points[i]+(center-points[i]).normalized()*.1+Vector((0,0,.2))
            b=points[(i+1)%n]+(center-points[(i+1)%n]).normalized()*.1+Vector((0,0,.2))
            batch.bar('FenceSteel',a,b,.1,.1)
    elif item.kind in ('iceberg','shayba','adler'):
        # Independent wall panels preserve the accepted footprint, not a box.
        peaks = [.985+.015*math.sin(i*2*math.pi/n*3) for i in range(n)]
        if item.kind!='iceberg':
            peaks = [1]*n
        peaks = [h*p/max(peaks) for p in peaks]
        top = []
        for i,a in enumerate(points):
            b = points[(i+1)%n]
            count = max(1,math.ceil((b-a).length/3))
            for k in range(count):
                t0,t1 = k/count,(k+1)/count
                p,q = a.lerp(b,t0),a.lerp(b,t1)
                za = peaks[i]+(peaks[(i+1)%n]-peaks[i])*t0
                zb = peaks[i]+(peaks[(i+1)%n]-peaks[i])*t1
                mat = 'FacadePaleBlue' if (i+2*k)%4==0 else 'FacadeBlue'
                if item.kind=='adler':
                    mat='FacadeSilver'
                batch.quad(mat,p,q,q+Vector((0,0,h*.10)),p+Vector((0,0,h*.10)))
                batch.quad('FacadeGlass',p+Vector((0,0,h*.10)),q+Vector((0,0,h*.10)),
                           q+Vector((0,0,h*.25)),p+Vector((0,0,h*.25)))
                batch.quad(mat,p+Vector((0,0,h*.25)),q+Vector((0,0,h*.25)),q+Vector((0,0,zb)),p+Vector((0,0,za)))
                inset = (center-p).normalized()*.2
                batch.bar('RoofWhite',p+inset,p+inset+u*.1,.1,min(za,zb))
            top.append(a+Vector((0,0,peaks[i])))
        roof_center = center+Vector((0,0,h*.96))
        for i in range(n):
            batch.add('RoofWhite',[top[i],top[(i+1)%n],roof_center],[(0,1,2)])
    elif item.kind=='background':
        floors=max(1,round(h/3.2))
        for i,a in enumerate(points):
            b=points[(i+1)%n]
            count=max(1,math.ceil((b-a).length/5))
            for k in range(count):
                p=a.lerp(b,k/count)
                q=a.lerp(b,(k+1)/count)
                # Partition the facade so glazed bands are actually visible.
                pier=p.lerp(q,.10)
                batch.quad('BarrierConcrete',p,pier,pier+Vector((0,0,h)),p+Vector((0,0,h)))
                for floor in range(floors):
                    bottom=h*floor/floors
                    top=h*(floor+1)/floors
                    for z0,z1,material in ((bottom,bottom+(top-bottom)*.20,'BarrierConcrete'),
                                           (bottom+(top-bottom)*.20,bottom+(top-bottom)*.75,'FacadeGlass'),
                                           (bottom+(top-bottom)*.75,top,'BarrierConcrete')):
                        batch.quad(material,pier+Vector((0,0,z0)),q+Vector((0,0,z0)),q+Vector((0,0,z1)),pier+Vector((0,0,z1)))
        batch.add('RoofWhite',[p+Vector((0,0,h)) for p in points],[tuple(range(n))])
    elif item.kind=='grandstand':
        _ring_wall(batch,points,[h*.10]*n,'BarrierConcrete')
        umax=max(abs((p-center).dot(u)) for p in points)*.93
        vmax=max(abs((p-center).dot(v)) for p in points)*.80
        for row in range(20):
            a,b=-vmax+2*vmax*row/20,-vmax+2*vmax*(row+1)/20
            z=h*(.72-.55*row/20)
            corners=[center+u*x+v*y+Vector((0,0,z)) for x,y in ((-umax,a),(umax,a),(umax,b),(-umax,b))]
            batch.add('SeatBlue',corners,[(0,1,2,3)])
            for j in range(max(1,round(2*umax/1.2))):
                x=-umax+(j+.5)*2*umax/max(1,round(2*umax/1.2))
                a0=center+u*x+v*a+Vector((0,0,z))
                batch.bar('SeatBlue',a0,a0+u*.45,.08,min(.35,h*.035))
        roof_center=center+Vector((0,0,h))
        roof=[p+Vector((0,0,h*(.84+.1*math.cos((p-center).dot(u)/max(umax,1)*math.pi/2)))) for p in points]
        for i in range(n):
            batch.add('RoofWhite',[roof[i],roof[(i+1)%n],roof_center],[(0,1,2)])
        for j in range(max(2,round(2*umax/15))):
            x=-umax+2*umax*j/max(1,round(2*umax/15)-1)
            p=center+u*x-v*vmax
            batch.bar('RoofWhite',p,p+u*.25,.25,h*.82)
    elif item.kind=='cauldron':
        batch.add('FacadeGlass',[p+Vector((0,0,.08)) for p in points],[tuple(range(n))])
        for i,a in enumerate(points):
            b=points[(i+1)%n]
            batch.quad('RoofWhite',a,b,center+(b-center)*.92+Vector((0,0,.18)),center+(a-center)*.92+Vector((0,0,.18)))
        rings=[]
        for j in range(25):
            t=j/24
            offset=u*(6*math.sin(t*math.pi/2)-8*(1-t)**2)
            radius=4.5*(1-t)**1.5+.9
            rings.append([center+offset+Vector((radius*math.cos(k*math.pi/8),radius*math.sin(k*math.pi/8),h*t)) for k in range(16)])
        for a,b in zip(rings,rings[1:]):
            for i in range(16):
                j=(i+1)%16
                batch.quad('RoofWhite',a[i],a[j],b[j],b[i])
        batch.add('RoofWhite',rings[-1],[tuple(range(16))])
    else:
        if item.kind!='pit':
            _ring_wall(batch,points,[h*.90]*n,'BarrierConcrete')
        roofs = [p+Vector((0,0,h)) for p in points]
        batch.add('RoofWhite',roofs,[tuple(range(n))])
        for i,a in enumerate(points):
            b = points[(i+1)%n]
            count = max(1,math.ceil((b-a).length/6.8))
            for k in range(count):
                p = a.lerp(b,(k+.05)/count)
                q = a.lerp(b,(k+.95)/count)
                if item.kind=='pit':
                    # Partition the front surface instead of hiding decals behind a wall.
                    z_levels=[0,.02,.24,.28,.40,.46,.58,.64,.76,.82,1]
                    for j,(z0,z1) in enumerate(zip(z_levels,z_levels[1:])):
                        material='FenceSteel' if j==1 else 'FacadeGlass' if j in (3,5,7) else 'BarrierConcrete'
                        batch.quad(material,p+Vector((0,0,z0*h)),q+Vector((0,0,z0*h)),q+Vector((0,0,z1*h)),p+Vector((0,0,z1*h)))
                    # Concrete piers between the 6.8 m bay modules.
                    r=a.lerp(b,k/count)
                    s=a.lerp(b,(k+.05)/count)
                    batch.quad('BarrierConcrete',r,s,s+Vector((0,0,h)),r+Vector((0,0,h)))
    # Foundation fixes the externally accepted XY/Z bounds; not a hidden scale fit.
    batch.add('BarrierConcrete',points,[tuple(reversed(range(n)))])


def build_environment(scene: bpy.types.Scene, landmarks: list[Landmark]) -> list[bpy.types.Object]:
    for item in landmarks:
        _validate(item)
    replace_generated(scene,'environment')
    objects = []
    for item in landmarks:
        batch = _Batch()
        _landmark(batch,item)
        group = 'ENVIRONMENT_FAR' if item.kind in ('fisht','shayba','background') else 'ENVIRONMENT_NEAR'
        objects.extend(batch.finish(scene,'Landmark_'+item.id,group,item.id))
    scene.view_layers[0].update()
    return objects


def build_track_dressing(scene,track):
    """Rebuilt after the environment layer, sharing the accepted road profile."""
    objects = []
    sections = sample_sections(track.main,SURFACE_SPACING_M)
    count = len(sections) if track.main.closed else len(sections)-1
    for start in range(0,count,128):
        end = min(start+128,count)
        for sign in (-1,1):
            batch = _Batch()
            for i in range(start,end):
                a,b = [sections[j%len(sections)] for j in (i,i+1)]
                rows = []
                for s in (a,b):
                    width = s.left_width_m if sign==1 else s.right_width_m
                    c,l,up = Vector(s.center),Vector(s.left)*sign,Vector(s.up)
                    rows.append((c+l*(width-.20)+up*.006,c+l*(width-.05)+up*.006,
                                 c+l*width-up*.008,c+l*(width+1.2)-up*.008,
                                 c+l*(width+20)-up*.03))
                x,y = rows
                batch.quad('RoadWhite',x[0],y[0],y[1],x[1])
            objects.extend(batch.finish(scene,f'EdgeLine_{start:05d}_{sign}','TRACK_VISUAL'))
            batch = _Batch()
            for i in range(start,end):
                rows = []
                for s in (sections[i%len(sections)],sections[(i+1)%len(sections)]):
                    width=s.left_width_m if sign==1 else s.right_width_m
                    c,l,up=Vector(s.center),Vector(s.left)*sign,Vector(s.up)
                    rows.append((c+l*width-up*.008,c+l*(width+1.2)-up*.008,c+l*(width+20)-up*.03))
                x,y=rows
                batch.quad('VergeGreen',x[0],y[0],y[1],x[1])
                batch.quad('RoadBase',x[1],y[1],y[2],x[2])
            objects.extend(batch.finish(scene,f'Verge_{start:05d}_{sign}','KERBS_RUNOFF'))
    # A tiled plaza, below the explicitly provisional Z=0 road, not surveyed terrain.
    points=[Vector(s.center) for s in sections]
    xmin,xmax=min(p.x for p in points)-160,max(p.x for p in points)+160
    ymin,ymax=min(p.y for p in points)-160,max(p.y for p in points)+160
    batch = _Batch()
    batch.quad('ParkPaving',Vector((xmin,ymin,-.18)),Vector((xmax,ymin,-.18)),
               Vector((xmax,ymax,-.18)),Vector((xmin,ymax,-.18)))
    objects.extend(batch.finish(scene,'ParkGround','ENVIRONMENT_FAR'))
    # Alpha-cutout infill follows actual, already protected wall segments.
    for wall in list(scene.objects):
        if wall.type!='MESH' or not wall.name.startswith('Barrier_') or wall.name.endswith('-colonly'):
            continue
        if not any(o.name=='Fence_'+wall.name.removeprefix('Barrier_') for o in scene.objects):
            continue
        vertices,faces,uv=[],[],[]
        distance=0
        envelope=next((o for o in scene.objects if o.name==wall.name+'-colonly'),wall)
        for i in range(0,len(envelope.data.vertices),8):
            ps=[envelope.matrix_world@envelope.data.vertices[i+j].co for j in (4,5,6,7)]
            a,b=(ps[0]+ps[1])/2,(ps[2]+ps[3])/2
            base=len(vertices)
            vertices.extend((a,b,b+Vector((0,0,2.4)),a+Vector((0,0,2.4))))
            length=(b-a).length
            uv.extend(((distance/.1,0),((distance+length)/.1,0),((distance+length)/.1,24),(distance/.1,24)))
            faces.append((base,base+1,base+2,base+3))
            distance+=length
        obj=mesh_object(scene,'BARRIERS_COLLISION','FenceInfill_'+wall.name.removeprefix('Barrier_'),vertices,faces,'environment',uv)
        color,rough,metal,_=PALETTE['FenceMesh']
        obj.data.materials.append(_material('FenceMesh',color,rough,metal))
        objects.append(obj)
    # FIA distinguishes the race START from the control/finish line.
    if 'start_line_s_m' in track.spawn:
        for label,distance in (('StartLine',track.spawn['start_line_s_m']),('ControlLine',track.spawn.get('control_line_s_m',0))):
            s=min(sections,key=lambda s:abs(s.s_m-distance))
            c,left,tangent,up=Vector(s.center),Vector(s.left),Vector(s.tangent),Vector(s.up)
            a=c+left*s.left_width_m+up*.007
            b=c-left*s.right_width_m+up*.007
            batch=_Batch()
            batch.quad('RoadWhite',a-tangent*.15,b-tangent*.15,b+tangent*.15,a+tangent*.15)
            objects.extend(batch.finish(scene,label,'TRACK_VISUAL'))
        batch=_Batch()
        start=track.spawn['start_line_s_m']
        for index in range(20):
            distance=start-10-index*8
            if not 0<=distance<track.main.length_m:
                continue
            s=min(sections,key=lambda s:abs(s.s_m-distance))
            c=Vector(s.center)+Vector(s.left)*(2.5 if index%2==0 else -2.5)+Vector(s.up)*.009
            left,tangent=Vector(s.left),Vector(s.tangent)
            for a,b in ((c-left-tangent*2,c-left+tangent*2),(c+left-tangent*2,c+left+tangent*2),
                        (c-left+tangent*2,c+left+tangent*2)):
                delta=(b-a).normalized()
                side=Vector(s.up).cross(delta)*.05
                batch.quad('RoadWhite',a-side,b-side,b+side,a+side)
        objects.extend(batch.finish(scene,'GridBoxes','TRACK_VISUAL'))
    scene.view_layers[0].update()
    return objects


def _inside(point, outline):
    x,y=point
    inside=False
    for a,b in zip(outline,outline[1:]+outline[:1]):
        if (a[1]>y)!=(b[1]>y) and x<(b[0]-a[0])*(y-a[1])/(b[1]-a[1])+a[0]:
            inside=not inside
    return inside


def _tree(batch,base,height,palm):
    trunk_height=height*.85 if palm else height*.38
    rings=[[base+Vector((r*math.cos(i*math.pi/4),r*math.sin(i*math.pi/4),z)) for i in range(8)]
           for r,z in ((.18,0),(.11,trunk_height))]
    for i in range(8):
        j=(i+1)%8
        batch.quad('TreeBark',rings[0][i],rings[0][j],rings[1][j],rings[1][i])
    if palm:
        for i in range(10):
            angle=i*math.pi/5
            along=Vector((math.cos(angle),math.sin(angle),0))
            across=Vector((-along.y,along.x,0))
            for j in range(8):
                t0,t1=j/8,(j+1)/8
                a=base+along*(3*t0)+Vector((0,0,trunk_height+1.4*math.sin(t0*math.pi)-.9*t0))
                b=base+along*(3*t1)+Vector((0,0,trunk_height+1.4*math.sin(t1*math.pi)-.9*t1))
                width=.32*math.sin((t0+.05)*math.pi)
                batch.quad('TreeLeaf',a-across*width,b-across*width*.8,b+across*width*.8,a+across*width)
    else:
        rings=[[base+Vector((r*math.cos(i*math.pi/6),r*math.sin(i*math.pi/6),height*z)) for i in range(12)]
               for r,z in ((.7,.25),(1.7,.42),(1.25,.7),(.5,.92),(.05,1))]
        for a,b in zip(rings,rings[1:]):
            for i in range(12):
                j=(i+1)%12
                batch.quad('TreeLeaf',a[i],a[j],b[j],b[i])


def build_park_planting(scene,landmarks,track):
    """Estimated decorative plants on historical lawns, never road collision."""
    roads=sample_sections(track.main,4)+sample_sections(track.pit,4)
    rng=random.Random(2021)
    objects=[]
    for item in landmarks:
        if item.kind!='grass':
            continue
        points=item.footprint_enu
        xmin,xmax=min(p[0] for p in points),max(p[0] for p in points)
        ymin,ymax=min(p[1] for p in points),max(p[1] for p in points)
        area=abs(sum(a[0]*b[1]-b[0]*a[1] for a,b in zip(points,points[1:]+points[:1])))/2
        target=min(24,max(1,round(area/450)))
        batch=_Batch()
        planted=[]
        for _ in range(target*20):
            x,y=rng.uniform(xmin,xmax),rng.uniform(ymin,ymax)
            if not _inside((x,y),points):
                continue
            if any(math.hypot(x-s.center[0],y-s.center[1])<max(s.left_width_m,s.right_width_m)+7 for s in roads):
                continue
            if any(math.hypot(x-a,y-b)<7 for a,b in planted):
                continue
            _tree(batch,Vector((x,y,item.position_enu[2]+item.height_m)),rng.uniform(7,12),len(planted)%3==0)
            planted.append((x,y))
            if len(planted)>=target:
                break
        group=batch.finish(scene,'ParkPlants_'+item.id,'ENVIRONMENT_NEAR')
        for obj in group:
            obj['placement_confidence']='estimated'
            obj['placement_source_ids']=item.source_ids
        objects.extend(group)
    scene.view_layers[0].update()
    return objects


def build_park_details(scene,landmarks,track):
    """Estimated original paving/furniture on accepted historical park footprints.

    These are cosmetic estimates, never new surveyed geometry or road collision.
    """
    from tools.blender.infrastructure import _road_tree,_drivable_intersection
    tree=_road_tree(scene)
    objects=[]
    for item in landmarks:
        if item.kind not in ('grass','cauldron'):
            continue
        points=[Vector(p) for p in item.footprint_enu]
        center=Vector(item.position_enu)
        batch=_Batch()
        if item.kind=='cauldron':
            for inner,outer in ((1.06,1.30),(1.47,1.51)):
                for a,b in zip(points,points[1:]+points[:1]):
                    ps=[center+(p-center)*factor for p,factor in ((a,inner),(b,inner),(b,outer),(a,outer))]
                    for p in ps:
                        p.z=-.14
                    mid_a=(ps[0]+ps[3])/2
                    mid_b=(ps[1]+ps[2])/2
                    width=max((ps[0]-ps[3]).length,(ps[1]-ps[2]).length)
                    if not _drivable_intersection(tree,mid_a,mid_b,width+2):
                        batch.quad('ParkPavingLight',*ps)
            radius=max((p-center).length for p in points)*1.65
            for index in range(16):
                angle=2*math.pi*index/16
                radial=Vector((math.cos(angle),math.sin(angle),0))
                tangent=Vector((-radial.y,radial.x,0))
                p=center+radial*radius
                p.z=-.12
                if _drivable_intersection(tree,p-tangent*2,p+tangent*2,4):
                    continue
                if index%2==0:
                    for along in (-.7,.7):
                        foot=p+tangent*along
                        batch.bar('FenceSteel',foot,foot+radial*.06,.08,.42)
                    batch.bar('RoofWhite',p-tangent*.95+Vector((0,0,.42)),p+tangent*.95+Vector((0,0,.42)),.45,.07)
                    batch.bar('RoofWhite',p-tangent*.95-radial*.16+Vector((0,0,.55)),p+tangent*.95-radial*.16+Vector((0,0,.55)),.06,.30)
                else:
                    batch.bar('FenceSteel',p,p+radial*.10,.12,8)
                    batch.bar('RoofWhite',p-tangent*.8+Vector((0,0,7.9)),p+tangent*.8+Vector((0,0,7.9)),.18,.10)
        else:
            area=sum(a.x*b.y-b.x*a.y for a,b in zip(points,points[1:]+points[:1]))
            sign=1 if area>0 else -1
            for a,b in zip(points,points[1:]+points[:1]):
                direction=b-a
                if direction.length<.05:
                    continue
                outward=Vector((direction.y,-direction.x,0)).normalized()*sign
                count=max(1,math.ceil(direction.length/6))
                for i in range(count):
                    p=a.lerp(b,i/count)+outward*1.85
                    q=a.lerp(b,(i+1)/count)+outward*1.85
                    if _drivable_intersection(tree,p,q,5):
                        continue
                    ps=[p-outward*1.5,q-outward*1.5,q+outward*1.5,p+outward*1.5]
                    for vertex in ps:
                        vertex.z=-.14
                    batch.quad('ParkPavingLight',*ps)
        group=batch.finish(scene,'ParkDetail_'+item.id,'ENVIRONMENT_NEAR')
        for obj in group:
            obj['placement_confidence']='estimated'
            obj['placement_source_ids']=item.source_ids
        objects.extend(group)
    scene.view_layers[0].update()
    return objects
