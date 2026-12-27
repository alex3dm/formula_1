"""Original, saved raster PBR maps; no procedural shader dependency in GLB."""
from array import array
import math
from pathlib import Path
import random
import bpy
from tools.blender.scene_helpers import owned_material, scene_owner


PALETTE = {
    'RoadBase': ((.050,.055,.061),.91,0,'asphalt'),
    'RoadWhite': ((.76,.77,.73),.81,0,'paint'),
    'KerbRed': ((.48,.018,.012),.8,0,'paint'),
    'RunoffBlue': ((.025,.14,.31),.87,0,'paint'),
    'VergeGreen': ((.028,.20,.075),.88,0,'paint'),
    'BarrierConcrete': ((.43,.45,.43),.91,0,'concrete'),
    'RoofWhite': ((.70,.73,.72),.48,.28,'roof'),
    'FacadeBlue': ((.026,.20,.37),.47,.18,'cladding'),
    'FacadePaleBlue': ((.12,.37,.53),.48,.2,'cladding'),
    'FacadeSilver': ((.49,.55,.58),.46,.55,'cladding'),
    'FacadeGlass': ((.025,.073,.10),.24,.5,'glass'),
    'FenceSteel': ((.20,.23,.24),.48,.75,'metal'),
    'FenceMesh': ((.22,.25,.26),.5,.72,'fence'),
    'ParkPaving': ((.35,.33,.28),.94,0,'paving'),
    'ParkPavingLight': ((.54,.51,.44),.92,0,'paving'),
    'ParkGrass': ((.095,.14,.044),1,0,'grass'),
    'SeatBlue': ((.025,.12,.32),.75,0,'paint'),
    'TreeLeaf': ((.045,.10,.023),.96,0,'grass'),
    'TreeBark': ((.16,.10,.045),.98,0,'concrete'),
}


def audit_resource_sources(resources: dict, catalog: dict) -> list[str]:
    allowed = {s['id'] for s in catalog.get('sources', [])
               if s.get('review_status')=='approved' and s.get('license') not in (None,'','unknown')}
    return [name for name, ids in resources.items() if not ids or not set(ids)<=allowed]


def _image(path, color, pattern, *, normal=False, prefix='Sochi_'):
    if path.is_file():
        image = bpy.data.images.load(str(path.resolve()), check_existing=True)
        if normal:
            image.colorspace_settings.is_data = True
        return image
    size = 256 if pattern=='fence' else 512
    rng = random.Random(2021)
    heights = [rng.random() for _ in range(size*size)]
    pixels = array('f')
    for y in range(size):
        for x in range(size):
            grain = heights[y*size+x]-.5
            broad = math.sin(2*math.pi*x/size)*math.sin(4*math.pi*y/size)
            amount = .17*grain+.035*broad
            alpha = 1
            if normal:
                dx = heights[y*size+(x+1)%size]-heights[y*size+(x-1)%size]
                dy = heights[((y+1)%size)*size+x]-heights[((y-1)%size)*size+x]
                pixels.extend((.5+.11*dx,.5+.11*dy,1,1))
                continue
            if pattern=='fence':
                # One repeat is a 10 cm diamond, 2 mm wire; only alpha is cut.
                alpha = 1 if min((x+y)%size,(x-y)%size)<5 else 0
                amount = .10*grain
            elif pattern=='paving':
                if x%64<2 or y%32<2:
                    amount = -.22
            elif pattern in ('roof','cladding','metal'):
                amount = -.18 if x%64<2 else .035*grain
            elif pattern=='glass':
                amount = -.35 if x%128<3 or y%128<3 else .08*broad
            elif pattern=='grass':
                amount = .35*grain+.1*broad
            elif pattern=='paint':
                amount = .08*grain
            tint = (0, 0, 0)
            if pattern == 'monza_meadow':
                u, v = x / size, y / size
                patches = (math.sin(math.tau*(2*u+v)) + math.cos(math.tau*(u-3*v)) +
                           .7*math.sin(math.tau*(5*u+4*v))) / 2.7
                blades = math.sin(math.tau*(83*u-47*v)) * math.sin(math.tau*(39*u+71*v))
                amount = .24*patches + .31*grain + .07*blades
                tint = (.026*patches, -.013*patches, -.007*patches)
            elif pattern == 'monza_leaf':
                dapples = math.sin(math.tau*x*17/size)*math.sin(math.tau*y*23/size)
                amount = .26*grain + .14*dapples + .09*broad
            elif pattern == 'monza_bark':
                ridges = math.sin(math.tau*(x*37 + y*3)/size)
                grooves = math.sin(math.tau*(x*83 - y*5)/size)
                amount = .22*ridges + .12*grooves + .20*grain
            pixels.extend((*[max(0,min(1,c*(1+amount)+shift)) for c,shift in zip(color,tint)], alpha))
    image = bpy.data.images.new(prefix+path.stem, width=size, height=size, alpha=True, is_data=normal)
    image.pixels.foreach_set(pixels)
    formats = [i.identifier for i in image.bl_rna.properties['file_format'].enum_items]
    image.file_format = next(v for v in formats if v=='PNG')
    image.filepath_raw = str(path.resolve())
    image.save()
    image['source_ids'] = ['project-original-textures']
    return image


def _texture(mat, image, slot):
    node = next((n for n in mat.node_tree.nodes if n.type=='TEX_IMAGE' and n.get('sochi_slot')==slot), None)
    if node is None:
        node = mat.node_tree.nodes.new('ShaderNodeTexImage')
        node['sochi_slot'] = slot
    node.image = image
    return node


def create_game_materials(scene: bpy.types.Scene, texture_dir: Path) -> dict[str,bpy.types.Material]:
    texture_dir = Path(texture_dir)
    texture_dir.mkdir(parents=True, exist_ok=True)
    result = {}
    for name, (color, roughness, metallic, pattern) in PALETTE.items():
        mat = bpy.data.materials.get(name) or bpy.data.materials.new(name)
        if not mat.use_nodes:
            mat.use_nodes = True
        shader = next(n for n in mat.node_tree.nodes if n.type=='BSDF_PRINCIPLED')
        shader.inputs['Base Color'].default_value = (*color,1)
        shader.inputs['Roughness'].default_value = roughness
        shader.inputs['Metallic'].default_value = metallic
        image = _image(texture_dir/('sochi_'+name.lower()+'_color.png'), color, pattern)
        node = _texture(mat, image, 'color')
        mat.node_tree.links.new(node.outputs['Color'],shader.inputs['Base Color'])
        if pattern=='fence':
            quantize=next((n for n in mat.node_tree.nodes if n.type=='MATH' and n.get('sochi_slot')=='alpha_round'),None)
            if quantize is None:
                quantize=mat.node_tree.nodes.new('ShaderNodeMath')
                quantize['sochi_slot']='alpha_round'
            operations=[i.identifier for i in quantize.bl_rna.properties['operation'].enum_items]
            quantize.operation=next(v for v in operations if v=='ROUND')
            mat.node_tree.links.new(node.outputs['Alpha'],quantize.inputs[0])
            mat.node_tree.links.new(quantize.outputs[0],shader.inputs['Alpha'])
            modes=[i.identifier for i in mat.bl_rna.properties['surface_render_method'].enum_items]
            mat.surface_render_method=next(v for v in modes if v=='DITHERED')
            mat.alpha_threshold = .5
            mat.use_backface_culling = False
        if pattern in ('asphalt','concrete'):
            normal = _image(texture_dir/('sochi_'+pattern+'_normal.png'),color,pattern,normal=True)
            tex = _texture(mat,normal,'normal')
            mapping = next((n for n in mat.node_tree.nodes if n.type=='NORMAL_MAP'),None)
            if mapping is None:
                mapping = mat.node_tree.nodes.new('ShaderNodeNormalMap')
            mapping.inputs['Strength'].default_value = .3
            mat.node_tree.links.new(tex.outputs['Color'],mapping.inputs['Color'])
            mat.node_tree.links.new(mapping.outputs['Normal'],shader.inputs['Normal'])
        mat['source_ids'] = ['project-original-textures']
        result[name] = mat
    return result


# Finite original palette, separate from the Sochi cladding/planting choices.
MONZA_PALETTE = {
    'RoadBase': ((.065,.073,.08),.9,0,'asphalt'),
    'RoadWhite': ((.78,.79,.76),.86,0,'paint'),
    'KerbRed': ((.48,.025,.02),.86,0,'paint'),
    'RunoffAsphalt': ((.12,.125,.13),.96,0,'asphalt'),
    'RunoffGravel': ((.42,.35,.25),.96,0,'concrete'),
    'BarrierConcrete': ((.57,.58,.55),.92,0,'concrete'),
    'FenceSteel': ((.28,.32,.33),.45,.7,'metal'),
    'PitDoor': ((.22,.25,.24),.65,.35,'cladding'),
    'PitGlass': ((.035,.073,.085),.26,.5,'glass'),
    'PitFacade': ((.64,.65,.60),.85,0,'concrete'),
    'RoofMetal': ((.65,.67,.64),.48,.4,'roof'),
    'SeatRed': ((.47,.028,.023),.8,0,'paint'),
    'SeatPale': ((.67,.66,.57),.88,0,'paint'),
    'ParkGrass': ((.17,.255,.075),1,0,'monza_meadow'),
    'ForestLeaf': ((.071,.149,.036),.98,0,'monza_leaf'),
    'ForestLeafLight': ((.135,.221,.065),.98,0,'monza_leaf'),
    'ForestBark': ((.174,.132,.093),1,0,'monza_bark'),
    'OvalConcrete': ((.42,.43,.38),.98,0,'concrete'),
    'BoardBlack': ((.012,.017,.014),.92,0,'paint'),
}


def create_monza_materials(scene, texture_dir: Path) -> dict[str,bpy.types.Material]:
    if scene_owner(scene) != 'monza_2026':
        raise ValueError('Monza materials require a Monza-owned scene')
    texture_dir = Path(texture_dir)
    texture_dir.mkdir(parents=True, exist_ok=True)
    result = {}
    for name,(color,roughness,metallic,pattern) in MONZA_PALETTE.items():
        mat = owned_material(scene,name,color,roughness,metallic)
        shader = next(n for n in mat.node_tree.nodes if n.type=='BSDF_PRINCIPLED')
        image = _image(texture_dir/('monza_'+name.lower()+'_color.png'),color,pattern,prefix='Monza_')
        node = _texture(mat,image,'color')
        mat.node_tree.links.new(node.outputs['Color'],shader.inputs['Base Color'])
        normal_pattern = 'concrete' if pattern == 'monza_bark' else pattern
        if normal_pattern in ('asphalt','concrete'):
            image = _image(texture_dir/('monza_'+normal_pattern+'_normal.png'),color,normal_pattern,normal=True,prefix='Monza_')
            node = _texture(mat,image,'normal')
            mapping = next((n for n in mat.node_tree.nodes if n.type=='NORMAL_MAP'),None)
            if mapping is None:
                mapping = mat.node_tree.nodes.new('ShaderNodeNormalMap')
            mapping.inputs['Strength'].default_value = .22
            mat.node_tree.links.new(node.outputs['Color'],mapping.inputs['Color'])
            mat.node_tree.links.new(mapping.outputs['Normal'],shader.inputs['Normal'])
        result[name] = mat
    return result
