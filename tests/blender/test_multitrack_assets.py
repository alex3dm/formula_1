"""Exercise real Blender ownership, exports and Monza driving surfaces."""
import json
from pathlib import Path
import tempfile
import unittest

import bpy
from mathutils import Vector
from mathutils.bvhtree import BVHTree

from tests.blender.test_export import glb_document
from tests.support import require_module, synthetic_track
from tools.track.model import load_track, sample_sections

ROOT = Path(__file__).resolve().parents[2]


class MultitrackAssetTests(unittest.TestCase):
    def setUp(self):
        self.helpers = require_module("tools.blender.scene_helpers")
        self.builder = require_module("tools.blender.build_track")
        self.exporter = require_module("tools.blender.export_track")
        self.infra = require_module("tools.blender.infrastructure")
        self.temp = tempfile.TemporaryDirectory()
        self.addCleanup(self.temp.cleanup)
        self.root = Path(self.temp.name)
        self.scenes = []
        self.scene = self.new_scene("MONZA_TEST", "monza_2026")
        path = self.root / "track.json"
        path.write_text(json.dumps(synthetic_track("monza-2026")))
        self.track = load_track(path)
        self.addCleanup(self.cleanup_scenes)

    def new_scene(self, name, owner):
        scene = bpy.data.scenes.new(name)
        scene["generator_owner"] = owner
        self.scenes.append(scene)
        return scene

    def cleanup_scenes(self):
        for scene in self.scenes:
            for obj in list(scene.objects):
                bpy.data.objects.remove(obj, do_unlink=True)
            bpy.data.scenes.remove(scene)

    def test_cross_track_ownership_isolation(self):
        sochi = self.new_scene("SOCHI_SENTINEL", "sochi_2021")
        foreign = bpy.data.collections.new("ForeignVisual")
        foreign["logical_name"] = "TRACK_VISUAL"
        sochi.collection.children.link(foreign)
        self.scene.collection.children.link(foreign)
        sentinel = bpy.data.objects.new("ForeignManualSentinel", None)
        foreign.objects.link(sentinel)
        pointer = sentinel.as_pointer()
        for _ in range(2):
            objects = self.builder.build_road(self.scene, self.track)
            self.assertTrue(all(o.get("generator_owner") == "monza_2026" for o in objects))
            self.assertTrue(all(foreign not in o.users_collection for o in objects))
        shared = bpy.data.objects.new("SharedGeneratedSentinel", None)
        shared["generator_owner"] = "monza_2026"
        shared["generator_part"] = "road"
        self.scene.collection.objects.link(shared)
        sochi.collection.objects.link(shared)
        self.helpers.replace_generated(self.scene, "road")
        self.assertEqual(sentinel.as_pointer(), pointer)
        self.assertIn(shared.name, sochi.objects)
        self.assertNotIn(shared.name, self.scene.objects)
        self.assertIn(sentinel.name, self.scene.objects)

    def test_foreign_material_name_is_not_adopted(self):
        self.assertTrue(callable(getattr(self.helpers, "owned_material", None)),
                        "Monza needs ownership-scoped material creation")
        logical = "ForeignCollision"
        foreign = bpy.data.materials.new("monza_2026_" + logical)
        foreign.use_nodes = True
        shader = next(n for n in foreign.node_tree.nodes if n.type == "BSDF_PRINCIPLED")
        shader.inputs["Base Color"].default_value = (.9, .1, .2, 1)
        before = tuple(shader.inputs["Base Color"].default_value)
        material = self.helpers.owned_material(self.scene, logical, (.1, .2, .3))
        self.assertNotEqual(material, foreign)
        self.assertEqual(tuple(shader.inputs["Base Color"].default_value), before)
        self.assertIs(self.helpers.owned_material(self.scene, logical, (.1, .2, .3)), material)

    def test_shared_collection_refuses_unsafe_rebuild(self):
        other = self.new_scene("SHARED_OTHER", "sochi_2021")
        group = bpy.data.collections.new("SharedOwnedRoad")
        group["generator_owner"] = "monza_2026"
        group["logical_name"] = "TRACK_VISUAL"
        self.scene.collection.children.link(group)
        other.collection.children.link(group)
        obj = bpy.data.objects.new("SharedCollectionObject", None)
        obj["generator_owner"] = "monza_2026"
        obj["generator_part"] = "road"
        group.objects.link(obj)
        with self.assertRaises(RuntimeError):
            self.helpers.replace_generated(self.scene, "road")
        self.assertIn(obj.name, other.objects)
        self.assertIn(obj.name, self.scene.objects)

    def test_first_cross_layer_rebuild_refuses_shared_destination_before_deletion(self):
        other = self.new_scene("SHARED_CROSS_LAYER", "sochi_2021")
        vertices, faces = [(0,0,0),(1,0,0),(0,1,0)], [(0,1,2)]
        road = self.helpers.mesh_object(self.scene, "TRACK_VISUAL", "SharedExistingRoad",
                                        vertices, faces, "road")
        group = road.users_collection[0]
        other.collection.children.link(group)
        previous = self.helpers.mesh_object(self.scene, "ENVIRONMENT_NEAR", "PreviousPrivateEnvironment",
                                            vertices, faces, "environment")
        before_scene = {obj.as_pointer() for obj in self.scene.objects}
        before_other = {obj.as_pointer() for obj in other.objects}
        # No environment object has ever been added to the shared road group.
        with self.assertRaisesRegex(RuntimeError, "shared collection"):
            self.helpers.replace_generated(self.scene, "environment")
        self.assertEqual({obj.as_pointer() for obj in self.scene.objects}, before_scene,
                         "Preflight must happen before deleting the private old layer")
        self.assertEqual({obj.as_pointer() for obj in other.objects}, before_other)
        self.assertIn(previous.name, self.scene.objects)

    def test_shared_destination_rejects_mesh_creation_without_orphan_allocations(self):
        other = self.new_scene("SHARED_DIRECT_DESTINATION", "sochi_2021")
        group = self.helpers.collection(self.scene, "TRACK_VISUAL")
        other.collection.children.link(group)  # Empty shared destinations are unsafe too.
        before_objects = {obj.as_pointer() for obj in bpy.data.objects}
        before_meshes = {mesh.as_pointer() for mesh in bpy.data.meshes}
        with self.assertRaisesRegex(RuntimeError, "shared collection"):
            self.helpers.mesh_object(self.scene, "TRACK_VISUAL", "MustNotLeak",
                                     [(0,0,0),(1,0,0),(0,1,0)], [(0,1,2)], "environment")
        self.assertEqual({obj.as_pointer() for obj in bpy.data.objects}, before_objects)
        self.assertEqual({mesh.as_pointer() for mesh in bpy.data.meshes}, before_meshes)
        self.assertEqual(list(other.objects), [])

    def test_monza_export_identity_and_foreign_output_guard(self):
        self.helpers.mesh_object(self.scene, "TRACK_VISUAL", "MetricMonza",
                                 [(0,0,0),(1,0,0),(1,1,0)], [(0,1,2)], "road")
        catalog = {"schema_version":1, "sources":[
            {"id":"fixture","usage":"texture","license":"synthetic","review_status":"approved"}]}
        output = self.root / "export"
        output.mkdir()
        sochi_file = output / "sochi_2021.glb"
        sochi_file.write_bytes(b"untouched Sochi source")
        try:
            manifest = self.exporter.export_track(self.scene, self.track, [], catalog, output)
        except ValueError as exc:
            self.fail(f"Owned Monza scene must export as Monza: {exc}")
        self.assertEqual((manifest["generator_owner"], manifest["circuit_id"]),
                         ("monza_2026", "monza-2026"))
        self.assertTrue((output / "monza_2026.glb").is_file())
        exported = glb_document(output / "monza_2026.glb")
        self.assertIn("MetricMonza", {n["name"] for n in exported["nodes"]})
        self.assertEqual(sochi_file.read_bytes(), b"untouched Sochi source")
        self.exporter.export_track(self.scene, self.track, [], catalog, output)
        self.assertTrue(list((output / ".backups").glob("*/monza_2026.glb")))
        foreign = self.root / "foreign"
        foreign.mkdir()
        (foreign / "monza_2026.glb").write_bytes(b"user asset")
        with self.assertRaises(FileExistsError):
            self.exporter.export_track(self.scene, self.track, [], catalog, foreign)
        self.assertEqual((foreign / "monza_2026.glb").read_bytes(), b"user asset")
        linked = self.root / "linked"
        linked.symlink_to(output, target_is_directory=True)
        with self.assertRaises(FileExistsError):
            self.exporter.export_track(self.scene, self.track, [], catalog, linked)

    def test_monza_pit_is_open_and_not_blocked(self):
        track = load_track(ROOT / "data/monza_2026/track.json")
        self.builder.build_road(self.scene, track)
        config = self.infra.load_infrastructure(ROOT / "data/monza_2026/infrastructure.json", track)
        objects = self.infra.build_infrastructure(self.scene, track, config)
        self.assertTrue(all(o.get("generator_owner") == "monza_2026" for o in objects))
        colliders = [o for o in self.scene.objects if o.type == "MESH" and o.name.endswith("-colonly")]
        vertices, faces = [], []
        for obj in colliders:
            base = len(vertices)
            vertices.extend(v.co.copy() for v in obj.data.vertices)
            faces.extend(tuple(base+i for i in face.vertices) for face in obj.data.polygons)
        tree = BVHTree.FromPolygons(vertices, faces)
        for point in sample_sections(track.pit, 5):
            hit = tree.ray_cast(Vector(point.center) + Vector((0,0,5)), Vector((0,0,-1)), 10)[0]
            self.assertIsNotNone(hit)
            self.assertAlmostEqual(hit.z, point.center[2], delta=.03, msg="Pit lane blocked or discontinuous")
        pit_faces = [o for o in objects if o.name.startswith("Pit_") and o.name.endswith("-colonly")]
        for obj in pit_faces:
            for face in obj.data.polygons:
                coords = [obj.data.vertices[i].co for i in face.vertices]
                self.assertLess(max((a-b).length for a in coords for b in coords), 10,
                                "No artificial pit exit-to-entry closure face")

    def test_runoff_surface_uses_authored_material(self):
        track = load_track(ROOT / "data/monza_2026/track.json")
        self.builder.build_road(self.scene, track)
        config = self.infra.load_infrastructure(ROOT / "data/monza_2026/infrastructure.json", track)
        objects = self.infra.build_infrastructure(self.scene, track, config)
        t5 = next(o for o in objects if o.name == "Runoff_t5-runoff")
        shader = next(n for n in t5.data.materials[0].node_tree.nodes if n.type == "BSDF_PRINCIPLED")
        rgb = tuple(shader.inputs["Base Color"].default_value)[:3]
        self.assertLess(max(rgb)-min(rgb), .03, "T5 must be asphalt, not legacy blue runoff")

    def test_monza_pit_has_a_separating_wall_without_blocking_the_lane(self):
        track = load_track(ROOT / "data/monza_2026/track.json")
        self.builder.build_road(self.scene, track)
        config = self.infra.load_infrastructure(ROOT / "data/monza_2026/infrastructure.json", track)
        self.assertTrue(any(s.path == "pit" and s.kind == "barrier" for s in config.elements),
                        "A drivable pit ribbon also needs its separating wall")
        objects = self.infra.build_infrastructure(self.scene, track, config)
        wall = next(o for o in objects if o.name == "Barrier_monza-pit-wall-colonly")
        self.assertGreater(len(wall.data.polygons), 100)
        tree = BVHTree.FromPolygons([v.co for v in wall.data.vertices],
                                   [tuple(p.vertices) for p in wall.data.polygons])
        for section in sample_sections(track.pit, 5):
            origin = Vector(section.center) + Vector((0,0,3))
            self.assertIsNone(tree.ray_cast(origin, Vector((0,0,-1)), 4)[0])

    def test_straight_has_a_physical_guardrail_not_only_corner_barriers(self):
        track = load_track(ROOT / "data/monza_2026/track.json")
        self.builder.build_road(self.scene, track)
        config = self.infra.load_infrastructure(ROOT / "data/monza_2026/infrastructure.json", track)
        objects = self.infra.build_infrastructure(self.scene, track, config)
        walls = [o for o in objects if o.name.startswith("Barrier_") and o.name.endswith("-colonly")]
        vertices,faces = [],[]
        for obj in walls:
            base = len(vertices)
            vertices.extend(v.co.copy() for v in obj.data.vertices)
            faces.extend(tuple(base+i for i in p.vertices) for p in obj.data.polygons)
        tree = BVHTree.FromPolygons(vertices,faces)
        s = min(sample_sections(track.main,1),key=lambda s:abs(s.s_m-400))
        hit = tree.ray_cast(Vector(s.center)+Vector((0,0,.5)),Vector(s.left),16)[0]
        self.assertIsNotNone(hit, "The main straight needs a physical outer safety boundary")
