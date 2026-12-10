"""Reusable parts for the parametric device models (build_device.py).

The geometry and materials are the ones of build_ptk670.py / build_propen3.py (same matte grain,
ring segments, ribbed dials, nib cone, stadium side switches), turned into functions so that every
Wacom model shares one visual language. build_ptk670.py and build_propen3.py are left untouched:
their USDZ files stay byte-identical.

Frames: tablets are built Z-up with the far (control/cable) edge toward +Y; pens Z-up with the nib
at the origin and the side switches toward +X. `export()` bakes the app's Y-up frame into the
children exactly like the original scripts.
"""
import math

import bmesh
import bpy
from mathutils import Matrix, Vector

import lib
from lib import MM


# ---------------------------------------------------------------- materials
def add_speckle(mat, spot_scale=2000.0, density=0.3, pit_depth=0.00005, light=(0.006, 0.006, 0.006)):
    """Render-only sand grain (copied from build_ptk670.py); USD keeps the plain matte base colour."""
    nt = mat.node_tree
    bsdf = nt.nodes.get("Principled BSDF")
    tc = nt.nodes.new("ShaderNodeTexCoord")
    vor = nt.nodes.new("ShaderNodeTexVoronoi")
    vor.inputs["Scale"].default_value = spot_scale
    vor.inputs["Randomness"].default_value = 1.0
    nt.links.new(tc.outputs["Object"], vor.inputs["Vector"])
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
    nz = nt.nodes.new("ShaderNodeTexNoise")
    nz.inputs["Scale"].default_value = 16000.0
    nt.links.new(tc.outputs["Object"], nz.inputs["Vector"])
    hsum = nt.nodes.new("ShaderNodeMath"); hsum.operation = 'MULTIPLY_ADD'
    nt.links.new(spot.outputs[0], hsum.inputs[0]); hsum.inputs[1].default_value = -1.0
    nt.links.new(nz.outputs["Fac"], hsum.inputs[2])
    bp = nt.nodes.new("ShaderNodeBump")
    bp.inputs["Strength"].default_value = 0.9
    bp.inputs["Distance"].default_value = pit_depth
    nt.links.new(hsum.outputs[0], bp.inputs["Height"])
    nt.links.new(bp.outputs["Normal"], bsdf.inputs["Normal"])


def tablet_materials(spec):
    col = spec.get("colors", {})
    body = tuple(col.get("body", (0.024, 0.024, 0.026)))
    key = tuple(col.get("key", (0.026, 0.026, 0.028)))
    M = {
        "body": lib.principled("Tablet_Matte_Grain", body, rough=0.62, rough_noise=0.05, noise_scale=9000),
        "sheet": lib.principled("Drawing_SoftTouch", tuple(col.get("sheet", (0.022, 0.022, 0.023))), rough=0.78, spec=0.35,
                                bump=0.25, bump_scale=6000),
        "key": lib.principled("ExpressKey_Plastic", key, rough=0.4, rough_noise=0.02, noise_scale=4000),
        "dial": lib.principled("Dial_Plastic", key, rough=0.45, rough_noise=0.02, noise_scale=4000),
        "ring": lib.principled("TouchRing_Satin", tuple(col.get("ring", key)), rough=0.3),
        "well": lib.principled("Well_Dark", (0.006, 0.006, 0.006), rough=0.6),
        "metal": lib.principled("Port_Metal", (0.55, 0.55, 0.57), rough=0.28, metallic=1.0),
        "port": lib.principled("Port_Insulator", (0.01, 0.01, 0.01), rough=0.5),
        "led": lib.principled("Status_LED", (0.45, 0.47, 0.5), rough=0.15, spec=0.8),
        "mark": lib.principled("Corner_Mark", tuple(col.get("mark", (0.11, 0.11, 0.115))), rough=0.55),
        "rubber": lib.principled("Foot_Rubber", (0.02, 0.02, 0.02), rough=0.9),
        "logo": lib.principled("Logo_Gloss", tuple(col.get("logo", (0.02, 0.02, 0.021))), rough=0.15),
        "accent": lib.principled("Accent", tuple(col.get("accent", (0.5, 0.5, 0.52))), rough=0.35),
        # pen display glass: etched (anti-glare) black glass with a cool cast. No emission: the app resets
        # emission when it highlights a part, so the screen must read as glass by its base colour alone.
        "glass": lib.principled("Display_Glass", tuple(col.get("glass", (0.03, 0.036, 0.05))), rough=0.22, spec=0.6),
    }
    if spec.get("speckle", True):
        add_speckle(M["body"])
    return M


# ---------------------------------------------------------------- tablet body
def wedge_body(W, D, t_back, t_front, corners, mat, bevel=1.4 * MM):
    """Flat top at z = t_back/2; bottom rises from t_back (far edge, +Y) to t_front (front edge)."""
    ztop = t_back / 2
    y1 = D / 2
    body = lib.prism("Body", lib.rounded_rect(-W / 2, -D / 2, W / 2, D / 2, corners, seg=12), -t_back / 2, ztop, [mat])
    for v in body.data.vertices:
        if v.co.z < 0:
            v.co.z = -t_back / 2 + (t_back - t_front) * (y1 - v.co.y) / D
    lib.bevel(body, bevel, segments=6, angle=30)
    return body, ztop


def bottom_z(spec, y):
    b = spec["body"]
    T, F, D = b["t_back"] * MM, b.get("t_front", b["t_back"]) * MM, b["d"] * MM
    return -T / 2 + (T - F) * (D / 2 - y) / D


def well_profile(r, floor, ztop, lip=0.15 * MM):
    return [(0, floor), (r, floor), (r, ztop - lip), (r + lip, ztop), (r + lip + 2 * MM, ztop + 2 * MM), (0, ztop + 2 * MM)]


def rect_well(x, y, w, h, rad, floor, ztop, gap):
    bm = bmesh.new()
    lib.prism_bm(bm, lib.rounded_rect(x - w / 2 - gap, y - h / 2 - gap, x + w / 2 + gap, y + h / 2 + gap, (rad + gap,) * 4, 8),
                 floor, ztop + 2 * MM)
    return bm


# ---------------------------------------------------------------- ExpressKey ring (PTK-x70)
DIRS = [("Top", 90), ("Right", 0), ("Bottom", 270), ("Left", 180)]


def key_ring(prefix, c, R, ztop, mat):
    """Four 45-degree segments around a centre button: the PTK-670 geometry, parametrised by radius."""
    SEG_RO = R + 0.2 * MM
    CEN_R = 0.365 * R
    SEG_RI = CEN_R + 0.3 * MM
    GAP = 0.26 * MM
    SEG_TOP = ztop + 0.15 * MM
    DISH = 0.3 * MM
    BAND_R0, BAND_R1 = 0.56 * R, 0.8 * R
    SEG_BOT = ztop - 1.5 * MM
    CEN_TOP = SEG_TOP - DISH + 0.14 * MM
    CEN_BOT = SEG_BOT
    NA, NS = 72, 40

    def seg_profile(r):
        t = min(1.0, max(0.0, (r - BAND_R0) / (BAND_R1 - BAND_R0)))
        t = t * t * (3 - 2 * t)
        return SEG_TOP - DISH * (1 - t)

    def sector_outline(ang, inset):
        ri, ro, g = SEG_RI + inset, SEG_RO - inset, GAP + 2 * inset
        a0 = math.radians(ang)
        do, di = math.asin((g / 2) / ro), math.asin((g / 2) / ri)
        h = math.radians(45)
        pts = []
        for i in range(NA + 1):
            a = a0 - h + do + (2 * (h - do)) * i / NA
            pts.append((c[0] + ro * math.cos(a), c[1] + ro * math.sin(a)))
        p_out = pts[-1]
        a = a0 + h - di
        p_in = (c[0] + ri * math.cos(a), c[1] + ri * math.sin(a))
        for i in range(1, NS):
            f = i / NS
            pts.append((p_out[0] + (p_in[0] - p_out[0]) * f, p_out[1] + (p_in[1] - p_out[1]) * f))
        for i in range(NA + 1):
            a = a0 + h - di - (2 * (h - di)) * i / NA
            pts.append((c[0] + ri * math.cos(a), c[1] + ri * math.sin(a)))
        p_in2 = pts[-1]
        a = a0 - h + do
        p_out2 = (c[0] + ro * math.cos(a), c[1] + ro * math.sin(a))
        for i in range(1, NS):
            f = i / NS
            pts.append((p_in2[0] + (p_out2[0] - p_in2[0]) * f, p_in2[1] + (p_out2[1] - p_in2[1]) * f))
        return pts

    EDGE = [(0.0, None), (0.0, -0.16 * MM), (0.04 * MM, -0.05 * MM), (0.1 * MM, -0.012 * MM), (0.18 * MM, 0.0)]
    out = []
    for dname, ang in DIRS:
        max_in = 0.47 * (SEG_RO - SEG_RI)
        steps = list(EDGE) + [(0.18 * MM + (max_in - 0.18 * MM) * i / 24, 0.0) for i in range(1, 25)]
        loops = []
        for d, dz in steps:
            loops.append([(x, y, SEG_BOT if dz is None else seg_profile(math.hypot(x - c[0], y - c[1])) + dz)
                          for (x, y) in sector_outline(ang, d)])
        bm = bmesh.new()
        vl = lib.loft_bm(bm, loops, cap_end=False)[-1]
        outer, side1 = vl[0:NA + 1], vl[NA + 1:NA + NS]
        inner, side2 = vl[NA + NS:NA + NS + NA + 1], vl[NA + NS + NA + 1:]
        inner_rev = list(reversed(inner))
        for i in range(NA):
            bm.faces.new((outer[i], outer[i + 1], inner_rev[i + 1], inner_rev[i]))
        bm.faces.new([outer[-1]] + list(side1) + [inner[0]])
        bm.faces.new([inner[-1]] + list(side2) + [outer[0]])
        bmesh.ops.triangulate(bm, faces=[f for f in bm.faces if len(f.verts) > 4])
        bmesh.ops.recalc_face_normals(bm, faces=bm.faces)
        seg = lib.obj_from_bm(f"{prefix}_{dname}", bm, [mat])
        lib.smooth(seg, 40)
        out.append(seg)
    rr = 0.2 * MM
    prof = [(0, CEN_BOT), (CEN_R, CEN_BOT), (CEN_R, CEN_TOP - rr)]
    for i in range(1, 9):
        a = math.pi / 2 * i / 8
        prof.append((CEN_R - rr + rr * math.cos(a), CEN_TOP - rr + rr * math.sin(a)))
    prof += [(CEN_R * 0.6, CEN_TOP - 0.005 * MM), (0, CEN_TOP - 0.01 * MM)]
    cen = lib.lathe(f"{prefix}_Center", prof, 160, [mat])
    cen.location = (c[0], c[1], 0)
    lib.smooth(cen, 35)
    out.append(cen)
    return out


def ring_well_cutter(c, R, ztop):
    w = lib.lathe("well", well_profile(R + 0.48 * MM, ztop - 1.6 * MM, ztop, 0.05 * MM), 160)
    w.location = (c[0], c[1], 0)
    return w


# ---------------------------------------------------------------- dial (PTK-x70)
def tapered_capsule(w0, w1, L, n=8):
    r0, r1 = w0 / 2, w1 / 2
    pts = []
    for i in range(n + 1):
        a = math.pi * i / n
        pts.append((r1 * math.cos(a), L / 2 - r1 + r1 * math.sin(a)))
    for i in range(n + 1):
        a = math.pi + math.pi * i / n
        pts.append((r0 * math.cos(a), -L / 2 + r0 + r0 * math.sin(a)))
    return pts


def dial(name, c, R, ztop, mat, ribs=36):
    DIAL_R = R + 0.15 * MM
    BASE_TOP = ztop + 0.12 * MM
    RIB_H = 0.34 * MM
    BOT = ztop - 1.2 * MM
    er = 0.16 * MM
    prof = [(0, BOT), (DIAL_R, BOT), (DIAL_R, BASE_TOP - er)]
    for i in range(1, 7):
        a = math.pi / 2 * i / 6
        prof.append((DIAL_R - er + er * math.cos(a), BASE_TOP - er + er * math.sin(a)))
    prof += [(0.62 * DIAL_R, BASE_TOP), (0.56 * DIAL_R, BASE_TOP - 0.02 * MM), (0.4 * DIAL_R, BASE_TOP - 0.06 * MM),
             (0.2 * DIAL_R, BASE_TOP - 0.08 * MM), (0, BASE_TOP - 0.085 * MM)]
    d = lib.lathe(name, prof, 288, [mat])
    parts = []
    L0, L1 = 0.64 * DIAL_R, 0.95 * DIAL_R
    Lr, rc = L1 - L0, (L0 + L1) / 2
    W0, W1 = 0.55 * MM * R / (13.22 * MM), 0.85 * MM * R / (13.22 * MM)
    for i in range(ribs):
        a = 2 * math.pi * i / ribs + math.pi / 2
        ca, sa = math.cos(a), math.sin(a)
        bm = bmesh.new()
        loops = []
        for inset, h in ((0.0, -0.06 * MM), (0.0, 0.16 * MM), (0.06 * MM, 0.26 * MM), (0.14 * MM, 0.32 * MM), (0.22 * MM, RIB_H)):
            loops.append([(( rc + v) * ca - u * sa, (rc + v) * sa + u * ca, BASE_TOP + h)
                          for (u, v) in tapered_capsule(W0 - 2 * inset, W1 - 2 * inset, Lr - 2 * inset)])
        lib.loft_bm(bm, loops)
        bmesh.ops.recalc_face_normals(bm, faces=bm.faces)
        rib = lib.obj_from_bm("rib", bm, [mat])
        lib.smooth(rib, 50)
        parts.append(rib)
    lib.join(d, parts)
    lib.smooth(d, 50)
    d.location = (c[0], c[1], 0)
    return d


def dial_well_cutter(c, R, ztop):
    w = lib.lathe("well", well_profile(R + 0.35 * MM, ztop - 0.4 * MM, ztop, 0.08 * MM), 160)
    w.location = (c[0], c[1], 0)
    return w


# ---------------------------------------------------------------- ExpressKey (rectangular / rounded)
def express_key(name, x, y, w, h, rad, ztop, mat, raise_=0.35 * MM, dish=0.12 * MM, ridge=False):
    """Rounded key cap in its own well: flat band that rolls into a shallow dish (same rounded edge as the
    ring segments). `ridge` adds the small tactile bump some keys have."""
    bot = ztop - 1.4 * MM
    top = ztop + raise_
    loops = []
    insets = [(0.0, None), (0.0, -0.22 * MM), (0.05 * MM, -0.07 * MM), (0.12 * MM, -0.02 * MM), (0.22 * MM, 0.0)]
    n = 12
    for i in range(1, n + 1):
        insets.append((0.22 * MM + (min(w, h) * 0.42 - 0.22 * MM) * i / n, -dish * math.sin(math.pi / 2 * i / n)))
    for d, dz in insets:
        r = max(rad - d, 0.05 * MM)
        pts = lib.rounded_rect(x - w / 2 + d, y - h / 2 + d, x + w / 2 - d, y + h / 2 - d, (r,) * 4, 8)
        loops.append([(px, py, bot if dz is None else top + dz) for (px, py) in pts])
    bm = bmesh.new()
    lib.loft_bm(bm, loops)
    bmesh.ops.triangulate(bm, faces=[f for f in bm.faces if len(f.verts) > 4])
    bmesh.ops.recalc_face_normals(bm, faces=bm.faces)
    k = lib.obj_from_bm(name, bm, [mat])
    if ridge:
        bump = lib.prism("ridge", lib.rounded_rect(x - w * 0.18, y - 0.4 * MM, x + w * 0.18, y + 0.4 * MM, (0.4 * MM,) * 4, 6),
                         top - dish - 0.05 * MM, top - dish + 0.25 * MM, [mat])
        lib.bevel(bump, 0.15 * MM, 3, 30)
        lib.join(k, [bump])
    lib.smooth(k, 40)
    return k


# ---------------------------------------------------------------- Touch Ring (PTH-x60)
def touch_ring(name, c, r_in, r_out, ztop, mat, led_mat, leds=4):
    """Flat, slightly recessed capacitive ring (satin) with the four mode LEDs just outside it."""
    top = ztop - 0.25 * MM
    prof = [(r_in, ztop - 1.2 * MM), (r_out, ztop - 1.2 * MM), (r_out, top - 0.1 * MM), (r_out - 0.1 * MM, top),
            (r_in + 0.1 * MM, top), (r_in, top - 0.1 * MM), (r_in, ztop - 1.2 * MM)]
    bm = bmesh.new()
    seg = 192
    rings = [[bm.verts.new((r * math.cos(2 * math.pi * i / seg), r * math.sin(2 * math.pi * i / seg), z)) for i in range(seg)]
             for (r, z) in prof]
    for a, b in zip(rings[:-1], rings[1:]):
        for i in range(seg):
            j = (i + 1) % seg
            bm.faces.new((a[i], a[j], b[j], b[i]))
    bmesh.ops.remove_doubles(bm, verts=bm.verts, dist=1e-7)
    bmesh.ops.recalc_face_normals(bm, faces=bm.faces)
    ring = lib.obj_from_bm(name, bm, [mat])
    lib.smooth(ring, 40)
    dots = []
    for i in range(leds):
        a = math.pi / 2 - 2 * math.pi * i / leds - math.pi / 4
        rr = r_out + 1.6 * MM
        dot = lib.prism("led", lib.circle_pts(rr * math.cos(a), rr * math.sin(a), 0.45 * MM, 16), ztop - 0.3 * MM, ztop + 0.01 * MM)
        lib.assign_material(dot, led_mat)
        dots.append(dot)
    ring.data.materials.append(led_mat)
    lib.join(ring, dots)
    ring.location = (c[0], c[1], 0)
    return ring


def round_button(name, c, r, ztop, mat, raise_=0.25 * MM):
    rr = min(0.25 * MM, r * 0.3)
    top = ztop + raise_
    prof = [(0, ztop - 1.2 * MM), (r, ztop - 1.2 * MM), (r, top - rr)]
    for i in range(1, 9):
        a = math.pi / 2 * i / 8
        prof.append((r - rr + rr * math.cos(a), top - rr + rr * math.sin(a)))
    prof += [(r * 0.6, top - 0.06 * MM), (0, top - 0.08 * MM)]
    b = lib.lathe(name, prof, 128, [mat])
    b.location = (c[0], c[1], 0)
    lib.smooth(b, 35)
    return b


# ---------------------------------------------------------------- pen helpers
def pen_materials(spec):
    col = spec.get("colors", {})
    return {
        "barrel": lib.principled("Barrel_Satin", tuple(col.get("barrel", (0.014, 0.014, 0.015))), rough=0.3,
                                 rough_noise=0.02, noise_scale=3000),
        "grip": lib.principled("Grip_SoftTouch", tuple(col.get("grip", (0.04, 0.04, 0.042))), rough=0.72, spec=0.4,
                               bump=0.2, bump_scale=9000),
        "button": lib.principled("SideSwitch", tuple(col.get("button", (0.03, 0.03, 0.032))), rough=0.42),
        "cone": lib.principled("Cone_Plastic", tuple(col.get("cone", (0.018, 0.018, 0.019))), rough=0.32),
        "nib": lib.principled("Nib_Standard", (0.05, 0.05, 0.052), rough=0.6),
        "dark": lib.principled("Recess_Dark", (0.008, 0.008, 0.008), rough=0.55),
        "accent": lib.principled("Pen_Accent", tuple(col.get("accent", (0.35, 0.36, 0.38))), rough=0.25,
                                 metallic=float(col.get("accent_metal", 0.0))),
        "eraser": lib.principled("Eraser", tuple(col.get("eraser", (0.03, 0.03, 0.032))), rough=0.6),
    }


def scale_mm(ob):
    ob.data.transform(Matrix.Scale(MM, 4))


# ---------------------------------------------------------------- export
def export(root, path):
    """Bake the Y-up frame into the children (as build_ptk670.py) and write USDZ (root hierarchy only)."""
    RC = Matrix.Rotation(math.radians(-90), 4, 'X')
    for ch in root.children:
        ch.data.transform(RC)
        ch.location = (RC @ Vector((*ch.location, 1.0))).xyz
    root.rotation_euler = (math.radians(90), 0, 0)
    for o in bpy.context.view_layer.objects:
        o.select_set(False)
    root.select_set(True)
    for ch in root.children:
        ch.select_set(True)
    bpy.context.view_layer.objects.active = root
    bpy.ops.wm.usd_export(
        filepath=path, selected_objects_only=True, export_materials=True, generate_preview_surface=True,
        export_normals=True, export_uvmaps=True, export_lights=False, export_cameras=False,
        convert_world_material=False, triangulate_meshes=True, evaluation_mode='RENDER', convert_orientation=True,
        export_global_forward_selection='NEGATIVE_Z', export_global_up_selection='Y', merge_parent_xform=True,
        root_prim_path="", export_custom_properties=False,
    )
