"""Use the placed geometry and the actual road/park meshes as independent witnesses."""

import hashlib
import math
import struct
from pathlib import Path
import unittest

import bpy
from mathutils import Vector

from tests.blender.test_monza_environment import mesh_tree
from tools.blender.build_track import build_road
from tools.blender.environment import load_landmarks
from tools.blender.infrastructure import build_infrastructure, load_infrastructure
from tools.blender.monza_environment import build_monza_environment, load_layout
from tools.track.model import edge_points, load_track, sample_sections


ROOT = Path(__file__).resolve().parents[2]
UP = Vector((0, 0, 1))
WIND_OFFSETS = tuple(Vector((.04 * math.cos(angle), .04 * math.sin(angle), 0))
                     for angle in (i * math.tau / 8 for i in range(8)))


class MonzaVegetationTests(unittest.TestCase):
    def setUp(self):
        self.scene = bpy.data.scenes.new("MONZA_VEGETATION_TEST")
        self.scene["generator_owner"] = "monza_2026"
        self.addCleanup(self.clean_scene)
        directory = ROOT / "data/monza_2026"
        self.track = load_track(directory / "track.json")
        self.landmarks = load_landmarks(directory / "landmarks.json", circuit_id="monza-2026")
        self.infrastructure = load_infrastructure(directory / "infrastructure.json", self.track)
        self.layout = load_layout(ROOT)
        self.layout["tree_count"] = 360

    def clean_scene(self):
        for obj in list(self.scene.objects):
            mesh = obj.data if obj.type == "MESH" else None
            bpy.data.objects.remove(obj, do_unlink=True)
            if mesh is not None and not mesh.users:
                bpy.data.meshes.remove(mesh)
        bpy.data.scenes.remove(self.scene)

    def build(self):
        return build_monza_environment(self.scene, self.track, self.landmarks, self.layout, self.infrastructure)

    def test_vegetation_follows_real_ground_without_overlapping_pavement(self):
        objects = self.build()
        grass = [obj for obj in objects if obj.get("grass_patch")]
        trees = [obj for obj in objects if obj.get("tree_variant")]
        self.assertTrue(grass and trees, "Build grass on the verge and detailed trees beside the road")
        terrain = mesh_tree([obj for obj in objects if obj.get("terrain_tile")])
        paving = build_road(self.scene, self.track) + build_infrastructure(self.scene, self.track, self.infrastructure)
        surfaces = [obj for obj in paving if not obj.name.endswith("-colonly")
                    and obj.name.startswith(("Road_", "Pit_", "Runoff_", "Kerb_"))]
        surfaces.extend(obj for obj in objects if obj.get("landmark_id") == "monza_pit_building")
        paved = mesh_tree(surfaces)
        for obj in trees:
            p = obj.matrix_world.translation
            hit = terrain.ray_cast(p + UP, -UP, 2)[0]
            self.assertIsNotNone(hit)
            self.assertAlmostEqual(hit.z, p.z, delta=.05, msg=obj.name)
            for index in range(0, len(obj.data.vertices), 9):
                vertex_world = obj.matrix_world @ obj.data.vertices[index].co
                self.assertIsNone(paved.ray_cast(vertex_world + UP * 15, -UP, 35)[0], obj.name)
        for obj in grass:
            self.assertGreater(len(obj.data.polygons), 20, "Grass is collected in visible patches")
            for index in range(0, len(obj.data.vertices), 29):
                p = obj.matrix_world @ obj.data.vertices[index].co
                floor = terrain.ray_cast(p + UP, -UP, 2)[0]
                self.assertIsNotNone(floor)
                self.assertGreaterEqual(p.z - floor.z, -.04)
                self.assertLessEqual(p.z - floor.z, .34)
                self.assertIsNone(paved.ray_cast(p + UP * 2, -UP, 5)[0], obj.name)
                for offset in WIND_OFFSETS:
                    self.assertIsNone(paved.ray_cast(p + offset + UP * 2, -UP, 5)[0], obj.name)

    def test_grass_wind_uv_pins_roots_and_preserves_placement(self):
        patches = [obj for obj in self.build() if obj.get("grass_patch")]
        self.assertTrue(patches)
        for obj in patches:
            mesh = obj.data
            self.assertEqual(len(mesh.uv_layers), 2, obj.name)
            self.assertTrue(obj.get("grass_wind_uv"), obj.name)
            self.assertEqual(mesh.uv_layers[0].name, "UVMap")
            self.assertTrue(mesh.uv_layers[0].active_render)
            wind = mesh.uv_layers["WindWeights"]
            weights = {loop.vertex_index: wind.data[loop.index].uv.x for loop in mesh.loops}
            for start in range(0, len(mesh.vertices), 50):
                blade = sorted((mesh.vertices[i].co.z, round(weights[i], 5))
                               for i in range(start, start + 5))
                self.assertGreater(blade[-1][0], blade[0][0])
                self.assertEqual(tuple(weight for _, weight in blade), (0, 0, .59, .59, 1), obj.name)

    def test_near_trees_and_grass_are_batched_and_repeatable(self):
        hashes = []
        for _ in range(2):
            objects = self.build()
            grass = [obj for obj in objects if obj.get("grass_patch")]
            trees = [obj for obj in objects if obj.get("tree_variant")]
            self.assertGreaterEqual(len({obj["tree_variant"] for obj in trees}), 3)
            self.assertTrue(any(obj.data.users > 1 for obj in trees), "Reuse detailed tree prototypes")
            self.assertTrue(any(sum(poly.material_index == 0 for poly in obj.data.polygons) > 24 for obj in trees),
                            "Bark geometry has multiple limbs rather than one straight pole")
            self.assertGreater(sum(len(obj.data.polygons) for obj in grass), 500)
            self.assertLess(len(grass), 220)
            snapshot = hashlib.sha256()
            for obj in sorted(grass + trees, key=lambda item: item.name):
                snapshot.update(obj.name.encode())
                snapshot.update(struct.pack("<3f", *obj.matrix_world.translation))
                for vertex in obj.data.vertices:
                    snapshot.update(struct.pack("<3f", *(obj.matrix_world @ vertex.co)))
            hashes.append(snapshot.digest())
        self.assertEqual(hashes[0], hashes[1])

    def test_pit_apron_stays_visible_to_the_garage_doors(self):
        objects = self.build()
        terrain = mesh_tree([obj for obj in objects if obj.get("terrain_tile")])
        garage = mesh_tree([obj for obj in objects if obj.get("landmark_id") == "monza_pit_building"])
        pit = sample_sections(self.track.pit, 1)
        for station in (258, 282, 400, 484):
            section = min(pit, key=lambda row: abs(row.s_m-station))
            right = Vector(edge_points(section)[1])
            for offset in (.1, 2.5, 5):
                point = right - Vector(section.left)*offset
                floor = terrain.ray_cast(point + UP * 1.5, -UP, 3)[0]
                apron = garage.ray_cast(point + UP * 1.5, -UP, 3)[0]
                self.assertIsNotNone(floor)
                self.assertIsNotNone(apron, f"Apron sample at pit {station}, offset {offset}")
                self.assertLessEqual(floor.z, apron.z - .025,
                                     f"Terrain buries the apron at pit {station}, offset {offset}")
