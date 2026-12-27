"""Ground and rideable shoulders fitted to the same sections as the paving."""

import math

from mathutils import Vector
from mathutils.bvhtree import BVHTree

from tools.blender.infrastructure import span_sections, surface_rows
from tools.blender.materials import MONZA_PALETTE
from tools.blender.monza_mesh import collision_mesh
from tools.blender.monza_straight import pit_apron_rows
from tools.blender.scene_helpers import mesh_object, owned_material
from tools.track.model import SURFACE_SPACING_M, edge_points, sample_sections
from tools.track.monza_profile import HEIGHT_SOURCE_ID, UNDERPASS_XY


TILE_M = 40
NEAR_STEP_M = 2.5
FAR_STEP_M = 10
GRADE_RADIUS_M = 23
UP = Vector((0, 0, 1))


def _strip(rows, vertices, faces, *, closed=False):
    base = len(vertices)
    if not rows:
        return
    columns = len(rows[0])
    vertices.extend(tuple(p) for row in rows for p in row)
    for i in range(len(rows) if closed else len(rows) - 1):
        for j in range(columns - 1):
            a = base + i * columns + j
            b = base + ((i + 1) % len(rows)) * columns + j
            faces.extend(((a, a + 1, b + 1), (a, b + 1, b)))


def _planar_tree(vertices, faces):
    return BVHTree.FromPolygons([(x, y, 0) for x, y, _ in vertices], faces)


def _append_roadside_paving(vertices, faces, track, sections, infrastructure, landmarks):
    for span in infrastructure.elements:
        if span.kind != "barrier":
            rows = span_sections(sections[span.path], span, track)
            _strip(surface_rows(span, rows), vertices, faces)
    garage = next((item for item in landmarks if item.id == "monza_pit_building"), None)
    if garage is not None:
        for rows in pit_apron_rows(garage, sections["pit"]):
            _strip(rows, vertices, faces)


def _pads(landmarks, *, plant):
    vertices, faces, heights = [], [], []
    for item in landmarks:
        if not plant and item.id == "monza_building_219396377":
            continue  # The podium projects over the pavement; it is not a land pad.
        first = len(vertices)
        vertices.extend(item.footprint_enu)
        faces.append(tuple(range(first, len(vertices))))
        heights.append(item.position_enu[2])
    return _planar_tree(vertices, faces), heights


def _oval_exclusion(layout):
    vertices, faces = [], []
    width = layout["oval_width_m"] / 2 + 1
    for path in layout["oval_paths"]:
        points = [Vector(p) for p in path["points_enu"]]
        rows = []
        for i, p in enumerate(points):
            tangent = points[min(i + 1, len(points) - 1)] - points[max(i - 1, 0)]
            across = Vector((-tangent.y, tangent.x, 0)).normalized() * width
            rows.append((p - across, p + across))
        _strip(rows, vertices, faces)
    return _planar_tree(vertices, faces)


def _smoothstep(value):
    blend = max(0.0, min(1.0, value))
    return blend * blend * (3 - 2 * blend)


def _projected_height(point, triangle):
    a, b, c = triangle
    ux, uy = b[0] - a[0], b[1] - a[1]
    vx, vy = c[0] - a[0], c[1] - a[1]
    x, y = point.x - a[0], point.y - a[1]
    cross = ux * vy - uy * vx
    if abs(cross) < 1e-8:
        return min(a[2], b[2], c[2])
    return a[2] + ((x * vy - y * vx) * (b[2] - a[2]) +
                   (ux * y - uy * x) * (c[2] - a[2])) / cross


class MonzaGround:
    def __init__(self, track, landmarks, layout, infrastructure):
        self.grid = layout["heightmap"]
        self.x0, self.y0 = self.grid.min_east_m, self.grid.min_north_m
        self.columns = int((self.grid.columns - 1) * self.grid.step_m / TILE_M)
        self.rows = int((self.grid.rows - 1) * self.grid.step_m / TILE_M)
        sections = {name: sample_sections(path, SURFACE_SPACING_M)
                    for name, path in (("main", track.main), ("pit", track.pit))}
        vertices, faces = [], []
        _strip([edge_points(s) for s in sections["main"]], vertices, faces, closed=True)
        _strip([edge_points(s) for s in sections["pit"]], vertices, faces)
        self.road_surface = BVHTree.FromPolygons(vertices, faces)
        _append_roadside_paving(vertices, faces, track, sections, infrastructure, landmarks)
        self.paving = _planar_tree(vertices, faces)
        self.triangles = [tuple(vertices[i] for i in f) for f in faces]
        self.pads, self.pad_heights = _pads(landmarks, plant=False)
        self.exclusions = (_pads(landmarks, plant=True)[0], _oval_exclusion(layout))
        self.crossing = min(sections["main"], key=lambda s: math.dist(s.center[:2], UNDERPASS_XY))
        self.near = set()
        limit = TILE_M / math.sqrt(2) + GRADE_RADIUS_M
        for row in range(self.rows):
            for col in range(self.columns):
                center = Vector((self.x0 + (col + .5) * TILE_M, self.y0 + (row + .5) * TILE_M, 0))
                if self.paving.find_nearest(center, limit)[0] is not None:
                    self.near.add((col, row))
        self.vertices_z = {}

    def _grade(self, x, y):
        z = self.grid.sample(x, y)
        query = Vector((x, y, 0))
        _, _, pad, distance = self.pads.find_nearest(query, 8)
        if pad is not None:
            blend = _smoothstep(distance / 8)
            z = (self.pad_heights[pad] - .015) * (1 - blend) + z * blend
        # Form banks only beside the opening. The paved strip cuts through them.
        crossing = self.crossing
        dx, dy = x - crossing.center[0], y - crossing.center[1]
        if dx*dx + dy*dy < 42*42:
            along = abs(dx * crossing.tangent[0] + dy * crossing.tangent[1])
            across = abs(dx * crossing.left[0] + dy * crossing.left[1])
            bank = ((1 - _smoothstep((along - 4) / 18)) * _smoothstep((across - 7) / 7)
                    * (1 - _smoothstep((across - 19) / 15)))
            if bank > 0:
                z = max(z, crossing.center[2] + bank * 3.8)
        point, _, face, distance = self.paving.find_nearest(query, GRADE_RADIUS_M)
        if face is not None:
            edge = _projected_height(point, self.triangles[face]) - .09
            blend = _smoothstep((distance - 3.6) / (GRADE_RADIUS_M - 3.6))
            z = edge * (1 - blend) + z * blend
        return z

    def _fine(self, col, row):
        return (col, row) in self.near

    def _vertex(self, col, row, x, y):
        # A fine border follows its coarse neighbour's straight edge exactly.
        # Both densities therefore represent the same line at the tile join.
        tile_x, tile_y = self.x0 + col * TILE_M, self.y0 + row * TILE_M
        if self._fine(col, row):
            if x in (tile_x, tile_x + TILE_M) and not self._fine(col + (-1 if x == tile_x else 1), row):
                floor = tile_y + math.floor((y - tile_y) / FAR_STEP_M) * FAR_STEP_M
                if y != floor:
                    return self._linear_z(x, floor, x, floor + FAR_STEP_M, (y - floor) / FAR_STEP_M)
            if y in (tile_y, tile_y + TILE_M) and not self._fine(col, row + (-1 if y == tile_y else 1)):
                floor = tile_x + math.floor((x - tile_x) / FAR_STEP_M) * FAR_STEP_M
                if x != floor:
                    return self._linear_z(floor, y, floor + FAR_STEP_M, y, (x - floor) / FAR_STEP_M)
        return self._cached_grade(x, y)

    def _cached_grade(self, x, y):
        key = x, y
        if key not in self.vertices_z:
            self.vertices_z[key] = self._grade(x, y)
        return self.vertices_z[key]

    def _linear_z(self, ax, ay, bx, by, fraction):
        return self._cached_grade(ax, ay) * (1 - fraction) + self._cached_grade(bx, by) * fraction

    def height_m(self, east_m: float, north_m: float) -> float:
        if not (self.x0 <= east_m <= self.x0 + self.columns * TILE_M
                and self.y0 <= north_m <= self.y0 + self.rows * TILE_M):
            raise ValueError(f"Outside the Monza ground: {east_m}, {north_m}")
        col = min(self.columns - 1, math.floor((east_m - self.x0) / TILE_M))
        row = min(self.rows - 1, math.floor((north_m - self.y0) / TILE_M))
        step = NEAR_STEP_M if self._fine(col, row) else FAR_STEP_M
        ox, oy = self.x0 + col * TILE_M, self.y0 + row * TILE_M
        last = round(TILE_M / step) - 1
        left = ox + min(last, math.floor((east_m - ox) / step)) * step
        south = oy + min(last, math.floor((north_m - oy) / step)) * step
        x, y = (east_m - left) / step, (north_m - south) / step
        low = self._vertex(col, row, left, south)
        high = self._vertex(col, row, left + step, south + step)
        if x >= y:
            right = self._vertex(col, row, left + step, south)
            return low + (right - low) * x + (high - right) * y
        upper = self._vertex(col, row, left, south + step)
        return low + (high - upper) * x + (upper - low) * y

    def can_plant(self, east_m: float, north_m: float, radius_m: float) -> bool:
        point = Vector((east_m, north_m, 0))
        return all(tree.find_nearest(point, radius_m + .02)[0] is None
                   for tree in (self.paving, *self.exclusions))

    def road_height_m(self, point):
        """Find the upper slab under a road marking, including at the pit merges."""
        hit = self.road_surface.ray_cast(point + UP, -UP, 2)[0]
        return max(hit.z, point.z) if hit is not None else point.z


def build_monza_ground(scene, track, landmarks, layout: dict, infrastructure):
    ground = MonzaGround(track, landmarks, layout, infrastructure)
    color, roughness, metallic, _ = MONZA_PALETTE["ParkGrass"]
    material = owned_material(scene, "ParkGrass", color, roughness, metallic)
    groups = {}
    for row in range(ground.rows):
        for col in range(ground.columns):
            near = ground._fine(col, row)
            step = NEAR_STEP_M if near else FAR_STEP_M
            count = round(TILE_M / step) + 1
            left, bottom = ground.x0 + col * TILE_M, ground.y0 + row * TILE_M
            vertices, faces, support_vertices, support_faces = groups.setdefault((col // 3, row // 3), ([], [], [], []))
            tile = []
            for j in range(count):
                y = bottom + step * j
                samples = []
                for i in range(count):
                    x = left + step * i
                    samples.append((x, y, ground._vertex(col, row, x, y)))
                tile.append(samples)
            _strip(tile, vertices, faces)
            if near:
                _strip(tile, support_vertices, support_faces)
    objects = []
    for (col, row), (vertices, faces, support_vertices, support_faces) in groups.items():
        name = f"MonzaGround_{col:02d}_{row:02d}"
        uv = [(x/9, y/9) for x, y, _ in vertices]
        obj = mesh_object(scene, "ENVIRONMENT_FAR", name, vertices, faces, "environment", uv)
        obj.data.materials.append(material)
        obj["terrain_tile"], obj["source_ids"] = True, [HEIGHT_SOURCE_ID, "monza-environment-estimates-2026"]
        objects.append(obj)
        if support_faces:
            support = collision_mesh(scene, name, support_vertices, support_faces)
            support["surface"] = "offtrack_ground"
            objects.append(support)
    for obj in objects:
        for polygon in obj.data.polygons:
            polygon.use_smooth = True
    return ground, objects
