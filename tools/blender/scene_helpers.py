"""Ownership-scoped scene updates; never reset the user's live Blender scene."""
from datetime import datetime, timezone
from pathlib import Path
import shutil
import bpy

OWNER = "sochi_2021"


def collection(scene, name):
    for item in scene.collection.children:
        if item.name == name or item.get("logical_name") == name:
            return item
    item = bpy.data.collections.new(name)
    item["logical_name"] = name
    item["generator_owner"] = OWNER
    scene.collection.children.link(item)
    return item


def tag(obj, part):
    obj["generator_owner"] = OWNER
    obj["generator_part"] = part


def replace_generated(scene: bpy.types.Scene, part: str) -> None:
    for obj in list(scene.objects):
        if obj.get("generator_owner") != OWNER or obj.get("generator_part") != part:
            continue
        if any(other != scene and obj.name in other.objects for other in bpy.data.scenes):
            # An object shared with another scene is not ours to delete globally.
            scene_collections = {scene.collection, *scene.collection.children_recursive}
            for col in list(obj.users_collection):
                if col in scene_collections:
                    col.objects.unlink(obj)
        else:
            mesh = obj.data if obj.type == "MESH" else None
            bpy.data.objects.remove(obj, do_unlink=True)
            if mesh and mesh.users == 0:
                bpy.data.meshes.remove(mesh)


def mesh_object(scene, group, name, vertices, faces, part, uv=None):
    mesh = bpy.data.meshes.new(name)
    mesh.from_pydata(vertices, [], faces)
    mesh.update()
    if mesh.validate():
        raise ValueError(f"Invalid generated geometry: {name}")
    obj = bpy.data.objects.new(name, mesh)
    collection(scene, group).objects.link(obj)
    tag(obj, part)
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
    if scene.get("generator_owner") != OWNER:
        raise RuntimeError("Scene is not owned by this generator")
    if output.exists():
        if not bpy.data.filepath or Path(bpy.data.filepath).resolve() != output.resolve():
            raise FileExistsError("Existing output must be loaded and verified before updating")
        if bpy.data.scenes.get("SOCHI_2021") is not scene:
            raise RuntimeError("Existing file is not the owned SOCHI_2021 scene")
        backup_dir = output.parent / ".backups"
        backup_dir.mkdir(exist_ok=True)
        stamp = datetime.now(timezone.utc).strftime("%Y%m%dT%H%M%S%fZ")
        shutil.copy2(output, backup_dir / f"{output.stem}-{stamp}.blend")
    output.parent.mkdir(parents=True, exist_ok=True)
    bpy.ops.wm.save_as_mainfile(filepath=str(output))
