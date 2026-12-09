import bpy, sys
argv = sys.argv[sys.argv.index('--') + 1:]
for path in argv:
    bpy.ops.wm.read_factory_settings(use_empty=True)
    bpy.ops.import_scene.gltf(filepath=path)
    print('=====', path)
    for ob in bpy.data.objects:
        if ob.type == 'ARMATURE':
            print('ARMATURE', ob.name, 'bones', len(ob.data.bones), 'scale', tuple(round(s,3) for s in ob.scale), 'rot', tuple(round(r,3) for r in ob.rotation_euler))
            for b in ob.data.bones:
                h = ob.matrix_world @ b.head_local; t = ob.matrix_world @ b.tail_local
                d = (t - h).normalized()
                print(f'  {b.name:28s} parent={b.parent.name if b.parent else "-":24s} head=({h.x:+.2f},{h.y:+.2f},{h.z:+.2f}) dir=({d.x:+.2f},{d.y:+.2f},{d.z:+.2f})')
        elif ob.type == 'MESH':
            sk = ob.data.shape_keys
            print('MESH', ob.name, 'verts', len(ob.data.vertices), 'faces', len(ob.data.polygons), 'keys', len(sk.key_blocks) if sk else 0, 'mats', [m.name for m in ob.data.materials])
    for a in bpy.data.actions:
        print('ACTION', a.name, 'frames', tuple(a.frame_range))
