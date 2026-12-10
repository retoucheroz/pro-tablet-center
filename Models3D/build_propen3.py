"""Wacom Pro Pen 3 model (with Flare grip and tall side-switch insert with buttons).

Run: /Applications/Blender.app/Contents/MacOS/Blender -b -P build_propen3.py [-- --no-render] [--final]

Dimensions: 160.0 mm long, 8.4 mm barrel diameter (retailer spec: B&H / Adorama).
Proportions from Wacom's side-view artwork (Pro-pen-3.pdf, 250x1024 basis): pen spans
rows 45.5..993 -> 0.16887 mm/row; barrel 45.5..402, grip 402..914, cone 914..975, nib 975..993.
Built Z-up along +Z with the nib tip at the origin and the side buttons facing +X; the USD
export turns +Z into +Y.
"""
import math
import os
import sys

import bpy
import bmesh
from mathutils import Matrix, Vector

HERE = os.path.dirname(os.path.abspath(__file__))
sys.path.insert(0, HERE)
import lib  # noqa: E402
from lib import MM  # noqa: E402

ARGS = sys.argv[sys.argv.index("--") + 1:] if "--" in sys.argv else []
RENDER = "--no-render" not in ARGS
SAMPLES = 256 if "--final" in ARGS else 96

LENGTH = 160.0
K = LENGTH / (993 - 45.5)          # mm per artwork row


def zrow(row):
    return (993 - row) * K          # mm from the tip


R_BARREL = 4.2                      # 8.4 mm
Z_CONE_BACK = zrow(914)             # 13.34
Z_GRIP_BACK = zrow(402)             # 99.8


def smoothstep(e0, e1, x):
    t = min(1.0, max(0.0, (x - e0) / (e1 - e0)))
    return t * t * (3 - 2 * t)


def rg(z):
    """Outer radius (mm) of the pen body at height z (mm). Flare grip: ~0.6 mm fuller near the fingers."""
    if z >= Z_GRIP_BACK - 0.6:
        return R_BARREL
    f = smoothstep(14.0, 18.0, z) * (1 - smoothstep(26.0, 46.0, z))
    return R_BARREL + 0.32 * f


lib.reset_scene()

M = {
    "barrel": lib.principled("Barrel_Satin", (0.014, 0.014, 0.015), rough=0.3, rough_noise=0.02, noise_scale=3000),
    "grip": lib.principled("Grip_SoftTouch", (0.04, 0.04, 0.042), rough=0.72, spec=0.4, bump=0.2, bump_scale=9000),
    "button": lib.principled("SideSwitch", (0.03, 0.03, 0.032), rough=0.42),
    "cone": lib.principled("Cone_Plastic", (0.018, 0.018, 0.019), rough=0.32),
    "nib": lib.principled("Nib_Standard", (0.05, 0.05, 0.052), rough=0.6),
    "logo": lib.principled("Logo_Print", (0.022, 0.022, 0.023), rough=0.25),
    "dark": lib.principled("Recess_Dark", (0.008, 0.008, 0.008), rough=0.55),
}

root = lib.link(bpy.data.objects.new("Pen", None))
root.empty_display_type = 'SINGLE_ARROW'
root.empty_display_size = 0.05


def scale_obj_mm(ob):
    ob.data.transform(Matrix.Scale(MM, 4))


def surf(t, z, h):
    """Point on the pen surface: arc-length t (mm, toward +Y), height z (mm), offset h (mm) along the normal."""
    r = rg(z)
    phi = t / r
    return ((r + h) * math.cos(phi), (r + h) * math.sin(phi), z)


def stadium_on_surface(w, L, zc, h, inset=0.0, n_half=16):
    return [surf(u, zc + v, h) for (u, v) in lib.stadium(w - 2 * inset, L - 2 * inset, n_half)]


# ------------------------------------------------------------------ Pen_Body (grip + barrel)
prof = [(0, 13.6), (3.55, 13.6), (3.95, 13.72), (4.12, 13.95), (4.2, 14.3)]
z = 14.8
while z < Z_GRIP_BACK - 0.5:
    prof.append((rg(z), z))
    z += 0.5 if z < 50 else 2.0
zs = Z_GRIP_BACK
prof += [(R_BARREL, zs - 0.35), (R_BARREL - 0.05, zs - 0.25), (R_BARREL - 0.22, zs - 0.15), (R_BARREL - 0.22, zs + 0.15),
         (R_BARREL - 0.05, zs + 0.25), (R_BARREL, zs + 0.35)]
for zz in (110, 130, 150):
    prof.append((R_BARREL, zz))
# balance-weight cap seam
prof += [(R_BARREL, 153.9), (R_BARREL - 0.12, 154.0), (R_BARREL - 0.12, 154.15), (R_BARREL, 154.25)]
# rounded back end
rc = 1.1
for i in range(0, 9):
    a = (math.pi / 2) * i / 8
    prof.append((R_BARREL - rc + rc * math.cos(a), LENGTH - rc + rc * math.sin(a)))
prof += [(2.2, LENGTH - 0.03), (1.0, LENGTH - 0.12), (0, LENGTH - 0.15)]
body = lib.lathe("Pen_Body", prof, 144, [M["grip"], M["barrel"]])
# barrel faces -> barrel material
for p in body.data.polygons:
    if p.center.z > Z_GRIP_BACK:
        p.material_index = 1

# side-switch insert outline groove (curved band cutter)
Z_INS = (zrow(825) + zrow(617.5)) / 2
L_INS = zrow(617.5) - zrow(825)
W_INS = 7.0
bm = bmesh.new()
outer = lambda h: stadium_on_surface(W_INS, L_INS, Z_INS, h)          # noqa: E731
inner = lambda h: stadium_on_surface(W_INS, L_INS, Z_INS, h, inset=0.16)  # noqa: E731
loops = [outer(-0.16), outer(0.8), inner(0.8), inner(-0.16)]
lib.loft_bm(bm, loops + [loops[0]], cap_start=False, cap_end=False)
bmesh.ops.remove_doubles(bm, verts=bm.verts, dist=1e-6)
bmesh.ops.recalc_face_normals(bm, faces=bm.faces)
band = lib.obj_from_bm("ins_groove", bm, [M["dark"]])
# third-button recess (deeper pocket with a dark border, as in the artwork)
Z3 = (zrow(766) + zrow(819)) / 2
L3 = zrow(766) - zrow(819)
bm = bmesh.new()
lib.loft_bm(bm, [stadium_on_surface(5.0, L3, Z3, -0.32), stadium_on_surface(5.0, L3, Z3, 0.8)])
bmesh.ops.triangulate(bm, faces=bm.faces)
bmesh.ops.recalc_face_normals(bm, faces=bm.faces)
pocket = lib.obj_from_bm("pocket", bm, [M["dark"]])
lib.join(band, [pocket])
bmesh_tmp = None
lib.boolean(body, band)
lib.remove(band)

# wacom logo on the grip (+X side), reading from the back end toward the tip (artwork)
cu = bpy.data.curves.new("logo", 'FONT')
cu.body = "wacom"
cu.size = 1.0
cu.align_x = 'CENTER'
cu.align_y = 'CENTER'
cu.extrude = 0.02
tob = lib.link(bpy.data.objects.new("logo_txt", cu))
dg = bpy.context.evaluated_depsgraph_get()
lme = bpy.data.meshes.new_from_object(tob.evaluated_get(dg))
lib.remove(tob)
xs = [v.co.x for v in lme.vertices]
sc_logo = 11.8 / (max(xs) - min(xs))
lme.transform(Matrix.Diagonal((sc_logo, sc_logo, 1.0, 1.0)))
bm = bmesh.new()
bm.from_mesh(lme)
ys = [v.co.y for v in bm.verts]
y = min(ys) + 0.15
while y < max(ys):
    geom = bm.verts[:] + bm.edges[:] + bm.faces[:]
    bmesh.ops.bisect_plane(bm, geom=geom, plane_co=(0, y, 0), plane_no=(0, 1, 0))
    y += 0.15
Z_LOGO = zrow(515)
for v in bm.verts:
    x, yy, zz = v.co
    v.co = surf(yy, Z_LOGO - x, 0.03 + zz)
bm.to_mesh(lme)
bm.free()
logo = lib.link(bpy.data.objects.new("logo", lme))
lib.assign_material(logo, M["logo"])
lib.recalc(logo)
lib.join(body, [logo])
lib.smooth(body, 40)
scale_obj_mm(body)

# ------------------------------------------------------------------ side buttons


def button(name, zc, L, w, top_h, base_h=-0.9):
    bm = bmesh.new()
    loops = [stadium_on_surface(w, L, zc, base_h),
             stadium_on_surface(w, L, zc, top_h - 0.32),
             stadium_on_surface(w, L, zc, top_h - 0.12, inset=0.12),
             stadium_on_surface(w, L, zc, top_h - 0.04, inset=0.3),
             stadium_on_surface(w, L, zc, top_h - 0.01, inset=0.6),
             stadium_on_surface(w, L, zc, top_h, inset=1.0)]
    lib.loft_bm(bm, loops, cap_start=True, end_point=surf(0, zc, top_h + 0.005))
    bmesh.ops.triangulate(bm, faces=[f for f in bm.faces if len(f.verts) > 4])
    bmesh.ops.recalc_face_normals(bm, faces=bm.faces)
    ob = lib.obj_from_bm(name, bm, [M["button"]])
    lib.smooth(ob, 50)
    scale_obj_mm(ob)
    return ob


BW = 4.05
upper = button("Pen_Upper", (zrow(626) + zrow(674)) / 2, zrow(626) - zrow(674), BW, 0.5)
lower = button("Pen_Lower", (zrow(697) + zrow(745)) / 2, zrow(697) - zrow(745), BW, 0.5)
third = button("Pen_Third", (zrow(767.5) + zrow(817)) / 2, zrow(767.5) - zrow(817), BW, 0.18)

# ------------------------------------------------------------------ Pen_Tip (cone + nib)
Z_CF = zrow(975)       # cone front (3.04)
cone_prof = [(0, 15.0), (3.5, 15.0), (3.5, 13.62), (4.02, 13.5)]
n = 24
for i in range(1, n + 1):
    t = i / n
    zz = Z_CONE_BACK + (Z_CF + 0.25 - Z_CONE_BACK) * t
    r = 4.02 + (1.32 - 4.02) * t + 0.16 * math.sin(math.pi * t)
    cone_prof.append((r, zz))
cone_prof += [(1.22, Z_CF + 0.05), (1.08, Z_CF), (0.8, Z_CF), (0.78, Z_CF + 0.4), (0.78, 6.0), (0, 6.0)]
cone = lib.lathe("cone", cone_prof, 128, [M["cone"]])
nr = 0.72
nib_prof = [(0, 0.0)]
for i in range(1, 9):
    a = (math.pi / 2) * i / 8
    nib_prof.append((nr * math.sin(a), nr * (1 - math.cos(a))))
nib_prof += [(nr, 9.0), (0, 9.0)]
nib = lib.lathe("nib", nib_prof, 64, [M["nib"]])
lib.smooth(cone, 40)
lib.smooth(nib, 50)
tip = lib.join(cone, [nib])
tip.name = "Pen_Tip"
tip.data.name = "Pen_Tip_geo"
scale_obj_mm(tip)

# ------------------------------------------------------------------ hierarchy + origins
parts = [upper, lower, third, tip, body]
for ob in parts:
    lib.origin_to_bounds_center(ob)
    ob.parent = root
for ob in parts:
    print("NODE", ob.name, tuple(round(v * 1000, 2) for v in ob.location))
zmin = min((ob.matrix_world @ v.co).z for ob in parts for v in ob.data.vertices)
print("tip z (mm) =", round(zmin * 1000, 4))

# ------------------------------------------------------------------ studio + render
sc = lib.setup_render(1600, 1000, SAMPLES)
FLOOR_Z = -0.012
bd = lib.sweep_backdrop(FLOOR_Z, size=2.0, back=0.45, height=1.2, radius=0.3)
lib.area_light("Key", (-0.30, -0.32, 0.38), (0.06, 0.0, 0.0), 3.2, 0.45, 0.3, color=(1.0, 0.97, 0.93))
lib.area_light("Fill", (0.45, -0.25, 0.15), (0.06, 0, 0), 0.8, 0.6, 0.4, color=(0.92, 0.95, 1.0))
lib.area_light("Rim", (0.10, 0.40, 0.22), (0.06, 0, 0), 5.0, 0.7, 0.10)
lib.area_light("Top", (0.06, 0.0, 0.6), (0.06, 0, 0), 1.0, 0.6)

# pose for the render: pen lying diagonally, buttons toward the camera, floating above the floor
axis = Vector((1.0, 0.28, 0.10)).normalized()
btn_dir = Vector((0.0, -0.75, 0.66))
btn_dir = (btn_dir - axis * btn_dir.dot(axis)).normalized()
third_ax = axis.cross(btn_dir)
pose = Matrix((btn_dir, third_ax, axis)).transposed().to_4x4()   # columns: X->btn, Y->third, Z->axis
pose.translation = Vector((-0.012, -0.012, 0.0))
center = pose @ Vector((0, 0, 0.08))
cam = lib.camera("Cam_Hero", center + Vector((-0.02, -0.40, 0.22)), center + Vector((0, 0, -0.004)), lens=85)


def render(camobj, path):
    sc.camera = camobj
    sc.render.filepath = path
    bpy.ops.render.render(write_still=True)


if RENDER:
    root.matrix_world = pose
    render(cam, os.path.join(HERE, "propen3_render.png"))
root.matrix_world = Matrix.Identity(4)

# bake the Y-up frame into children (see build_ptk670.py)
RC = Matrix.Rotation(math.radians(-90), 4, 'X')
for ch in root.children:
    ch.data.transform(RC)
    ch.location = (RC @ Vector((*ch.location, 1.0))).xyz
root.rotation_euler = (math.radians(90), 0, 0)

bpy.ops.wm.save_as_mainfile(filepath=os.path.join(HERE, "propen3.blend"))

for o in bpy.context.view_layer.objects:
    o.select_set(False)
root.select_set(True)
for ch in root.children:
    ch.select_set(True)
bpy.context.view_layer.objects.active = root
bpy.ops.wm.usd_export(
    filepath=os.path.join(HERE, "propen3.usdz"),
    selected_objects_only=True,
    export_materials=True,
    generate_preview_surface=True,
    export_normals=True,
    export_uvmaps=True,
    export_lights=False,
    export_cameras=False,
    convert_world_material=False,
    triangulate_meshes=True,
    evaluation_mode='RENDER',
    convert_orientation=True,
    export_global_forward_selection='NEGATIVE_Z',
    export_global_up_selection='Y',
    merge_parent_xform=True,
    root_prim_path="",
    export_custom_properties=False,
)
print("DONE")
