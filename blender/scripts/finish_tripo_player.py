"""Finish a Tripo-made, Tripo-rigged player character for the game.

    blender -b --factory-startup -P blender/scripts/finish_tripo_player.py -- \
        in.glb out.glb HEIGHT [--tris N] [--report report.json]

The input is a Tripo export (Mixamo-named skeleton, the clips retargeted onto it baked
in: idle, walk, run, jump, fall). This
  * turns the character to face -Y (Godot +Z) and scales it to HEIGHT metres, feet at 0,
    by the armature object's transform, so the clips' hip translations scale with it;
  * thins the mesh to about N triangles (weights and UVs carried over);
  * writes each vertex's rest height (metres) into a second UV map, which
    player_skin.gdshader reads to find the T-shirt and the jeans once the bones move;
  * drops the clips' forward drift (they are played in place; the body moves itself);
  * measures the waist, the neck and the head (eye height, face front, half width,
    back, top) for player_model_animator.gd and prints them (and writes --report);
  * exports out.glb: one skinned mesh, one material, the skeleton and the clips.
"""
import json
import math
import os
import sys

import bpy
import numpy as np
from mathutils import Matrix, Vector

ARGS = sys.argv[sys.argv.index("--") + 1:]
SRC, OUT, HEIGHT = ARGS[0], ARGS[1], float(ARGS[2])
TRIS = int(ARGS[ARGS.index("--tris") + 1]) if "--tris" in ARGS else 22000
REPORT = ARGS[ARGS.index("--report") + 1] if "--report" in ARGS else None


def main():
    bpy.ops.wm.read_factory_settings(use_empty=True)
    bpy.ops.import_scene.gltf(filepath=os.path.abspath(SRC))
    arm = next(o for o in bpy.context.scene.objects if o.type == "ARMATURE")
    body = next(o for o in bpy.context.scene.objects if o.type == "MESH" and o.parent == arm)
    for o in list(bpy.context.scene.objects):
        if o not in (arm, body):
            bpy.data.objects.remove(o, do_unlink=True)
    arm.name = "Armature"
    body.name = "Body"

    # Face -Y: square to the line through the shoulders and the hips (the toes splay
    # out, so they turned Max 12 degrees off).
    bones = arm.data.bones
    across = Vector((0.0, 0.0, 0.0))
    for name in ("Arm", "UpLeg"):
        across += bones[bone_name(arm, "Right" + name)].head_local - bones[bone_name(arm, "Left" + name)].head_local
    across.z = 0.0
    facing = Vector((0.0, 0.0, 1.0)).cross(across)  # up x right = forward
    turn = -math.pi / 2.0 - math.atan2(facing.y, facing.x)  # angle that takes `facing` onto -Y
    rest_pts = world_points(body)
    height = rest_pts[:, 2].max() - rest_pts[:, 2].min()
    scale = HEIGHT / height
    arm.matrix_world = Matrix.Rotation(turn, 4, "Z") @ Matrix.Scale(scale, 4) @ arm.matrix_world
    bpy.context.view_layer.update()
    pts = world_points(body)
    arm.location.z -= pts[:, 2].min()
    bpy.context.view_layer.update()

    rename_clips()
    gaits = {}
    for name in GAITS:
        action = bpy.data.actions.get(name)
        if action is not None:
            gaits[name] = gait(arm, action, crop=name in CUT_LOOP)
    make_air(arm)
    in_place(arm)
    thin(body)
    rest_height_uv(body)
    report = measure(arm, body)
    report["gaits"] = gaits
    shrink_textures(2048)
    print("REPORT", json.dumps(report))
    if REPORT:
        json.dump(report, open(REPORT, "w"), indent=2)
    export(arm)


GAITS = ["walk", "run", "jog", "sprint"]
# Made by Tripo text-to-motion: they start and stop, so one steady stretch of whole
# strides is cut out of the middle and looped.
CUT_LOOP = ["jog", "sprint"]
# Text-to-motion clips arrive named after their prompt: a word in it names the clip.
PROMPT_WORDS = {"jogs": "jog", "sprints": "sprint"}


def rename_clips():
    print("CLIPS", [a.name for a in bpy.data.actions])
    for action in list(bpy.data.actions):
        words = action.name.lower().replace(",", " ").split()
        for word, new in PROMPT_WORDS.items():
            if word in words and len(words) > 3:
                action.name = new


def play(arm, action):
    ad = arm.animation_data or arm.animation_data_create()
    ad.action = action
    if hasattr(ad, "action_slot") and getattr(action, "slots", None):
        ad.action_slot = action.slots[0]


def gait(arm, action, crop):
    """Stride per cycle (metres the hips travel), cycles in the clip and the time the left
    foot is first furthest forward (to line the clips up), from the evaluated poses."""
    scene = bpy.context.scene
    fps = scene.render.fps
    play(arm, action)
    hips = arm.pose.bones[bone_name(arm, "Hips")]
    foot = arm.pose.bones[bone_name(arm, "LeftFoot")]
    f0, f1 = int(round(action.frame_range[0])), int(math.floor(action.frame_range[1]))
    hp, lf = [], []
    for f in range(f0, f1 + 1):
        scene.frame_set(f)
        mw = arm.matrix_world
        hp.append((mw @ hips.head)[:])
        lf.append((mw @ foot.head)[:])
    hp, lf = np.array(hp), np.array(lf)
    ahead = -(lf[:, 1] - hp[:, 1])  # the character faces -Y now
    n = len(ahead)
    # Stride period from the autocorrelation of the left foot's lead, 0.4..1.6 s.
    centred = ahead - ahead.mean()
    lags = range(int(0.4 * fps), min(int(1.6 * fps), n - 2))
    score = [float(np.dot(centred[:-lag], centred[lag:]) / (n - lag)) for lag in lags]
    period = list(lags)[int(np.argmax(score))]

    def peak_near(i):
        lo, hi = max(0, i - period // 3), min(n, i + period // 3 + 1)
        return lo + int(np.argmax(ahead[lo:hi]))

    if crop:
        a = peak_near(int(n * 0.25) + period // 2)
        cycles = max(1, int((n * 0.9 - a) / period))
        b = peak_near(a + cycles * period)
        cut(action, f0 + a, f0 + b)
        travel = hp[b] - hp[a]
        info = {"length": round((b - a) / fps, 4), "cycles": cycles, "start": 0.0}
    else:
        travel = hp[-1] - hp[0]
        cycles = max(1, int(round((n - 1) / period)))
        info = {"length": round((f1 - f0) / fps, 4), "cycles": cycles,
                "start": round(peak_near(period // 2) / fps, 4)}
    peaks = period
    dist = float(math.hypot(travel[0], travel[1]))
    info["stride"] = round(dist / max(cycles, 1), 4)
    info["speed"] = round(dist / max(info["length"], 1e-3), 3)
    print("GAIT", action.name, info, "period frames", peaks)
    return info


def make_air(arm):
    """"air": the jump clip's first hop from just before its top to just after: played
    once (and held) while the body is off the ground."""
    jump = bpy.data.actions.get("jump")
    if jump is None:
        return
    scene = bpy.context.scene
    play(arm, jump)
    hips = arm.pose.bones[bone_name(arm, "Hips")]
    f0, f1 = int(jump.frame_range[0]), int(jump.frame_range[1])
    heights = []
    for f in range(f0, f1 + 1):
        scene.frame_set(f)
        heights.append((arm.matrix_world @ hips.head).z)
    heights = np.array(heights)
    half = len(heights) // 2
    apex = int(np.argmax(heights[:half]))
    air = jump.copy()
    air.name = "air"
    cut(air, f0 + max(apex - 5, 0), f0 + apex + 2)
    # The body itself flies in the game: the hips keep their rest height in this pose.
    for fc in fcurves_of(air):
        if fc.data_path == 'pose.bones["%s"].location' % bone_name(arm, "Hips"):
            settle = fc.keyframe_points[-1].co[1] if fc.array_index == 1 else 0.0
            for k in fc.keyframe_points:
                k.co[1] = (k.co[1] - settle) if fc.array_index == 1 else 0.0
            fc.update()
    print("AIR from jump frames", apex - 5, "..", apex + 2, "rise", round(float(heights[apex] - heights[0]), 3))


def cut(action, start, end):
    """Keep frames start..end of every curve, moved to begin at frame 0 (values sampled per frame)."""
    for fc in fcurves_of(action):
        values = [fc.evaluate(f) for f in range(start, end + 1)]
        fc.keyframe_points.clear()
        fc.keyframe_points.add(len(values))
        for i, v in enumerate(values):
            k = fc.keyframe_points[i]
            k.co = (i, v)
            k.interpolation = "LINEAR"
        fc.update()
    action.frame_range = (0, end - start)
    if hasattr(action, "use_frame_range"):
        action.use_frame_range = True


def bone_name(arm, suffix):
    return next(b.name for b in arm.data.bones if b.name.split(":")[-1] == suffix)


def world_points(obj):
    m = obj.matrix_world
    return np.array([(m @ v.co)[:] for v in obj.data.vertices])


def in_place(arm):
    """Remove the hips' average forward travel from every clip (keeps the bob and sway)."""
    hips = bone_name(arm, "Hips")
    for action in bpy.data.actions:
        if action.name not in GAITS:
            continue
        for fc in fcurves_of(action):
            # The hips bone points up: its local y is height (keep the bob), x and z the ground.
            if fc.data_path != 'pose.bones["%s"].location' % hips or fc.array_index == 1:
                continue
            pts = fc.keyframe_points
            if len(pts) < 2:
                continue
            first, last = pts[0].co[1], pts[-1].co[1]
            span = pts[-1].co[0] - pts[0].co[0]
            drift = last - first
            if span <= 0:
                continue
            # Off the line from the first key to the last: starts over the feet, stays there.
            for k in pts:
                shift = first + drift * (k.co[0] - pts[0].co[0]) / span
                k.co[1] -= shift
                k.handle_left[1] -= shift
                k.handle_right[1] -= shift
            fc.update()
            print("IN PLACE", action.name, "axis", fc.array_index, "drift", round(drift, 4))


def fcurves_of(action):
    if hasattr(action, "fcurves") and len(getattr(action, "fcurves", [])):
        return list(action.fcurves)
    curves = []
    for layer in getattr(action, "layers", []):
        for strip in layer.strips:
            for bag in getattr(strip, "channelbags", []):
                curves += list(bag.fcurves)
    return curves


def thin(body):
    tris = sum(len(p.vertices) - 2 for p in body.data.polygons)
    if tris <= TRIS:
        return
    bpy.context.view_layer.objects.active = body
    mod = body.modifiers.new("thin", "DECIMATE")
    mod.ratio = TRIS / tris
    mod.use_collapse_triangulate = True
    bpy.ops.object.modifier_move_to_index(modifier="thin", index=0)
    bpy.ops.object.modifier_apply(modifier="thin")
    print("THIN", tris, "->", sum(len(p.vertices) - 2 for p in body.data.polygons))


def rest_height_uv(body):
    mesh = body.data
    uv = mesh.uv_layers.new(name="rest")
    m = body.matrix_world
    z = np.array([(m @ v.co).z for v in mesh.vertices])
    loops = np.zeros(len(mesh.loops), dtype=np.int64)
    mesh.loops.foreach_get("vertex_index", loops)
    coords = np.zeros((len(mesh.loops), 2), dtype=np.float32)
    coords[:, 0] = z[loops]
    uv.data.foreach_set("uv", coords.ravel())
    mesh.uv_layers.active_index = 0
    for i, layer in enumerate(mesh.uv_layers):
        layer.active_render = i == 0


def texture_colors(body):
    """Albedo at each vertex (via its first loop's UV)."""
    mat = body.data.materials[0]
    tex = next(n for n in mat.node_tree.nodes if n.type == "TEX_IMAGE")
    img = tex.image
    w, h = img.size
    px = np.array(img.pixels[:], dtype=np.float32).reshape(h, w, 4)
    mesh = body.data
    uvs = np.zeros(len(mesh.loops) * 2, dtype=np.float32)
    mesh.uv_layers[0].data.foreach_get("uv", uvs)
    uvs = uvs.reshape(-1, 2)
    loops = np.zeros(len(mesh.loops), dtype=np.int64)
    mesh.loops.foreach_get("vertex_index", loops)
    per_vertex = np.zeros((len(mesh.vertices), 2), dtype=np.float32)
    per_vertex[loops] = uvs
    xs = np.clip((per_vertex[:, 0] % 1.0) * w, 0, w - 1).astype(int)
    ys = np.clip((per_vertex[:, 1] % 1.0) * h, 0, h - 1).astype(int)
    return px[ys, xs, :3]


def measure(arm, body):
    p = world_points(body)
    # Godot mesh space (glTF, y up): x = Blender x, y = Blender z, z = -Blender y (front +Z).
    gx, gy, gz = p[:, 0], p[:, 2], -p[:, 1]
    s = texture_colors(body)  # the byte image's stored (sRGB) values; the shader sees them linear
    colors = np.where(s <= 0.04045, s / 12.92, np.power((np.maximum(s, 0.0) + 0.055) / 1.055, 2.4))
    r, g, b = colors[:, 0], colors[:, 1], colors[:, 2]
    top = float(gy.max())
    blue = (b - np.maximum(r, g * 0.85)) > 0.035
    dark = (np.maximum(r, np.maximum(g, b)) < 0.16) & ((r - b) < 0.015)
    centre = np.abs(gx) < 0.12
    blue_top = float(np.percentile(gy[blue & centre], 99.0))
    shirt = dark & centre & (gy > blue_top - 0.1) & (gy < top * 0.9)
    shirt_bottom = float(np.percentile(gy[shirt], 1.0))
    neck = float(np.percentile(gy[shirt], 99.5))
    waist = 0.5 * (blue_top + shirt_bottom)

    head_bone = arm.matrix_world @ arm.data.bones[bone_name(arm, "Head")].head_local
    head_z = head_bone.z
    head = gy > head_z
    luma = 0.2126 * r + 0.7152 * g + 0.0722 * b
    front_face = head & (np.abs(gx) < 0.05)
    face_front = float(np.percentile(gz[front_face], 99.0))
    eye_band = head & (np.abs(gx) > 0.012) & (np.abs(gx) < 0.05) & (gz > face_front - 0.035) & (gy < top - 0.06)
    dark_eye = eye_band & (luma < np.percentile(luma[eye_band], 6.0))
    eyes = float(np.median(gy[dark_eye]))
    at_eyes = head & (np.abs(gy - eyes) < 0.02)
    lens_ring = at_eyes & (np.abs(gx) > 0.015) & (np.abs(gx) < 0.05)
    front = float(np.percentile(gz[lens_ring], 98.0))
    half_width = float(np.percentile(np.abs(gx[at_eyes]), 99.0))
    back = float(np.percentile(gz[at_eyes], 1.0))
    bones = {}
    for name in ["Hips", "Head", "Neck", "RightArm", "RightForeArm", "RightHand", "RightShoulder", "LeftArm"]:
        bp = arm.matrix_world @ arm.data.bones[bone_name(arm, name)].head_local
        bones[name] = [round(bp.x, 4), round(bp.z, 4), round(-bp.y, 4)]
    clips = {a.name: round((a.frame_range[1] - a.frame_range[0]) / bpy.context.scene.render.fps, 3) for a in bpy.data.actions}
    return {
        "height": round(top, 4), "waist_height": round(waist, 4), "neck_height": round(neck, 4),
        "head": {"eyes": round(eyes, 4), "front": round(front, 4), "half_width": round(half_width, 4),
                 "top": round(top, 4), "back": round(back, 4)},
        "bones": bones, "clips": clips,
        "tris": sum(len(p.vertices) - 2 for p in body.data.polygons),
    }


def shrink_textures(size):
    for img in bpy.data.images:
        if img.size[0] > size or img.size[1] > size:
            img.scale(size, size)
        img.name = "skin"  # Godot extracts it as <model>_skin.webp (the exports leave out *.jpg)


def export(arm):
    bpy.ops.object.select_all(action="SELECT")
    kwargs = dict(filepath=os.path.abspath(OUT), export_format="GLB", use_selection=True,
                  export_animations=True, export_image_format="WEBP", export_image_quality=90,
                  export_yup=True, export_apply=False)
    props = bpy.ops.export_scene.gltf.get_rna_type().properties
    if "export_animation_mode" in props:
        kwargs["export_animation_mode"] = "ACTIONS"
    if "export_force_sampling" in props:
        kwargs["export_force_sampling"] = True
    if "export_texcoords" in props:
        kwargs["export_texcoords"] = True
    bpy.ops.export_scene.gltf(**kwargs)
    print("WROTE", OUT)


main()
