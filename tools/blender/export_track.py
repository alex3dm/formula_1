"""Export only game collections, with a separately source-derived metric manifest."""
import argparse
from datetime import datetime,timezone
import json
from pathlib import Path
import shutil
import sys
import tempfile
import bpy

ROOT=Path(__file__).resolve().parents[2]
if str(ROOT) not in sys.path:
    sys.path.insert(0,str(ROOT))
from tools.blender.scene_helpers import OWNER
from tools.blender.environment import load_landmarks
from tools.blender.materials import audit_resource_sources
from tools.track.model import load_track
from tools.track.circuits import circuit_spec
from tools.fetch_sources import audit_sources
from tools.export_contract import build_manifest

GAME_COLLECTIONS={'TRACK_VISUAL','TRACK_COLLISION','KERBS_RUNOFF','BARRIERS_COLLISION',
                  'PIT_LANE','ENVIRONMENT_NEAR','ENVIRONMENT_FAR'}


def _guard_output(output, *, asset_name="sochi_2021.glb", owner=OWNER):
    if output.is_symlink():
        raise FileExistsError('Refusing symlink export directory')
    paths=[output/asset_name,output/'track_manifest.json']
    if any(p.is_symlink() for p in paths):
        raise FileExistsError('Refusing symlink export files')
    if any(p.exists() for p in paths):
        try:
            previous=json.loads(paths[1].read_text())
        except (OSError,ValueError) as exc:
            raise FileExistsError('Existing export is not owned by this generator') from exc
        if previous.get('generator_owner')!=owner:
            raise FileExistsError('Existing export is not owned by this generator')
        backup=output/'.backups'/datetime.now(timezone.utc).strftime('%Y%m%dT%H%M%S%fZ')
        backup.mkdir(parents=True)
        for path in paths:
            if path.exists():
                shutil.copy2(path,backup/path.name)
    output.mkdir(parents=True,exist_ok=True)


def _format_identifier(scene):
    # The RNA enum is callback-based and under-reports its items in Blender 5.2.
    import io_scene_gltf2
    for base in io_scene_gltf2.ExportGLTF2.__mro__:
        prop=getattr(base,'__annotations__',{}).get('export_format')
        if prop is not None:
            values=prop.keywords['items']
            values=values(scene,bpy.context) if callable(values) else values
            return next(v[0] for v in values if v[0].casefold()=='glb')
    raise RuntimeError('No binary glTF format advertised by the installed exporter')


def export_track(scene,track,landmarks,sources,output_dir: Path) -> dict:
    spec = circuit_spec(track.circuit_id)
    if scene.get('generator_owner')!=spec.owner or abs(scene.unit_settings.scale_length-1)>1e-8:
        raise ValueError('Export requires an owned scene at natural metre scale')
    problems=audit_sources(sources,ROOT,circuit_id=track.circuit_id)
    if problems:
        raise ValueError('; '.join(problems))
    objects=set()
    for group in scene.collection.children_recursive:
        if group.get('logical_name',group.name) in GAME_COLLECTIONS and group.get('generator_owner') == spec.owner:
            objects.update(o for o in group.all_objects if o.type in ('MESH','EMPTY')
                           and o.get('generator_owner') in (None,spec.owner))
    if not any(o.type=='MESH' for o in objects):
        raise ValueError('No game geometry to export')
    resources={item.id:item.source_ids for item in landmarks}
    materials={m for o in objects if o.type=='MESH' for m in o.data.materials}
    for mat in materials:
        resources[mat.name]=list(mat.get('source_ids',[]))
        if mat.use_nodes:
            for node in mat.node_tree.nodes:
                if node.type=='TEX_IMAGE':
                    image=node.image
                    if image is None or (not image.packed_file and not Path(bpy.path.abspath(image.filepath)).is_file()):
                        raise ValueError(f'Missing image for {mat.name}')
    blocked=audit_resource_sources(resources,sources)
    if blocked:
        raise ValueError('Unreviewed external resources: '+', '.join(blocked))
    output=Path(output_dir).absolute()
    _guard_output(output,asset_name=spec.asset_name,owner=spec.owner)
    manifest=build_manifest(track,landmarks,sources)
    window=bpy.context.window
    previous_scene,previous_layer=window.scene,window.view_layer
    layer=scene.view_layers[0]
    window.scene=scene
    window.view_layer=layer
    layer.update()
    states={o:(o.select_get(view_layer=layer),o.hide_get(view_layer=layer)) for o in scene.objects}
    active=layer.objects.active
    temporary_modifiers=[]
    try:
        for obj in scene.objects:
            obj.select_set(False,view_layer=layer)
        for obj in objects:
            obj.hide_set(False,view_layer=layer)
            obj.select_set(True,view_layer=layer)
            if obj.type=='MESH' and any(len(p.vertices)>4 for p in obj.data.polygons):
                kinds=bpy.ops.object.modifier_add.get_rna_type().properties['type'].enum_items
                kind=next(i.identifier for i in kinds if i.identifier=='TRIANGULATE')
                modifier=obj.modifiers.new('SochiExportTriangulate',type=kind)
                modifier.min_vertices=5
                if hasattr(modifier,'keep_custom_normals'):
                    modifier.keep_custom_normals=True
                temporary_modifiers.append((obj,modifier))
        with tempfile.TemporaryDirectory(prefix='.sochi-export-',dir=output) as directory:
            staging=Path(directory)
            status=bpy.ops.export_scene.gltf(filepath=str(staging/spec.asset_name),
                export_format=_format_identifier(scene),use_selection=True,use_active_scene=True,
                use_visible=False,use_renderable=False,export_yup=True,export_extras=True,
                export_cameras=False,export_lights=False,export_animations=False,export_tangents=True,export_apply=True)
            if 'FINISHED' not in status or not (staging/spec.asset_name).is_file():
                raise RuntimeError('GLB export did not finish')
            (staging/'track_manifest.json').write_text(json.dumps(manifest,ensure_ascii=False,indent=2))
            for name in (spec.asset_name,'track_manifest.json'):
                (staging/name).replace(output/name)
    finally:
        for obj,modifier in temporary_modifiers:
            obj.modifiers.remove(modifier)
        for obj,(selected,hidden) in states.items():
            obj.hide_set(False,view_layer=layer)
            obj.select_set(selected,view_layer=layer)
            obj.hide_set(hidden,view_layer=layer)
        layer.objects.active=active
        window.scene=previous_scene
        window.view_layer=previous_layer
    return manifest


def main():
    parser=argparse.ArgumentParser(description=__doc__)
    parser.add_argument('--track',type=Path,required=True)
    parser.add_argument('--landmarks',type=Path,required=True)
    parser.add_argument('--sources',type=Path,required=True)
    parser.add_argument('--output-dir',type=Path,required=True)
    args=parser.parse_args(sys.argv[sys.argv.index('--')+1:])
    track = load_track(args.track)
    spec = circuit_spec(track.circuit_id)
    manifest=export_track(bpy.data.scenes[spec.scene_name],track,load_landmarks(args.landmarks,circuit_id=track.circuit_id),
                          json.loads(args.sources.read_text()),args.output_dir)
    print(json.dumps(dict(exported=str(args.output_dir/spec.asset_name),route_samples=len(manifest['route_samples']),
                          landmarks=len(manifest['landmarks']),measured_length_m=manifest['measured_length_m']),indent=2))


if __name__=='__main__':
    main()
