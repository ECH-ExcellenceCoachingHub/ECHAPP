"""
Builds the lab characters from the MakeHuman/MPFB avatars, headless in Blender:

    D:\\tools\\blender-5.3\\blender.exe -b --factory-startup --python tools/avatars/build_avatars.py

  Resources/Characters/Instructor.glb
                  Ineza in a knee-length white lab coat (modelled from her own body,
                  so it bends with her), safety glasses, name badge and a full afro
                  (shell-fur, made here), with the demonstrator's animations
                  (Idle_Neutral, Walk, Wave, Interact) retargeted from the old
                  Quaternius character (Art/Characters/Source/Demonstrator.glb)
                  onto her Mixamo skeleton. Loaded at runtime by Demonstrator.
  Art/Characters/Patient.glb
                  Mugisha in pale-blue hospital pyjamas and socks with a "Supine"
                  pose (arms along the body). The editor puts him on the bed of
                  the patient_manikin prefab (PatientAvatar).

Both are made phone-friendly: clothes decimated, textures resized (body 2K,
rest 1K or less), only the facial blendshapes the labs drive are kept, and
blendshape normals are not exported.
"""
import bpy, bmesh, os, sys, math
import numpy as np
from mathutils import Matrix, Quaternion, Vector

ROOT = os.path.abspath(os.path.join(os.path.dirname(__file__), '..', '..'))
SRC = os.path.join(ROOT, 'frontend', 'assets', 'avatar')
LABS = os.path.join(ROOT, 'labs-unity', 'Assets', 'ECHLabs')
INSTRUCTOR_OUT = os.path.join(LABS, 'Resources', 'Characters', 'Instructor.glb')
PATIENT_OUT = os.path.join(LABS, 'Art', 'Characters', 'Patient.glb')
ANIM_SRC = os.path.join(LABS, 'Art', 'Characters', 'Source', 'Demonstrator.glb')
TMP = os.path.join(ROOT, 'tools', 'avatars', '.tmp')
os.makedirs(TMP, exist_ok=True)

# Blendshapes the runtime uses (blink, lip-sync, expressions of pain/drowsiness).
KEEP_KEYS = {
    'eyeBlinkLeft', 'eyeBlinkRight', 'eyeSquintLeft', 'eyeSquintRight', 'eyeWideLeft', 'eyeWideRight',
    'eyeLookDownLeft', 'eyeLookDownRight', 'jawOpen', 'mouthClose', 'mouthFunnel', 'mouthPucker',
    'mouthSmileLeft', 'mouthSmileRight', 'mouthFrownLeft', 'mouthFrownRight', 'mouthStretchLeft',
    'mouthStretchRight', 'browInnerUp', 'browDownLeft', 'browDownRight',
}

# Old demonstrator (Quaternius) bone -> Mixamo bone, for retargeting.
BONE_MAP = {
    'Hips': 'Hips', 'Abdomen': 'Spine', 'Torso': 'Spine1', 'Chest': 'Spine2', 'Neck': 'Neck', 'Head': 'Head',
    'UpperLeg.L': 'LeftUpLeg', 'LowerLeg.L': 'LeftLeg', 'Foot.L': 'LeftFoot',
    'UpperLeg.R': 'RightUpLeg', 'LowerLeg.R': 'RightLeg', 'Foot.R': 'RightFoot',
}
for side, s in (('L', 'Left'), ('R', 'Right')):
    BONE_MAP.update({f'Shoulder.{side}': f'{s}Shoulder', f'UpperArm.{side}': f'{s}Arm',
                     f'LowerArm.{side}': f'{s}ForeArm', f'Wrist.{side}': f'{s}Hand'})
    for f in ('Thumb', 'Index', 'Middle', 'Ring', 'Pinky'):
        for i in (1, 2, 3):
            BONE_MAP[f'{f}{i}.{side}'] = f'{s}Hand{f}{i}'

CLIPS = ['Idle_Neutral', 'Walk', 'Wave', 'Interact']

# Real motion capture (CMU, see tools/avatars/mocap/CREDITS.txt) replaces the hand-keyed idle and walk
# and adds a talking/gesturing clip: (file, clip name, start s, max length s, loop)
MOCAP_DIR = os.path.join(os.path.dirname(os.path.abspath(__file__)), 'mocap')
MOCAP = [('137_28.bvh', 'Idle_Neutral', 4.0, 9.0, True),
         ('138_11.bvh', 'Talk', 0.2, 3.6, True),
         ('02_01.bvh', 'Walk', 0.6, 1.6, True)]
CMU_MAP = {'Hips': 'Hips', 'LowerBack': 'Spine', 'Spine': 'Spine1', 'Spine1': 'Spine2', 'Neck': 'Neck', 'Head': 'Head'}
for s_ in ('Left', 'Right'):
    CMU_MAP.update({f'{s_}Shoulder': f'{s_}Shoulder', f'{s_}Arm': f'{s_}Arm', f'{s_}ForeArm': f'{s_}ForeArm', f'{s_}Hand': f'{s_}Hand',
                    f'{s_}UpLeg': f'{s_}UpLeg', f'{s_}Leg': f'{s_}Leg', f'{s_}Foot': f'{s_}Foot', f'{s_}ToeBase': f'{s_}ToeBase'})
AIMED = {'LeftArm', 'RightArm', 'LeftForeArm', 'RightForeArm', 'LeftUpLeg', 'RightUpLeg', 'LeftLeg', 'RightLeg'}
CORE = {'Hips', 'Spine', 'Spine1', 'Spine2', 'Neck', 'Head', 'LeftShoulder', 'RightShoulder'}


def log(*a):
    print('[avatars]', *a); sys.stdout.flush()


def reset():
    bpy.ops.wm.read_factory_settings(use_empty=True)


def import_gltf(path):
    before = set(bpy.data.objects)
    bpy.ops.import_scene.gltf(filepath=path)
    new = [o for o in bpy.data.objects if o not in before]
    for o in list(new):  # bone display shapes the importer adds
        if o.type == 'MESH' and o.name.startswith('Icosphere'):
            bpy.data.objects.remove(o, do_unlink=True); new.remove(o)
    return new


def armature_of(objs):
    return next(o for o in objs if o.type == 'ARMATURE')


def strip_mixamo_prefix(arm):
    for b in arm.data.bones:
        if b.name.startswith('mixamorig:'):
            b.name = b.name[len('mixamorig:'):]


# ─── meshes ────────────────────────────────────────────────────────────────

def trim_shape_keys(ob):
    sk = ob.data.shape_keys
    if not sk:
        return
    blocks = list(sk.key_blocks)
    keep = [k for k in blocks[1:] if k.name in KEEP_KEYS]
    if not keep:
        ob.shape_key_clear(); return
    for k in blocks[1:]:
        if k.name not in KEEP_KEYS:
            ob.shape_key_remove(k)


def decimate(ob, target_tris):
    tris = sum(len(p.vertices) - 2 for p in ob.data.polygons)
    if tris <= target_tris or ob.data.shape_keys:
        return tris
    m = ob.modifiers.new('dec', 'DECIMATE')
    m.ratio = target_tris / tris
    m.use_collapse_triangulate = True
    bpy.context.view_layer.objects.active = ob
    # Keep the armature modifier after the decimation.
    bpy.ops.object.modifier_move_to_index(modifier='dec', index=0)
    bpy.ops.object.modifier_apply(modifier='dec')
    return sum(len(p.vertices) - 2 for p in ob.data.polygons)


# ─── textures ──────────────────────────────────────────────────────────────

def pixels(img):
    a = np.empty(img.size[0] * img.size[1] * 4, dtype=np.float32)
    img.pixels.foreach_get(a)
    return a.reshape(img.size[1], img.size[0], 4)


def set_pixels(img, arr):
    img.pixels.foreach_set(arr.astype(np.float32).ravel())


def recolour_ineza_top(img):
    """Teal top -> white lab top; the dark trousers stay."""
    p = pixels(img)
    rgb = p[..., :3]
    teal = (rgb[..., 1] > rgb[..., 0] + 0.08) & (rgb[..., 2] > rgb[..., 0] + 0.04)
    lum = rgb @ np.array([0.2126, 0.7152, 0.0722], dtype=np.float32)
    ref = np.median(lum[teal]) if teal.any() else 0.3
    shade = np.clip(lum / max(ref, 1e-3), 0.55, 1.08)[..., None]
    white = np.array([0.93, 0.94, 0.95], dtype=np.float32) * shade
    # Soft edge so the seams don't show a teal fringe.
    m = teal.astype(np.float32)
    k = 5
    pad = np.pad(m, k, mode='edge')
    soft = np.zeros_like(m)
    for dy in range(-k, k + 1, 2):
        for dx in range(-k, k + 1, 2):
            soft = np.maximum(soft, pad[k + dy:k + dy + m.shape[0], k + dx:k + dx + m.shape[1]])
    soft = (soft * 0.35 + m * 0.65)[..., None]
    p[..., :3] = rgb * (1 - soft) + white * soft
    set_pixels(img, p)


def recolour_pyjamas(img):
    """Shirt and jeans -> plain pale-blue hospital pyjamas (keeps the fabric shading, drops the denim wash)."""
    p = pixels(img)
    rgb = p[..., :3]
    lum = rgb @ np.array([0.2126, 0.7152, 0.0722], dtype=np.float32)
    cloth = lum > 0.04  # the black background is unused texture space
    # Flatten large-scale fading (stone-wash) while keeping weave detail.
    h, w = lum.shape
    small = lum.reshape(h // 32, 32, w // 32, 32).mean(axis=(1, 3))
    big = np.repeat(np.repeat(small, 32, 0), 32, 1)
    detail = np.clip(lum / np.maximum(big, 1e-3), 0.75, 1.2)
    base = np.array([0.62, 0.76, 0.86], dtype=np.float32)
    out = base * detail[..., None]
    p[..., :3] = np.where(cloth[..., None], out, rgb)
    set_pixels(img, p)


def recolour_socks(img):
    """Patient's shoes -> plain off-white hospital socks."""
    p = pixels(img)
    lum = p[..., :3] @ np.array([0.2126, 0.7152, 0.0722], dtype=np.float32)
    shade = np.clip(lum / max(float(np.median(lum)), 1e-3), 0.7, 1.1)[..., None]
    p[..., :3] = np.array([0.88, 0.89, 0.9], dtype=np.float32) * shade
    set_pixels(img, p)


def size_for(name):
    n = name.lower()
    if 'albedo' in n: return 2048
    if 'normal' in n and ('ineza' in n or 'mugisha' in n) and 'suit' not in n: return 1024
    if 'scalp' in n: return 1024  # hair density needs the detail
    if 'eyes' in n or 'teeth' in n or 'shoes' in n: return 512
    if 'eyebrow' in n or 'eyelash' in n or 'tongue' in n: return 256
    return 1024


def process_images(prefix, recolour=()):
    for img in list(bpy.data.images):
        if img.source != 'FILE':
            continue
        _ = img.pixels[0]  # images load lazily: their size is 0 until the pixels are read
        if img.size[0] == 0:
            continue
        target = size_for(img.name)
        for key, fn in recolour:
            if key in img.name.lower() and 'normal' not in img.name.lower():
                fn(img)
        if img.size[0] > target:
            img.scale(target, target)
        alpha = img.name.lower().endswith('.png') or 'scalp' in img.name.lower() or 'brow' in img.name.lower() or 'lash' in img.name.lower() or 'eyes' in img.name.lower()
        ext = 'png' if alpha else 'jpg'
        path = os.path.join(TMP, f'{prefix}_{os.path.splitext(img.name)[0]}.{ext}')
        img.filepath_raw = path
        img.file_format = 'PNG' if alpha else 'JPEG'
        img.save()
        # The importer packed the original bytes into the image, and the exporter would reuse
        # them: point every material at the smaller file just written instead.
        new = bpy.data.images.load(path)
        new.colorspace_settings.name = img.colorspace_settings.name
        img.user_remap(new)
        bpy.data.images.remove(img)


# ─── retargeting ───────────────────────────────────────────────────────────

def rot_of(m):
    return m.to_3x3().normalized().to_quaternion()


def rest_world(arm, bone):
    return arm.matrix_world @ arm.data.bones[bone].matrix_local


def bone_dir(arm, bone):
    b = arm.data.bones[bone]
    h = arm.matrix_world @ b.head_local; t = arm.matrix_world @ b.tail_local
    return (t - h).normalized()


def roots(arm):
    return [b for b in arm.data.bones if b.parent is None]


def walk(bone):
    yield bone
    for c in bone.children:
        yield from walk(c)


def solve_pose(arm, world_rot, hips_offset=None):
    """World rotations per bone (others follow their parent) -> pose basis quaternions (+ hips location)."""
    inv_w = arm.matrix_world.inverted()
    inv_w_rot = rot_of(arm.matrix_world).inverted()
    P = {}
    basis = {}
    for r in roots(arm):
        for b in walk(r):
            rest_rel = (b.parent.matrix_local.inverted() @ b.matrix_local) if b.parent else b.matrix_local
            frame = (P[b.parent.name] @ rest_rel) if b.parent else rest_rel.copy()
            if b.name in world_rot:
                loc = frame.translation.copy()
                if b.parent is None and hips_offset is not None:
                    loc = loc + inv_w.to_3x3() @ hips_offset
                want = Matrix.LocRotScale(loc, inv_w_rot @ world_rot[b.name], Vector((1, 1, 1)))
                B = frame.inverted() @ want
            else:
                B = Matrix.Identity(4)
            P[b.name] = frame @ B
            basis[b.name] = B
    return basis


def key_pose(arm, basis, frame, prev):
    for name, B in basis.items():
        pb = arm.pose.bones[name]
        pb.rotation_mode = 'QUATERNION'
        q = B.to_quaternion()
        if name in prev and prev[name].dot(q) < 0:
            q.negate()
        prev[name] = q
        pb.rotation_quaternion = q
        pb.keyframe_insert('rotation_quaternion', frame=frame)
        if arm.data.bones[name].parent is None:
            pb.location = B.translation
            pb.keyframe_insert('location', frame=frame)


def relax_arms(arm, world, Rt0, keep=0.55):
    """The source character holds hanging arms out from the body (a stylised stance). A real person's
    relaxed arms hang close to the thighs: pull a hanging upper arm in (and its forearm, hand and fingers
    with it, rigidly about the shoulder). Raised arms (waving, pointing) are left alone."""
    for side in ('Left', 'Right'):
        upper = f'{side}Arm'
        if upper not in world:
            continue
        rest_dir_local = Rt0[upper].inverted() @ bone_dir(arm, upper)
        d = world[upper] @ rest_dir_local
        if d.z > -0.55:
            continue
        hang = min(1.0, (-d.z - 0.55) / 0.25)
        want = Vector((d.x * (1 - (1 - keep) * hang), d.y, d.z)).normalized()
        q = d.rotation_difference(want)
        for b in walk(arm.data.bones[upper]):
            if b.name in world:
                world[b.name] = q @ world[b.name]


def retarget(src, dst, clips, prefix, bone_map=BONE_MAP, frames=None, in_place=False, name=None, relax=True):
    """frames: optional (first, last, step) of the source to sample; in_place drops horizontal root motion."""
    pairs = [(s, d) for s, d in bone_map.items() if s in src.data.bones and d in dst.data.bones]
    Rs0 = {s: rot_of(rest_world(src, s)) for s, _ in pairs}
    Rt0 = {d: rot_of(rest_world(dst, d)) for _, d in pairs}
    # Rest-pose correction. Only the long limb bones are re-aimed from her relaxed rest pose to the
    # source's T-pose (that is what the source motion is relative to). Hands, fingers and feet take
    # their limb's correction, so her natural relaxed hand curl and foot angle are kept. Spine, neck,
    # head and collarbones copy the motion only: the two skeletons define those bones differently
    # (the source's collarbones point up, hers down), and re-aiming them shrugs her shoulders.
    own = {d: bone_dir(dst, d).rotation_difference(bone_dir(src, s)) for s, d in pairs if d in AIMED}
    A = {}
    for _, d in pairs:
        b = dst.data.bones[d]
        while b is not None and b.name not in own:
            b = b.parent
            if b is not None and b.name in CORE:
                b = None
        A[d] = own[b.name] if b is not None else Quaternion()
    src_hips0 = (src.matrix_world @ src.data.bones['Hips'].head_local)
    dst_hips0 = (dst.matrix_world @ dst.data.bones['Hips'].head_local)
    scale = dst_hips0.z / max(src_hips0.z, 1e-3)
    src.animation_data_create(); dst.animation_data_create()
    made = []
    for clip in clips:
        act = clip if isinstance(clip, bpy.types.Action) else next((a for a in bpy.data.actions if a.name.endswith('|' + clip)), None)
        if not act:
            log('missing clip', clip); continue
        src.animation_data.action = act
        new = bpy.data.actions.new(f'{prefix}|{name or clip}')
        new.use_fake_user = True
        dst.animation_data.action = new
        f0, f1 = (int(round(x)) for x in act.frame_range)
        step = 1
        if frames:
            f0, f1, step = frames
            # BVH files keep the hips at the origin in their rest pose: measure from the first frame instead,
            # and scale by leg length (hips above the toes).
            bpy.context.scene.frame_set(f0)
            src_hips0 = src.matrix_world @ src.pose.bones['Hips'].head
            toes = min((src.matrix_world @ src.pose.bones[t].head).z for t in ('LeftToeBase', 'RightToeBase'))
            dst_toes = min((dst.matrix_world @ dst.data.bones[t].head_local).z for t in ('LeftToeBase', 'RightToeBase'))
            scale = (dst_hips0.z - dst_toes) / max(src_hips0.z - toes, 1e-3)
        prev = {}
        for n, f in enumerate(range(f0, f1 + 1, step)):
            bpy.context.scene.frame_set(f)
            world = {}
            for s, d in pairs:
                Rs = rot_of(src.matrix_world @ src.pose.bones[s].matrix)
                world[d] = (Rs @ Rs0[s].inverted()) @ A[d] @ Rt0[d]
            if relax: relax_arms(dst, world, Rt0)
            hips_now = src.matrix_world @ src.pose.bones['Hips'].head
            off = (hips_now - src_hips0) * scale
            if in_place:
                off = Vector((0, 0, off.z))
            key_pose(dst, solve_pose(dst, world, off), (n if frames else f), prev)
        made.append(new)
        log('retargeted', name or clip, f'{(f1 - f0) // step + 1} frames')
    dst.animation_data.action = None
    return made


def import_bvh(path):
    before = set(bpy.data.objects)
    bpy.ops.import_anim.bvh(filepath=path, axis_forward='-Z', axis_up='Y', rotate_mode='NATIVE', update_scene_fps=False, update_scene_duration=False)
    arm = next(o for o in bpy.data.objects if o not in before and o.type == 'ARMATURE')
    # face the same way as her (her left side is +x)
    l = arm.matrix_world @ arm.data.bones['LeftUpLeg'].head_local
    r = arm.matrix_world @ arm.data.bones['RightUpLeg'].head_local
    if l.x < r.x:
        arm.rotation_euler.z += math.pi
        bpy.context.view_layer.update()
    return arm


def pose_signature(arm, names):
    return [rot_of(arm.matrix_world @ arm.pose.bones[n].matrix) for n in names if n in arm.pose.bones]


def loop_end(arm, f0, lo, hi, step):
    """The frame in [lo, hi] whose pose is closest to f0's: a clean loop point."""
    names = ['LeftUpLeg', 'RightUpLeg', 'LeftLeg', 'RightLeg', 'LeftArm', 'RightArm', 'Spine1']
    bpy.context.scene.frame_set(f0)
    a = pose_signature(arm, names)
    best, best_f = 1e9, hi
    for f in range(lo, hi + 1, step):
        bpy.context.scene.frame_set(f)
        d = sum(1 - abs(x.dot(y)) for x, y in zip(a, pose_signature(arm, names)))
        if d < best: best, best_f = d, f
    return best_f


def retarget_mocap(dst, prefix):
    made = []
    fps = bpy.context.scene.render.fps
    for fname, clip, start, length, loop in MOCAP:
        src = import_bvh(os.path.join(MOCAP_DIR, fname))
        act = src.animation_data.action
        a0, a1 = (int(round(x)) for x in act.frame_range)
        src_fps = 120
        step = max(1, round(src_fps / fps))
        f0 = a0 + int(start * src_fps)
        f1 = min(a1, f0 + int(length * src_fps))
        if loop:
            f1 = loop_end(src, f0, f0 + int((f1 - f0) * 0.55), f1, step)
        # Loop: the sampled range ends one step short of the matching frame, so the first key follows the last.
        rng = (f0, f1 - step if loop else f1, step)
        made += retarget(src, dst, [act], prefix, CMU_MAP, rng, in_place=True, name=clip, relax=False)
        bpy.data.objects.remove(src, do_unlink=True)
    return made


def supine_action(arm, prefix):
    """Arms along the body, legs straight: the patient lying on the bed (Unity rotates the body flat)."""
    want = {
        'LeftArm': Vector((0.12, -0.02, -1)), 'LeftForeArm': Vector((0.08, -0.06, -1)), 'LeftHand': Vector((0.05, -0.05, -1)),
        'RightArm': Vector((-0.12, -0.02, -1)), 'RightForeArm': Vector((-0.08, -0.06, -1)), 'RightHand': Vector((-0.05, -0.05, -1)),
        'LeftUpLeg': Vector((0.04, 0, -1)), 'LeftLeg': Vector((0.04, 0.02, -1)),
        'RightUpLeg': Vector((-0.04, 0, -1)), 'RightLeg': Vector((-0.04, 0.02, -1)),
    }
    world = {}
    for name, d in want.items():
        if name in arm.data.bones:
            world[name] = bone_dir(arm, name).rotation_difference(d.normalized()) @ rot_of(rest_world(arm, name))
    arm.animation_data_create()
    act = bpy.data.actions.new(f'{prefix}|Supine'); act.use_fake_user = True
    arm.animation_data.action = act
    prev = {}
    basis = solve_pose(arm, world)
    key_pose(arm, basis, 0, prev); key_pose(arm, basis, 1, prev)
    arm.animation_data.action = None


# ─── props modelled onto her: safety goggles and a name badge ──────────────

def evaluated_world_verts(ob):
    dg = bpy.context.evaluated_depsgraph_get()
    ev = ob.evaluated_get(dg)
    me = ev.to_mesh()
    pts = [ob.matrix_world @ v.co for v in me.vertices]
    ev.to_mesh_clear()
    return pts


def material(name, rgb, alpha=1.0, rough=0.5, metal=0.0):
    m = bpy.data.materials.new(name)
    m.use_nodes = True
    bsdf = m.node_tree.nodes.get('Principled BSDF')
    bsdf.inputs['Base Color'].default_value = (*rgb, 1)
    bsdf.inputs['Roughness'].default_value = rough
    bsdf.inputs['Metallic'].default_value = metal
    if alpha < 1:
        bsdf.inputs['Alpha'].default_value = alpha
        try: m.surface_render_method = 'BLENDED'
        except AttributeError: m.blend_method = 'BLEND'
    m.use_backface_culling = False
    return m


def bind_to_bone(ob, arm, bone, verts_display):
    """Mesh made where it shows now (posed); store it in the bone's rest space and skin it 100% to the bone."""
    pose_w = arm.matrix_world @ arm.pose.bones[bone].matrix
    rest_w = arm.matrix_world @ arm.data.bones[bone].matrix_local
    to_rest = rest_w @ pose_w.inverted()
    for v, p in zip(ob.data.vertices, verts_display):
        v.co = to_rest @ p
    g = ob.vertex_groups.new(name=bone)
    g.add(list(range(len(ob.data.vertices))), 1.0, 'REPLACE')
    ob.parent = arm
    ob.matrix_parent_inverse = arm.matrix_world.inverted()
    mod = ob.modifiers.new('Armature', 'ARMATURE'); mod.object = arm


def mesh_object(name, verts, faces, mats, face_mats=None):
    me = bpy.data.meshes.new(name)
    me.from_pydata([tuple(v) for v in verts], [], faces)
    for m in mats: me.materials.append(m)
    if face_mats:
        for poly, mi in zip(me.polygons, face_mats): poly.material_index = mi
    me.update()
    for poly in me.polygons: poly.use_smooth = True
    ob = bpy.data.objects.new(name, me)
    bpy.context.scene.collection.objects.link(ob)
    return ob


def head_profile(objs, z0, half=0.012, bins=72):
    """Distance of the head surface (skin and hair) from its centre, per direction, in a slice at height z0."""
    pts = []
    for o in objs:
        n = o.name.lower()
        if o.type == 'MESH' and ('body' in n or 'hair' in n or 'eyes' in n):
            pts += [p for p in evaluated_world_verts(o) if abs(p.z - z0) < half]
    xs = [p.x for p in pts]; ys = [p.y for p in pts]
    near = [p for p in pts if abs(p.x - (min(xs) + max(xs)) / 2) < 0.14]
    cx = (min(p.x for p in near) + max(p.x for p in near)) / 2
    cy = (min(p.y for p in near) + max(p.y for p in near)) / 2
    c = Vector((cx, cy, z0))
    prof = [0.0] * bins
    for p in near:
        d = Vector((p.x - cx, p.y - cy))
        if d.length > 0.16: continue
        a = (math.atan2(d.x, -d.y) % (2 * math.pi))  # 0 = straight ahead (-Y)
        k = int(a / (2 * math.pi) * bins) % bins
        prof[k] = max(prof[k], d.length)
    for _ in range(3):  # fill gaps and smooth
        prof = [max(prof[i], (prof[i - 1] + prof[(i + 1) % bins]) / 2) for i in range(bins)]
    return c, prof


def add_goggles(arm, objs):
    """Wraparound safety spectacles fitted to her face: one clear lens with a nose cut-out and rounded
    ends, a dark brow bar along the top, and arms running back to the ears."""
    eyes = next(o for o in objs if o.type == 'MESH' and 'eyes' in o.name.lower())
    ev = evaluated_world_verts(eyes)
    z0 = sum(p.z for p in ev) / len(ev)
    c, prof = head_profile(objs, z0)
    bins = len(prof)
    def radius(a, front_off, side_off):
        k = int((a % (2 * math.pi)) / (2 * math.pi) * bins) % bins
        f = max(0.0, math.cos(a))
        return prof[k] + side_off + (front_off - side_off) * f
    def at(a, r, z):
        return Vector((c.x + math.sin(a) * r, c.y - math.cos(a) * r, c.z + z))
    lens_mat = material('glasses_lens', (0.95, 0.98, 1.0), alpha=0.12, rough=0.02)
    bar_mat = material('glasses_frame', (0.12, 0.14, 0.17), rough=0.4)
    verts, faces, fm = [], [], []
    amax = math.radians(64)
    n = 48
    # Lens: top edge just above the brows' line, bottom edge lifted over the nose, rounded ends.
    rows = 5
    for i in range(n + 1):
        a = -amax + 2 * amax * i / n
        end = max(0.0, 1 - (abs(a) / amax) ** 6) ** 0.5
        top = 0.017 * end + 0.002
        bot = -0.021 * (1 - 0.78 * math.exp(-(a / 0.2) ** 2)) * end - 0.001
        r = radius(a, 0.017, 0.011)
        for j in range(rows):
            z = bot + (top - bot) * j / (rows - 1)
            verts.append(at(a, r + 0.002 * (1 - abs(j / (rows - 1) - 0.5) * 2), z))
    for i in range(n):
        for j in range(rows - 1):
            v = i * rows + j
            faces.append((v, v + rows, v + rows + 1, v + 1)); fm.append(0)
    # Brow bar along the top of the lens.
    base = len(verts)
    for i in range(n + 1):
        a = -amax + 2 * amax * i / n
        end = max(0.0, 1 - (abs(a) / amax) ** 6) ** 0.5
        top = 0.017 * end + 0.002
        r = radius(a, 0.0185, 0.0125)
        verts += [at(a, r, top - 0.004), at(a, r, top + 0.0015)]
    for i in range(n):
        v = base + i * 2
        faces.append((v, v + 2, v + 3, v + 1)); fm.append(1)
    # Arms from the lens ends back over the ears.
    for sgn in (-1, 1):
        base = len(verts)
        m = 14
        for i in range(m + 1):
            a = sgn * (amax + math.radians(44) * i / m)
            r = radius(a, 0.0, 0.004)
            z = 0.006 - 0.004 * i / m
            verts += [at(a, r, z - 0.0035), at(a, r, z + 0.0035)]
        for i in range(m):
            v = base + i * 2
            faces.append((v, v + 2, v + 3, v + 1) if sgn > 0 else (v, v + 1, v + 3, v + 2)); fm.append(1)
    ob = mesh_object('Instructor_glasses', verts, faces, [lens_mat, bar_mat], fm)
    bind_to_bone(ob, arm, 'Head', [v.co.copy() for v in ob.data.vertices])
    log('safety glasses at eye height', round(z0, 3))


def add_badge(arm, objs):
    suit = next((o for o in objs if o.type == 'MESH' and 'labcoat' in o.name.lower()), None) or next(o for o in objs if o.type == 'MESH' and 'suit' in o.name.lower())
    shoulder = arm.matrix_world @ arm.pose.bones['LeftArm'].head
    chest = arm.matrix_world @ arm.pose.bones['Spine2'].head
    pts = evaluated_world_verts(suit)
    z = shoulder.z - 0.15
    x = chest.x + 0.085  # her left breast pocket
    front = [p for p in pts if abs(p.z - z) < 0.02 and abs(p.x - x) < 0.02 and p.y < chest.y]
    y = min(p.y for p in front) - 0.004
    card = material('badge_card', (0.97, 0.97, 0.96), rough=0.35)
    band = material('badge_band', (0.06, 0.6, 0.42), rough=0.4)
    w, h = 0.07, 0.042
    verts = [Vector((x - w / 2, y, z - h / 2)), Vector((x + w / 2, y, z - h / 2)), Vector((x + w / 2, y, z + h / 2)), Vector((x - w / 2, y, z + h / 2)),
             Vector((x - w / 2, y - 0.0006, z + h / 2 - 0.012)), Vector((x + w / 2, y - 0.0006, z + h / 2 - 0.012)), Vector((x + w / 2, y - 0.0006, z + h / 2)), Vector((x - w / 2, y - 0.0006, z + h / 2))]
    faces = [(0, 3, 2, 1), (4, 7, 6, 5)]
    ob = mesh_object('Instructor_badge', verts, faces, [card, band], [0, 1])
    # Name on the card ("ECH · INEZA"), real text turned into a mesh.
    cu = bpy.data.curves.new('badge_text', 'FONT'); cu.body = 'INEZA'; cu.size = 0.012; cu.align_x = 'CENTER'
    t = bpy.data.objects.new('badge_text', cu); bpy.context.scene.collection.objects.link(t)
    t.rotation_euler = (math.radians(90), 0, 0); t.location = (x, y - 0.0008, z - 0.012)
    cu2 = bpy.data.curves.new('badge_text2', 'FONT'); cu2.body = 'ECH LABS'; cu2.size = 0.0075; cu2.align_x = 'CENTER'
    t2 = bpy.data.objects.new('badge_text2', cu2); bpy.context.scene.collection.objects.link(t2)
    t2.rotation_euler = (math.radians(90), 0, 0); t2.location = (x, y - 0.0012, z + h / 2 - 0.0085)
    text_mat = material('badge_text', (0.08, 0.1, 0.14), rough=0.6)
    white = material('badge_text_white', (1, 1, 1), rough=0.6)
    dg = bpy.context.evaluated_depsgraph_get()
    for obj, mat in ((t, text_mat), (t2, white)):
        me = bpy.data.meshes.new_from_object(obj.evaluated_get(dg))
        me.transform(obj.matrix_world)
        me.materials.append(mat)
        o2 = bpy.data.objects.new(obj.name + '_mesh', me); bpy.context.scene.collection.objects.link(o2)
        bpy.data.objects.remove(obj, do_unlink=True)
        bpy.ops.object.select_all(action='DESELECT')
        o2.select_set(True); ob.select_set(True); bpy.context.view_layer.objects.active = ob
        bpy.ops.object.join()
    bind_to_bone(ob, arm, 'Spine2', [v.co.copy() for v in ob.data.vertices])
    log('badge on the chest')


# ─── lab coat: her own torso and arms, inflated, plus a flared skirt to the knee ──

COAT_TORSO = {'Hips', 'Spine', 'Spine1', 'Spine2', 'LeftShoulder', 'RightShoulder'}
COAT_ARMS = {'LeftArm', 'RightArm', 'LeftForeArm', 'RightForeArm'}


def dominant_groups(ob):
    names = {g.index: g.name for g in ob.vertex_groups}
    out = []
    for v in ob.data.vertices:
        best = max(v.groups, key=lambda g: g.weight, default=None)
        out.append(names.get(best.group, '') if best else '')
    return out


def bone_head(arm, name):
    return arm.matrix_world @ arm.data.bones[name].head_local


def bone_tail(arm, name):
    return arm.matrix_world @ arm.data.bones[name].tail_local


def angular_envelope(pts, cx, cy, bins):
    """Largest radius in each angle bin around (cx, cy); empty bins filled from their neighbours."""
    r = [0.0] * bins
    for p in pts:
        a = math.atan2(p.y - cy, p.x - cx)
        i = int((a + math.pi) / (2 * math.pi) * bins) % bins
        r[i] = max(r[i], math.hypot(p.x - cx, p.y - cy))
    for _ in range(bins):
        if all(r): break
        r = [x if x else max(r[(i - 1) % bins], r[(i + 1) % bins]) for i, x in enumerate(r)]
    # a cloth envelope does not dip in between the legs: take the convex-ish max of neighbours, then soften
    r = [max(r[(i - 1) % bins], x, r[(i + 1) % bins]) for i, x in enumerate(r)]
    return [(r[(i - 1) % bins] + 2 * x + r[(i + 1) % bins]) / 4 for i, x in enumerate(r)]


def coat_part(src, keep_fn, name, offset_torso, offset_arm, white, cuts=(), drop=None):
    """A copy of src keeping the vertices keep_fn accepts, smoothed and lifted off along the normals,
    then cut cleanly along planes (point, normal); faces whose centre drop(centre, normal) accepts go."""
    dom = dominant_groups(src)
    keep = {v.index for v in src.data.vertices if keep_fn(dom[v.index], v.co, v.normal)}
    ob = src.copy(); ob.data = src.data.copy(); ob.name = name
    bpy.context.scene.collection.objects.link(ob)
    if ob.data.shape_keys:
        ob.shape_key_clear()
    bm = bmesh.new(); bm.from_mesh(ob.data)
    bm.verts.ensure_lookup_table()
    bmesh.ops.delete(bm, geom=[v for v in bm.verts if v.index not in keep], context='VERTS')
    bmesh.ops.delete(bm, geom=[v for v in bm.verts if not v.link_faces], context='VERTS')
    bmesh.ops.remove_doubles(bm, verts=bm.verts, dist=0.004)   # glTF splits vertices at UV seams: weld them
    for _ in range(5):   # soften folds and seams so it reads as one crisp coat
        bmesh.ops.smooth_vert(bm, verts=[v for v in bm.verts if not v.is_boundary], factor=0.5, use_axis_x=True, use_axis_y=True, use_axis_z=True)
    bm.normal_update()
    deform = bm.verts.layers.deform.active
    arm_groups = {src.vertex_groups[n].index for n in COAT_ARMS if n in src.vertex_groups}
    for v in bm.verts:
        on_arm = deform is not None and sum(w for gi, w in v[deform].items() if gi in arm_groups) > 0.5
        v.co += v.normal * (offset_arm if on_arm else offset_torso)
    for point, normal in cuts:
        geom = bm.verts[:] + bm.edges[:] + bm.faces[:]
        bmesh.ops.bisect_plane(bm, geom=geom, dist=0.0002, plane_co=point, plane_no=normal)
    if drop:
        bm.normal_update()
        bmesh.ops.delete(bm, geom=[f for f in bm.faces if drop(f.calc_center_median(), f.normal)], context='FACES')
        bmesh.ops.delete(bm, geom=[v for v in bm.verts if not v.link_faces], context='VERTS')
    bm.to_mesh(ob.data); bm.free()
    ob.data.materials.clear(); ob.data.materials.append(white)
    for poly in ob.data.polygons: poly.use_smooth = True; poly.material_index = 0
    ob.data.update()
    return ob


def add_labcoat(arm, objs):
    # MakeHuman removed the skin under her suit, so the coat's body and upper sleeves come from the suit,
    # the lower sleeves from her forearms.
    body = next(o for o in objs if o.type == 'MESH' and o.name.lower().endswith('_body'))
    suit = next(o for o in objs if o.type == 'MESH' and 'suit' in o.name.lower())
    hips, spine2 = bone_head(arm, 'Hips'), bone_head(arm, 'Spine2')
    v_bottom = spine2.z + 0.005          # bottom of the V neckline
    hip_cut = hips.z - 0.03              # the torso part stops here; the skirt takes over
    fore = {s: (bone_head(arm, s + 'ForeArm'), bone_tail(arm, s + 'ForeArm')) for s in ('Left', 'Right')}
    white = material('labcoat', (0.93, 0.94, 0.95), rough=0.78)

    def sleeve_ok(g, co):
        if 'ForeArm' not in g: return True
        a, b = fore['Left' if g.startswith('Left') else 'Right']
        return (co - a).dot(b - a) / (b - a).length_squared < 0.9   # ends just above the wrist

    neck_cut = spine2.z + 0.15
    slope = 0.62

    def torso_keep(g, co, n):
        if g in COAT_ARMS: return sleeve_ok(g, co)
        return (g in COAT_TORSO or g == 'Neck') and hip_cut - 0.04 < co.z < neck_cut + 0.04

    def in_v(c, n):
        dz = c.z - v_bottom
        return dz > 0 and abs(c.x) < dz * slope + 0.012 and c.y < spine2.y - 0.01

    cuts = [(Vector((0, 0, hip_cut)), Vector((0, 0, 1))), (Vector((0, 0, neck_cut)), Vector((0, 0, 1))),
            (Vector((0.012, 0, v_bottom)), Vector((1, 0, -slope)).normalized()),
            (Vector((-0.012, 0, v_bottom)), Vector((-1, 0, -slope)).normalized())]
    drop = lambda c, n: c.z < hip_cut or c.z > neck_cut or in_v(c, n)
    parts = [coat_part(suit, torso_keep, 'Instructor_labcoat', 0.016, 0.012, white, cuts, drop),
             coat_part(body, lambda g, co, n: g in COAT_ARMS and sleeve_ok(g, co), 'coat_forearms', 0.02, 0.02, white)]
    coat = parts[0]
    me, dom = body.data, dominant_groups(body)
    sdom = dominant_groups(suit)

    # Skirt: rings from the hips to just above the knee, round both legs, open at the front below the waist.
    knee = bone_head(arm, 'LeftLeg').z
    z_top, z_hem = hip_cut + 0.07, knee + 0.04
    legs_pts = [body.matrix_world @ v.co for v, g in zip(me.vertices, dom) if g in ('LeftUpLeg', 'RightUpLeg', 'LeftLeg', 'RightLeg')]
    legs_pts += [suit.matrix_world @ v.co for v in suit.data.vertices if v.co.z < z_top + 0.03]
    legs_pts += [v.co + Vector((0, 0, 0)) for v in coat.data.vertices if v.co.z < z_top + 0.03]   # wrap over the coat's own hem
    bins, rows = 48, 12
    cx, cy = hips.x, hips.y + 0.005
    front_bin = int((math.atan2(-1, 0) + math.pi) / (2 * math.pi) * bins) % bins
    verts, faces, weights = [], [], []
    hang = None
    for r in range(rows + 1):
        t = r / rows
        z = z_top + (z_hem - z_top) * t
        ring = [p for p in legs_pts if abs(p.z - z) < 0.02] or legs_pts
        env = angular_envelope(ring, cx, cy, bins)
        hang = env if hang is None else [max(a, b) for a, b in zip(env, hang)]   # cloth hangs straight down from the hips
        for i in range(bins):
            a = (i + 0.5) / bins * 2 * math.pi - math.pi
            rad = hang[i] + (0.012 if r == 0 else 0.016) + 0.026 * t
            x, y = cx + math.cos(a) * rad, cy + math.sin(a) * rad
            verts.append(Vector((x, y, z)))
            leg = 0.8 * t ** 0.8
            side = max(0.0, min(1.0, (x - cx) / 0.12 + 0.5))     # +x is her left
            weights.append({'Hips': 1 - leg, 'LeftUpLeg': leg * side, 'RightUpLeg': leg * (1 - side)})
    for r in range(rows):
        for i in range(bins):
            if i == front_bin and r >= 2: continue               # the coat's front opening
            a, b = r * bins + i, r * bins + (i + 1) % bins
            faces.append((a, b, b + bins, a + bins))
    skirt = mesh_object('Instructor_labcoat_skirt', verts, faces, [white])
    for name in {k for w in weights for k in w}:
        g = skirt.vertex_groups.new(name=name)
        for vi, w in enumerate(weights):
            if w.get(name, 0) > 1e-4: g.add([vi], w[name], 'REPLACE')
    bpy.ops.object.select_all(action='DESELECT')
    for o in parts[1:] + [skirt]: o.select_set(True)
    coat.select_set(True); bpy.context.view_layer.objects.active = coat
    bpy.ops.object.join()
    decimate(coat, 7000)

    # Buttons down the front, from the V to the waist.
    pts = [coat.matrix_world @ v.co for v in coat.data.vertices]
    button = material('labcoat_button', (0.82, 0.83, 0.85), rough=0.35)
    bverts, bfaces = [], []
    for k in range(4):
        z = v_bottom - 0.02 - k * (v_bottom - 0.02 - (hip_cut + 0.05)) / 3
        near = [p for p in pts if abs(p.z - z) < 0.015 and abs(p.x) < 0.02]
        if not near: continue
        y = min(p.y for p in near) - 0.002
        c = len(bverts)
        bverts.append(Vector((0.0, y, z)))
        for j in range(10):
            a = j / 10 * 2 * math.pi
            bverts.append(Vector((math.cos(a) * 0.0075, y + 0.0015, z + math.sin(a) * 0.0075)))
        for j in range(10):
            bfaces.append((c, c + 1 + (j + 1) % 10, c + 1 + j))
    if bverts:
        bob = mesh_object('Instructor_labcoat_buttons', bverts, bfaces, [button])
        bind_to_bone(bob, arm, 'Spine1', [v.co.copy() for v in bob.data.vertices])
    coat.parent = arm
    log('lab coat', len(coat.data.polygons), 'faces, hem at', round(z_hem, 3))
    return coat


# ─── afro: shell fur on top of her short hair ──────────────────────────────

def afro_texture(path, size=512, seed=7):
    """RGBA: tightly coiled dark hair. Alpha = how far out a clump reaches: the inner shells (low cut-off)
    are solid, the outer ones only keep the tops of the clumps, so the edge is soft and curly."""
    rng = np.random.default_rng(seed)
    height = np.full((size, size), 0.3, np.float32)
    shade = np.ones((size, size), np.float32)
    for rmax, count in ((9, 1400), (5, 5000), (2.5, 9000)):      # clusters of curls, curls, single coils
        R = int(math.ceil(rmax))
        yy, xx = np.mgrid[-R:R + 1, -R:R + 1]
        for _ in range(count):
            cx, cy = rng.integers(0, size, 2)
            rad = rng.uniform(rmax * 0.55, rmax)
            top = rng.uniform(0.55, 1.0)
            d = np.sqrt(xx * xx + yy * yy) / rad
            dome = np.where(d < 1, top * np.sqrt(np.clip(1 - d * d, 0, 1)), 0).astype(np.float32)
            ys, xs = (cy + yy) % size, (cx + xx) % size
            height[ys, xs] = np.maximum(height[ys, xs], dome)
            # a ring of shadow round each coil reads as curl texture
            ringed = (d > 0.7) & (d < 1)
            shade[ys, xs] = np.where(ringed, shade[ys, xs] * 0.8, shade[ys, xs])
    img = np.zeros((size, size, 4), np.float32)
    base = np.array([0.05, 0.032, 0.024], np.float32)
    img[..., :3] = base * shade[..., None] * (0.65 + 0.6 * height[..., None])
    img[..., 3] = height
    im = bpy.data.images.new('ineza_afro', size, size, alpha=True)
    im.pixels.foreach_set(img.ravel())
    im.filepath_raw = path; im.file_format = 'PNG'; im.save()
    return bpy.data.images.load(path)


def add_afro(objs, shells=20, depth=0.055):
    base = next(o for o in objs if o.type == 'MESH' and o.name.lower().endswith('hair_shell1'))
    tex = afro_texture(os.path.join(TMP, 'ineza_afro.png'))
    me = base.data
    # how far each scalp point is from the hairline: the afro rises from it instead of starting as a wall
    edge_count = {}
    for e in me.edges: edge_count[e.key] = 0
    for poly in me.polygons:
        for k in poly.edge_keys: edge_count[k] += 1
    rim = {i for k, c in edge_count.items() if c == 1 for i in k}
    rim_pts = [me.vertices[i].co for i in rim]
    lift = []
    for v in me.vertices:
        d = min(((v.co - p).length for p in rim_pts), default=0.1)
        f = max(0.0, min(1.0, d / 0.045)); f = f * f * (3 - 2 * f)
        up = max(0.0, v.normal.z)
        back = max(0.0, v.normal.y)            # +y is behind her
        lift.append(f * (0.65 + 0.3 * up + 0.2 * back))
    src_mat = base.active_material
    for k in range(1, shells + 1):
        h = k / shells
        ob = base.copy(); ob.data = base.data.copy(); ob.name = f'Ineza_afro_{k:02d}'
        bpy.context.scene.collection.objects.link(ob)
        if ob.data.shape_keys: ob.shape_key_clear()
        for v, f in zip(ob.data.vertices, lift):
            v.co += v.normal * (0.004 + depth * h * f)
        m = src_mat.copy(); m.name = f'ineza_afro_{k:02d}'
        nodes, links = m.node_tree.nodes, m.node_tree.links
        img_node = next(n for n in nodes if n.type == 'TEX_IMAGE')
        img_node.image = tex
        cut = next(n for n in nodes if n.type == 'MATH' and n.operation == 'LESS_THAN')
        cut.inputs[1].default_value = 0.05 if h < 0.45 else 0.3 + 0.62 * (h - 0.45) / 0.55   # solid core, soft edge
        bsdf = nodes.get('Principled BSDF')
        mix = nodes.new('ShaderNodeMix'); mix.data_type = 'RGBA'; mix.blend_type = 'MULTIPLY'
        mix.inputs['Factor'].default_value = 1.0
        g = 0.5 + 0.5 * h                               # deeper layers in the shade of the outer ones
        mix.inputs[7].default_value = (g, g, g, 1)
        links.new(img_node.outputs['Color'], mix.inputs[6])
        links.new(mix.outputs[2], bsdf.inputs['Base Color'])
        bsdf.inputs['Roughness'].default_value = 0.85
        ob.data.materials.clear(); ob.data.materials.append(m)
    log('afro', shells, 'shells, up to', depth, 'm')


# ─── build ─────────────────────────────────────────────────────────────────

def prepare(name, recolour, cloth_tris):
    objs = import_gltf(os.path.join(SRC, name, f'{name}.gltf'))
    arm = armature_of(objs)
    strip_mixamo_prefix(arm)
    total = 0
    for o in objs:
        if o.type != 'MESH':
            continue
        trim_shape_keys(o)
        if 'suit' in o.name.lower():
            total += decimate(o, cloth_tris)
        else:
            total += sum(len(p.vertices) - 2 for p in o.data.polygons)
    process_images(name, recolour)
    log(name, 'triangles', total)
    return objs, arm


def export(path, arm, actions):
    for a in list(bpy.data.actions):
        if a not in actions:
            bpy.data.actions.remove(a)
    bpy.ops.export_scene.gltf(
        filepath=path, export_format='GLB', export_yup=True,
        export_skins=True, export_morph=True, export_morph_normal=False, export_morph_tangent=False,
        export_animations=True, export_animation_mode='ACTIONS', export_force_sampling=True,
        export_image_format='AUTO', export_jpeg_quality=85, export_apply=False)
    log('wrote', path, f'{os.path.getsize(path) / 1e6:.1f} MB')


def build_instructor():
    reset()
    objs, arm = prepare('ineza', [], 9000)   # her own teal top shows at the coat's V-neck
    src_objs = import_gltf(ANIM_SRC)
    src = armature_of(src_objs)
    coat = add_labcoat(arm, objs)
    add_afro(objs)
    add_goggles(arm, objs)
    add_badge(arm, objs + [coat])
    mocap_clips = [m[1] for m in MOCAP]
    made = retarget(src, arm, [c for c in CLIPS if c not in mocap_clips], 'Instructor')
    made += retarget_mocap(arm, 'Instructor')
    for o in src_objs:
        bpy.data.objects.remove(o, do_unlink=True)
    export(INSTRUCTOR_OUT, arm, made)


def build_patient():
    reset()
    objs, arm = prepare('mugisha', [('suit', recolour_pyjamas), ('shoes', recolour_socks)], 9000)
    supine_action(arm, 'Patient')
    export(PATIENT_OUT, arm, list(bpy.data.actions))


if __name__ == '__main__':
    argv = sys.argv[sys.argv.index('--') + 1:] if '--' in sys.argv else []
    if not argv or 'instructor' in argv:
        build_instructor()
    if not argv or 'patient' in argv:
        build_patient()
