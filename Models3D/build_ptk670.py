"""Wacom Intuos Pro M (2025, PTK-670) model.

Run: /Applications/Blender.app/Contents/MacOS/Blender -b -P build_ptk670.py [-- --no-render]

Real dimensions (Wacom spec page): 291 x 206 mm, 4-7 mm thick, active area 263 x 148 mm.
Layout proportions come from Wacom's own top-view artwork (Orochi_M.pdf, 1500 px basis):
body x 60..1446.5, y 258..1239.5 -> 1386.5 px == 291 mm (0.20988 mm/px; 981.5 px == 206 mm).

Blender frame: Z up, control strip toward +Y. USD export converts to Y-up with the strip
toward -Z and the user's front edge toward +Z.
"""
import math
import os
import sys

import bpy
import bmesh
from mathutils import Vector

HERE = os.path.dirname(os.path.abspath(__file__))
sys.path.insert(0, HERE)
import lib  # noqa: E402
from lib import MM  # noqa: E402

ARGS = sys.argv[sys.argv.index("--") + 1:] if "--" in sys.argv else []
RENDER = "--no-render" not in ARGS
SAMPLES = 256 if "--final" in ARGS else 96

# ------------------------------------------------------------------ dimensions
W, D = 291 * MM, 206 * MM
T_BACK, T_FRONT = 7.0 * MM, 4.0 * MM
S = W / 1386.5                       # metres per artwork px (1500 basis)
CX, CY = 753.25, 748.75              # artwork centre of the body
ZTOP = T_BACK / 2                    # flat top surface (drawing plane)


def P(px, py):
    """Artwork pixel (1500 basis) -> Blender XY (metres)."""
    return ((px - CX) * S, -(py - CY) * S)


R = 63 * S                           # ring / dial radius (13.22 mm)
LRING, LDIAL, RDIAL, RRING = P(400, 333), P(555, 333), P(955, 333), P(1105, 333)
WELL_R = R + 0.2 * MM + 0.28 * MM      # ring well: single ~0.28 mm gap around the segments
WELL_DEPTH = 1.6 * MM
FLOOR = ZTOP - WELL_DEPTH

# drawing sheet (texture sheet) rect and active-area corner marks from the artwork
SHEET = (P(70, 1230)[0], P(70, 1230)[1], P(1438, 410)[0], P(1438, 410)[1])
ACTIVE = (P(126.4, 1172.8), P(1380.3, 467.3))   # 263 x 148 mm

lib.reset_scene()

# ------------------------------------------------------------------ materials
M = {
    # matte black with a fine sand/speckle grain (grain is render-only bump; USD gets the base values)
    "body": lib.principled("Tablet_Matte_Grain", (0.024, 0.024, 0.026), rough=0.62, rough_noise=0.05, noise_scale=9000),
    "sheet": lib.principled("Drawing_SoftTouch", (0.022, 0.022, 0.023), rough=0.78, spec=0.35,
                            bump=0.25, bump_scale=6000),
    "key": lib.principled("ExpressKey_Plastic", (0.026, 0.026, 0.028), rough=0.4, rough_noise=0.02, noise_scale=4000),
    "dial": lib.principled("Dial_Plastic", (0.026, 0.026, 0.028), rough=0.45, rough_noise=0.02, noise_scale=4000),
    "well": lib.principled("Well_Dark", (0.006, 0.006, 0.006), rough=0.6),
    "metal": lib.principled("Port_Metal", (0.55, 0.55, 0.57), rough=0.28, metallic=1.0),
    "port": lib.principled("Port_Insulator", (0.01, 0.01, 0.01), rough=0.5),
    "led": lib.principled("Status_LED", (0.45, 0.47, 0.5), rough=0.15, spec=0.8),
    "mark": lib.principled("Corner_Mark", (0.11, 0.11, 0.115), rough=0.55),
    "rubber": lib.principled("Foot_Rubber", (0.02, 0.02, 0.02), rough=0.9),
    "logo": lib.principled("Logo_Gloss", (0.02, 0.02, 0.021), rough=0.15),
}



def add_speckle(mat, spot_scale=2000.0, density=0.3, pit_depth=0.00005, light=(0.006, 0.006, 0.006)):
    """Sparse sand/speckle grain like the real strip (photo): small pits plus a few lighter flecks.
    Render-only (Blender); the USD preview surface keeps the plain matte base colour."""
    nt = mat.node_tree
    bsdf = nt.nodes.get("Principled BSDF")
    tc = nt.nodes.new("ShaderNodeTexCoord")
    vor = nt.nodes.new("ShaderNodeTexVoronoi")
    vor.inputs["Scale"].default_value = spot_scale
    vor.inputs["Randomness"].default_value = 1.0
    nt.links.new(tc.outputs["Object"], vor.inputs["Vector"])
    # spot = (cell random > density) * (distance small)
    sep = nt.nodes.new("ShaderNodeSeparateColor")
    nt.links.new(vor.outputs["Color"], sep.inputs["Color"])
    gt = nt.nodes.new("ShaderNodeMath"); gt.operation = 'GREATER_THAN'
    gt.inputs[1].default_value = density
    nt.links.new(sep.outputs[0], gt.inputs[0])
    rad = nt.nodes.new("ShaderNodeMapRange")
    rad.inputs["From Min"].default_value = 0.16
    rad.inputs["From Max"].default_value = 0.36
    rad.inputs["To Min"].default_value = 1.0
    rad.inputs["To Max"].default_value = 0.0
    nt.links.new(vor.outputs["Distance"], rad.inputs["Value"])
    spot = nt.nodes.new("ShaderNodeMath"); spot.operation = 'MULTIPLY'
    nt.links.new(gt.outputs[0], spot.inputs[0]); nt.links.new(rad.outputs["Result"], spot.inputs[1])
    # fine background grain
    nz = nt.nodes.new("ShaderNodeTexNoise")
    nz.inputs["Scale"].default_value = 16000.0
    nz.inputs["Detail"].default_value = 3.0
    nt.links.new(tc.outputs["Object"], nz.inputs["Vector"])
    hsum = nt.nodes.new("ShaderNodeMath"); hsum.operation = 'MULTIPLY_ADD'
    nt.links.new(spot.outputs[0], hsum.inputs[0]); hsum.inputs[1].default_value = -1.0
    nt.links.new(nz.outputs["Fac"], hsum.inputs[2])
    bp = nt.nodes.new("ShaderNodeBump")
    bp.inputs["Strength"].default_value = 0.9
    bp.inputs["Distance"].default_value = pit_depth
    nt.links.new(hsum.outputs[0], bp.inputs["Height"])
    nt.links.new(bp.outputs["Normal"], bsdf.inputs["Normal"])
    # lighter flecks on a different subset of cells
    gt2 = nt.nodes.new("ShaderNodeMath"); gt2.operation = 'LESS_THAN'
    gt2.inputs[1].default_value = 0.2
    nt.links.new(sep.outputs[1], gt2.inputs[0])
    fl = nt.nodes.new("ShaderNodeMath"); fl.operation = 'MULTIPLY'
    nt.links.new(gt2.outputs[0], fl.inputs[0]); nt.links.new(rad.outputs["Result"], fl.inputs[1])
    mix = nt.nodes.new("ShaderNodeMix"); mix.data_type = 'RGBA'
    nt.links.new(fl.outputs[0], mix.inputs["Factor"])
    mix.inputs["A"].default_value = bsdf.inputs["Base Color"].default_value
    mix.inputs["B"].default_value = (*light, 1.0)
    # a few lighter flecks as well (photo shows both dark and light grains)
    lt = nt.nodes.new("ShaderNodeMath"); lt.operation = 'LESS_THAN'
    lt.inputs[1].default_value = 0.07
    nt.links.new(sep.outputs[2], lt.inputs[0])
    lf = nt.nodes.new("ShaderNodeMath"); lf.operation = 'MULTIPLY'
    nt.links.new(lt.outputs[0], lf.inputs[0]); nt.links.new(rad.outputs["Result"], lf.inputs[1])
    mix2 = nt.nodes.new("ShaderNodeMix"); mix2.data_type = 'RGBA'
    nt.links.new(lf.outputs[0], mix2.inputs["Factor"])
    nt.links.new(mix.outputs["Result"], mix2.inputs["A"])
    mix2.inputs["B"].default_value = (0.042, 0.042, 0.044, 1.0)
    nt.links.new(mix2.outputs["Result"], bsdf.inputs["Base Color"])


add_speckle(M["body"])

# ------------------------------------------------------------------ root
root = lib.link(bpy.data.objects.new("Tablet", None))
root.empty_display_type = 'PLAIN_AXES'
root.empty_display_size = 0.05

# ------------------------------------------------------------------ Body
x0, x1, y0, y1 = -W / 2, W / 2, -D / 2, D / 2
outline = lib.rounded_rect(x0, y0, x1, y1, (5 * MM, 5 * MM, 2.2 * MM, 2.2 * MM), seg=12)
body = lib.prism("Body", outline, -T_BACK / 2, ZTOP, [M["body"]])
# wedge: bottom rises from 7 mm thickness at the back to 4 mm at the front edge (top kept flat)
for v in body.data.vertices:
    if v.co.z < 0:
        t = (y1 - v.co.y) / D          # 0 at back, 1 at front
        v.co.z = -T_BACK / 2 + (T_BACK - T_FRONT) * t
lib.bevel(body, 1.4 * MM, segments=6, angle=30)

cut_bm = bmesh.new()
# drawing-sheet recess (0.4 mm)
sheet_poly = lib.rounded_rect(*SHEET, (1.6 * MM,) * 4, seg=8)
lib.prism_bm(cut_bm, sheet_poly, ZTOP - 0.4 * MM, ZTOP + 2 * MM)
# micro-perforation dots near the back edge (from artwork, x 1215..1236, y 266..281)
for (px, py) in [(1216, 267), (1226, 267), (1236, 267), (1216, 274), (1226, 274), (1216, 281)]:
    lib.prism_bm(cut_bm, lib.circle_pts(*P(px, py), 0.55 * MM, 16), ZTOP - 0.35 * MM, ZTOP + 1 * MM)
cut_main = lib.obj_from_bm("cut_main", cut_bm, [M["well"]])
lib.boolean(body, cut_main)
lib.remove(cut_main)

# control wells. Rings: well radius R+0.35 mm, floor hidden (gives the dark key gaps).
# Dials: tight well (0.2 mm gap) only 0.4 mm deep - the dial sits nearly flush.
DIAL_R = R + 0.15 * MM
DIAL_WELL_R = DIAL_R + 0.2 * MM
DIAL_FLOOR = ZTOP - 0.4 * MM


def well_profile(r, floor, lip=0.15 * MM):
    return [(0, floor), (r, floor), (r, ZTOP - lip), (r + lip, ZTOP),
            (r + lip + 2 * MM, ZTOP + 2 * MM), (0, ZTOP + 2 * MM)]


wells = []
for c, prof_w in ((LRING, well_profile(WELL_R, FLOOR, 0.05 * MM)), (RRING, well_profile(WELL_R, FLOOR, 0.05 * MM)),
                  (LDIAL, well_profile(DIAL_WELL_R, DIAL_FLOOR, 0.08 * MM)),
                  (RDIAL, well_profile(DIAL_WELL_R, DIAL_FLOOR, 0.08 * MM))):
    w = lib.lathe("well", prof_w, 160, [M["well"]])
    w.location = (c[0], c[1], 0)
    wells.append(w)
# thin straight groove separating the control strip from the active area (strip side of the sheet edge)
gbm = bmesh.new()
lib.prism_bm(gbm, [(SHEET[0] + 0.6 * MM, SHEET[3]), (SHEET[2] - 0.6 * MM, SHEET[3]),
                   (SHEET[2] - 0.6 * MM, SHEET[3] + 0.28 * MM), (SHEET[0] + 0.6 * MM, SHEET[3] + 0.28 * MM)],
             ZTOP - 0.45 * MM, ZTOP + 1 * MM)
wells.append(lib.obj_from_bm("strip_groove", gbm, [M["well"]]))
lib.join(wells[0], wells[1:])
lib.boolean(body, wells[0])
lib.remove(wells[0])

# USB-C receptacle in the back edge (artwork x 1374..1422.5 on the top edge)
usb_x = P(1398.25, 0)[0]
usb_bm = bmesh.new()
usb_out = [(usb_x + u, v) for (v, u) in lib.stadium(2.6 * MM, 8.4 * MM, 10)]   # (x,z) outline
# prism along Y: build in XZ then rotate
for (pts, yA, yB) in [(usb_out, y1 - 7.0 * MM, y1 + 2 * MM)]:
    poly = [(x, z) for (x, z) in pts]
    tmp = bmesh.new()
    lib.prism_bm(tmp, poly, yA, yB)
    for v in tmp.verts:  # (x, z_as_y, y_as_z) -> swap
        x, a, b = v.co
        v.co = (x, b, a)
    bmesh.ops.reverse_faces(tmp, faces=tmp.faces)
    me_tmp = bpy.data.meshes.new("tmp")
    tmp.to_mesh(me_tmp)
    tmp.free()
    usb_bm.from_mesh(me_tmp)
    bpy.data.meshes.remove(me_tmp)
usb_cut = lib.obj_from_bm("usb_cut", usb_bm, [M["metal"]])
lib.recalc(usb_cut)
lib.boolean(body, usb_cut)
lib.remove(usb_cut)

# --- add-on parts merged into Body
addons = []
# USB-C tongue
tongue = lib.prism("tongue", lib.rounded_rect(usb_x - 3.3 * MM, -0.35 * MM, usb_x + 3.3 * MM, 0.35 * MM,
                                             (0.2 * MM,) * 4, 4), 0, 1)
for v in tongue.data.vertices:  # map (x, z, y)
    x, a, b = v.co
    v.co = (x, (y1 - 6.9 * MM) + b * 5.6 * MM, a)
lib.recalc(tongue)
lib.assign_material(tongue, M["port"])
addons.append(tongue)
# metal shell lining inside the port opening (thin stadium tube)
shell_bm = bmesh.new()
outer = lib.stadium(2.6 * MM, 8.4 * MM, 10)
inner = lib.stadium(2.25 * MM, 8.05 * MM, 10)
yA, yB = y1 - 6.95 * MM, y1 - 0.25 * MM
loops = [[(usb_x + u, yA, v) for (v, u) in outer], [(usb_x + u, yB, v) for (v, u) in outer],
         [(usb_x + u, yB, v) for (v, u) in inner], [(usb_x + u, yA, v) for (v, u) in inner]]
lib.loft_bm(shell_bm, loops + [loops[0]], cap_start=False, cap_end=False)
bmesh.ops.remove_doubles(shell_bm, verts=shell_bm.verts, dist=1e-7)
shell = lib.obj_from_bm("shell", shell_bm, [M["metal"]])
lib.recalc(shell)
addons.append(shell)

# top-edge buttons protruding from the back edge (artwork x 1220..1249 and 1307..1348.5)
for (xa, xb) in [(1220, 1249), (1307, 1348.5)]:
    bx0, bx1 = P(xa, 0)[0], P(xb, 0)[0]
    btn = lib.prism("edge_btn", lib.rounded_rect(bx0, -1.1 * MM, bx1, 1.1 * MM, (0.9 * MM,) * 4, 6), 0, 1)
    for v in btn.data.vertices:  # (x, z, y)
        x, a, b = v.co
        v.co = (x, y1 - 1.0 * MM + b * 1.55 * MM, a + 0.4 * MM)
    lib.recalc(btn)
    lib.bevel(btn, 0.3 * MM, segments=3, angle=30)
    lib.assign_material(btn, M["key"])
    addons.append(btn)

# status LED (artwork dot at 1328, 333)
led = lib.prism("led", lib.circle_pts(*P(1328, 333), 0.55 * MM, 24), ZTOP - 0.5 * MM, ZTOP + 0.02 * MM)
lib.assign_material(led, M["led"])
addons.append(led)

# rubber feet (4) and a raised logo on the underside
for fx, fy in [(-0.122, 0.082), (0.122, 0.082), (-0.122, -0.082), (0.122, -0.082)]:
    zb = -T_BACK / 2 + (T_BACK - T_FRONT) * (y1 - fy) / D
    ft = lib.prism("foot", lib.rounded_rect(fx - 9 * MM, fy - 3 * MM, fx + 9 * MM, fy + 3 * MM, (2.9 * MM,) * 4, 6),
                   zb - 0.35 * MM, zb + 0.3 * MM)
    lib.bevel(ft, 0.2 * MM, 2, 30)
    lib.assign_material(ft, M["rubber"])
    addons.append(ft)

txt_cu = bpy.data.curves.new("logo_txt", 'FONT')
txt_cu.body = "wacom"
txt_cu.size = 16 * MM
txt_cu.align_x = 'CENTER'
txt_cu.align_y = 'CENTER'
txt_cu.extrude = 0.06 * MM
txt_ob = lib.link(bpy.data.objects.new("logo_txt", txt_cu))
dg = bpy.context.evaluated_depsgraph_get()
logo_me = bpy.data.meshes.new_from_object(txt_ob.evaluated_get(dg))
lib.remove(txt_ob)
logo = lib.link(bpy.data.objects.new("logo", logo_me))
zb_c = -T_BACK / 2 + (T_BACK - T_FRONT) * 0.5
k_slope = (T_BACK - T_FRONT) / D
for v in logo.data.vertices:
    x, y, z = v.co
    v.co = (-x, y, (zb_c - k_slope * y) - 0.06 * MM - z)   # mirrored so it reads from below
lib.recalc(logo)
lib.assign_material(logo, M["logo"])
addons.append(logo)


for a in addons:
    lib.smooth(a, 35)
lib.join(body, addons)
lib.smooth(body, 35)

# ------------------------------------------------------------------ ActiveArea (texture sheet)
clear = 0.12 * MM
sx0, sy0, sx1, sy1 = SHEET
sheet = lib.prism("ActiveArea", lib.rounded_rect(sx0 + clear, sy0 + clear, sx1 - clear, sy1 - clear,
                                                 (1.5 * MM,) * 4, 8),
                  ZTOP - 0.4 * MM, ZTOP - 0.04 * MM, [M["sheet"]])
lib.bevel(sheet, 0.12 * MM, 2, 30)
marks = []
(ax0, ay0), (ax1, ay1) = ACTIVE
for (mx, my) in [(ax0, ay0), (ax1, ay0), (ax1, ay1), (ax0, ay1)]:
    mk = lib.prism("mark", lib.circle_pts(mx, my, 0.45 * MM, 20), ZTOP - 0.06 * MM, ZTOP - 0.032 * MM)
    lib.assign_material(mk, M["mark"])
    marks.append(mk)
lib.join(sheet, marks)
lib.smooth(sheet, 35)

# ------------------------------------------------------------------ ExpressKey rings
# Matched to the user's close-up photo (ref/user_closeup_ref.png): no rim, one thin outer gap;
# four segments split by thin straight 45-degree gaps; each segment has a flat outer band
# (~0.76R..R) that rolls down into a dished inner zone around the centre button; flat centre
# button ~36.5% of the ring diameter, sitting slightly above the dish floor, with a thin gap.
SEG_RO = R + 0.2 * MM            # segments run to the ring's outer edge (no rim)
CEN_R = 0.365 * R                # centre button diameter = 36.5% of the ring diameter (photo)
SEG_RI = CEN_R + 0.3 * MM        # thin circular gap around the centre button
GAP = 0.26 * MM                  # straight diagonal gaps
SEG_TOP = ZTOP + 0.15 * MM       # outer flat band
DISH = 0.3 * MM                  # depth of the inner dished zone
BAND_R0, BAND_R1 = 0.56 * R, 0.8 * R   # dish -> outer band transition
# keep the (pinned) vertical centres of the original nodes: segments 3.075 mm, centre 3.025 mm
SEG_BOT = 2 * 3.075 * MM - SEG_TOP
CEN_TOP = SEG_TOP - DISH + 0.14 * MM
CEN_BOT = 2 * 3.025 * MM - CEN_TOP
DIRS = [("Top", 90), ("Right", 0), ("Bottom", 270), ("Left", 180)]
controls = []


def seg_profile(r):
    """Top-surface height of a segment at radius r (radial dish, smooth)."""
    t = min(1.0, max(0.0, (r - BAND_R0) / (BAND_R1 - BAND_R0)))
    t = t * t * (3 - 2 * t)
    return SEG_TOP - DISH * (1 - t)


def sector_outline(c, ang, inset, n_arc=72, n_side=40):
    """Annular sector with parallel-sided gaps, straight sides subdivided (so the dish can follow)."""
    ri, ro, g = SEG_RI + inset, SEG_RO - inset, GAP + 2 * inset
    a0 = math.radians(ang)
    do, di = math.asin((g / 2) / ro), math.asin((g / 2) / ri)
    h = math.radians(45)
    pts = []
    for i in range(n_arc + 1):                     # outer arc, CCW
        a = a0 - h + do + (2 * (h - do)) * i / n_arc
        pts.append((c[0] + ro * math.cos(a), c[1] + ro * math.sin(a)))
    p_out = pts[-1]
    a = a0 + h - di
    p_in = (c[0] + ri * math.cos(a), c[1] + ri * math.sin(a))
    for i in range(1, n_side):                     # side down to the inner arc
        f = i / n_side
        pts.append((p_out[0] + (p_in[0] - p_out[0]) * f, p_out[1] + (p_in[1] - p_out[1]) * f))
    for i in range(n_arc + 1):                     # inner arc, CW
        a = a0 + h - di - (2 * (h - di)) * i / n_arc
        pts.append((c[0] + ri * math.cos(a), c[1] + ri * math.sin(a)))
    p_in2 = pts[-1]
    a = a0 - h + do
    p_out2 = (c[0] + ro * math.cos(a), c[1] + ro * math.sin(a))
    for i in range(1, n_side):                     # side back up to the outer arc
        f = i / n_side
        pts.append((p_in2[0] + (p_out2[0] - p_in2[0]) * f, p_in2[1] + (p_out2[1] - p_in2[1]) * f))
    return pts


EDGE = [(0.0, None), (0.0, -0.16 * MM), (0.04 * MM, -0.05 * MM), (0.1 * MM, -0.012 * MM), (0.18 * MM, 0.0)]

for side, c in (("Left", LRING), ("Right", RRING)):
    for dname, ang in DIRS:
        max_in = 0.47 * (SEG_RO - SEG_RI)
        steps = [(d, dz) for d, dz in EDGE]
        for i in range(1, 25):
            steps.append((0.18 * MM + (max_in - 0.18 * MM) * i / 24, 0.0))
        loops = []
        for d, dz in steps:
            lp = []
            for (x, y) in sector_outline(c, ang, d):
                if dz is None:
                    z = SEG_BOT
                else:
                    z = seg_profile(math.hypot(x - c[0], y - c[1])) + dz
                lp.append((x, y, z))
            loops.append(lp)
        bm = bmesh.new()
        vloops = lib.loft_bm(bm, loops, cap_end=False)
        # close the top with a clean quad strip (outer arc <-> inner arc) instead of a sliver n-gon
        vl = vloops[-1]
        NA, NS = 72, 40
        outer = vl[0:NA + 1]
        side1 = vl[NA + 1:NA + NS]
        inner = vl[NA + NS:NA + NS + NA + 1]
        side2 = vl[NA + NS + NA + 1:]
        inner_rev = list(reversed(inner))
        for i in range(NA):
            bm.faces.new((outer[i], outer[i + 1], inner_rev[i + 1], inner_rev[i]))
        bm.faces.new([outer[-1]] + list(side1) + [inner[0]])
        bm.faces.new([inner[-1]] + list(side2) + [outer[0]])
        bmesh.ops.triangulate(bm, faces=[f for f in bm.faces if len(f.verts) > 4])
        bmesh.ops.recalc_face_normals(bm, faces=bm.faces)
        seg = lib.obj_from_bm(f"{side}Ring_{dname}", bm, [M["key"]])
        lib.smooth(seg, 40)
        # hidden retaining tab under the strip surface: keeps each segment's bounding-box centre exactly on
        # its pinned origin (the app may frame controls by bbox centre). It sits inside the body.
        import json as _json  # noqa: E402
        pin = _json.load(open(os.path.join(HERE, "pinned_centers.json")))[seg.name]
        ux, uy = math.cos(math.radians(ang)), math.sin(math.radians(ang))
        m = min((v.co.x - c[0]) * ux + (v.co.y - c[1]) * uy for v in seg.data.vertices)
        d_p = (pin[0] - c[0]) * ux + (pin[1] - c[1]) * uy
        r_need = 2 * d_p - m
        tab_poly = []
        for (a_, b_) in ((SEG_RO - 0.8 * MM, -2.0 * MM), (r_need, -2.0 * MM), (r_need, 2.0 * MM),
                         (SEG_RO - 0.8 * MM, 2.0 * MM)):
            tab_poly.append((c[0] + a_ * ux - b_ * uy, c[1] + a_ * uy + b_ * ux))
        tab = lib.prism("tab", tab_poly, SEG_BOT, SEG_BOT + 0.2 * MM, [M["key"]])
        lib.join(seg, [tab])
        controls.append(seg)
    rr = 0.2 * MM
    cen_prof = [(0, CEN_BOT), (CEN_R, CEN_BOT), (CEN_R, CEN_TOP - rr)]
    for i in range(1, 9):  # rounded top edge
        a = math.pi / 2 * i / 8
        cen_prof.append((CEN_R - rr + rr * math.cos(a), CEN_TOP - rr + rr * math.sin(a)))
    cen_prof += [(CEN_R * 0.6, CEN_TOP - 0.005 * MM), (0, CEN_TOP - 0.01 * MM)]   # flat, smooth
    cen = lib.lathe(f"{side}Ring_Center", cen_prof, 160, [M["key"]])
    cen.location = (c[0], c[1], 0)
    lib.smooth(cen, 35)
    controls.append(cen)

# ------------------------------------------------------------------ Dials
# Matched to the photo: flush disc in a tight well (thin dark gap), small rounded outer edge,
# 36 raised radial ribs (slightly tapered, rounded ends) from 0.68R to 0.95R, smooth and very
# slightly concave centre.
DIAL_BASE_TOP = ZTOP + 0.12 * MM
RIB_H = 0.34 * MM
DIAL_BOT = 2 * 3.525 * MM - (DIAL_BASE_TOP + RIB_H)       # keeps the pinned vertical centre
N_RIB = 36


def tapered_capsule(w0, w1, L, n=8):
    """Capsule along +v: end radius w0/2 at v=-L/2 (inner), w1/2 at v=+L/2 (outer). CCW in (u, v)."""
    r0, r1 = w0 / 2, w1 / 2
    pts = []
    for i in range(n + 1):
        a = math.pi * i / n                         # outer cap, from +u over the top to -u
        pts.append((r1 * math.cos(a), L / 2 - r1 + r1 * math.sin(a)))
    for i in range(n + 1):
        a = math.pi + math.pi * i / n               # inner cap
        pts.append((r0 * math.cos(a), -L / 2 + r0 + r0 * math.sin(a)))
    return pts


for name, c in (("LeftDial", LDIAL), ("RightDial", RDIAL)):
    er = 0.16 * MM
    prof = [(0, DIAL_BOT), (DIAL_R, DIAL_BOT), (DIAL_R, DIAL_BASE_TOP - er)]
    for i in range(1, 7):
        a = math.pi / 2 * i / 6
        prof.append((DIAL_R - er + er * math.cos(a), DIAL_BASE_TOP - er + er * math.sin(a)))
    prof += [(0.62 * DIAL_R, DIAL_BASE_TOP), (0.56 * DIAL_R, DIAL_BASE_TOP - 0.02 * MM),
             (0.4 * DIAL_R, DIAL_BASE_TOP - 0.06 * MM), (0.2 * DIAL_R, DIAL_BASE_TOP - 0.08 * MM),
             (0, DIAL_BASE_TOP - 0.085 * MM)]
    dial = lib.lathe(name, prof, 288, [M["dial"]])
    ribs = []
    L0, L1 = 0.64 * DIAL_R, 0.95 * DIAL_R
    Lr, rc = L1 - L0, (L0 + L1) / 2
    W0, W1 = 0.55 * MM, 0.85 * MM
    for i in range(N_RIB):
        a = 2 * math.pi * i / N_RIB + math.pi / 2
        ca, sa = math.cos(a), math.sin(a)
        bm = bmesh.new()
        loops = []
        for inset, h in ((0.0, -0.06 * MM), (0.0, 0.16 * MM), (0.06 * MM, 0.26 * MM), (0.14 * MM, 0.32 * MM),
                         (0.22 * MM, RIB_H)):
            loop = []
            for (u, v) in tapered_capsule(W0 - 2 * inset, W1 - 2 * inset, Lr - 2 * inset):
                t = rc + v
                loop.append((t * ca - u * sa, t * sa + u * ca, DIAL_BASE_TOP + h))
            loops.append(loop)
        lib.loft_bm(bm, loops)
        bmesh.ops.recalc_face_normals(bm, faces=bm.faces)
        rib = lib.obj_from_bm("rib", bm, [M["dial"]])
        lib.smooth(rib, 50)
        ribs.append(rib)
    lib.join(dial, ribs)
    lib.smooth(dial, 50)
    dial.location = (c[0], c[1], 0)
    controls.append(dial)

# ------------------------------------------------------------------ hierarchy + origins
# Origins are pinned to the node positions of the first release (pinned_centers.json, Blender
# Z-up build frame, metres) so the app's camera targets never move when geometry is refined.
import json  # noqa: E402
PINNED = json.load(open(os.path.join(HERE, "pinned_centers.json")))
for ob in [body, sheet] + controls:
    p = Vector(PINNED[ob.name])
    delta = p - ob.location
    ob.data.transform(__import__("mathutils").Matrix.Translation(-delta))
    ob.location = p
    ob.parent = root

ordered = ["LeftRing_Top", "LeftRing_Right", "LeftRing_Bottom", "LeftRing_Left", "LeftRing_Center",
           "RightRing_Top", "RightRing_Right", "RightRing_Bottom", "RightRing_Left", "RightRing_Center",
           "LeftDial", "RightDial", "ActiveArea", "Body"]
for nm in ordered:
    assert nm in bpy.data.objects, nm
    print("NODE", nm, tuple(round(v * 1000, 2) for v in bpy.data.objects[nm].location))

# ------------------------------------------------------------------ studio, renders
sc = lib.setup_render(1600, 1000, SAMPLES)
floor_z = -T_BACK / 2
bd = lib.sweep_backdrop(floor_z - 0.0001, size=2.0, back=0.55, height=1.2, radius=0.3)
key = lib.area_light("Key", (-0.42, -0.38, 0.55), (0, 0.02, 0), 5.0, 0.55, 0.4, color=(1.0, 0.97, 0.93))
fill = lib.area_light("Fill", (0.55, -0.25, 0.25), (0, 0, 0), 1.2, 0.7, 0.5, color=(0.92, 0.95, 1.0))
rim = lib.area_light("Rim", (0.15, 0.55, 0.32), (0, 0, 0), 7.0, 0.8, 0.12)
top = lib.area_light("Top", (0.0, 0.0, 0.85), (0, 0, 0), 1.6, 0.9)

cam = lib.camera("Cam_Hero", (-0.15, -0.415, 0.30), (0.004, -0.004, -0.012), lens=50)
# close-up framed like the user's reference photo: ring + dial, near top-down from the front,
# rolled so the strip runs down to the right (~18 deg)
cam_close_target = Vector(((LRING[0] + LDIAL[0]) / 2, LRING[1] + 0.5 * MM, ZTOP))
CLOSE_TILT, CLOSE_DIST, CLOSE_ROLL = math.radians(24), 0.165, math.radians(18)
cam_close_loc = cam_close_target + Vector((0.0, -math.sin(CLOSE_TILT), math.cos(CLOSE_TILT))) * CLOSE_DIST
cam_close = lib.camera("Cam_Closeup", cam_close_loc, cam_close_target, lens=85)
bpy.context.view_layer.update()
from mathutils import Matrix as _Mx  # noqa: E402
cam_close.matrix_world = cam_close.matrix_world @ _Mx.Rotation(CLOSE_ROLL, 4, 'Z')

# rest the wedge flat on the floor for the renders only (exported model stays level)
tilt = math.atan((T_BACK - T_FRONT) / D)


def render(camobj, path, w, h):
    sc.camera = camobj
    sc.render.resolution_x, sc.render.resolution_y = w, h
    sc.render.filepath = path
    bpy.ops.render.render(write_still=True)


if RENDER:
    zb_c = -T_BACK / 2 + (T_BACK - T_FRONT) * 0.5
    root.rotation_euler = (tilt, 0, 0)
    root.location = (0, 0, floor_z - (zb_c * math.cos(tilt) - 0.35 * MM))
    render(cam, os.path.join(HERE, "ptk670_render.png"), 1600, 1000)
    close_lt = lib.area_light("CloseupSoftbox", (cam_close_target.x - 0.10, cam_close_target.y + 0.16, 0.13),
                              cam_close_target, 1.1, 0.35, 0.25, color=(1.0, 0.98, 0.96))
    render(cam_close, os.path.join(HERE, "ptk670_closeup.png"), 1600, 1144)
    close_lt.hide_render = True
    root.rotation_euler = (0, 0, 0)
    root.location = (0, 0, 0)

# Bake the Y-up frame into the children so that, after the exporter's Z-up -> Y-up
# conversion (applied on the root), "Tablet" has an identity transform and every child's
# local axes are the app's axes (Y up, strip toward -Z).
from mathutils import Matrix  # noqa: E402
RC = Matrix.Rotation(math.radians(-90), 4, 'X')          # (x, y, z) -> (x, z, -y)
for ch in root.children:
    ch.data.transform(RC)
    ch.location = (RC @ Vector((*ch.location, 1.0))).xyz
root.rotation_euler = (math.radians(90), 0, 0)

sc.camera = cam
bpy.ops.wm.save_as_mainfile(filepath=os.path.join(HERE, "ptk670.blend"))

# ------------------------------------------------------------------ USDZ export (Tablet hierarchy only)
for o in bpy.context.view_layer.objects:
    o.select_set(False)
root.select_set(True)
for ch in root.children:
    ch.select_set(True)
bpy.context.view_layer.objects.active = root
bpy.ops.wm.usd_export(
    filepath=os.path.join(HERE, "ptk670.usdz"),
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
