import hashlib
import json
from pathlib import Path
import tempfile
import unittest
import bpy
from tests.support import require_module
from mathutils import Vector


ROOT=Path(__file__).resolve().parents[2]
SOURCE=ROOT/'assets/cars/mercedes-f1-w14-free/source/mercedesf1.glb'
FORBIDDEN=('mercedes','petronas','iwc','teamviewer','crowdstrike','ineos','amd',
           'amg','pirelli','lewis','akkodis','stynium','sndg')


class CarAssetTests(unittest.TestCase):
    def setUp(self):
        self.temp=tempfile.TemporaryDirectory()
        self.addCleanup(self.temp.cleanup)

    def test_prepared_glb_is_clean_grounded_and_has_wheel_rig(self):
        if not SOURCE.is_file():
            self.skipTest('raw downloaded W14 source is unavailable; clean delivered asset was not regenerated')
        before=hashlib.sha256(SOURCE.read_bytes()).hexdigest()
        module=require_module('tools.blender.prepare_car')
        glb=Path(self.temp.name)/'w14.glb'
        blend=Path(self.temp.name)/'w14.blend'
        report=module.prepare_car(SOURCE,glb,blend)
        self.assertTrue(glb.is_file() and blend.is_file())
        self.assertEqual(before,hashlib.sha256(SOURCE.read_bytes()).hexdigest(),'source download must remain untouched')
        self.assertEqual(report['forbidden_remaining'],[])
        self.assertGreater(report['removed_objects'],0)

        bpy.ops.wm.read_factory_settings(use_empty=True)
        bpy.ops.import_scene.gltf(filepath=str(glb))
        names={o.name for o in bpy.data.objects}
        for name in ('WheelFL','WheelFR','WheelRL','WheelRR','WheelFLSpin','WheelFRSpin','WheelRLSpin','WheelRRSpin','DriverEye'):
            self.assertIn(name,names)
        for collection in (bpy.data.objects,bpy.data.materials,bpy.data.images):
            for item in collection:
                self.assertFalse(any(word in item.name.lower() for word in FORBIDDEN),
                                 f'brand name survived in {collection}: {item.name}')
        points=[o.matrix_world@Vector(corner) for o in bpy.data.objects if o.type=='MESH' for corner in o.bound_box]
        low=Vector(tuple(min(p[i] for p in points) for i in range(3)))
        high=Vector(tuple(max(p[i] for p in points) for i in range(3)))
        self.assertAlmostEqual(high.y-low.y,4.6,delta=0.05)
        self.assertAlmostEqual(low.z,0.0,delta=0.01)
