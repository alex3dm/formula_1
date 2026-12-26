"""Provenance-aware kerbs/runoff/walls and a separate, open drivable pit path."""
from dataclasses import dataclass
from functools import partial
import json
import math
from pathlib import Path
import bpy
from mathutils import Vector
from mathutils.bvhtree import BVHTree
from tools.track.model import TrackData, RoadSection, sample_sections, edge_points, SURFACE_SPACING_M
from tools.track.monza_profile import remap_planar_distances
from tools.blender.scene_helpers import OWNER, mesh_object, replace_generated, scene_owner, owned_material


@dataclass
class InfrastructureSpan:
    id: str
    kind: str
    path: str
    side: str
    start_m: float
    end_m: float
    width_m: float
    height_m: float
    offset_m: float
    source_ids: list[str]
    confidence: str
    fence_height_m: float = 0.0
    visual_profile: str = 'concrete'
    surface: str = 'legacy'


@dataclass
class InfrastructureData:
    elements: list[InfrastructureSpan]


def load_infrastructure(path: Path, track: TrackData) -> InfrastructureData:
    try:
        data = json.loads(Path(path).read_text())
        if data["schema_version"] != 1:
            raise ValueError("Unsupported infrastructure schema")
        stationing = data.get("stationing", "route_m")
        if stationing not in ("route_m", "planar_m"):
            raise ValueError("Unknown infrastructure stationing")
        roads = {"main": track.main, "pit": track.pit}
        lengths = {name: road.length_m for name, road in roads.items()}
        spans = []
        ids = set()
        for item in data["elements"]:
            fields={k:item[k] for k in InfrastructureSpan.__dataclass_fields__ if k not in ('fence_height_m','visual_profile','surface')}
            fields['fence_height_m']=item.get('fence_height_m',data.get('default_fence_height_m',0) if item['kind']=='barrier' else 0)
            fields['visual_profile']=item.get('visual_profile','concrete')
            fields['surface']=item.get('surface','legacy')
            span = InfrastructureSpan(**fields)
            if not span.id or span.id in ids:
                raise ValueError("Infrastructure IDs must be nonempty and unique")
            ids.add(span.id)
            if span.path not in ("main", "pit") or span.kind not in ("kerb", "runoff", "barrier", "paint") or span.side not in ("left", "right"):
                raise ValueError(f"Unknown path/kind/side: {span.id}")
            values = (span.start_m, span.end_m, span.width_m, span.height_m, span.offset_m, span.fence_height_m)
            if not all(isinstance(v, (int,float)) and math.isfinite(v) for v in values):
                raise ValueError("Infrastructure dimensions must be finite")
            if not 0 <= span.start_m < span.end_m or span.width_m <= 0 or min(span.height_m,span.offset_m,span.fence_height_m) < 0:
                raise ValueError(f"Invalid interval/dimensions: {span.id}")
            if not span.source_ids or span.confidence not in ("estimated", "verified"):
                raise ValueError(f"Missing infrastructure provenance: {span.id}")
            if span.visual_profile not in ('concrete','armco'):
                raise ValueError(f'Unknown barrier visual profile: {span.id}')
            if span.surface not in ('legacy','asphalt','gravel','grass'):
                raise ValueError(f'Unknown runoff surface: {span.id}')
            spans.append(span)
        for path, road in roads.items():
            path_spans = [span for span in spans if span.path == path]
            if stationing == "planar_m":
                distances = [value for span in path_spans for value in (span.start_m, span.end_m)]
                routed = remap_planar_distances(road, distances)
                for i, span in enumerate(path_spans):
                    span.start_m, span.end_m = routed[i * 2:i * 2 + 2]
            if any(span.end_m > lengths[path] for span in path_spans):
                raise ValueError(f"Infrastructure interval outside {path}")
        return InfrastructureData(spans)
    except (KeyError,TypeError) as exc:
        raise ValueError(f"Invalid infrastructure structure: {exc}") from exc


def _material(name, color, roughness=0.8, metallic=0.0, *, scene=None):
    if scene is not None and scene_owner(scene) != OWNER:
        return owned_material(scene, name, color, roughness, metallic)
    mat = bpy.data.materials.get(name) or bpy.data.materials.new(name)
    if not mat.use_nodes:
        mat.use_nodes = True
    shader = next(n for n in mat.node_tree.nodes if n.type == "BSDF_PRINCIPLED")
    shader.inputs["Base Color"].default_value = (*color, 1)
    shader.inputs["Roughness"].default_value = roughness
    shader.inputs["Metallic"].default_value = metallic
    return mat


def _surface(scene, group, name, rows, material, *, collision=False, stripes=None):
    vertices = [tuple(v) for row in rows for v in row]
    width = len(rows[0])
    faces = []
    for i in range(len(rows)-1):
        for j in range(width-1):
            a = i*width+j
            # Reorient below if the right-hand kerb's vertex order points down.
            faces.extend([(a,a+1,a+width+1),(a,a+width+1,a+width)])
    for i, face in enumerate(faces):
        a,b,c = [Vector(vertices[k]) for k in face]
        if (b-a).cross(c-a).z < 0:
            faces[i] = tuple(reversed(face))
    obj = mesh_object(scene,group,name,vertices,faces,"infrastructure")
    obj.data.materials.append(material)
    if stripes:
        obj.data.materials.append(stripes)
        per_row=(width-1)*2
        for polygon in obj.data.polygons:
            polygon.material_index = (polygon.index//per_row//round(2/SURFACE_SPACING_M)) % 2
    result=[obj]
    if collision:
        collider=mesh_object(scene,group,name+'-colonly',vertices,faces,"infrastructure")
        collider.hide_render=True
        result.append(collider)
    return result


def _road_tree(scene):
    vertices,faces=[],[]
    for obj in scene.objects:
        if obj.type!='MESH' or not obj.name.endswith('-colonly'):
            continue
        if obj.get('generator_part')!='road' and not obj.name.startswith('Pit_'):
            continue
        base=len(vertices)
        vertices.extend([obj.matrix_world @ v.co for v in obj.data.vertices])
        faces.extend([tuple(base+i for i in p.vertices) for p in obj.data.polygons])
    if not faces:
        raise ValueError("Build the road before infrastructure")
    return BVHTree.FromPolygons(vertices,faces)


def _drivable_intersection(tree, a, b, width):
    # Conservative samples across the whole proposed wall, including caps.
    direction=(b-a).normalized()
    side=Vector((-direction.y,direction.x,0)).normalized()
    for t in (0,0.25,0.5,0.75,1):
        for offset in (-width/2,0,width/2):
            p=a.lerp(b,t)+side*offset
            if tree.ray_cast(Vector((p.x,p.y,1000)),Vector((0,0,-1)),2000)[0] is not None:
                return True
    return False


def _wall_box(a,b,width,height):
    direction=(b-a).normalized()
    side=Vector((-direction.y,direction.x,0)).normalized()*width/2
    up=Vector((0,0,height))
    vertices=[tuple(v) for v in (a-side,a+side,b+side,b-side,a-side+up,a+side+up,b+side+up,b-side+up)]
    # Godot's one-sided trimesh must stop a car entering the box, not exiting it.
    faces=[(0,1,2,3),(4,7,6,5),(0,4,5,1),(1,5,6,2),(2,6,7,3),(3,7,4,0)]
    return vertices,faces


def _guardrail(a,b,width,height,post):
    """Original corrugated metal bands; gameplay keeps the simple wall envelope."""
    direction=(b-a).normalized()
    side=Vector((-direction.y,direction.x,0)).normalized()
    vertices,faces=[],[]
    for sign in (-1,1):
        for level in (.43,.75):
            profile=[(-.11,.39),(-.055,.48),(0,.39),(.055,.48),(.11,.39)]
            rows=[[point+side*(sign*width*x)+Vector((0,0,height*(level+z)))
                   for z,x in profile] for point in (a,b)]
            base=len(vertices)
            vertices.extend(rows[0]+rows[1])
            for i in range(4):
                faces.append((base+i,base+i+1,base+i+6,base+i+5))
    if post:
        v,f=_wall_box(a,a+direction*.10,.12,height)
        base=len(vertices)
        vertices.extend(v)
        faces.extend(tuple(base+i for i in face) for face in f)
    return vertices,faces


def span_sections(sections, span, track):
    selected = [s for s in sections if span.start_m <= s.s_m <= span.end_m]
    if span.path == 'main' and track.main.closed and span.end_m == track.main.length_m:
        selected.append(sections[0])
    return selected


def surface_rows(span, sections):
    """The actual kerb/runoff/decal vertices, also used to grade adjoining land."""
    sign = 1 if span.side == 'left' else -1
    result = []
    for section in sections:
        width = section.left_width_m if sign == 1 else section.right_width_m
        outward = Vector(section.left) * sign
        edge = Vector(section.center) + outward * (width + span.offset_m)
        if span.kind == 'kerb':
            ramp = max(0, min(1, (section.s_m-span.start_m)/4, (span.end_m-section.s_m)/4))
            result.append((edge, edge + outward * span.width_m * .5 + Vector(section.up)*span.height_m*ramp,
                           edge + outward * span.width_m))
        else:
            lift = Vector(section.up) * span.height_m
            result.append((edge + lift, edge + outward * span.width_m + lift))
    return result


def build_infrastructure(scene: bpy.types.Scene, track: TrackData, config: InfrastructureData) -> list[bpy.types.Object]:
    main=sample_sections(track.main,SURFACE_SPACING_M)
    pit=sample_sections(track.pit,SURFACE_SPACING_M)
    barrier_sections={'main':sample_sections(track.main,2), 'pit':sample_sections(track.pit,2)}
    replace_generated(scene,"infrastructure")
    material = partial(_material, scene=scene)
    mats={
        "pit":material('RoadBase',(0.065,0.073,0.08),0.9),
        "red":material('KerbRed',(0.48,0.025,0.02)),
        "white":material('RoadWhite',(0.78,0.79,0.76)),
        "runoff":material('RunoffBlue',(0.035,0.16,0.31)),
        "wall":material('BarrierConcrete',(0.5,0.52,0.5)),
        "metal":material('FenceSteel',(0.28,0.32,0.33),0.45,0.7),
    }
    objects=[]
    # Open path only: there is no final-to-first face.
    chunk_rows=round(64/SURFACE_SPACING_M)
    for chunk,start in enumerate(range(0,len(pit)-1,chunk_rows)):
        end=min(start+chunk_rows,len(pit)-1)
        rows=[edge_points(s) for s in pit[start:end+1]]
        objects.extend(_surface(scene,'PIT_LANE',f'Pit_{chunk:03d}',rows,mats['pit'],collision=True))
    tree=_road_tree(scene)
    for span in config.elements:
        sections=main if span.path=='main' else pit
        if span.kind=='barrier':
            sections=barrier_sections[span.path]
        selected=span_sections(sections, span, track)
        if len(selected)<2:
            continue
        if span.kind!='barrier':
            rows=surface_rows(span, selected)
            name=('Kerb_' if span.kind=='kerb' else 'Runoff_' if span.kind=='runoff' else 'Paint_')+span.id
            group='KERBS_RUNOFF' if span.kind!='paint' else 'TRACK_VISUAL'
            material=mats['red'] if span.kind=='kerb' else mats['runoff'] if span.kind=='runoff' else mats['white']
            if span.kind == 'runoff' and span.surface != 'legacy':
                color = {'asphalt':(.12,.125,.13), 'gravel':(.42,.35,.25), 'grass':(.12,.24,.08)}[span.surface]
                material = _material('Runoff'+span.surface.title(), color, .96, scene=scene)
            objects.extend(_surface(scene,group,name,rows,material,collision=span.kind!='paint',
                                    stripes=mats['white'] if span.kind=='kerb' else None))
        else:
            sign=1 if span.side=='left' else -1
            rows=[Vector(s.center)+Vector(s.left)*sign*
                  ((s.left_width_m if sign==1 else s.right_width_m)+span.offset_m+span.width_m/2)
                  for s in selected]
            vertices,faces=[],[]
            visual_vertices,visual_faces=[],[]
            fence_vertices,fence_faces=[],[]
            protected=0
            for segment,(a,b) in enumerate(zip(rows,rows[1:])):
                if _drivable_intersection(tree,a,b,span.width_m+0.6):
                    protected+=1
                    continue
                v,f=_wall_box(a,b,span.width_m,span.height_m)
                base=len(vertices)
                vertices.extend(v)
                faces.extend([tuple(base+i for i in p) for p in f])
                if span.visual_profile=='armco':
                    vv,vf=_guardrail(a,b,span.width_m,span.height_m,segment%2==0)
                    base=len(visual_vertices)
                    visual_vertices.extend(vv)
                    visual_faces.extend(tuple(base+i for i in face) for face in vf)
                if span.fence_height_m>0:
                    for level in (0.15,span.fence_height_m/2,span.fence_height_m-0.02):
                        up=Vector((0,0,span.height_m+level))
                        v,f=_wall_box(a+up,b+up,0.018,0.018)
                        base=len(fence_vertices)
                        fence_vertices.extend(v)
                        fence_faces.extend([tuple(base+i for i in p) for p in f])
                    if segment%4==0:
                        up=Vector((0,0,span.height_m))
                        v,f=_wall_box(a+up,a+up+(b-a).normalized()*0.06,0.06,span.fence_height_m)
                        base=len(fence_vertices)
                        fence_vertices.extend(v)
                        fence_faces.extend([tuple(base+i for i in p) for p in f])
            if vertices:
                name='Barrier_'+span.id
                obj=mesh_object(scene,'BARRIERS_COLLISION',name,
                                visual_vertices if span.visual_profile=='armco' else vertices,
                                visual_faces if span.visual_profile=='armco' else faces,'infrastructure')
                obj.data.materials.append(mats['metal'] if span.visual_profile=='armco' else mats['wall'])
                obj['visual_profile']=span.visual_profile
                obj['protected_road_segments']=protected
                collider=mesh_object(scene,'BARRIERS_COLLISION',name+'-colonly',vertices,faces,'infrastructure')
                collider.hide_render=True
                objects.extend([obj,collider])
                if fence_vertices:
                    fence=mesh_object(scene,'BARRIERS_COLLISION','Fence_'+span.id,fence_vertices,fence_faces,'infrastructure')
                    fence.data.materials.append(mats['metal'])
                    objects.append(fence)
    scene.view_layers[0].update()
    for obj in objects:
        if obj.name.endswith('-colonly'):
            obj.hide_set(True,view_layer=scene.view_layers[0])
    return objects
