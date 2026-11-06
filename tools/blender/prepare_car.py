"""Prepare the downloaded W14 for the game: strip brands, ground, wheels, export."""
import argparse
import json
from pathlib import Path
import math
import sys

import bpy
from mathutils import Matrix, Vector

ROOT = Path(__file__).resolve().parents[2]
FORBIDDEN = ('mercedes', 'petronas', 'iwc', 'teamviewer', 'crowdstrike', 'ineos',
             'amd', 'amg', 'pirelli', 'lewis', 'akkodis', 'stynium', 'sndg')
BRAND_TOKENS = FORBIDDEN
WHEELS = (('FL', 'WheelFL'), ('FR', 'WheelFR'), ('rear left', 'WheelRL'), ('rear right', 'WheelRR'))


def _remove_object(obj):
    data = obj.data if obj.type == 'MESH' else None
    bpy.data.objects.remove(obj, do_unlink=True)
    if data and data.users == 0:
        bpy.data.meshes.remove(data)


def _clean_scene():
    for obj in list(bpy.data.objects):
        name = obj.name.lower()
        if obj.type == 'EMPTY':
            _remove_object(obj)
        elif any(token in name for token in BRAND_TOKENS):
            _remove_object(obj)
        elif obj.name == 'Cube' and obj.type == 'MESH' and max(obj.dimensions) > 1.8:
            _remove_object(obj)
    for material in list(bpy.data.materials):
        if any(token in material.name.lower() for token in BRAND_TOKENS):
            bpy.data.materials.remove(material)
    for image in list(bpy.data.images):
        if any(token in image.name.lower() for token in BRAND_TOKENS):
            bpy.data.images.remove(image)
    # Any material left pointing at a removed brand image is not shippable.
    for material in list(bpy.data.materials):
        if any(node.type == 'TEX_IMAGE' and node.image is None for node in material.node_tree.nodes):
            bpy.data.materials.remove(material)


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
    # Object bound_box is a cached value; refresh it after mesh data transforms.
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
    scale = 4.6 / size.y
    rotation = Matrix.Rotation(math.pi, 4, 'Z')
    transform = Matrix.Scale(scale, 4) @ rotation
    for obj in meshes:
        obj.data.transform(transform)
    low, high = _bounds(meshes)
    offset = Vector((-(low.x + high.x) / 2, -(low.y + high.y) / 2, -low.z))
    for obj in meshes:
        obj.data.transform(Matrix.Translation(offset))


def _parent_keep_world(obj, parent):
    world = obj.matrix_world.copy()
    obj.parent = parent
    obj.matrix_parent_inverse = parent.matrix_world.inverted()
    obj.matrix_world = world


def _root():
    root = bpy.data.objects.new('W14Visual', None)
    bpy.context.scene.collection.objects.link(root)
    root.matrix_world = Matrix.Identity(4)
    return root


def _wheel_pivots(root, meshes):
    for source_name, pivot_name in WHEELS:
        wheel = next((obj for obj in meshes if obj.name == source_name), None)
        if wheel is None:
            raise ValueError('Missing wheel mesh: ' + source_name)
        low, high = _bounds([wheel])
        center = (low + high) * 0.5
        steer = bpy.data.objects.new(pivot_name, None)
        bpy.context.scene.collection.objects.link(steer)
        steer.parent = root
        steer.matrix_world = Matrix.Translation(center)
        spin = bpy.data.objects.new(pivot_name + 'Spin', None)
        bpy.context.scene.collection.objects.link(spin)
        spin.parent = steer
        spin.matrix_world = Matrix.Translation(center)
        _parent_keep_world(wheel, spin)


def _driver_eye(root, meshes):
    steering = next((obj for obj in meshes if obj.name == 'steering'), None)
    if steering:
        low, high = _bounds([steering])
        center = (low + high) * 0.5
        # Slightly left of the halo centre pillar so the forward view stays clear.
        position = Vector((-0.06, center.y - 0.35, center.z + 0.22))
    else:
        position = Vector((0.0, 0.5, 0.8))
    eye = bpy.data.objects.new('DriverEye', None)
    bpy.context.scene.collection.objects.link(eye)
    eye.parent = root
    eye.matrix_world = Matrix.Translation(position)


def prepare_car(source: Path, output_glb: Path, output_blend: Path) -> dict:
    source = Path(source).absolute()
    output_glb = Path(output_glb).absolute()
    output_blend = Path(output_blend).absolute()
    if not source.is_file():
        raise FileNotFoundError(source)
    bpy.ops.wm.read_factory_settings(use_empty=True)
    bpy.ops.import_scene.gltf(filepath=str(source))
    removed = 0
    for obj in list(bpy.data.objects):
        name = obj.name.lower()
        if obj.type == 'EMPTY' or any(token in name for token in BRAND_TOKENS):
            _remove_object(obj)
            removed += 1
        elif obj.name == 'Cube' and obj.type == 'MESH' and max(obj.dimensions) > 1.8:
            _remove_object(obj)
            removed += 1
    for material in list(bpy.data.materials):
        if any(token in material.name.lower() for token in BRAND_TOKENS):
            bpy.data.materials.remove(material)
    for image in list(bpy.data.images):
        if any(token in image.name.lower() for token in BRAND_TOKENS):
            bpy.data.images.remove(image)
    meshes = [obj for obj in bpy.data.objects if obj.type == 'MESH']
    _bake_world_transforms()
    meshes = [obj for obj in bpy.data.objects if obj.type == 'MESH']
    _transform_car(meshes)
    root = _root()
    for obj in meshes:
        _parent_keep_world(obj, root)
    _wheel_pivots(root, meshes)
    _driver_eye(root, meshes)
    low, high = _bounds(meshes)
    remaining = []
    for collection in (bpy.data.objects, bpy.data.materials, bpy.data.images):
        for item in collection:
            if any(token in item.name.lower() for token in BRAND_TOKENS):
                remaining.append(item.name)
    output_glb.parent.mkdir(parents=True, exist_ok=True)
    output_blend.parent.mkdir(parents=True, exist_ok=True)
    bpy.ops.wm.save_as_mainfile(filepath=str(output_blend))
    bpy.ops.export_scene.gltf(filepath=str(output_glb), export_format='GLB',
        export_yup=True, export_extras=True, export_cameras=False, export_lights=False,
        export_animations=False, export_apply=False)
    return dict(source=str(source), glb=str(output_glb), blend=str(output_blend),
                removed_objects=removed, forbidden_remaining=remaining,
                dimensions=[high.x-low.x, high.y-low.y, high.z-low.z],
                min_z=low.z, meshes=len(meshes))


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('--source', type=Path, required=True)
    parser.add_argument('--glb', type=Path, required=True)
    parser.add_argument('--blend', type=Path, required=True)
    args = parser.parse_args(sys.argv[sys.argv.index('--') + 1:] if '--' in sys.argv else [])
    print(json.dumps(prepare_car(args.source, args.glb, args.blend), indent=2))


if __name__ == '__main__':
    main()
