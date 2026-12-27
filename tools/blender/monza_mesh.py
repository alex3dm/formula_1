"""Material-indexed mesh accumulation for the original Monza geometry."""

from tools.blender.infrastructure import _wall_box
from tools.blender.materials import MONZA_PALETTE
from tools.blender.scene_helpers import mesh_object, owned_material


ESTIMATES = ["monza-environment-estimates-2026"]


class Batch:
    def __init__(self):
        self.vertices, self.faces, self.materials = [], [], []
        self.indices = []

    def _index(self, material):
        if material not in self.materials:
            self.materials.append(material)
        return self.materials.index(material)

    def add(self, material, vertices, faces):
        index = self._index(material)
        base = len(self.vertices)
        self.vertices.extend(tuple(p) for p in vertices)
        self.faces.extend(tuple(base+i for i in f) for f in faces)
        self.indices.extend([index]*len(faces))

    def append(self, prototype, positions):
        remap = [self._index(material) for material in prototype.materials]
        base = len(self.vertices)
        self.vertices.extend(positions)
        self.faces.extend(tuple(base+i for i in face) for face in prototype.faces)
        self.indices.extend(remap[index] for index in prototype.indices)

    def quad(self, material, a,b,c,d):
        face = (0,1,2,3)
        if material in ('RoadWhite','ParkGrass','SeatRed','SeatPale','RoofMetal') and (b-a).cross(c-a).z<0:
            face = tuple(reversed(face))
        self.add(material,[a,b,c,d],[face])

    def bar(self, material, a,b,width,height):
        if (b-a).length > 1e-7:
            self.add(material,*_wall_box(a,b,width,height))

    def finish(self, scene, name, group='ENVIRONMENT_NEAR', landmark=None, sources=None):
        if not self.faces:
            return None
        obj = mesh_object(scene,group,name,self.vertices,self.faces,'environment')
        for logical in self.materials:
            color,roughness,metallic,_ = MONZA_PALETTE[logical]
            obj.data.materials.append(owned_material(scene,logical,color,roughness,metallic))
        for face,index in zip(obj.data.polygons,self.indices):
            face.material_index = index
        obj['source_ids'] = sources or ESTIMATES
        obj['placement_confidence'] = 'estimated'
        if landmark:
            obj['landmark_id'] = landmark
        return obj
