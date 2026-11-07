"""Prepare the McLaren MP4/5 .blend for the game: clean livery, split wheels, rig, decimate, export."""
import argparse
import json
from pathlib import Path
import math
import sys

import bmesh
import bpy
import numpy as np
from mathutils import Matrix, Vector


WHEEL_SIDES = (('FL', 'WheelFL'), ('FR', 'WheelFR'),
               ('RL', 'WheelRL'), ('RR', 'WheelRR'))
WHEEL_MESHES = ('front_wheels', 'back_wheels')
TARGET_LENGTH = 4.6


def _remove_object(obj):
    data = obj.data if obj.type == 'MESH' else None
    bpy.data.objects.remove(obj, do_unlink=True)
    if data and data.users == 0:
        bpy.data.meshes.remove(data)


def _clean_scene():
    removed = 0
    for obj in list(bpy.data.objects):
        if obj.type != 'MESH':
            _remove_object(obj)
            removed += 1
    for collection in list(bpy.data.collections):
        if not collection.objects and not collection.children:
            bpy.data.collections.remove(collection)
    return removed


def _bake_world_transforms():
    for obj in list(bpy.data.objects):
        if obj.type != 'MESH':
            continue
        if obj.data.users > 1:
            obj.data = obj.data.copy()
        world = obj.matrix_world.copy()
        obj.parent = None
        obj.matrix_world = Matrix.Identity(4)
        obj.data.transform(world)


def _bounds(objects):
    bpy.context.view_layer.update()
    points = [obj.matrix_world @ Vector(corner) for obj in objects if obj.type == 'MESH'
              for corner in obj.bound_box]
    if not points:
        raise ValueError('No car meshes remain after cleaning')
    low = Vector(tuple(min(p[i] for p in points) for i in range(3)))
    high = Vector(tuple(max(p[i] for p in points) for i in range(3)))
    return low, high


def _transform_car(meshes):
    low, high = _bounds(meshes)
    size = high - low
    scale = TARGET_LENGTH / size.y
    rotation = Matrix.Rotation(math.pi, 4, 'Z')
    transform = Matrix.Scale(scale, 4) @ rotation
    for obj in meshes:
        obj.data.transform(transform)

    low, high = _bounds(meshes)
    offset = Vector((-(low.x + high.x) / 2, -(low.y + high.y) / 2, -low.z))
    for obj in meshes:
        obj.data.transform(Matrix.Translation(offset))


def _select_only(obj):
    bpy.ops.object.select_all(action='DESELECT')
    obj.select_set(True)
    bpy.context.view_layer.objects.active = obj


def _wheel_center(obj):
    """Center of the tyre: the widest connected component, not the whole hub."""
    bm = bmesh.new()
    bm.from_mesh(obj.data)
    bm.verts.ensure_lookup_table()
    seen = set()
    components = []
    for vertex in bm.verts:
        if vertex.index in seen:
            continue
        stack = [vertex]
        seen.add(vertex.index)
        component = []
        while stack:
            current = stack.pop()
            component.append(current)
            for edge in current.link_edges:
                other = edge.other_vert(current)
                if other.index not in seen:
                    seen.add(other.index)
                    stack.append(other)
        components.append(component)

    def diameter(component):
        ys = [vertex.co.y for vertex in component]
        zs = [vertex.co.z for vertex in component]
        return max(max(ys) - min(ys), max(zs) - min(zs))

    tyre = max(components, key=diameter)
    xs = [vertex.co.x for vertex in tyre]
    ys = [vertex.co.y for vertex in tyre]
    zs = [vertex.co.z for vertex in tyre]
    center = Vector(((min(xs) + max(xs)) / 2,
                     (min(ys) + max(ys)) / 2,
                     (min(zs) + max(zs)) / 2))
    bm.free()
    return center


def _split_wheel(obj, left_name, right_name):
    """Split a mesh containing both wheels into left (x<0) and right halves."""
    before = set(bpy.data.objects)
    _select_only(obj)
    bpy.ops.object.mode_set(mode='EDIT')
    bpy.ops.mesh.select_all(action='DESELECT')
    bm = bmesh.from_edit_mesh(obj.data)
    for face in bm.faces:
        face.select = face.calc_center_median().x < 0.0
    bmesh.update_edit_mesh(obj.data)
    bpy.ops.mesh.separate(type='SELECTED')
    bpy.ops.object.mode_set(mode='OBJECT')

    split = [candidate for candidate in bpy.data.objects if candidate not in before]
    if len(split) != 1:
        raise ValueError('Expected one new object after splitting ' + obj.name)
    first, second = obj, split[0]

    centers = {}
    for part in (first, second):
        _select_only(part)
        bpy.context.scene.cursor.location = _wheel_center(part)
        bpy.ops.object.origin_set(type='ORIGIN_CURSOR')
        centers[part.name] = part.matrix_world.translation.copy()

    left = first if centers[first.name].x < centers[second.name].x else second
    right = second if left is first else first
    left.name = left_name
    right.name = right_name
    return left, right


def _parent_keep_world(obj, parent):
    world = obj.matrix_world.copy()
    obj.parent = parent
    obj.matrix_parent_inverse = parent.matrix_world.inverted()
    obj.matrix_world = world


def _root():
    root = bpy.data.objects.new('MP45Visual', None)
    bpy.context.scene.collection.objects.link(root)
    root.matrix_world = Matrix.Identity(4)
    return root


def _wheel_pivots(root, wheels):
    centers = {}
    for side, name in WHEEL_SIDES:
        wheel = wheels[side]
        center = wheel.matrix_world.translation.copy()
        centers[side] = [round(value, 4) for value in center]
        steer = bpy.data.objects.new(name, None)
        bpy.context.scene.collection.objects.link(steer)
        steer.parent = root
        steer.matrix_world = Matrix.Translation(center)
        spin = bpy.data.objects.new(name + 'Spin', None)
        bpy.context.scene.collection.objects.link(spin)
        spin.parent = steer
        spin.matrix_world = Matrix.Translation(center)
        _parent_keep_world(wheel, spin)
    return centers


def _image_pixels(image):
    width, height = image.size
    pixels = np.empty(width * height * 4, dtype=np.float32)
    image.pixels.foreach_get(pixels)
    return pixels.reshape(height, width, 4)


def _write_image(image, array):
    image.pixels.foreach_set(array.reshape(-1))
    image.pack()


def _window_counts(mask, radius):
    height, width = mask.shape
    integral = np.zeros((height + 1, width + 1), dtype=np.float64)
    integral[1:, 1:] = np.cumsum(np.cumsum(mask.astype(np.float32), axis=0), axis=1)
    ys = np.arange(height)
    xs = np.arange(width)
    y0 = np.clip(ys - radius, 0, height)
    y1 = np.clip(ys + radius + 1, 0, height)
    x0 = np.clip(xs - radius, 0, width)
    x1 = np.clip(xs + radius + 1, 0, width)
    return (integral[y1][:, x1] - integral[y0][:, x1]
            - integral[y1][:, x0] + integral[y0][:, x0])


def _clean_body_texture():
    image = bpy.data.images.get('body_mat_BaseColor.jpg')
    if image is None:
        return False
    image.scale(128, 128)
    image.scale(1024, 1024)
    array = _image_pixels(image)
    rgb = array[..., :3]
    r, g, b = rgb[..., 0], rgb[..., 1], rgb[..., 2]
    luminance = 0.2126 * r + 0.7152 * g + 0.0722 * b
    red = (r > g * 1.25 + 0.04) & (r > b * 1.25 + 0.04) & (r > 0.12)
    output = np.empty_like(rgb)
    output[...] = np.array([0.88, 0.88, 0.88], dtype=np.float32)
    output[luminance < 0.16] = np.array([0.015, 0.015, 0.015], dtype=np.float32)
    output[red] = np.array([0.72, 0.012, 0.008], dtype=np.float32)
    # Remove leftover small decal fragments on the white paint.
    small = red & (_window_counts(red, 10) < 21 ** 2 * 0.30)
    output[small] = np.array([0.88, 0.88, 0.88], dtype=np.float32)
    array[..., :3] = output
    _write_image(image, array)
    return True


def _clean_wheels_texture():
    image = bpy.data.images.get('wheels_mat_BaseColor.jpg')
    if image is None:
        return False
    array = _image_pixels(image)
    rgb = array[..., :3]
    r, g, b = rgb[..., 0], rgb[..., 1], rgb[..., 2]
    lettering = (r > b * 1.3) & (g > b * 1.2) & (r > 0.15)
    mask = lettering.copy()
    for _ in range(3):
        mask = (mask | np.roll(mask, 1, 0) | np.roll(mask, -1, 0)
                | np.roll(mask, 1, 1) | np.roll(mask, -1, 1))
    array[..., :3][mask] = np.array([0.012, 0.012, 0.012], dtype=np.float32)
    _write_image(image, array)
    return True


def _clean_interior_texture():
    image = bpy.data.images.get('interior_mat_BaseColor.jpg')
    if image is None:
        return False
    image.scale(128, 128)
    image.scale(1024, 1024)
    array = _image_pixels(image)
    rgb = array[..., :3]
    r, g, b = rgb[..., 0], rgb[..., 1], rgb[..., 2]
    luminance = 0.2126 * r + 0.7152 * g + 0.0722 * b
    red = (r > g * 1.3 + 0.02) & (r > b * 1.3 + 0.02) & (r > 0.08)
    output = np.empty_like(rgb)
    output[...] = np.array([0.025, 0.025, 0.025], dtype=np.float32)
    output[luminance > 0.06] = np.array([0.055, 0.055, 0.055], dtype=np.float32)
    output[luminance > 0.18] = np.array([0.10, 0.10, 0.10], dtype=np.float32)
    output[red] = np.array([0.22, 0.015, 0.012], dtype=np.float32)
    array[..., :3] = output
    _write_image(image, array)
    return True


def _clean_livery():
    return {
        'body': _clean_body_texture(),
        'wheels': _clean_wheels_texture(),
        'interior': _clean_interior_texture(),
    }


def _limit_textures(max_size):
    for image in bpy.data.images:
        if image.packed_file is None and image.source != 'FILE':
            continue
        width, height = image.size
        if max(width, height) <= max_size:
            continue
        scale = max_size / max(width, height)
        image.scale(max(1, round(width * scale)), max(1, round(height * scale)))
        image.pack()


def _triangle_count(meshes):
    total = 0
    for obj in meshes:
        obj.data.calc_loop_triangles()
        total += len(obj.data.loop_triangles)
    return total


def _decimate(meshes, ratio):
    for obj in meshes:
        object_ratio = 0.5 if obj.name in {'FL', 'FR', 'RL', 'RR'} else ratio
        modifier = obj.modifiers.new('GameDecimate', 'DECIMATE')
        modifier.decimate_type = 'COLLAPSE'
        modifier.ratio = object_ratio
        modifier.use_collapse_triangulate = True
        _select_only(obj)
        bpy.ops.object.modifier_apply(modifier=modifier.name)


def _steering_axis(obj):
    """Best-fit normal of the steering-wheel disc, i.e. the column axis."""
    vertices = np.array([obj.matrix_world @ vertex.co for vertex in obj.data.vertices],
                        dtype=np.float64)
    centered = vertices - vertices.mean(axis=0)
    covariance = centered.T @ centered
    values, vectors = np.linalg.eigh(covariance)
    return Vector(vectors[:, 0]).normalized()


def _steering_center(obj, axis):
    """Center of the outer rim, not the bbox centre shifted by the display."""
    vertices = np.array([obj.matrix_world @ vertex.co for vertex in obj.data.vertices],
                        dtype=np.float64)
    if abs(axis[2]) > 0.9:
        u = np.cross(axis, [0.0, 1.0, 0.0])
    else:
        u = np.cross(axis, [0.0, 0.0, 1.0])
    u = u / np.linalg.norm(u)
    v = np.cross(axis, u)
    v = v / np.linalg.norm(v)
    center = vertices.mean(axis=0)
    for _ in range(6):
        delta = vertices - center
        radial = np.sqrt((delta @ u) ** 2 + (delta @ v) ** 2)
        selected = radial > 0.075
        updated = vertices[selected].mean(axis=0)
        if np.linalg.norm(updated - center) < 1e-5:
            center = updated
            break
        center = updated
    return Vector(center)


def _steering_pivot(root, meshes):
    steering = next((obj for obj in meshes if obj.name == 'steering wheel'), None)
    if steering is None:
        return None
    axis = _steering_axis(steering)
    center = _steering_center(steering, np.array(axis, dtype=np.float64))
    pivot = bpy.data.objects.new('SteeringWheel', None)
    bpy.context.scene.collection.objects.link(pivot)
    pivot.parent = root
    pivot.matrix_world = Matrix.Translation(center)
    spin = bpy.data.objects.new('SteeringWheelSpin', None)
    bpy.context.scene.collection.objects.link(spin)
    spin.parent = pivot
    spin.matrix_world = pivot.matrix_world
    _parent_keep_world(steering, spin)
    # Bake the mesh transform so Godot and Blender agree on the local frame.
    # The runtime derives the column axis from the rim and rotates this node.
    _select_only(steering)
    bpy.ops.object.transform_apply(location=True, rotation=True, scale=True)
    return {'center': [round(value, 4) for value in center],
            'axis': [round(value, 4) for value in axis]}


def _driver_eye(root, meshes):
    steering = next((obj for obj in meshes if obj.name == 'steering wheel'), None)
    if steering:
        low, high = _bounds([steering])
        center = (low + high) * 0.5
        position = Vector((-0.06, center.y - 0.35, center.z + 0.31))
    else:
        position = Vector((-0.06, 0.5, 0.8))
    eye = bpy.data.objects.new('DriverEye', None)
    bpy.context.scene.collection.objects.link(eye)
    eye.parent = root
    eye.matrix_world = Matrix.Translation(position)


def prepare_mclaren(source: Path, output_glb: Path, output_blend: Path,
                    texture_size: int = 1024, decimate_ratio: float = 0.35) -> dict:
    source = Path(source).absolute()
    output_glb = Path(output_glb).absolute()
    output_blend = Path(output_blend).absolute()
    if not source.is_file():
        raise FileNotFoundError(source)

    bpy.ops.wm.open_mainfile(filepath=str(source))
    removed = _clean_scene()
    meshes = [obj for obj in bpy.data.objects if obj.type == 'MESH']
    _bake_world_transforms()
    meshes = [obj for obj in bpy.data.objects if obj.type == 'MESH']
    _transform_car(meshes)

    meshes = [obj for obj in bpy.data.objects if obj.type == 'MESH']
    by_name = {obj.name: obj for obj in meshes}
    missing = [name for name in WHEEL_MESHES if name not in by_name]
    if missing:
        raise ValueError('Missing wheel meshes: ' + ', '.join(missing))

    wheels = {}
    front_left, front_right = _split_wheel(by_name['front_wheels'], 'FL', 'FR')
    rear_left, rear_right = _split_wheel(by_name['back_wheels'], 'RL', 'RR')
    wheels.update({'FL': front_left, 'FR': front_right,
                   'RL': rear_left, 'RR': rear_right})
    meshes = [obj for obj in bpy.data.objects if obj.type == 'MESH']

    root = _root()
    centers = _wheel_pivots(root, wheels)
    for obj in bpy.data.objects:
        if obj.type == 'MESH' and obj not in wheels.values():
            _parent_keep_world(obj, root)
    _driver_eye(root, meshes)
    steering = _steering_pivot(root, meshes)

    cleaned_livery = _clean_livery()
    _limit_textures(texture_size)
    triangles_before = _triangle_count(meshes)
    blend_low, blend_high = _bounds(meshes)
    output_glb.parent.mkdir(parents=True, exist_ok=True)
    output_blend.parent.mkdir(parents=True, exist_ok=True)
    bpy.ops.wm.save_as_mainfile(filepath=str(output_blend))
    if 0.0 < decimate_ratio < 1.0:
        _decimate(meshes, decimate_ratio)
    triangles_after = _triangle_count(meshes)
    low, high = _bounds(meshes)
    bpy.ops.export_scene.gltf(filepath=str(output_glb), export_format='GLB',
        export_yup=True, export_extras=True, export_cameras=False, export_lights=False,
        export_animations=False, export_apply=False)
    return dict(source=str(source), glb=str(output_glb), blend=str(output_blend),
                removed_objects=removed, meshes=len(meshes),
                blend_dimensions=[blend_high.x - blend_low.x, blend_high.y - blend_low.y,
                                  blend_high.z - blend_low.z],
                dimensions=[high.x - low.x, high.y - low.y, high.z - low.z],
                min_z=low.z, wheel_centers=centers, cleaned_livery=cleaned_livery,
                steering_wheel=steering, decimate_ratio=decimate_ratio,
                triangles_before=triangles_before,
                triangles_after=triangles_after)


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('--source', type=Path, required=True)
    parser.add_argument('--glb', type=Path, required=True)
    parser.add_argument('--blend', type=Path, required=True)
    parser.add_argument('--texture-size', type=int, default=1024)
    parser.add_argument('--decimate-ratio', type=float, default=0.35)
    args = parser.parse_args(sys.argv[sys.argv.index('--') + 1:] if '--' in sys.argv else [])
    print(json.dumps(prepare_mclaren(args.source, args.glb, args.blend,
                                     args.texture_size, args.decimate_ratio), indent=2))


if __name__ == '__main__':
    main()
