"""Measure generated meshes/ray hits, not the builder's metadata claims."""
import math
from pathlib import Path
import tempfile
import unittest
import bpy
from mathutils import Vector
from mathutils.bvhtree import BVHTree
from tests.support import require_module, synthetic_track
from tools.track.model import RoadPath, Station, sample_sections, load_track
import json


class RoadTests(unittest.TestCase):
    def setUp(self):
        self.builder = require_module("tools.blender.build_track")
        self.helpers = require_module("tools.blender.scene_helpers")
        self.scene = bpy.data.scenes.new("SOCHI_TEST")
        self.scene["generator_owner"] = "sochi_2021"
        def cleanup_scene():
            # Test-created scene only; removing a Scene alone leaves object IDs alive.
            for obj in list(self.scene.objects):
                bpy.data.objects.remove(obj, do_unlink=True)
            bpy.data.scenes.remove(self.scene)
        self.addCleanup(cleanup_scene)
        with tempfile.TemporaryDirectory() as directory:
            p = Path(directory) / "fixture.json"
            p.write_text(json.dumps(synthetic_track()))
            self.track = load_track(p)
        stations = []
        for i in range(25):
            angle = -2 * math.pi * (i % 24) / 24
            stations.append(Station((30 * math.cos(angle), 30 * math.sin(angle), math.sin(angle) * 0.3),
                            2 + 0.3 * math.cos(angle), 3 + 0.2 * math.sin(angle),
                            5 * math.cos(angle), ["synthetic-fixture"], "estimated"))
        stations[-1] = stations[0]
        self.track.main = RoadPath(True, stations)

    def roads(self):
        objects = self.builder.build_road(self.scene, self.track)
        return (sorted([o for o in objects if not o.name.endswith("-colonly")], key=lambda o: o.name),
                sorted([o for o in objects if o.name.endswith("-colonly")], key=lambda o: o.name))

    def test_road_width_matches_profile(self):
        visual, _ = self.roads()
        sections = sample_sections(self.track.main, 0.5)
        errors = []
        for obj in visual:
            start = obj["section_start"]
            for j in range(len(obj.data.vertices) // 2):
                section = sections[(start + j) % len(sections)]
                a, b = [obj.data.vertices[j * 2 + k].co for k in (0, 1)]
                errors.append(abs((a - b).length - section.left_width_m - section.right_width_m))
        self.assertTrue(errors)
        self.assertLessEqual(max(errors), 1e-5)

    def test_seam_has_no_gap_or_degenerate_faces(self):
        visual, _ = self.roads()
        self.assertGreater(len(visual), 1)
        gaps, areas = [], []
        for a, b in zip(visual, visual[1:] + visual[:1]):
            for side in (0, 1):
                va = a.matrix_world @ a.data.vertices[-2 + side].co
                vb = b.matrix_world @ b.data.vertices[side].co
                gaps.append((va - vb).length)
            a.data.calc_loop_triangles()
            for tri in a.data.loop_triangles:
                p, q, r = [a.data.vertices[i].co for i in tri.vertices]
                areas.append((q - p).cross(r - p).length / 2)
        self.assertLess(max(gaps), 1e-5)
        self.assertGreater(min(areas), 1e-10)

    def test_collision_matches_road_surface(self):
        visual, collision = self.roads()
        self.assertEqual(len(visual), len(collision))
        errors = []
        for v, c in zip(visual, collision):
            trees = [BVHTree.FromPolygons([o.matrix_world @ p.co for p in o.data.vertices],
                     [list(p.vertices) for p in o.data.polygons]) for o in (v, c)]
            # Every triangle center and its two near-edge barycentric points.
            v.data.calc_loop_triangles()
            for tri in v.data.loop_triangles:
                a, b, d = [v.matrix_world @ v.data.vertices[i].co for i in tri.vertices]
                for p in ((a + b + d) / 3, a * 0.999 + (b + d) * 0.0005,
                          b * 0.999 + (a + d) * 0.0005):
                    hits = [tree.ray_cast(p + Vector((0, 0, 10)), Vector((0, 0, -1)))[0] for tree in trees]
                    self.assertTrue(all(h is not None for h in hits))
                    errors.append(abs(hits[0].z - hits[1].z))
        self.assertLessEqual(max(errors), 1e-4)

    def test_open_profile_keeps_endpoints_and_does_not_wrap(self):
        self.track.main = RoadPath(False, [Station((0, 0, 0), 2, 3, 10, ["fixture"], "estimated"),
                                         Station((0, 20, 1), 4, 3, -5, ["fixture"], "estimated")])
        visual, _ = self.roads()
        first, last = visual[0], visual[-1]
        self.assertLess(abs((first.data.vertices[0].co - first.data.vertices[1].co).length - 5), 1e-5)
        self.assertLess(abs((last.data.vertices[-2].co - last.data.vertices[-1].co).length - 7), 1e-5)
        self.assertAlmostEqual(sum(len(o.data.polygons) for o in visual), 82)

    def test_tight_bend_preserves_drivable_outer_edge_between_rows(self):
        # Analytic radius 10 m / half-width 3 m; a coarse outer chord must
        # not cut more than 2 cm into the independently specified road band.
        self.track.main = RoadPath(False, [Station(
            (10*math.cos(i*math.pi/200), 10*math.sin(i*math.pi/200), 0),
            3, 3, 0, ['synthetic'], 'estimated') for i in range(101)])
        _, collision = self.roads()
        vertices, faces = [], []
        for o in collision:
            base = len(vertices)
            vertices.extend([v.co for v in o.data.vertices])
            faces.extend([tuple(base+i for i in p.vertices) for p in o.data.polygons])
        tree = BVHTree.FromPolygons(vertices, faces)
        missing = []
        for i in range(15, 185):
            angle = i*math.pi/400
            p = Vector((12.98*math.cos(angle), 12.98*math.sin(angle), 5))
            if tree.ray_cast(p, Vector((0,0,-1)), 10)[0] is None:
                missing.append(i)
        self.assertEqual(missing, [])

    def test_rebuild_preserves_untagged_manual_objects_and_other_parts(self):
        sentinel = bpy.data.objects.new("ManualSentinel", None)
        self.scene.collection.objects.link(sentinel)
        other = bpy.data.objects.new("OtherPartSentinel", None)
        other["generator_owner"] = "sochi_2021"
        other["generator_part"] = "environment"
        self.scene.collection.objects.link(other)
        for _ in range(2):
            self.roads()
            self.assertIs(bpy.data.objects.get(sentinel.name), sentinel)
            self.assertIs(bpy.data.objects.get(other.name), other)
        self.assertTrue(all(o.data.uv_layers for o in self.scene.objects if o.type == "MESH"))

    def test_guard_refuses_unowned_existing_blend(self):
        with tempfile.TemporaryDirectory() as directory:
            path = Path(directory) / "foreign.blend"
            path.write_bytes(b"user-work-sentinel")
            with self.assertRaises((RuntimeError, FileExistsError)):
                self.helpers.save_owned_scene(self.scene, path)
            self.assertEqual(path.read_bytes(), b"user-work-sentinel")
