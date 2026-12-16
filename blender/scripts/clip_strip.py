"""Film strip of one clip of a finished player model, seen from the side:

    blender -b --factory-startup -P blender/scripts/clip_strip.py -- model.glb clip out.png [frames] [side|front]
"""
import math
import os
import sys

import bpy
from mathutils import Vector

args = sys.argv[sys.argv.index("--") + 1:]
path, clip, out = args[0], args[1], args[2]
count = int(args[3]) if len(args) > 3 else 8
view = args[4] if len(args) > 4 else "side"
bpy.ops.wm.read_factory_settings(use_empty=True)
bpy.ops.import_scene.gltf(filepath=os.path.abspath(path))
arm = next(o for o in bpy.context.scene.objects if o.type == "ARMATURE")
action = next(a for a in bpy.data.actions if a.name == clip or a.name.startswith(clip))
ad = arm.animation_data or arm.animation_data_create()
ad.action = action
if hasattr(ad, "action_slot") and getattr(action, "slots", None):
    ad.action_slot = action.slots[0]
scene = bpy.context.scene
engines = [e.identifier for e in bpy.types.RenderSettings.bl_rna.properties["engine"].enum_items]
scene.render.engine = "BLENDER_EEVEE_NEXT" if "BLENDER_EEVEE_NEXT" in engines else "BLENDER_EEVEE"
scene.render.resolution_x = 300
scene.render.resolution_y = 420
world = bpy.data.worlds.new("w")
world.use_nodes = True
next(n for n in world.node_tree.nodes if n.type == "BACKGROUND").inputs["Color"].default_value = (0.75, 0.78, 0.82, 1)
scene.world = world
sun = bpy.data.objects.new("sun", bpy.data.lights.new("sun", "SUN"))
sun.data.energy = 3.0
sun.rotation_euler = (math.radians(50), 0, math.radians(-30))
bpy.context.collection.objects.link(sun)
cam = bpy.data.objects.new("cam", bpy.data.cameras.new("cam"))
bpy.context.collection.objects.link(cam)
scene.camera = cam
cam.data.type = "ORTHO"
cam.data.ortho_scale = 2.6
cam.location = (5.0, 0.0, 1.0) if view == "side" else (0.0, -5.0, 1.0)
cam.rotation_euler = (Vector((0, 0, 1.0)) - cam.location).to_track_quat("-Z", "Y").to_euler()
f0, f1 = action.frame_range
tmp = []
for i in range(count):
    f = f0 + (f1 - f0) * i / max(count - 1, 1)
    scene.frame_set(int(f), subframe=f - int(f))
    p = os.path.abspath("%s_%02d.png" % (out, i))
    scene.render.filepath = p
    bpy.ops.render.render(write_still=True)
    tmp.append(p)
import numpy as np
images = [np.array(bpy.data.images.load(p).pixels[:]).reshape(420, 300, 4)[::-1] for p in tmp]
strip = np.concatenate(images, axis=1)
img = bpy.data.images.new("strip", strip.shape[1], strip.shape[0])
img.pixels = strip[::-1].ravel()
img.filepath_raw = os.path.abspath(out)
img.file_format = "PNG"
img.save()
for p in tmp:
    os.remove(p)
print("STRIP", out, "frames", f0, f1)
