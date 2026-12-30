"""Seeded broadleaf canopy and close-cut grass for the Monza park."""

from itertools import groupby
import math
import random

import bpy
from mathutils import Vector
from mathutils.kdtree import KDTree

from tools.blender.monza_mesh import Batch, ESTIMATES
from tools.blender.scene_helpers import collection, scene_owner, tag
from tools.track.model import sample_sections
from tools.track.monza_profile import HEIGHT_SOURCE_ID, UNDERPASS_XY


UP = Vector((0, 0, 1))
SOURCES = [*ESTIMATES, HEIGHT_SOURCE_ID]
GRASS_DENSITY_MULTIPLIER = 10
GRASS_HEIGHT_M = .05
# Crown proportions of wide, upright and spreading broadleaf trees, in units of height.
ARCHETYPES = ((.24, .20, .19), (.15, .16, .26), (.20, .25, .17))


def _limb(batch, a, b, start_radius, end_radius, sides):
    direction = (b-a).normalized()
    u = direction.cross(UP)
    if u.length_squared < 1e-6:
        u = Vector((1, 0, 0))
    else:
        u.normalize()
    v = direction.cross(u)
    rim = [u*math.cos(j*math.tau/sides)+v*math.sin(j*math.tau/sides) for j in range(sides)]
    vertices = [a + start_radius*p for p in rim] + [b + end_radius*p for p in rim]
    quads = [(i, (i+1) % sides, (i+1) % sides + sides, i + sides) for i in range(sides)]
    batch.add("ForestBark", vertices, quads)


def _leaf_mass(batch, rng, center, width, depth, height, material, *, detailed):
    sides = 8 if detailed else 6
    profile = (((-.78, .51), (-.35, .91), (.16, 1), (.71, .59)) if detailed
               else ((-.62, .68), (-.05, 1), (.61, .65)))
    angles = [j*math.tau/sides + rng.uniform(-.14, .14) for j in range(sides)]
    irregular = [rng.uniform(.83, 1.18) for _ in angles]
    vertices = []
    for level, radius in profile:
        for angle, variation in zip(angles, irregular):
            radial = radius*variation*rng.uniform(.91, 1.09)
            vertices.append((center.x + width*radial*math.cos(angle),
                             center.y + depth*radial*math.sin(angle),
                             center.z + height*(level+rng.uniform(-.11, .11))))
    faces = []
    for ring in range(len(profile) - 1):
        start = ring*sides
        for i in range(sides):
            j = (i+1) % sides
            faces.append((start+i, start+j, start+sides+j, start+sides+i))
    bottom, top = len(vertices), len(vertices) + 1
    vertices.extend(((center.x, center.y, center.z-height),
                     (center.x + width*rng.uniform(-.25, .25), center.y, center.z+height*.88)))
    last_ring = (len(profile)-1)*sides
    for i in range(sides):
        j = (i+1) % sides
        faces.extend(((bottom, j, i), (last_ring+i, last_ring+j, top)))
    batch.add(material, vertices, faces)


def _tree_shape(variant, *, detailed):
    rng = random.Random(631 + variant)
    width, depth, leaf_height = ARCHETYPES[variant % len(ARCHETYPES)]
    batch = Batch()
    base = Vector((0, 0, -.006))
    heel = Vector((rng.uniform(-.015, .015), rng.uniform(-.018, .018), .09))
    fork = Vector((rng.uniform(-.04, .04), rng.uniform(-.03, .03), .39))
    crown = Vector((fork.x + rng.uniform(-.05, .06), fork.y - .03, .76))
    sides = 7 if detailed else 5
    _limb(batch, base, heel, .035, .023, sides)
    _limb(batch, heel, fork, .023, .017, sides)
    _limb(batch, fork, crown, .015, .004, sides)
    # Forks grow into individually shaded lobes, avoiding the repeated egg silhouette.
    forks = 4 if detailed else 2
    lobes = []
    heading = rng.uniform(0, math.tau)
    for i in range(forks):
        angle = heading + (i + rng.uniform(-.25, .25))*math.tau/forks
        dx, dy = math.cos(angle), math.sin(angle)
        above = rng.uniform(.53, .74)
        spread = rng.uniform(.57, .86)
        limb_start = heel.lerp(fork, rng.uniform(.68, 1))
        branch = fork + Vector((dx * width * spread, dy * depth * spread, above-fork.z))
        joint = limb_start.lerp(branch, .57) + Vector((0, 0, -.036))
        if detailed:
            _limb(batch, limb_start, joint, .012, .008, sides)
            _limb(batch, joint, branch, .008, .003, sides)
            tip = joint.lerp(branch, .72) + Vector((-dy*.055, dx*.055, .087))
            _limb(batch, joint, tip, .006, .002, sides)
            lobes.append((tip + UP*.07, .53, "ForestLeafLight" if (variant+i) % 4 == 0 else "ForestLeaf"))
        lobes.append((branch + UP*.067, rng.uniform(.54, .77),
                      "ForestLeafLight" if (variant+i) % 3 == 0 else "ForestLeaf"))
    lobes.append((crown, .84, "ForestLeafLight" if variant % 2 else "ForestLeaf"))
    for center, scale, material in lobes:
        _leaf_mass(batch, rng, center, width*scale, depth*scale, leaf_height*min(scale+.24, 1),
                   material, detailed=detailed)
    return batch


def _zone(station, turn_distances, bridge):
    if turn_distances[5] - 165 < station < turn_distances[5] + 105:
        return "lesmo1"
    if turn_distances[6] - 125 < station < turn_distances[6] + 145:
        return "lesmo2"
    if bridge - 340 < station < bridge + 150:
        return "serraglio"
    return ""


def _smooth(obj):
    for face in obj.data.polygons:
        face.use_smooth = True


def _trees(scene, layout, ground, sections, turn_distances, bridge):
    total = layout["tree_count"]
    if not total:
        return [], set()
    rng = random.Random(layout["planting_seed"])
    bounds = layout["forest_bounds_enu"]
    variants = range(len(ARCHETYPES)*2)
    close = [_tree_shape(variant, detailed=True) for variant in variants]
    far = [_tree_shape(variant, detailed=False) for variant in variants]
    templates = {}
    radii = [max(math.hypot(x, y) for shape in pair for x, y, _ in shape.vertices)
             for pair in zip(close, far)]
    groups, objects, occupied = {}, [], set()
    planted = 0
    index = KDTree(len(sections))
    for i, section in enumerate(sections):
        index.insert((section.center[0], section.center[1], 0), i)
    index.balance()

    def plant(x, y, *, detailed):
        nonlocal planted
        if not (bounds[0] < x < bounds[2] and bounds[1] < y < bounds[3]):
            return
        cell = math.floor(x / 4.3), math.floor(y / 4.3)
        if cell in occupied:
            return
        _, i, distance = index.find((x, y, 0))
        section = sections[i]
        lateral = (x-section.center[0])*section.left[0] + (y-section.center[1])*section.left[1]
        if _zone(section.s_m, turn_distances, bridge) == "lesmo2" and -66 < lateral < 0:
            return  # Keep the inside lawn open on the second apex.
        if distance < 15 or math.dist((x, y), UNDERPASS_XY) < 22:
            return
        kind = rng.randrange(len(close))
        height = rng.uniform(*layout["tree_height_m"])
        width = height*rng.uniform(.83, 1.17)
        radius = radii[kind]*width
        if not ground.can_plant(x, y, radius + .72):
            return
        z = ground.height_m(x, y)
        rotation = rng.uniform(0, math.tau)
        if detailed:
            if kind not in templates:
                prototype = close[kind].finish(scene, f"MonzaBroadleaf_{kind}", sources=SOURCES)
                _smooth(prototype)
                templates[kind] = prototype.data
                bpy.data.objects.remove(prototype, do_unlink=True)
            obj = bpy.data.objects.new(f"MonzaTree_{planted:04d}", templates[kind])
            collection(scene, "ENVIRONMENT_NEAR").objects.link(obj)
            obj.location = (x, y, z)
            obj.scale = (width, width, height)
            obj.rotation_euler.z = rotation
            tag(obj, "environment", scene_owner(scene))
            obj["forest_chunk"], obj["tree_variant"] = True, f"broadleaf-{kind}"
            obj["source_ids"], obj["placement_confidence"] = SOURCES, "estimated"
            objects.append(obj)
        else:
            cos, sin = math.cos(rotation), math.sin(rotation)
            tile = math.floor(x / 100), math.floor(y / 100)
            batch = groups.setdefault(tile, Batch())
            batch.append(far[kind], ((x+(a*cos-b*sin)*width, y+(a*sin+b*cos)*width, z+h*height)
                                     for a, b, h in far[kind].vertices))
        occupied.add(cell)
        planted += 1

    roadside = sections[::3]
    roadside = sorted(roadside, key=lambda section: not _zone(section.s_m, turn_distances, bridge))
    detailed_limit = min(170, max(8, total // 4), total)
    for section in roadside:
        zone = _zone(section.s_m, turn_distances, bridge)
        probability = .90 if zone else .42
        for sign in (-1, 1):
            if planted == detailed_limit or rng.random() >= probability:
                continue
            width = section.left_width_m if sign == 1 else section.right_width_m
            distance = width + rng.uniform(14, 34)
            if zone == "lesmo2" and sign == -1:
                distance = rng.uniform(69, 84)
            origin = Vector(section.center) + Vector(section.left)*(sign*distance)
            root = origin + Vector(section.tangent)*rng.uniform(-6, 6)
            plant(root.x, root.y, detailed=True)

    # Deeper stands use irregular clusters, rather than a repeated rectangular grove.
    centers = set()
    for attempt in range(total * 3):
        if planted == total:
            break
        if attempt % 4:
            section = rng.choice(sections)
            distance = rng.choice((-1, 1))*rng.uniform(48, 168)
            x = section.center[0]+section.left[0]*distance
            y = section.center[1]+section.left[1]*distance
        else:
            x, y = rng.uniform(bounds[0], bounds[2]), rng.uniform(bounds[1], bounds[3])
        cell = math.floor(x / 34), math.floor(y / 34)
        if cell in centers:
            continue
        centers.add(cell)
        span_x, span_y = rng.uniform(17, 33), rng.uniform(14, 26)
        for _ in range(rng.randrange(16, 32)):
            if planted == total:
                break
            angle, fraction = rng.uniform(0, math.tau), math.sqrt(rng.random())
            plant(x+span_x*fraction*math.cos(angle), y+span_y*fraction*math.sin(angle), detailed=False)
    if planted != total:
        raise ValueError(f"Planted only {planted} of {total} Monza trees outside the protected areas")
    for (x, y), batch in sorted(groups.items()):
        obj = batch.finish(scene, f"MonzaWoods_{x:+03d}_{y:+03d}", "ENVIRONMENT_FAR", sources=SOURCES)
        _smooth(obj)
        obj["forest_chunk"] = True
        objects.append(obj)
    return objects, occupied


def _tuft(batch: Batch, wind_uv: list[tuple[float, float]], rng, x, y, z, material) -> None:
    vertices, faces = [], []
    heading = rng.uniform(0, math.tau)
    middle_weight = .59
    middle_z = z + GRASS_HEIGHT_M*middle_weight
    tip_z = z + GRASS_HEIGHT_M
    for i in range(5):
        angle = heading + i*math.tau/5 + rng.uniform(-.32, .32)
        dx, dy = math.cos(angle), math.sin(angle)
        spread = rng.uniform(.005, .07)
        root_x, root_y = x + dx*spread, y + dy*spread
        # Half-widths give each leaf a 2.25–5.25 mm base and a tapered tip.
        width = rng.uniform(.001125, .002625)
        reach = rng.uniform(.009, .027)
        rng.random()  # Former blade-height draw; preserve the next blade's seeded position.
        base = len(vertices)
        middle_x, middle_y = root_x+dx*reach*.35, root_y+dy*reach*.35
        vertices.extend(((root_x-dy*width, root_y+dx*width, z), (root_x+dy*width, root_y-dx*width, z),
                         (middle_x-dy*width*.55, middle_y+dx*width*.55, middle_z),
                         (middle_x+dy*width*.55, middle_y-dx*width*.55, middle_z),
                         (root_x+dx*reach, root_y+dy*reach, tip_z)))
        faces.extend(((base, base+1, base+3, base+2), (base+2, base+3, base+4)))
        # Store weights in U so the UV origin convention cannot reverse them.
        wind_uv.extend(((0, 0), (0, 0), (middle_weight, 0), (middle_weight, 0), (1, 0)))
    batch.add(material, vertices, faces)


def _grass(scene, track, ground, layout, occupied, turn_distances, bridge):
    seed = layout["planting_seed"]
    original_rng = random.Random(seed + 20)
    infill_rng = random.Random(seed + 21)
    dense_rng = random.Random(seed + 22)

    def try_plant(site, rng, batch, wind_uv, spacing):
        section, sign, featured = site
        width = section.left_width_m if sign == 1 else section.right_width_m
        offset = rng.uniform(.42, 8.6 if featured else 5.2)
        across = sign*(width+offset)
        ahead = rng.uniform(-spacing*.49, spacing*.49)
        x = section.center[0]+section.left[0]*across+section.tangent[0]*ahead
        y = section.center[1]+section.left[1]*across+section.tangent[1]*ahead
        if not ground.can_plant(x, y, .23):
            return False
        shaded = (math.floor(x / 4.3), math.floor(y / 4.3)) in occupied
        if shaded and rng.random() < .6:
            return False
        rng.random()  # Former tuft-height draw; preserve the seeded planting and material pattern.
        material = "ForestLeaf" if shaded else ("ForestLeafLight" if rng.random() < .25 else "ParkGrass")
        _tuft(batch, wind_uv, rng, x, y, ground.height_m(x, y) + .004, material)
        return True

    objects = []
    for path, spacing in (("Main", 3.2), ("Pit", 5)):
        road = track.main if path == "Main" else track.pit
        tiles = groupby(sample_sections(road, spacing), key=lambda section: int(section.s_m // 100))
        for tile, sections in tiles:
            batch, wind_uv = Batch(), []
            original_sites = []
            infill_count = 0
            for section in sections:
                featured = path == "Main" and bool(_zone(section.s_m, turn_distances, bridge))
                for sign in (-1, 1):
                    site = (section, sign, featured)
                    for _ in range(7 if featured else 4):
                        if try_plant(site, original_rng, batch, wind_uv, spacing):
                            original_sites.append(site)
                    for _ in range(3 if featured else 2):
                        infill_count += try_plant(site, infill_rng, batch, wind_uv, spacing)

            name = f"MonzaGrass{path}_{tile:03d}"
            # Count accepted tufts, so paving exclusions do not reduce the requested multiplier.
            missing = (GRASS_DENSITY_MULTIPLIER - 1) * len(original_sites) - infill_count
            for _ in range(16 * missing):
                site = dense_rng.choice(original_sites)
                if try_plant(site, dense_rng, batch, wind_uv, spacing):
                    missing -= 1
                    if missing == 0:
                        break
            if missing > 0:
                raise ValueError(f"{name}: {missing} grass tufts could not be placed safely")
            if len(batch.faces) <= 20:
                continue
            obj = batch.finish(scene, name, sources=SOURCES)
            mesh = obj.data
            layer = mesh.uv_layers.new(name="WindWeights", do_init=False)
            for loop in mesh.loops:
                layer.data[loop.index].uv = wind_uv[loop.vertex_index]
            mesh.uv_layers[0].active_render = True
            obj["grass_patch"] = True
            obj["grass_wind_uv"] = True
            objects.append(obj)
    return objects


def plant_monza(scene, track, layout: dict, ground):
    # Road, building and oval exclusions all come from the finished ground.
    main = sample_sections(track.main, 6)
    turns = [turn.s_m for turn in track.turns]
    bridge = ground.crossing.s_m
    trees, occupied = _trees(scene, layout, ground, main, turns, bridge)
    return trees + _grass(scene, track, ground, layout, occupied, turns, bridge)
