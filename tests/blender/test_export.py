import json
from pathlib import Path
import struct
import tempfile
import unittest
import bpy
from tests.support import require_module,synthetic_track
from tools.track.model import load_track
from tools.blender.scene_helpers import mesh_object,collection


def glb_document(path):
    raw=Path(path).read_bytes()
    magic,version,length=struct.unpack_from('<4sII',raw)
    if magic!=b'glTF' or version!=2 or length!=len(raw):
        raise AssertionError('Invalid GLB')
    size,kind=struct.unpack_from('<II',raw,12)
    if kind!=0x4e4f534a:
        raise AssertionError('Missing JSON chunk')
    return json.loads(raw[20:20+size])


class ExportTests(unittest.TestCase):
    def setUp(self):
        self.exporter=require_module('tools.blender.export_track')
        self.temp=tempfile.TemporaryDirectory()
        self.addCleanup(self.temp.cleanup)
        self.root=Path(self.temp.name)
        self.scene=bpy.data.scenes.new('ExportTest')
        self.scene['generator_owner']='sochi_2021'
        def cleanup():
            for o in list(self.scene.objects):
                bpy.data.objects.remove(o,do_unlink=True)
            bpy.data.scenes.remove(self.scene)
        self.addCleanup(cleanup)
        data=self.root/'track.json'
        data.write_text(json.dumps(synthetic_track()))
        self.track=load_track(data)
        self.catalog={'schema_version':1,'sources':[{'id':'fixture','usage':'texture','license':'synthetic fixture','review_status':'approved'}]}
        self.road=mesh_object(self.scene,'TRACK_VISUAL','FixtureRoad',[(0,0,0),(1,0,0),(1,1,0),(0,1,0)],[(0,1,2,3)],'road')
        self.collider=mesh_object(self.scene,'TRACK_COLLISION','FixtureRoad-colonly',[(0,0,0),(1,0,0),(1,1,0),(0,1,0)],[(0,1,2,3)],'road')
        self.collider.hide_render=True

    def export(self):
        return self.exporter.export_track(self.scene,self.track,[],self.catalog,self.root/'out')

    def test_actual_glb_basis_and_metre_are_correct(self):
        for name,position in (('East',(1,0,0)),('North',(0,1,0)),('Up',(0,0,1))):
            obj=bpy.data.objects.new(name,None)
            collection(self.scene,'TRACK_VISUAL').objects.link(obj)
            obj.location=position
        self.export()
        data=glb_document(self.root/'out/sochi_2021.glb')
        by_name={n['name']:n for n in data['nodes']}
        for name,expected in (('East',[1,0,0]),('North',[0,0,-1]),('Up',[0,1,0])):
            self.assertEqual(by_name[name]['translation'],expected)
        mesh=data['meshes'][by_name['FixtureRoad']['mesh']]
        accessor=data['accessors'][mesh['primitives'][0]['attributes']['POSITION']]
        self.assertAlmostEqual(accessor['max'][0]-accessor['min'][0],1,places=5)

    def test_reference_cameras_lights_not_exported_and_hidden_collision_is(self):
        mesh_object(self.scene,'REFERENCE','PrivateReference',[(0,0,0),(1,0,0),(0,1,0)],[(0,1,2)],'reference')
        types=[i.identifier for i in bpy.types.Light.bl_rna.properties['type'].enum_items]
        for name,data in (('PrivateCamera',bpy.data.cameras.new('PrivateCamera')),('PrivateLight',bpy.data.lights.new('PrivateLight',next(v for v in types if v=='SUN')))):
            obj=bpy.data.objects.new(name,data)
            collection(self.scene,'TRACK_VISUAL').objects.link(obj)
        self.scene.view_layers[0].update()
        self.collider.hide_set(True,view_layer=self.scene.view_layers[0])
        self.export()
        data=glb_document(self.root/'out/sochi_2021.glb')
        names={n['name'] for n in data['nodes']}
        self.assertTrue({'PrivateReference','PrivateCamera','PrivateLight'}.isdisjoint(names))
        self.assertIn('FixtureRoad-colonly',names)
        self.assertTrue(self.collider.hide_render)
        self.assertTrue(self.collider.hide_get(view_layer=self.scene.view_layers[0]))

    def test_export_embeds_saved_material_image(self):
        mat=bpy.data.materials.new('FixtureMaterial')
        mat['source_ids']=['fixture']
        mat.use_nodes=True
        shader=next(n for n in mat.node_tree.nodes if n.type=='BSDF_PRINCIPLED')
        image=bpy.data.images.new('FixtureImage',width=4,height=4)
        formats=[i.identifier for i in image.bl_rna.properties['file_format'].enum_items]
        image.file_format=next(v for v in formats if v=='PNG')
        image.filepath_raw=str(self.root/'fixture.png')
        image.save()
        tex=mat.node_tree.nodes.new('ShaderNodeTexImage')
        tex.image=image
        mat.node_tree.links.new(tex.outputs['Color'],shader.inputs['Base Color'])
        self.road.data.materials.append(mat)
        self.export()
        data=glb_document(self.root/'out/sochi_2021.glb')
        self.assertGreater(len(data.get('materials',[])),0)
        self.assertGreater(len(data.get('images',[])),0)
        self.assertTrue(all('bufferView' in image and 'uri' not in image for image in data['images']))

    def test_export_does_not_overwrite_a_foreign_glb(self):
        output=self.root/'out'
        output.mkdir()
        path=output/'sochi_2021.glb'
        path.write_bytes(b'foreign-user-asset')
        with self.assertRaises(FileExistsError):
            self.export()
        self.assertEqual(path.read_bytes(),b'foreign-user-asset')

    def test_normal_mapped_ngon_exports_tangents_without_changing_source_mesh(self):
        obj=mesh_object(self.scene,'ENVIRONMENT_NEAR','NgonNormalMap',
            [(0,0,0),(2,0,0),(2,1,0),(1,2,0),(0,1,0)],[(0,1,2,3,4)],'environment')
        mat=bpy.data.materials.new('NormalMapFixture')
        mat.use_nodes=True
        mat['source_ids']=['fixture']
        shader=next(n for n in mat.node_tree.nodes if n.type=='BSDF_PRINCIPLED')
        image=bpy.data.images.new('FixtureNormal',width=4,height=4,is_data=True)
        image.pixels.foreach_set([.5,.5,1,1]*16)
        formats=[i.identifier for i in image.bl_rna.properties['file_format'].enum_items]
        image.file_format=next(v for v in formats if v=='PNG')
        image.filepath_raw=str(self.root/'normal.png')
        image.save()
        tex=mat.node_tree.nodes.new('ShaderNodeTexImage')
        tex.image=image
        normal=mat.node_tree.nodes.new('ShaderNodeNormalMap')
        mat.node_tree.links.new(tex.outputs['Color'],normal.inputs['Color'])
        mat.node_tree.links.new(normal.outputs['Normal'],shader.inputs['Normal'])
        obj.data.materials.append(mat)
        self.export()
        data=glb_document(self.root/'out/sochi_2021.glb')
        node=next(n for n in data['nodes'] if n['name']=='NgonNormalMap')
        primitive=data['meshes'][node['mesh']]['primitives'][0]
        self.assertIn('TANGENT',primitive['attributes'])
        self.assertEqual(len(obj.data.polygons),1)
        self.assertEqual(len(obj.data.polygons[0].vertices),5)
        self.assertEqual(len(obj.modifiers),0)

    def test_fence_alpha_exports_binary_mask_not_sorted_blending(self):
        materials=require_module('tools.blender.materials')
        mats=materials.create_game_materials(self.scene,self.root/'textures')
        self.catalog['sources'].append({'id':'project-original-textures','usage':'texture',
                                        'license':'project-original','review_status':'approved'})
        self.road.data.materials.append(mats['FenceMesh'])
        self.export()
        data=glb_document(self.root/'out/sochi_2021.glb')
        fence=next(m for m in data['materials'] if m['name']=='FenceMesh')
        self.assertEqual(fence['alphaMode'],'MASK')
        self.assertEqual(fence.get('alphaCutoff',.5),.5)
