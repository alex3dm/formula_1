import json
import math
from pathlib import Path
import tempfile
import unittest
import bpy
from mathutils import Vector
from mathutils.bvhtree import BVHTree
from tests.support import require_module
from tools.track.model import TrackData, RoadPath, Station


def station(position, left=3, right=3, bank=0):
    return Station(position, left, right, bank, ["synthetic"], "estimated")


class InfrastructureTests(unittest.TestCase):
    def setUp(self):
        self.module = require_module("tools.blender.infrastructure")
        self.road = require_module("tools.blender.build_track")
        self.scene = bpy.data.scenes.new("InfrastructureTest")
        self.scene["generator_owner"] = "sochi_2021"
        self.track = TrackData("sochi-2021", "2021-09-26", "m", 5848, (39.968,43.410,0), "clockwise",
                    RoadPath(False, [station((0,0,0)), station((0,100,0))]),
                    RoadPath(False, [station((0,20,0),1.5,1.5),station((-10,30,0),1.5,1.5),
                                     station((-10,60,0),1.5,1.5),station((0,80,0),1.5,1.5)]), [], {})
        self.temp = tempfile.TemporaryDirectory()
        self.addCleanup(self.temp.cleanup)
        def cleanup():
            for obj in list(self.scene.objects):
                bpy.data.objects.remove(obj, do_unlink=True)
            bpy.data.scenes.remove(self.scene)
        self.addCleanup(cleanup)

    def span(self, kind="kerb", **kwargs):
        result = dict(id="fixture-" + kind, kind=kind, path="main", side="left", start_m=10, end_m=90,
                      width_m=1, height_m=0.06, offset_m=0, source_ids=["synthetic"], confidence="estimated")
        result.update(kwargs)
        return result

    def config(self, elements):
        path = Path(self.temp.name) / "infrastructure.json"
        path.write_text(json.dumps(dict(schema_version=1,elements=elements)))
        return self.module.load_infrastructure(path, self.track)

    def build(self, elements):
        self.road.build_road(self.scene, self.track)
        return self.module.build_infrastructure(self.scene,self.track,self.config(elements))

    def tree(self, objects):
        vertices,faces=[],[]
        for o in objects:
            base=len(vertices)
            vertices.extend([o.matrix_world @ v.co for v in o.data.vertices])
            faces.extend([tuple(base+i for i in p.vertices) for p in o.data.polygons])
        return BVHTree.FromPolygons(vertices,faces)

    def test_kerb_edges_follow_variable_width_and_bank(self):
        self.track.main = RoadPath(False, [station((0,0,0),2,3,10),station((0,100,0),4,3,10)])
        objects=self.build([self.span()])
        kerbs=[o for o in objects if o.name.startswith("Kerb_") and not o.name.endswith("-colonly")]
        self.assertTrue(kerbs)
        errors=[]
        for obj in kerbs:
            for i in range(0,len(obj.data.vertices),3):
                p=obj.matrix_world @ obj.data.vertices[i].co
                width=2+p.y*0.02
                expected=Vector((-width*math.cos(math.radians(10)),p.y,width*math.sin(math.radians(10))))
                errors.append((p-expected).length)
        self.assertLessEqual(max(errors),1e-4)

    def test_pit_entry_and_exit_have_no_collision_step(self):
        objects=self.build([])
        colliders=[o for o in self.scene.objects if o.type=='MESH' and o.name.endswith('-colonly')]
        tree=self.tree(colliders)
        missing=0
        errors=[]
        for a,b in zip(self.track.pit.stations,self.track.pit.stations[1:]):
            for j in range(41):
                p=Vector(a.position_enu).lerp(Vector(b.position_enu),j/40)
                hit=tree.ray_cast(p+Vector((0,0,5)),Vector((0,0,-1)))[0]
                if hit is None: missing+=1
                else: errors.append(abs(hit.z))
        self.assertEqual(missing,0)
        self.assertLessEqual(max(errors),1e-4)
        self.assertTrue(any(o.name.startswith('Pit_') for o in objects))

    def test_barriers_do_not_close_pit_or_cross_racing_surface(self):
        objects=self.build([self.span('barrier',width_m=0.5,height_m=1.1,offset_m=1,start_m=0,end_m=100)])
        walls=[o for o in objects if o.name.startswith('Barrier_') and o.name.endswith('-colonly')]
        self.assertTrue(walls)
        tree=self.tree(walls)
        intersections=[]
        # Independent sampling of the accepted open pit path at wall height.
        for a,b in zip(self.track.pit.stations,self.track.pit.stations[1:]):
            for j in range(201):
                p=Vector(a.position_enu).lerp(Vector(b.position_enu),j/200)
                if tree.ray_cast(p+Vector((0,0,3)),Vector((0,0,-1)),4)[0] is not None:
                    intersections.append(tuple(p))
        for y in range(101):
            for x in (-2.99,0,2.99):
                if tree.ray_cast(Vector((x,y,3)),Vector((0,0,-1)),4)[0] is not None:
                    intersections.append((x,y))
        self.assertEqual(intersections,[])

    def test_barrier_box_faces_point_out_of_solid(self):
        # Inward faces become one-way traps in Godot's single-sided trimesh.
        for end in ((2, 0, 0), (0, 2, 0), (1, 2, 0.3)):
            vertices, faces = self.module._wall_box(Vector((0, 0, 0)), Vector(end), 0.5, 1.1)
            points = [Vector(v) for v in vertices]
            center = sum(points, Vector()) / len(points)
            for index, face in enumerate(faces):
                with self.subTest(end=end, face=index):
                    a, b, c = [points[i] for i in face[:3]]
                    normal = (b - a).cross(c - a)
                    face_center = sum((points[i] for i in face), Vector()) / len(face)
                    self.assertGreater(normal.dot(face_center - center), 0.0,
                                       'all six faces must collide from outside, not trap a car inside')

    def test_tight_pit_bend_preserves_outer_edge_between_rows(self):
        self.track.pit = RoadPath(False, [station(
            (10*math.cos(i*math.pi/200), 10*math.sin(i*math.pi/200), 0)) for i in range(101)])
        objects = self.build([])
        tree = self.tree([o for o in objects if o.name.startswith('Pit_') and o.name.endswith('-colonly')])
        missing = []
        for i in range(15, 185):
            angle = i*math.pi/400
            if tree.ray_cast(Vector((12.98*math.cos(angle),12.98*math.sin(angle),5)),Vector((0,0,-1)),10)[0] is None:
                missing.append(i)
        self.assertEqual(missing, [])

    def test_real_pitwall_separates_start_straight_from_historical_pit(self):
        from tools.track.model import load_track, sample_sections
        root = Path(__file__).resolve().parents[2]
        self.track = load_track(root/'data/sochi_2021.json')
        self.road.build_road(self.scene, self.track)
        config = self.module.load_infrastructure(root/'data/infrastructure_2021.json', self.track)
        objects = self.module.build_infrastructure(self.scene, self.track, config)
        wall = [o for o in objects if o.name == 'Barrier_pitwall-colonly']
        self.assertTrue(wall)
        main = min(sample_sections(self.track.main,2), key=lambda s:abs(s.s_m-100))
        pit = min(sample_sections(self.track.pit,2), key=lambda s:math.dist(s.center,main.center))
        a, b = Vector(main.center)+Vector((0,0,.5)), Vector(pit.center)+Vector((0,0,.5))
        self.assertIsNotNone(self.tree(wall).ray_cast(a,(b-a).normalized(),(b-a).length)[0])

    def test_unknown_dimensions_are_marked_estimated(self):
        for key in ('source_ids','confidence'):
            bad=self.span()
            bad.pop(key)
            with self.subTest(key),self.assertRaises(ValueError):
                self.config([bad])

    def test_catch_fence_is_visible_geometry_not_heavy_collision(self):
        objects=self.build([self.span('barrier',width_m=0.5,height_m=1.1,offset_m=2,
                                     fence_height_m=2.4,start_m=0,end_m=15)])
        fences=[o for o in objects if o.name.startswith('Fence_')]
        self.assertTrue(fences)
        self.assertTrue(all(not o.hide_render and not o.name.endswith('-colonly') for o in fences))
        self.assertAlmostEqual(max(v.co.z for o in fences for v in o.data.vertices),3.5,places=4)
        colliders=[o for o in objects if o.name.startswith('Barrier_') and o.name.endswith('-colonly')]
        self.assertLessEqual(max(v.co.z for o in colliders for v in o.data.vertices),1.1001)

    def test_infrastructure_update_preserves_road_and_manual_objects(self):
        self.road.build_road(self.scene,self.track)
        road=next(o for o in self.scene.objects if o.name=='Road_000')
        manual=bpy.data.objects.new('ManualInfrastructureDetail',None)
        self.scene.collection.objects.link(manual)
        for _ in range(2):
            self.module.build_infrastructure(self.scene,self.track,self.config([self.span()]))
            self.assertIs(bpy.data.objects.get(manual.name),manual)
            self.assertIs(bpy.data.objects.get(road.name),road)

    def test_invalid_intervals_and_negative_width_are_rejected(self):
        for kwargs in (dict(start_m=90,end_m=10),dict(width_m=-1),dict(end_m=101),dict(offset_m=-2)):
            with self.subTest(kwargs),self.assertRaises(ValueError):
                self.config([self.span(**kwargs)])

    def test_armco_visual_has_open_bands_but_preserves_solid_gameplay_barrier(self):
        objects=self.build([self.span('barrier',width_m=.5,height_m=1.1,offset_m=2,
                                     visual_profile='armco',fence_height_m=2.4)])
        visual=[o for o in objects if o.name.startswith('Barrier_') and not o.name.endswith('-colonly')]
        collision=[o for o in objects if o.name.startswith('Barrier_') and o.name.endswith('-colonly')]
        origin=Vector((0,51,.12))
        direction=Vector((-1,0,0))
        self.assertIsNone(self.tree(visual).ray_cast(origin,direction,10)[0],
                          'metal rail must have open space below the beam, not concrete infill')
        self.assertIsNotNone(self.tree(collision).ray_cast(origin,direction,10)[0])
        self.assertIsNotNone(self.tree(visual).ray_cast(Vector((0,51,.55)),direction,10)[0])
        self.assertLessEqual(max(v.co.z for o in collision for v in o.data.vertices),1.1001)

    def test_unknown_visual_profile_is_not_silently_accepted(self):
        with self.assertRaises(ValueError):
            self.config([self.span('barrier',visual_profile='unknown')])
