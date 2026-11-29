import unittest
import bpy
from tools.blender.scene_helpers import mesh_object


class SurfaceUVTests(unittest.TestCase):
    def test_vertical_wall_has_two_dimensional_uvs_not_a_stretched_line(self):
        scene=bpy.data.scenes.new('VerticalUVTest')
        scene['generator_owner']='sochi_2021'
        try:
            wall=mesh_object(scene,'Fixture','WallUV',[(0,0,0),(4,0,0),(4,0,2),(0,0,2)],[(0,1,2,3)],'fixture')
            points=[wall.data.uv_layers.active.data[i].uv.copy() for i in wall.data.polygons[0].loop_indices]
            area=abs(sum(a.x*b.y-b.x*a.y for a,b in zip(points,points[1:]+points[:1])))/2
            self.assertGreater(area,0.1,'vertical concrete/facades must not collapse UV height')
        finally:
            for obj in list(scene.objects):
                mesh=obj.data
                bpy.data.objects.remove(obj,do_unlink=True)
                bpy.data.meshes.remove(mesh)
            bpy.data.scenes.remove(scene)
