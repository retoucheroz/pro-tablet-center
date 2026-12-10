"""Renders the README showcase clip: the Intuos Pro M model with Pro Pen 3 drawing a stroke.

  blender -b Models3D/ptk670.blend -P Tools/render_showcase.py -- <out_dir> [width height samples]

Writes numbered PNG frames to <out_dir>; Tools/make_media.sh turns them into MP4/GIF.
"""
import bpy, math, os, sys
from mathutils import Vector

argv = sys.argv[sys.argv.index("--") + 1:] if "--" in sys.argv else []
OUT = os.path.abspath(argv[0] if argv else "showcase_frames")
W, H, SAMPLES = (int(argv[1]), int(argv[2]), int(argv[3])) if len(argv) >= 4 else (1280, 720, 32)
HERE = os.path.join(os.path.dirname(os.path.abspath(bpy.data.filepath)))
FPS, N = 30, 180

sc = bpy.context.scene
sc.render.fps = FPS
sc.frame_start, sc.frame_end = 1, N
sc.render.resolution_x, sc.render.resolution_y = W, H
sc.cycles.samples = SAMPLES
sc.cycles.use_denoising = True
sc.render.image_settings.file_format = 'PNG'
sc.render.filepath = os.path.join(OUT, "f_")
try:
    prefs = bpy.context.preferences.addons['cycles'].preferences
    prefs.compute_device_type = 'METAL'; prefs.get_devices()
    for d in prefs.devices: d.use = True
    sc.cycles.device = 'GPU'
except Exception as e:
    print("GPU setup failed:", e)

for name in ("CloseupSoftbox",):
    if name in bpy.data.objects: bpy.data.objects[name].hide_render = True

# --- pen from propen3.blend
with bpy.data.libraries.load(os.path.join(HERE, "propen3.blend")) as (src, dst):
    dst.objects = [n for n in src.objects if n == "Pen" or n.startswith("Pen_")]
for ob in dst.objects:
    sc.collection.objects.link(ob)
pen = bpy.data.objects["Pen"]

def world_bb(root):
    pts = [c.matrix_world @ Vector(v) for c in root.children_recursive if c.type == 'MESH' for v in c.bound_box]
    return Vector([min(p[i] for p in pts) for i in range(3)]), Vector([max(p[i] for p in pts) for i in range(3)])

bpy.context.view_layer.update()
aa = bpy.data.objects["ActiveArea"]
a_mn = Vector([min((aa.matrix_world @ Vector(v))[i] for v in aa.bound_box) for i in range(3)])
a_mx = Vector([max((aa.matrix_world @ Vector(v))[i] for v in aa.bound_box) for i in range(3)])
surf = a_mx.z + 0.0004
cx, cy = (a_mn.x + a_mx.x) / 2, (a_mn.y + a_mx.y) / 2
aw, ah = a_mx.x - a_mn.x, a_mx.y - a_mn.y

# stroke: a flowing signature-like curve across the active area
pts = []
K = 64
for i in range(K):
    t = i / (K - 1)
    x = cx + (t - 0.5) * aw * 0.70
    y = cy + ah * (0.18 * math.sin(t * math.pi * 2.6) + 0.10 * math.sin(t * math.pi * 7.0) * (1 - t))
    pts.append((x, y, surf))
cu = bpy.data.curves.new("Stroke", 'CURVE'); cu.dimensions = '3D'
sp = cu.splines.new('POLY'); sp.points.add(len(pts) - 1)
for p, co in zip(sp.points, pts): p.co = (*co, 1)
cu.bevel_depth = 0.00085; cu.bevel_resolution = 3; cu.use_path = True; cu.path_duration = N
stroke = bpy.data.objects.new("Stroke", cu); sc.collection.objects.link(stroke)
m = bpy.data.materials.new("StrokeInk"); m.use_nodes = True
nt = m.node_tree; nt.nodes.clear()
em = nt.nodes.new("ShaderNodeEmission"); em.inputs["Color"].default_value = (0.12, 0.42, 1.0, 1); em.inputs["Strength"].default_value = 3
out = nt.nodes.new("ShaderNodeOutputMaterial"); nt.links.new(em.outputs[0], out.inputs[0])
cu.materials.append(m)

# pen rig: tip at rig origin, leaning like a right-handed grip
rig = bpy.data.objects.new("PenRig", None); sc.collection.objects.link(rig)
pmn, pmx = world_bb(pen)
pen.parent = rig
pen.matrix_parent_inverse = rig.matrix_world.inverted()
pen.location = pen.location - Vector((0, 0, pmn.z))   # tip -> z 0
rig.rotation_euler = (math.radians(28), math.radians(24), 0)
fp = rig.constraints.new('FOLLOW_PATH'); fp.target = stroke; fp.use_fixed_location = True

D0, D1 = 24, 144   # drawing frames
def ease(t): return t * t * (3 - 2 * t)
for f in range(1, N + 1):
    if f < D0: prog, lift = 0.0, 0.05 * (1 - ease(f / D0))
    elif f <= D1: prog, lift = ease((f - D0) / (D1 - D0)), 0.0
    else: prog, lift = 1.0, 0.05 * ease((f - D1) / (N - D1))
    fp.offset_factor = prog; fp.keyframe_insert("offset_factor", frame=f)
    rig.location = (0, 0, lift); rig.keyframe_insert("location", frame=f)
    cu.bevel_factor_end = prog; cu.keyframe_insert("bevel_factor_end", frame=f)

# camera: slow arc in front of the tablet
cam_d = bpy.data.cameras.new("ShowCam"); cam_d.lens = 50
cam = bpy.data.objects.new("ShowCam", cam_d); sc.collection.objects.link(cam); sc.camera = cam
tgt = bpy.data.objects.new("CamTarget", None); tgt.location = (0, -0.01, 0); sc.collection.objects.link(tgt)
tc = cam.constraints.new('TRACK_TO'); tc.target = tgt; tc.track_axis = 'TRACK_NEGATIVE_Z'; tc.up_axis = 'UP_Y'
R, Z = 0.44, 0.30
for f in range(1, N + 1):
    a = math.radians(-118 + 56 * ease((f - 1) / (N - 1)))
    cam.location = (R * math.cos(a), R * math.sin(a), Z - 0.04 * ease((f - 1) / (N - 1)))
    cam.keyframe_insert("location", frame=f)

os.makedirs(OUT, exist_ok=True)
bpy.ops.render.render(animation=True)
