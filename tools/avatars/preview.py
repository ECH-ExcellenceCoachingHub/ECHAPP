"""Renders preview stills of the built characters (QA): blender -b --python tools/avatars/preview.py -- OUTDIR"""
import bpy, os, sys, math
from mathutils import Vector
out = sys.argv[sys.argv.index('--') + 1]
ROOT = os.path.abspath(os.path.join(os.path.dirname(__file__), '..', '..'))
LABS = os.path.join(ROOT, 'labs-unity', 'Assets', 'ECHLabs')

def setup(cam_loc, look):
    sc = bpy.context.scene
    for eng in ('BLENDER_EEVEE', 'BLENDER_EEVEE_NEXT'):
        try: sc.render.engine = eng; break
        except TypeError: pass
    sc.render.resolution_x, sc.render.resolution_y = 640, 800
    cam = bpy.data.objects.new('cam', bpy.data.cameras.new('cam')); sc.collection.objects.link(cam); sc.camera = cam
    cam.location = cam_loc
    d = Vector(look) - cam.location; cam.rotation_euler = d.to_track_quat('-Z', 'Y').to_euler()
    for loc, e in (((2, -3, 3), 4), ((-3, -2, 2), 2), ((0, 3, 3), 3)):
        l = bpy.data.objects.new('l', bpy.data.lights.new('l', 'SUN')); l.data.energy = e
        l.rotation_euler = (Vector((0, 0, 0)) - Vector(loc)).to_track_quat('-Z', 'Y').to_euler(); sc.collection.objects.link(l)
    w = bpy.data.worlds.new('w'); sc.world = w; w.use_nodes = True
    w.node_tree.nodes['Background'].inputs[0].default_value = (0.75, 0.78, 0.8, 1)

def shoot(name, action, frame):
    arm = next(o for o in bpy.data.objects if o.type == 'ARMATURE')
    arm.animation_data_create(); arm.animation_data.action = bpy.data.actions[action]
    bpy.context.scene.frame_set(frame)
    bpy.context.scene.render.filepath = os.path.join(out, name + '.png')
    bpy.ops.render.render(write_still=True)

bpy.ops.wm.read_factory_settings(use_empty=True)
bpy.ops.import_scene.gltf(filepath=os.path.join(LABS, 'Resources', 'Characters', 'Instructor.glb'))
setup((0.35, -2.4, 1.3), (0, 0, 1.0))
print([a.name for a in bpy.data.actions])
for clip, f in (('Idle_Neutral', 10), ('Idle_Neutral', 80), ('Talk', 20), ('Talk', 45), ('Walk', 6), ('Walk', 18), ('Wave', 25), ('Interact', 20)):
    shoot(f'instructor_{clip}_{f}', 'Instructor|' + clip, f)
cam = bpy.context.scene.camera
cam.location = (0.25, -0.85, 1.58)
cam.rotation_euler = (Vector((0, 0, 1.5)) - cam.location).to_track_quat('-Z', 'Y').to_euler()
shoot('instructor_face', 'Instructor|Idle_Neutral', 10)
bpy.ops.wm.read_factory_settings(use_empty=True)
bpy.ops.import_scene.gltf(filepath=os.path.join(LABS, 'Art', 'Characters', 'Patient.glb'))
setup((0.6, -3.4, 1.1), (0, 0, 0.9))
shoot('patient_supine', 'Patient|Supine', 0)
