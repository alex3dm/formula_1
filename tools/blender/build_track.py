"""Build only the requested owned asset layer in a separate Blender process."""
import argparse
from pathlib import Path
import sys
import json
import bpy

ROOT = Path(__file__).resolve().parents[2]
if str(ROOT) not in sys.path:
    sys.path.insert(0, str(ROOT))

from tools.track.model import load_track, sample_sections, edge_points, SURFACE_SPACING_M
from tools.blender.scene_helpers import OWNER, mesh_object, replace_generated, save_owned_scene, scene_owner, owned_material
from tools.track.circuits import circuit_spec
from tools.fetch_sources import audit_sources


def build_road(scene: bpy.types.Scene, track) -> list[bpy.types.Object]:
    sections = sample_sections(track.main, SURFACE_SPACING_M)
    count = len(sections) if track.main.closed else len(sections) - 1
    # Validate all sections before replacing the previous owned layer.
    edges = [edge_points(s) for s in sections]
    replace_generated(scene, "road")
    material = (bpy.data.materials.get("RoadBase") or bpy.data.materials.new("RoadBase")) if scene_owner(scene) == OWNER else owned_material(scene,"RoadBase",(.065,.073,.08),.9)
    if not material.use_nodes:
        material.use_nodes = True
    shader = next(n for n in material.node_tree.nodes if n.type == "BSDF_PRINCIPLED")
    shader.inputs["Base Color"].default_value = (0.065, 0.073, 0.08, 1)
    shader.inputs["Roughness"].default_value = 0.9
    objects = []
    chunk_rows = round(64 / SURFACE_SPACING_M)
    for chunk, start in enumerate(range(0, count, chunk_rows)):
        end = min(start + chunk_rows, count)
        vertices, uv, faces = [], [], []
        for index in range(start, end + 1):
            section = sections[index % len(sections)]
            vertices.extend(edges[index % len(sections)])
            distance = track.main.length_m if index == len(sections) else section.s_m
            uv.extend([(0, distance / 4), ((section.left_width_m + section.right_width_m) / 4, distance / 4)])
        for j in range(end - start):
            a = j * 2
            faces.extend([(a, a + 1, a + 3), (a, a + 3, a + 2)])
        name = f"Road_{chunk:03d}"
        visual = mesh_object(scene, "TRACK_VISUAL", name, vertices, faces, "road", uv)
        visual.data.materials.append(material)
        visual["section_start"] = start
        visual["section_end"] = end
        collision = mesh_object(scene, "TRACK_COLLISION", name + "-colonly", vertices, faces, "road", uv)
        collision.hide_render = True
        objects.extend([visual, collision])
    scene.view_layers[0].update()
    for obj in objects:
        if obj.name.endswith("-colonly"):
            obj.hide_set(True, view_layer=scene.view_layers[0])
    return objects


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--track", type=Path, required=True)
    parser.add_argument("--output", type=Path, required=True)
    parser.add_argument("--update", choices=["road", "infrastructure", "environment"], default="road")
    parser.add_argument("--infrastructure", type=Path)
    parser.add_argument("--landmarks", type=Path)
    parser.add_argument("--sources", type=Path)
    args = parser.parse_args(sys.argv[sys.argv.index("--") + 1:] if "--" in sys.argv else [])
    track = load_track(args.track)
    spec = circuit_spec(track.circuit_id)
    problems = audit_sources(json.loads((args.sources or ROOT/spec.sources_path).read_text()),
                             ROOT, circuit_id=track.circuit_id)
    if problems:
        raise ValueError("; ".join(problems))
    scene = bpy.data.scenes.get(spec.scene_name)
    if scene is not None and scene.get("generator_owner") != spec.owner:
        raise RuntimeError("Refusing to adopt a foreign scene named "+spec.scene_name)
    if args.output.exists() and (scene is None or Path(bpy.data.filepath).resolve() != args.output.resolve()):
        raise FileExistsError("Load the owned output file before updating it")
    if scene is None:
        scene = bpy.data.scenes.new(spec.scene_name)
        scene["generator_owner"] = spec.owner
        scene["circuit_id"] = track.circuit_id
    bpy.context.window.scene = scene
    systems = [i.identifier for i in scene.unit_settings.bl_rna.properties["system"].enum_items]
    scene.unit_settings.system = next(v for v in systems if v == "METRIC")
    scene.unit_settings.scale_length = 1.0
    if args.update == "road":
        objects = build_road(scene, track)
    elif args.update == "infrastructure":
        from tools.blender.infrastructure import load_infrastructure, build_infrastructure
        objects = build_infrastructure(scene, track, load_infrastructure(args.infrastructure or ROOT/spec.infrastructure_path, track))
    else:
        from tools.blender.environment import load_landmarks
        landmarks = load_landmarks(args.landmarks or ROOT/spec.landmarks_path, circuit_id=track.circuit_id)
        if track.circuit_id == "monza-2026":
            from tools.blender.monza_environment import build_monza_environment, load_layout
            from tools.blender.materials import create_monza_materials
            from tools.blender.infrastructure import load_infrastructure
            infrastructure = load_infrastructure(args.infrastructure or ROOT/spec.infrastructure_path, track)
            materials = create_monza_materials(scene,ROOT/'blender/textures/monza_2026')
            objects = build_monza_environment(scene,track,landmarks,load_layout(ROOT),infrastructure)
        else:
            from tools.blender.environment import build_environment, build_track_dressing, build_park_planting, build_park_details
            from tools.blender.materials import create_game_materials
            materials = create_game_materials(scene,ROOT/'blender/textures')
            objects = build_environment(scene, landmarks)
            objects.extend(build_track_dressing(scene, track))
            objects.extend(build_park_planting(scene, landmarks, track))
            objects.extend(build_park_details(scene, landmarks, track))
        for material in materials.values():
            for node in material.node_tree.nodes:
                if node.type=='TEX_IMAGE' and node.image:
                    node.image.pack()
                    node.image.filepath = bpy.path.relpath(node.image.filepath)
    save_owned_scene(scene, args.output)
    triangles = 0
    for obj in objects:
        if obj.type == "MESH":
            obj.data.calc_loop_triangles()
            triangles += len(obj.data.loop_triangles)
    print(json.dumps(dict(layer=args.update, objects=len(objects), triangles=triangles,
                         measured_length_m=track.main.length_m, output=str(args.output)), indent=2))


if __name__ == "__main__":
    main()
