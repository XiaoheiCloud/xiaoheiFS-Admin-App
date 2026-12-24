"""Render the four console shortcuts with Blender 4 in background mode."""
import bpy, math
from pathlib import Path
from mathutils import Vector
from math import pi,cos,sin
dest=Path(__file__).resolve().parent.parent/'assets/console'
bpy.ops.wm.read_factory_settings(use_empty=True)
scene=bpy.context.scene
scene.render.engine='CYCLES'
scene.cycles.samples=32
scene.cycles.use_denoising=False
scene.render.resolution_x=scene.render.resolution_y=160
scene.render.resolution_percentage=100
scene.render.film_transparent=True
scene.render.image_settings.file_format='PNG'
scene.view_settings.view_transform='Standard'
world=bpy.data.worlds.new('studio')
world.color=(.68,.77,1)
scene.world=world
def material(name,color,metal=.25):
    m=bpy.data.materials.new(name);m.use_nodes=True
    b=m.node_tree.nodes['Principled BSDF']
    b.inputs['Base Color'].default_value=(*color,1)
    b.inputs['Metallic'].default_value=metal
    b.inputs['Roughness'].default_value=.24
    return m
blue=material('cobalt',(.006,.074,.83))
navy=material('deep',(.003,.027,.34))
sky=material('aqua',(.025,.59,1))
ice=material('ceramic',(.74,.85,1))
edge=material('silver',(.26,.56,1),.7)
def shape(m,b=.04):
    obj=bpy.context.object;obj.data.materials.append(m)
    if b:
        mod=obj.modifiers.new('round','BEVEL');mod.width=b;mod.segments=5
        obj.modifiers.new('weighted','WEIGHTED_NORMAL')
    return obj
def box(x,y,z,w,d,h,m,b=.04,a=0):
    bpy.ops.mesh.primitive_cube_add(location=(x,y,z),size=1)
    o=bpy.context.object;o.dimensions=(w,d,h)
    bpy.ops.object.transform_apply(location=False,rotation=False,scale=True)
    o.rotation_euler[1]=a
    return shape(m,b)
def disk(x,y,z,r,d,m):
    bpy.ops.mesh.primitive_cylinder_add(vertices=80,radius=r,depth=d,rotation=(pi/2,0,0),location=(x,y,z))
    return shape(m,min(d/3,.065))
def segment(x,z,X,Z,y,w,m):
    box((x+X)/2,y,(z+Z)/2,math.hypot(X-x,Z-z)+.06,.1,w,m,.042,-math.atan2(Z-z,X-x))
def aim(o):o.rotation_euler=(-o.location).to_track_quat('-Z','Y').to_euler()
bpy.ops.object.camera_add(location=(3,-9,3.1));cam=bpy.context.object;aim(cam);scene.camera=cam
cam.data.type='ORTHO';cam.data.ortho_scale=3.28
for loc,power in [((-3,-4,6),480),((3,2,4),590),((3,-4,0),115)]:
    bpy.ops.object.light_add(type='AREA',location=loc);o=bpy.context.object;o.data.energy=power;o.data.size=4;aim(o)
def render(name):
    scene.render.filepath=str(dest/(name+'.png'));bpy.ops.render.render(write_still=True)
    for ob in list(scene.objects):
        if ob.type=='MESH':bpy.data.objects.remove(ob,do_unlink=True)
def shield(scale,y,m):
    outline=[(0,1.39),(1.17,.94),(1.1,-.16),(.86,-.71),(0,-1.37),(-.86,-.71),(-1.1,-.16),(-1.17,.94)]
    mesh=bpy.data.meshes.new('badge')
    mesh.from_pydata([(x*scale,y+j,z*scale) for j in [0,.28] for x,z in outline],[],[tuple(range(7,-1,-1)),tuple(range(8,16))]+[(i,(i+1)%8,8+(i+1)%8,8+i) for i in range(8)])
    ob=bpy.data.objects.new('badge',mesh);scene.collection.objects.link(ob);bpy.context.view_layer.objects.active=ob;shape(m,.09)
shield(1,0,edge);shield(.91,-.15,blue)
segment(-.57,.11,-.18,-.29,-.33,.21,ice);segment(-.18,-.29,.61,.56,-.33,.21,ice)
render('identity')
for name in ['probe','clock']:
    disk(0,0,0,1.32,.6,blue);disk(0,-.31,0,1.16,.13,edge);disk(0,-.39,0,1.02,.11,navy if name=='probe' else ice)
    if name=='probe':
        for r in (.44,.8):
            bpy.ops.mesh.primitive_torus_add(location=(0,-.46,0),rotation=(pi/2,0,0),major_radius=r,minor_radius=.034)
            shape(sky,0)
        segment(-.86,0,.86,0,-.46,.05,blue);segment(0,-.86,0,.86,-.46,.05,blue)
        segment(0,0,.74,.89,-.55,.12,ice);disk(-.43,-.53,.36,.155,.1,sky);disk(.48,-.53,-.45,.13,.1,ice)
    else:
        for i in range(12):disk(.87*sin(i*pi/6),-.45,.87*cos(i*pi/6),.057,.035,blue)
        segment(0,0,0,.66,-.52,.15,navy);segment(0,0,.55,-.31,-.52,.16,blue)
    disk(0,-.59,0,.14,.12,sky)
    render(name)
box(0,0,0,2.13,.49,2.62,blue,.17)
box(.04,-.25,.04,1.89,.16,2.29,ice,.09)
box(-.85,-.35,0,.31,.34,2.56,navy,.09)
for z,w in [(.66,1.16),(.16,1.16),(-.34,.74)]:box(-.43+w/2,-.36,z,w,.1,.135,blue)
disk(.81,-.42,-.68,.56,.27,sky);segment(.52,-.63,.72,-.84,-.61,.105,ice);segment(.72,-.84,1.08,-.42,-.61,.105,ice)
render('logs')
