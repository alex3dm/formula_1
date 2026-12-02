"""Ownership-scoped scene updates; never reset the user's live Blender scene."""
from datetime import datetime, timezone
from pathlib import Path
import shutil
import bpy
from tools.track.circuits import circuit_spec

OWNER = "sochi_2021"
_OWNER_SPECS = {circuit_spec(cid).owner: circuit_spec(cid)
                for cid in ("sochi-2021", "monza-2026")}


def scene_owner(scene) -> str:
    owner = scene.get("generator_owner")
    if owner not in _OWNER_SPECS:
        raise RuntimeError("Scene is not owned by a supported circuit generator")
    return owner


def owned_material(scene, name: str, color: tuple, roughness: float = 0.8,
                   metallic: float = 0.0) -> bpy.types.Material:
    owner = scene_owner(scene)
    mat = next((m for m in bpy.data.materials
                if m.get("generator_owner") == owner and m.get("logical_name") == name), None)
    if mat is None:
        mat = bpy.data.materials.new(name if owner == OWNER else f"{owner}_{name}")
        mat["generator_owner"] = owner
        mat["logical_name"] = name
        mat["source_ids"] = ["project-original-textures"]
    if not mat.use_nodes:
        mat.use_nodes = True
    shader = next(n for n in mat.node_tree.nodes if n.type == "BSDF_PRINCIPLED")
    shader.inputs["Base Color"].default_value = (*color, 1)
    shader.inputs["Roughness"].default_value = roughness
    shader.inputs["Metallic"].default_value = metallic
    return mat


def _shared_collections(scene):
    scene_collections = {scene.collection, *scene.collection.children_recursive}
    other_collections = {col for other in bpy.data.scenes if other != scene
                         for col in (other.collection, *other.collection.children_recursive)}
    return scene_collections & other_collections


def collection(scene, name):
    owner = scene_owner(scene)
    for item in scene.collection.children:
        if (item.name == name or item.get("logical_name") == name) and item.get("generator_owner") == owner:
            if item in _shared_collections(scene):
                raise RuntimeError("Generated destination is in a shared collection; unshare it before rebuilding")
            return item
    item = bpy.data.collections.new(name)
    item["logical_name"] = name
    item["generator_owner"] = owner
    scene.collection.children.link(item)
    return item


def tag(obj, part, owner=OWNER):
    if owner not in _OWNER_SPECS:
        raise RuntimeError("Unsupported object generator owner")
    obj["generator_owner"] = owner
    obj["generator_part"] = part


def replace_generated(scene: bpy.types.Scene, part: str) -> None:
    owner = scene_owner(scene)
    objects = [o for o in scene.objects
               if o.get("generator_owner") == owner and o.get("generator_part") == part]
    scene_collections = {scene.collection, *scene.collection.children_recursive}
    shared = _shared_collections(scene)
    # Owned groups are reused across layers: preflight even empty destinations,
    # before removing any old objects or letting a first cross-layer build write.
    if (any(col.get("generator_owner") == owner for col in shared) or
            any(col in shared for obj in objects for col in obj.users_collection)):
        raise RuntimeError("Generated layer is in a shared collection; unshare it before rebuilding")
    for obj in objects:
        if any(other != scene and obj.name in other.objects for other in bpy.data.scenes):
            # An object shared with another scene is not ours to delete globally.
            for col in list(obj.users_collection):
                if col in scene_collections:
                    col.objects.unlink(obj)
        else:
            mesh = obj.data if obj.type == "MESH" else None
            bpy.data.objects.remove(obj, do_unlink=True)
            if mesh and mesh.users == 0:
                bpy.data.meshes.remove(mesh)


def mesh_object(scene, group, name, vertices, faces, part, uv=None):
    destination = collection(scene, group)
    mesh = bpy.data.meshes.new(name)
    mesh.from_pydata(vertices, [], faces)
    mesh.update()
    if mesh.validate():
        raise ValueError(f"Invalid generated geometry: {name}")
    obj = bpy.data.objects.new(name, mesh)
    destination.objects.link(obj)
    tag(obj, part, scene_owner(scene))
    layer = mesh.uv_layers.new(name="UVMap")
    for polygon in mesh.polygons:
        for index in polygon.loop_indices:
            p=vertices[mesh.loops[index].vertex_index]
            if uv is not None:
                coords=uv[mesh.loops[index].vertex_index]
            elif abs(polygon.normal.z)>.6:
                coords=(p[0]/4,p[1]/4)
            else:
                # Face-local horizontal distance plus height, rather than XY
                # projection which collapses all vertical wall UVs to a line.
                coords=((p[0]*polygon.normal.y-p[1]*polygon.normal.x)/4,p[2]/4)
            layer.data[index].uv=coords
    return obj


def save_owned_scene(scene, output: Path):
    output = Path(output).absolute()
    if output.is_symlink():
        raise RuntimeError("Refusing a symlink output")
    owner = scene_owner(scene)
    if output.exists():
        if not bpy.data.filepath or Path(bpy.data.filepath).resolve() != output.resolve():
            raise FileExistsError("Existing output must be loaded and verified before updating")
        if bpy.data.scenes.get(_OWNER_SPECS[owner].scene_name) is not scene:
            raise RuntimeError("Existing file is not the owned circuit scene")
        backup_dir = output.parent / ".backups"
        backup_dir.mkdir(exist_ok=True)
        stamp = datetime.now(timezone.utc).strftime("%Y%m%dT%H%M%S%fZ")
        shutil.copy2(output, backup_dir / f"{output.stem}-{stamp}.blend")
    output.parent.mkdir(parents=True, exist_ok=True)
    bpy.ops.wm.save_as_mainfile(filepath=str(output))
