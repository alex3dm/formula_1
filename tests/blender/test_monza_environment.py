"""Measure Monza's real meshes, repeated planting and exported resources."""
import json
import math
from pathlib import Path
import tempfile
import unittest

import bpy
from mathutils import Vector
from mathutils.bvhtree import BVHTree

from tests.blender.test_export import glb_document
from tests.support import require_module
from tools.blender.build_track import build_road
from tools.blender.environment import load_landmarks
from tools.track.model import RoadPath, load_track, sample_sections, edge_points

ROOT = Path(__file__).resolve().parents[2]


def mesh_tree(objects):
    vertices, faces = [], []
    for obj in objects:
        if obj.type != "MESH":
            continue
        base = len(vertices)
        vertices.extend(obj.matrix_world @ v.co for v in obj.data.vertices)
        faces.extend(tuple(base+i for i in p.vertices) for p in obj.data.polygons)
    return BVHTree.FromPolygons(vertices, faces)


def road_volume(sections, low, high, *, closed=False):
    vertices, faces = [], []
    for a,b in zip(sections, sections[1:] + (sections[:1] if closed else [])):
        la,ra = [Vector(p) for p in edge_points(a)]
        lb,rb = [Vector(p) for p in edge_points(b)]
        base = len(vertices)
        vertices.extend(p+Vector((0,0,z)) for z in (low,high) for p in (la,ra,rb,lb))
        faces.extend(tuple(base+i for i in f) for f in
                     ((0,1,2,3),(4,7,6,5),(0,4,5,1),(1,5,6,2),(2,6,7,3),(3,7,4,0)))
    return BVHTree.FromPolygons(vertices, faces)


def remove_scene_meshes(scene):
    for obj in list(scene.objects):
        mesh = obj.data if obj.type == "MESH" else None
        bpy.data.objects.remove(obj, do_unlink=True)
        if mesh is not None and not mesh.users:
            bpy.data.meshes.remove(mesh)
    bpy.data.scenes.remove(scene)


class MonzaEnvironmentTests(unittest.TestCase):
    _unplanted_geometry = None

    def setUp(self):
        self.module = require_module("tools.blender.monza_environment")
        self.materials = require_module("tools.blender.materials")
        self.scene = bpy.data.scenes.new("MONZA_ENV_TEST")
        self.scene["generator_owner"] = "monza_2026"
        self.temp = tempfile.TemporaryDirectory()
        self.addCleanup(self.temp.cleanup)
        self.addCleanup(remove_scene_meshes, self.scene)
        self.track = load_track(ROOT / "data/monza_2026/track.json")
        self.landmarks = load_landmarks(ROOT / "data/monza_2026/landmarks.json", circuit_id="monza-2026")
        self.layout = self.module.load_layout(ROOT)
        self.layout["tree_count"] = 360
        self.layout["bridge_clearance_m"] = 4

    def build(self):
        return self.module.build_monza_environment(self.scene, self.track, self.landmarks, self.layout)

    def unplanted_geometry(self):
        """Share one generated park mesh between tests that only inspect geometry."""
        cls = type(self)
        if cls._unplanted_geometry is None:
            scene = bpy.data.scenes.new("MONZA_GEOMETRY_TEST")
            scene["generator_owner"] = "monza_2026"
            cls.addClassCleanup(remove_scene_meshes, scene)
            layout = {**self.layout, "tree_count": 0}
            cls._unplanted_geometry = self.module.build_monza_environment(
                scene, self.track, self.landmarks, layout)
            cls.addClassCleanup(setattr, cls, "_unplanted_geometry", None)
        return cls._unplanted_geometry

    def building_mesh(self, landmark_id):
        return next(obj for obj in self.unplanted_geometry() if obj.get("landmark_id") == landmark_id)

    def test_pit_front_has_sloped_glass_and_paved_apron(self):
        obj = self.building_mesh("monza_pit_building")
        glass = [p for p in obj.data.polygons
                 if obj.data.materials[p.material_index].get("logical_name") == "PitGlass"
                 and p.normal.x < -.9]
        self.assertTrue(glass)
        self.assertTrue(all(-.4 < p.normal.z < -.08 for p in glass),
                        "Above the garage doors the glazing must lean out towards pit")
        tree = mesh_tree([obj])
        for station in (258, 282, 350, 484):
            section = min(sample_sections(self.track.pit, 1), key=lambda s: abs(s.s_m-station))
            right = Vector(edge_points(section)[1])
            for offset in (.1, 2.5, 5.0):
                point = right - Vector(section.left)*offset
                hit, normal, face, _ = tree.ray_cast(point + Vector((0,0,1.3)), Vector((0,0,-1)), 2.6)
                self.assertIsNotNone(hit, f"Unpaved gap at pit station {station}, offset {offset}")
                self.assertGreater(normal.z, .9)
                if offset == .1:
                    self.assertAlmostEqual(hit.z, point.z, delta=.04, msg="Apron meets the pit edge")
                self.assertEqual(obj.data.materials[obj.data.polygons[face].material_index].get("logical_name"),
                                 "BarrierConcrete")

    def test_race_club_has_balconies_and_open_rooftop(self):
        obj = self.building_mesh("monza_building_194458105")
        tree = mesh_tree([obj])
        base = next(item.position_enu[2] for item in self.landmarks if item.id == "monza_building_194458105")
        # At northing 425 the front edge is x ≈ 113; the camera looks east from the pit.
        for z in (4.0, 7.8, 11.6):
            hit = tree.ray_cast(Vector((114,425,base+z+1.6)), Vector((0,0,-1)), 1.8)[0]
            self.assertIsNotNone(hit, f"Missing open balcony floor at {z} m")
            self.assertAlmostEqual(hit.z-base, z, delta=.06)
        for z in (6.2, 9.9):
            hit, _, face, _ = tree.ray_cast(Vector((100,425,base+z)), Vector((1,0,0)), 30)
            self.assertIsNotNone(hit)
            self.assertGreater(hit.x, 114.5, "Glazing must be behind the balcony")
            self.assertEqual(obj.data.materials[obj.data.polygons[face].material_index].get("logical_name"), "PitGlass")
        self.assertIsNone(tree.ray_cast(Vector((108,425,base+14)), Vector((1,0,0)), 10)[0],
                          "The upper terrace must be open between columns")
        hit, normal, _, _ = tree.ray_cast(Vector((114,425,base+14)), Vector((0,0,1)), 3)
        self.assertIsNotNone(hit, "Terrace must be covered")
        self.assertLess(normal.z, -.9)

    def test_podium_deck_clears_full_pit_width(self):
        obj = self.building_mesh("monza_building_219396377")
        tree = mesh_tree([obj])
        axis = Vector(min(sample_sections(self.track.pit,.5),key=lambda s:abs(s.s_m-282)).center)
        base = next(item.position_enu[2] for item in self.landmarks if item.id == "monza_building_219396377")
        up = Vector((0,0,1))
        hit, normal, _, _ = tree.ray_cast(axis + .01*up, up, 12)
        self.assertIsNotNone(hit, "Deck must still overhang the pit axis")
        deck_z = hit.z
        self.assertGreaterEqual(deck_z - axis.z, 4.99, "First hit must be the underside")
        self.assertLess(normal.z, -.9)
        sections = [s for s in sample_sections(self.track.pit,.5) if 265 <= s.s_m <= 300]
        self.assertEqual(tree.overlap(road_volume(sections,-.01,4.95)), [])
        # Also catch geometry wholly contained inside a clearance cell.
        low = [obj.matrix_world @ v.co for v in obj.data.vertices if v.co.z < deck_z - .05]
        self.assertTrue(low)
        self.assertLess(min(p.z for p in low), base + .02, "Deck must have a ground support")
        self.assertTrue(all(math.hypot(p.x-77.014,p.y-166.012) <= .51 for p in low))
        # Measure to the actual pier from the nearest left pit edge at two heights.
        left = Vector((-.99483,.10158,0))
        for z in (base + .08, deck_z - .10):
            origin = Vector((81.855,165.518,z)) + left*3
            hit = tree.ray_cast(origin, left, 3)[0]
            self.assertIsNotNone(hit)
            self.assertAlmostEqual((hit-origin).length, 1.37, delta=.04)
        main_edge = Vector((63.542,167.389,base+1.0)) - left*6
        hit = tree.ray_cast(main_edge, -left, 9)[0]
        self.assertIsNotNone(hit)
        self.assertAlmostEqual((hit-main_edge).length, 7.04, delta=.05)
        hit = tree.ray_cast(Vector((87,165,base+.01)), up, 8)[0]
        self.assertIsNotNone(hit, "The access bridge must reach across pit towards the garages")
        self.assertAlmostEqual(hit.z, deck_z, delta=.05)

    def test_centrale_has_seat_blocks_aisles_and_projecting_cabin(self):
        obj = self.building_mesh("monza_main_grandstand")
        # Local cross section derived from the surveyed-in-plan straight front edge.
        front = Vector((62.1,410.1,0))
        along = Vector((.120,.993,0)).normalized()
        out = Vector((along.y,-along.x,0))
        mesh = obj.data
        tree = mesh_tree([obj])
        runs = []
        glass = []
        for face in mesh.polygons:
            material = mesh.materials[face.material_index].get("logical_name")
            points = [mesh.vertices[v].co for v in face.vertices]
            depth = [(front-p).dot(out) for p in points]
            if material == "SeatPale" and min(depth) <= 7.5 <= max(depth):
                xs = [(p-front).dot(along) for p in points]
                runs.append((min(xs),max(xs)))
            if material == "PitGlass" and face.center.z > 9.5 and face.normal.dot(out) > .2:
                glass.append(face)
        blocks = []
        for start,end in sorted(runs):
            if blocks and start-blocks[-1][1] < .4:
                blocks[-1][1] = max(blocks[-1][1], end)
            else:
                blocks.append([start,end])
        self.assertEqual(len(blocks), 4, "There must be three real breaks in the seating")
        for a,b in zip(blocks,blocks[1:]):
            self.assertGreater(b[0]-a[1], 1)
            origin = front + along*((a[1]+b[0])/2) - out*7.5 + Vector((0,0,8))
            hit,normal,face,_ = tree.ray_cast(origin, Vector((0,0,-1)), 8)
            self.assertIsNotNone(hit, "Aisle must have a tread")
            self.assertGreater(normal.z, .9)
            self.assertNotEqual(mesh.materials[mesh.polygons[face].material_index].get("logical_name"), "SeatPale")
        self.assertGreaterEqual(len({round(f.normal.dot(along),1) for f in glass}), 5, "Rounded glass nose")
        side_roof = max(v.co.dot(out) for v in mesh.vertices
                        if v.co.z > 9 and abs((v.co-front).dot(along)-33.6) > 10)
        nose = max(mesh.vertices[v].co.dot(out) for f in glass for v in f.vertices)
        self.assertGreater(nose-side_roof, 2.5, "Booth must project towards the circuit")

    def test_first_environment_pass_refuses_shared_road_before_any_mutation(self):
        helpers = require_module("tools.blender.scene_helpers")
        other = bpy.data.scenes.new("UNRELATED_SOCHI_PREVIEW")
        other["generator_owner"] = "sochi_2021"
        self.addCleanup(bpy.data.scenes.remove, other)
        vertices, faces = [(0,0,0),(1,0,0),(0,1,0)], [(0,1,2)]
        road = helpers.mesh_object(self.scene, "TRACK_VISUAL", "ExistingSharedRoad",
                                   vertices, faces, "road")
        other.collection.children.link(road.users_collection[0])
        helpers.mesh_object(self.scene, "ENVIRONMENT_NEAR", "PrivateOldTree",
                            vertices, faces, "environment")
        before_scene = {obj.as_pointer() for obj in self.scene.objects}
        before_other = {obj.as_pointer() for obj in other.objects}
        before_meshes = {mesh.as_pointer() for mesh in bpy.data.meshes}
        before_materials = {mat.as_pointer() for mat in bpy.data.materials}
        self.layout["tree_count"] = 0
        with self.assertRaisesRegex(RuntimeError, "shared collection"):
            self.build()
        self.assertEqual({obj.as_pointer() for obj in self.scene.objects}, before_scene)
        self.assertEqual({obj.as_pointer() for obj in other.objects}, before_other,
                         "First environment/dressing must not add Monza markings to another scene")
        self.assertEqual({mesh.as_pointer() for mesh in bpy.data.meshes}, before_meshes)
        self.assertEqual({mat.as_pointer() for mat in bpy.data.materials}, before_materials)

    def test_monza_landmarks_and_planting_are_reproducible(self):
        sentinel = bpy.data.objects.new("ManualMonzaDetail", None)
        self.scene.collection.objects.link(sentinel)
        snapshots = []
        for _ in range(2):
            objects = self.build()
            ids = {o.get("landmark_id") for o in objects}
            self.assertTrue({"monza_pit_building", "monza_main_grandstand", "monza_old_oval_north",
                             "monza_old_oval_south", "monza_underpass"} <= ids)
            self.assertFalse(any("fisht" in str(i) or "bolshoy" in str(i) for i in ids))
            forest = [o for o in objects if o.get("forest_chunk")]
            self.assertGreater(len(forest), 10, "Forests must have separately culled patches")
            self.assertTrue(any(o.data.users > 1 for o in forest), "Reuse finite grove meshes")
            snapshots.append(sorted(tuple(round(v, 5) for v in (*o.location, *o.rotation_euler))
                                    for o in forest))
            self.assertIn(sentinel.name, self.scene.objects)
            self.assertTrue(all(o.get("generator_owner") == "monza_2026" for o in objects))
        self.assertEqual(snapshots[0], snapshots[1])

    def test_underpass_keeps_driving_clearance(self):
        objects = self.build()
        obstacles = [o for o in objects if o.get("forest_chunk") or str(o.get("landmark_id", "")).startswith("monza_old_oval")
                     or o.get("landmark_id") == "monza_underpass"]
        self.scene.view_layers[0].update()
        tree = mesh_tree(obstacles)
        # Independently intersected accepted OSM bridge with the modern road.
        crossing = min(sample_sections(self.track.main,1),
                       key=lambda s: math.dist(s.center[:2], (721.460,1085.960)))
        hit = tree.ray_cast(Vector((721.460, 1085.960, crossing.center[2]+.05)),
                            Vector((0,0,1)), 20)[0]
        self.assertIsNotNone(hit, "The old oval must visibly cross OVER the modern road")
        self.assertGreaterEqual(hit.z-crossing.center[2], 4-.01, "Use underside/low bank edge, not deck centre")
        for path in (self.track.main, self.track.pit):
            corridor = road_volume(sample_sections(path,5),.05,3.99,closed=path.closed)
            self.assertEqual(tree.overlap(corridor), [], "No tree, pier or oval wall in the driving volume")

    def test_monza_terrain_keeps_surfaces_clear(self):
        objects = self.unplanted_geometry()
        tiles = [o for o in objects if o.get("terrain_tile") and not o.name.endswith("-colonly")]
        shoulders = [o for o in objects if o.get("surface") == "offtrack_ground"]
        self.assertTrue(tiles and shoulders, "The sloped park and physical shoulders must be built")
        ground = mesh_tree(tiles)
        support = mesh_tree(shoulders)
        up = Vector((0, 0, 1))
        for path, stations in ((self.track.main, (80, 1800, 2440, 2730, 3456, 4890, 5440)),
                               (self.track.pit, (10, 52, 282, 400, 710))):
            sections = sample_sections(path, 1)
            for distance in stations:
                section = min(sections, key=lambda row: abs(row.s_m - distance))
                center, left = Vector(section.center), Vector(section.left)
                for sign, width in ((1, section.left_width_m), (-1, section.right_width_m)):
                    road = center + left * (sign * width * .9)
                    hit = ground.ray_cast(road + up * 15, -up, 30)[0]
                    self.assertIsNotNone(hit)
                    self.assertLessEqual(hit.z, road.z + .015, f"Ground above road at {distance}, {sign}")
                    shoulder = center + left * (sign * (width + 6))
                    self.assertIsNotNone(support.ray_cast(shoulder + up * 15, -up, 30)[0],
                                         f"No support near open road at {distance}, {sign}")

    def test_editable_terrain_does_not_show_its_collider_duplicates(self):
        shoulders = [obj for obj in self.unplanted_geometry() if obj.get("surface") == "offtrack_ground"]
        self.assertTrue(shoulders)
        scene = next(scene for scene in bpy.data.scenes if shoulders[0].name in scene.objects)
        self.assertTrue(all(obj.hide_get(view_layer=scene.view_layers[0]) for obj in shoulders),
                        "Overlapping untextured collision copies must not obscure the authored terrain")

    def test_foundations_close_gaps_at_the_race_club_and_grandstand(self):
        objects = self.unplanted_geometry()
        ground = mesh_tree([obj for obj in objects if obj.get("terrain_tile")])
        up = Vector((0, 0, 1))

        def verify_contact(building, point, outward):
            floor = ground.ray_cast(point + up * 5, -up, 10)[0]
            self.assertIsNotNone(floor)
            origin = floor + up * .045 + outward * .18
            hit = building.ray_cast(origin, -outward, .36)[0]
            self.assertIsNotNone(hit, f"Floating wall at E {point.x:.3f}, N {point.y:.3f}")

        club = mesh_tree([obj for obj in objects if obj.get("landmark_id") == "monza_building_194458105"])
        with self.subTest(building="Race Club"):
            verify_contact(club, Vector((112.214, 383.342, 0)), Vector((-1, 0, 0)))

        stand_id = "monza_building_34404645"
        stand = mesh_tree([obj for obj in objects if obj.get("landmark_id") == stand_id])
        item = next(landmark for landmark in self.landmarks if landmark.id == stand_id)
        corners = [Vector(point) for point in item.footprint_enu]
        center = Vector(item.position_enu)
        for a, b in zip(corners, corners[1:] + corners[:1]):
            outward = (b-a).cross(up).normalized()
            if (center-a).dot(outward) > 0:
                outward.negate()
            for fraction in (.12, .5, .88):
                point = a.lerp(b, fraction)
                with self.subTest(building=stand_id, east=point.x, north=point.y):
                    floor = ground.ray_cast(point + up * 2, -up, 5)[0]
                    self.assertIsNotNone(floor)
                    if floor.z < point.z - .06:
                        verify_contact(stand, point, outward)

    def test_pit_exit_stripe_is_above_the_main_road_at_the_overlap(self):
        pavement = mesh_tree([obj for obj in build_road(self.scene, self.track)
                               if not obj.name.endswith("-colonly")])
        stripes = mesh_tree([obj for obj in self.unplanted_geometry()
                             if obj.name.startswith("MonzaPitEdges_")])
        up = Vector((0, 0, 1))
        origin = Vector((113.584, 598.712, 4))
        road = pavement.ray_cast(origin, -up, 10)[0]
        stripe = stripes.ray_cast(origin, -up, 10)[0]
        self.assertIsNotNone(road, "The pit-exit line lies in the shared paved area here")
        self.assertIsNotNone(stripe, "Keep the exact horizontal alignment of the pit-exit line")
        self.assertGreaterEqual(stripe.z - road.z, .003)

    def test_overhead_clearance_follows_sloped_road(self):
        objects = self.unplanted_geometry()
        cases = (
            ("monza_underpass", self.track.main, 3456, 15, 4),
            ("monza_building_219396377", self.track.pit, 282, 13, 5),
        )
        up = Vector((0, 0, 1))
        for landmark, path, station, radius, required in cases:
            mesh = mesh_tree([o for o in objects if o.get("landmark_id") == landmark])
            rows = [s for s in sample_sections(path, .5) if abs(s.s_m - station) <= radius]
            for side in (-.98, -.5, 0, .5, .98):
                hits = []
                for s in rows:
                    width = s.left_width_m if side > 0 else s.right_width_m
                    road = Vector(s.center) + Vector(s.left) * (width * side)
                    hit = mesh.ray_cast(road + up * .01, up, 11)[0]
                    if hit is not None:
                        hits.append(hit.z - road.z)
                self.assertTrue(hits, f"Missing overhanging {landmark} at offset {side}")
                self.assertGreaterEqual(min(hits), required - .01, f"{landmark}, offset {side}")

    def test_oval_segments_close_the_bridge_joints(self):
        objects = self.unplanted_geometry()

        def world_points(way_id):
            obj = next(o for o in objects if o.get("osm_way_id") == way_id)
            return {tuple(round(value, 4) for value in (obj.matrix_world @ vertex.co))
                    for vertex in obj.data.vertices}

        bridge = world_points(34404729)
        for adjacent in (725687994, 34404730):
            self.assertGreaterEqual(len(bridge & world_points(adjacent)), 4,
                                    f"Visible break in the deck at the join with {adjacent}")

    def test_monza_materials_are_exportable_and_attributed(self):
        self.assertTrue(callable(getattr(self.materials, "create_monza_materials", None)),
                        "Monza must not mutate globally named Sochi materials")
        materials = self.materials.create_monza_materials(self.scene, Path(self.temp.name))
        objects = self.build()
        catalog = json.loads((ROOT / "data/monza_2026/sources.json").read_text())
        resources = {m.name:list(m.get("source_ids", [])) for m in materials.values()}
        self.assertEqual(self.materials.audit_resource_sources(resources, catalog), [])
        self.assertTrue(all(o.data.uv_layers for o in objects if o.type == "MESH"))
        for mat in materials.values():
            self.assertEqual(mat.get("generator_owner"), "monza_2026")
            shader = next(n for n in mat.node_tree.nodes if n.type == "BSDF_PRINCIPLED")
            shader.name = "Основной шейдер Монцы"
            self.assertTrue(shader.inputs["Base Color"].is_linked)
            for node in mat.node_tree.nodes:
                if node.type == "TEX_IMAGE":
                    self.assertIsNotNone(node.image)
                    self.assertTrue(Path(bpy.path.abspath(node.image.filepath)).is_file())
        # The pit must have visible doors/glazing and the stand actual seating.
        for landmark_id, logical in (("monza_pit_building", "PitGlass"), ("monza_main_grandstand", "SeatPale")):
            meshes = [o for o in objects if o.get("landmark_id") == landmark_id]
            self.assertTrue(any(m.get("logical_name") == logical for o in meshes for m in o.data.materials))

    def test_runtime_inventory_matches_actual_export(self):
        path = ROOT / "data/monza_2026/runtime_assets.json"
        self.assertTrue(path.is_file(), "Freeze the actual exported Monza inventory")
        inventory = json.loads(path.read_text())
        self.assertEqual(inventory["circuit_id"], "monza-2026")
        self.assertIn("res://assets/track/monza_2026/monza_2026.glb", inventory["files"])
        for resource in inventory["files"]:
            self.assertTrue(resource.startswith("res://assets/track/monza_2026/"))
            self.assertTrue((ROOT / "godot" / resource.removeprefix("res://")).is_file())
        document = glb_document(ROOT / "godot/assets/track/monza_2026/monza_2026.glb")
        ids = {n.get("extras", {}).get("landmark_id") for n in document["nodes"]}
        self.assertIn("monza_underpass", ids)
        for image in document.get("images", []):
            self.assertFalse(image.get("uri", "").startswith(("/", "file:")))

    def test_grandstand_seats_face_up_on_both_sides_of_the_track(self):
        objects = self.unplanted_geometry()
        for item in self.landmarks:
            if item.kind != "grandstand":
                continue
            seats = [p for obj in objects if obj.get("landmark_id") == item.id
                     for p in obj.data.polygons
                     if obj.data.materials[p.material_index].get("logical_name") in ("SeatRed","SeatPale")]
            self.assertTrue(seats)
            self.assertTrue(all(p.normal.z > .9 for p in seats),
                            f"{item.id}: seating must not disappear with backface culling")

    def test_dressing_does_not_remeasure_the_route_inside_station_searches(self):
        reads = [0]
        class CountedRoad(RoadPath):
            @property
            def length_m(self):
                reads[0] += 1
                if reads[0] > 50:
                    raise AssertionError("Quadratic route-length recomputation during Monza dressing")
                return super().length_m
        self.track.main = CountedRoad(self.track.main.closed,self.track.main.stations)
        self.layout["tree_count"] = 0
        self.assertTrue(self.build())
        self.assertLess(reads[0], 50)

    def test_forest_does_not_grow_through_pit_or_grandstands(self):
        self.layout["tree_count"] = 6000
        objects = self.build()
        forest = mesh_tree([o for o in objects if o.get("forest_chunk")])
        buildings = mesh_tree([o for o in objects if o.get("landmark_id") in {l.id for l in self.landmarks}])
        self.assertEqual(forest.overlap(buildings), [], "Exclude full footprints, not only their corner nodes")
