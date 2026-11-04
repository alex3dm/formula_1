"""Independent geometric/material/resource contracts for owned surroundings."""
import json
import math
from pathlib import Path
import tempfile
import unittest
import bpy
from mathutils import Vector
from mathutils.bvhtree import BVHTree
from tests.support import require_module


class EnvironmentTests(unittest.TestCase):
    def setUp(self):
        self.environment = require_module('tools.blender.environment')
        self.materials = require_module('tools.blender.materials')
        self.scene = bpy.data.scenes.new('EnvironmentTest')
        self.scene['generator_owner'] = 'sochi_2021'
        self.temp = tempfile.TemporaryDirectory()
        self.addCleanup(self.temp.cleanup)
        def cleanup():
            for o in list(self.scene.objects):
                bpy.data.objects.remove(o, do_unlink=True)
            bpy.data.scenes.remove(self.scene)
        self.addCleanup(cleanup)

    def landmarks(self):
        return [self.environment.Landmark('fixture', (12,23,0),
                [(10,20,0),(14,20,0),(14,26,0),(10,26,0)], 8,
                ['synthetic'], 'estimated', ['https://example.test/reference'])]

    def test_landmark_positions_and_extents_match_accepted_data(self):
        objects = self.environment.build_environment(self.scene, self.landmarks())
        points = [o.matrix_world @ v.co for o in objects if o.type=='MESH' for v in o.data.vertices]
        self.assertTrue(points)
        low = Vector(tuple(min(v[i] for v in points) for i in range(3)))
        high = Vector(tuple(max(v[i] for v in points) for i in range(3)))
        self.assertLessEqual(((low+high)/2-Vector((12,23,4))).length,1e-4)
        self.assertLessEqual((high-low-Vector((4,6,8))).length,1e-4)

    def test_export_materials_have_saved_images_and_uvs(self):
        objects = self.environment.build_environment(self.scene, self.landmarks())
        mats = self.materials.create_game_materials(self.scene, Path(self.temp.name))
        self.assertIn('RoadBase', mats)
        missing, procedural = [], []
        image_count = 0
        for mat in mats.values():
            shader = next(n for n in mat.node_tree.nodes if n.type=='BSDF_PRINCIPLED')
            for node in mat.node_tree.nodes:
                if node.type=='TEX_IMAGE':
                    image_count += 1
                    if node.image is None or not Path(bpy.path.abspath(node.image.filepath)).is_file():
                        missing.append(mat.name)
            for socket in ('Base Color','Roughness','Metallic','Normal'):
                for link in shader.inputs[socket].links:
                    if link.from_node.type not in ('TEX_IMAGE','NORMAL_MAP','SEPARATE_COLOR'):
                        procedural.append((mat.name,socket))
        self.assertGreater(image_count, 0)
        self.assertEqual(missing, [])
        self.assertEqual(procedural, [])
        self.assertTrue(all(o.data.uv_layers for o in objects if o.type=='MESH'))

    def test_environment_rebuild_preserves_manual_detail_and_other_layers(self):
        sentinel = bpy.data.objects.new('ManualDetail', None)
        self.scene.collection.objects.link(sentinel)
        road = bpy.data.objects.new('RoadSentinel', None)
        road['generator_owner'], road['generator_part'] = 'sochi_2021','road'
        self.scene.collection.objects.link(road)
        for _ in range(2):
            self.environment.build_environment(self.scene, self.landmarks())
            self.assertIs(bpy.data.objects.get(sentinel.name), sentinel)
            self.assertIs(bpy.data.objects.get(road.name), road)

    def test_every_external_resource_has_allowed_source(self):
        catalog = dict(sources=[dict(id='own',review_status='approved',license='CC0-1.0'),
                                dict(id='blocked',review_status='blocked',license='unknown')])
        audit = self.materials.audit_resource_sources
        self.assertEqual(audit({'texture':['own']}, catalog), [])
        for sources in (['blocked'], ['missing'], []):
            self.assertTrue(audit({'texture':sources}, catalog))

    def test_material_nodes_can_be_renamed_and_localized(self):
        path = Path(self.temp.name)
        mats = self.materials.create_game_materials(self.scene, path)
        mat = mats['RoadBase']
        shader = next(n for n in mat.node_tree.nodes if n.type=='BSDF_PRINCIPLED')
        shader.name = 'Основной шейдер'
        shader.inputs['Roughness'].default_value = .1
        self.materials.create_game_materials(self.scene, path)
        self.assertGreater(shader.inputs['Roughness'].default_value, .7)
        self.assertTrue(shader.inputs['Base Color'].is_linked)

    def test_saved_normal_maps_reload_as_non_color_data(self):
        path = Path(self.temp.name)
        mats = self.materials.create_game_materials(self.scene,path)
        images = {n.image for m in mats.values() for n in m.node_tree.nodes
                  if n.type=='TEX_IMAGE' and n.get('sochi_slot')=='normal'}
        for image in images:
            bpy.data.images.remove(image)
        mats = self.materials.create_game_materials(self.scene,path)
        images = [n.image for m in mats.values() for n in m.node_tree.nodes
                  if n.type=='TEX_IMAGE' and n.get('sochi_slot')=='normal']
        self.assertTrue(images)
        self.assertTrue(all(i.colorspace_settings.is_data for i in images))

    def test_invalid_landmarks_are_rejected_before_scene_replacement(self):
        path = Path(self.temp.name)/'landmarks.json'
        good = dict(id='fixture',position_enu=[12,23,0],footprint_enu=[[10,20,0],[14,20,0],[14,26,0],[10,26,0]],
                    height_m=8,source_ids=['synthetic'],confidence='estimated',reference_urls=['https://example.test'])
        for delta in (dict(height_m=-1),dict(height_m=float('nan')),dict(source_ids=[]),dict(confidence='unknown'),dict(footprint_enu=[])):
            path.write_text(json.dumps(dict(schema_version=1,historical_epoch='2021-09-26',landmarks=[good|delta])))
            with self.subTest(delta), self.assertRaises(ValueError):
                self.environment.load_landmarks(path)

    def test_fisht_has_open_centre_and_dome_has_high_centre(self):
        footprint = [(20*math.cos(i*math.pi/24),30*math.sin(i*math.pi/24),0) for i in range(48)]
        heights = {}
        for kind in ('fisht','bolshoy'):
            item = self.environment.Landmark(kind,(0,0,0),footprint,20,['synthetic'],'estimated',['https://example.test'],kind=kind)
            objects = self.environment.build_environment(self.scene,[item])
            vertices,faces = [],[]
            for o in objects:
                base = len(vertices)
                vertices.extend([o.matrix_world@v.co for v in o.data.vertices])
                faces.extend([tuple(base+i for i in p.vertices) for p in o.data.polygons])
            low = Vector(tuple(min(v[i] for v in vertices) for i in range(3)))
            high = Vector(tuple(max(v[i] for v in vertices) for i in range(3)))
            self.assertLessEqual((high-low-Vector((40,60,20))).length,1e-4)
            hit = BVHTree.FromPolygons(vertices,faces).ray_cast(Vector((0,0,50)),Vector((0,0,-1)),60)[0]
            heights[kind] = hit.z if hit is not None else 0
        self.assertLess(heights['fisht'],10)
        self.assertAlmostEqual(heights['bolshoy'],20,places=4)

    def test_fisht_wings_descend_toward_outer_facade_instead_of_floating_petals(self):
        footprint=[(20*math.cos(i*math.pi/24),30*math.sin(i*math.pi/24),0) for i in range(48)]
        item=self.environment.Landmark('fisht',(0,0,0),footprint,20,['synthetic'],'estimated',['https://example.test'],kind='fisht')
        objects=self.environment.build_environment(self.scene,[item])
        vertices,faces=[],[]
        for obj in objects:
            base=len(vertices)
            vertices.extend(v.co.copy() for v in obj.data.vertices)
            faces.extend(tuple(base+i for i in p.vertices) for p in obj.data.polygons)
        hit=BVHTree.FromPolygons(vertices,faces).ray_cast(Vector((30,0,12)),Vector((-1,0,0)),25)[0]
        self.assertIsNotNone(hit,'a broad sloping wing must connect its high inner edge toward the lower facade')
        if hit is not None:
            self.assertGreater(hit.x,6,'roof must still leave the stadium centre open')

    def test_dome_normals_are_continuous_at_coincident_roof_corners(self):
        footprint=[(20*math.cos(i*math.pi/24),30*math.sin(i*math.pi/24),0) for i in range(48)]
        item=self.environment.Landmark('bolshoy',(0,0,0),footprint,20,['synthetic'],'estimated',['https://example.test'],kind='bolshoy')
        objects=self.environment.build_environment(self.scene,[item])
        roof=next(o for o in objects if any(m.name=='RoofWhite' for m in o.data.materials))
        mesh=roof.data
        normals={}
        for loop in mesh.loops:
            point=tuple(round(x,5) for x in mesh.vertices[loop.vertex_index].co)
            normals.setdefault(point,[]).append(mesh.corner_normals[loop.index].vector.copy())
        errors=[(n-a[0]).length for a in normals.values() if len(a)>1 for n in a[1:]]
        self.assertTrue(errors)
        self.assertLess(max(errors),1e-4,'disconnected smooth-marked quads must not produce faceted stadium highlights')

    def test_iceberg_has_varied_blue_cladding_not_generic_concrete_box(self):
        item = self.landmarks()[0]
        item.kind = 'iceberg'
        objects = self.environment.build_environment(self.scene,[item])
        names = {m.name for o in objects for m in o.data.materials}
        self.assertTrue({'FacadeBlue','FacadePaleBlue'}<=names)

    def test_pit_glazing_and_garage_doors_are_visible_not_behind_concrete(self):
        item=self.landmarks()[0]
        item.kind='pit'
        objects=self.environment.build_environment(self.scene,[item])
        for height,expected in ((1,'FenceSteel'),(3,'FacadeGlass')):
            hits=[]
            for o in objects:
                tree=BVHTree.FromPolygons([o.matrix_world@v.co for v in o.data.vertices],
                                         [tuple(p.vertices) for p in o.data.polygons])
                hit,normal,index,distance=tree.ray_cast(Vector((5,23,height)),Vector((1,0,0)),20)
                if hit is not None:
                    hits.append((distance,o.data.materials[o.data.polygons[index].material_index].name))
            self.assertTrue(hits)
            self.assertEqual(min(hits)[1],expected)

    def test_pit_garage_doors_reach_near_ground_instead_of_a_high_concrete_podium(self):
        item=self.landmarks()[0]
        item.kind='pit'
        objects=self.environment.build_environment(self.scene,[item])
        hits=[]
        for obj in objects:
            tree=BVHTree.FromPolygons([v.co for v in obj.data.vertices],[tuple(p.vertices) for p in obj.data.polygons])
            hit,normal,index,distance=tree.ray_cast(Vector((5,23,.4)),Vector((1,0,0)),20)
            if hit is not None:
                hits.append((distance,obj.data.materials[obj.data.polygons[index].material_index].name))
        self.assertTrue(hits)
        self.assertEqual(min(hits)[1],'FenceSteel','garage entrance must not float above a building-height-scaled plinth')

    def test_grandstand_has_elevated_seating_and_open_front(self):
        item=self.landmarks()[0]
        item.kind='grandstand'
        objects=self.environment.build_environment(self.scene,[item])
        seats=[o for o in objects if any(m.name=='SeatBlue' for m in o.data.materials)]
        self.assertTrue(seats)
        self.assertGreater(max(v.co.z for o in seats for v in o.data.vertices),item.height_m*.5)

    def test_historical_grass_is_not_an_opaque_building(self):
        item=self.landmarks()[0]
        item.kind='grass'
        item.footprint_enu=[(x,y,-.17) for x,y,z in item.footprint_enu]
        item.position_enu=(12,23,-.17)
        item.height_m=.005
        objects=self.environment.build_environment(self.scene,[item])
        self.assertEqual({m.name for o in objects for m in o.data.materials},{'ParkGrass'})
        self.assertAlmostEqual(max(v.co.z for o in objects for v in o.data.vertices),-.165,places=5)

    def test_estimated_planting_does_not_intrude_on_road(self):
        from tools.track.model import TrackData,RoadPath,Station
        stations=[Station((0,y,0),3,3,0,['synthetic'],'estimated') for y in (0,100)]
        track=TrackData('sochi-2021','2021-09-26','m',5848,(39.968,43.410,0),'clockwise',
                        RoadPath(False,stations),RoadPath(False,stations),[],{})
        grass=self.environment.Landmark('lawn',(0,50,-.17),[(-1,20,-.17),(1,20,-.17),(1,80,-.17),(-1,80,-.17)],
                                       .005,['synthetic'],'estimated',['https://example.test'],kind='grass')
        self.assertEqual(self.environment.build_park_planting(self.scene,[grass],track),[])
        grass.footprint_enu=[(-30,20,-.17),(-15,20,-.17),(-15,80,-.17),(-30,80,-.17)]
        grass.position_enu=(-22.5,50,-.17)
        objects=self.environment.build_park_planting(self.scene,[grass],track)
        self.assertTrue(objects)
        self.assertTrue(all(v.co.x < -8 for o in objects for v in o.data.vertices))

    def test_track_dressing_follows_banked_road_without_new_collision(self):
        from tools.track.model import TrackData,RoadPath,Station
        from tools.blender.build_track import build_road
        stations = [Station((0,y,0),3,3,5,['synthetic'],'estimated') for y in (0,100)]
        track = TrackData('sochi-2021','2021-09-26','m',5848,(39.968,43.410,0),'clockwise',
                          RoadPath(False,stations),RoadPath(False,stations),[],{})
        build_road(self.scene,track)
        objects = self.environment.build_track_dressing(self.scene,track)
        lines = [o for o in objects if o.name.startswith('EdgeLine_')]
        self.assertTrue(lines)
        self.assertFalse(any(o.name.endswith('-colonly') for o in lines))
        for obj in lines:
            for v in obj.data.vertices:
                p = obj.matrix_world@v.co
                expected = -p.x*math.tan(math.radians(5))+.006/math.cos(math.radians(5))
                self.assertAlmostEqual(p.z,expected,places=4)

    def test_start_line_marking_uses_start_annotation_not_route_zero(self):
        from tools.track.model import TrackData,RoadPath,Station
        stations=[Station((0,y,0),3,3,0,['synthetic'],'estimated') for y in (0,100)]
        track=TrackData('sochi-2021','2021-09-26','m',5848,(39.968,43.410,0),'clockwise',
                        RoadPath(False,stations),RoadPath(False,stations),[],{'start_line_s_m':40,'control_line_s_m':0})
        objects=self.environment.build_track_dressing(self.scene,track)
        lines=[o for o in objects if o.name.startswith('StartLine_')]
        self.assertTrue(lines)
        self.assertTrue(all(abs(v.co.y-40)<=.16 for o in lines for v in o.data.vertices))
        self.assertFalse(any(o.name.endswith('-colonly') for o in lines))

    def test_adler_silver_cladding_is_visible_instead_of_reusing_iceberg_blue(self):
        item=self.landmarks()[0]
        item.kind='adler'
        objects=self.environment.build_environment(self.scene,[item])
        hits=[]
        for obj in objects:
            tree=BVHTree.FromPolygons([v.co for v in obj.data.vertices],[tuple(p.vertices) for p in obj.data.polygons])
            hit,normal,index,distance=tree.ray_cast(Vector((5,23,4)),Vector((1,0,0)),20)
            if hit is not None:
                hits.append((distance,obj.data.materials[obj.data.polygons[index].material_index].name))
        self.assertTrue(hits)
        self.assertEqual(min(hits)[1],'FacadeSilver')

    def test_background_building_has_visible_glazing_not_a_solid_placeholder(self):
        item=self.landmarks()[0]
        item.kind='background'
        objects=self.environment.build_environment(self.scene,[item])
        hits=[]
        for obj in objects:
            tree=BVHTree.FromPolygons([v.co for v in obj.data.vertices],[tuple(p.vertices) for p in obj.data.polygons])
            hit,normal,index,distance=tree.ray_cast(Vector((5,23,2)),Vector((1,0,0)),20)
            if hit is not None:
                hits.append((distance,obj.data.materials[obj.data.polygons[index].material_index].name))
        self.assertTrue(hits)
        self.assertEqual(min(hits)[1],'FacadeGlass')

    def test_plaza_paths_and_furniture_are_estimates_and_do_not_cover_driving_surface(self):
        from tools.track.model import TrackData,RoadPath,Station
        from tools.blender.build_track import build_road
        function=getattr(self.environment,'build_park_details',None)
        self.assertTrue(callable(function),'plaza/detail builder is missing')
        stations=[Station((0,y,0),3,3,0,['synthetic'],'estimated') for y in (0,100)]
        track=TrackData('sochi-2021','2021-09-26','m',5848,(39.968,43.410,0),'clockwise',
                        RoadPath(False,stations),RoadPath(False,stations),[],{})
        build_road(self.scene,track)
        item=self.landmarks()[0]
        item.kind='cauldron'
        objects=function(self.scene,[item],track)
        self.assertTrue(objects)
        self.assertTrue(all(o.get('placement_confidence')=='estimated' for o in objects))
        self.assertTrue(all(not o.name.endswith('-colonly') for o in objects))
        for obj in objects:
            if any(m.name=='ParkPavingLight' for m in obj.data.materials):
                self.assertTrue(all(p.normal.z>.99 for p in obj.data.polygons),'walkway faces must point up')
            for vertex in obj.data.vertices:
                self.assertGreater(abs(vertex.co.x),3.5)
