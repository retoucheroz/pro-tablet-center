"""Parametric Wacom tablet / pen-display / pen model from device_specs.json.

Run:  blender -b -P build_device.py -- <id> [<id> ...] [--all] [--render]
      (ptk670 and propen3 have their own hand-tuned scripts and are skipped by --all)

Every model uses the parts and materials of build_ptk670.py / build_propen3.py (parts.py), so all
devices share one look. Spec units are millimetres; tablet coordinates: origin at the body centre,
x to the right, y toward the far (cable / control) edge. Pen: z from the nib tip along the axis.
Node names are the ones the app selects (TabletSpec.controls in DeviceModels.swift; tests check).
"""
import json
import math
import os
import sys

import bmesh
import bpy
from mathutils import Matrix, Vector

HERE = os.path.dirname(os.path.abspath(__file__))
sys.path.insert(0, HERE)
import lib  # noqa: E402
import parts  # noqa: E402
from lib import MM  # noqa: E402

ARGS = sys.argv[sys.argv.index("--") + 1:] if "--" in sys.argv else []
SPECS = json.load(open(os.path.join(HERE, "device_specs.json")))
RENDER = "--render" in ARGS


def P(x, y):
    return (x * MM, y * MM)


# ====================================================================== tablets / displays
def build_tablet(dev_id, spec):
    lib.reset_scene()
    M = parts.tablet_materials(spec)
    root = lib.link(bpy.data.objects.new("Tablet", None))
    b = spec["body"]
    W, D = b["w"] * MM, b["d"] * MM
    T, F = b["t_back"] * MM, b.get("t_front", b["t_back"]) * MM
    corners = tuple(c * MM for c in b.get("corners", [6, 6, 6, 6]))
    body, ztop = parts.wedge_body(W, D, T, F, corners, M["body"], b.get("bevel", 1.4) * MM)

    # ------------------------------------------------ cutters (sheet recess, wells)
    cut = bmesh.new()
    sheet = spec.get("sheet")
    screen = spec.get("screen")
    cutters = []
    for c in spec.get("controls", []):
        t = c["type"]
        xy = P(c["x"], c["y"])
        if t == "keyring":
            cutters.append(parts.ring_well_cutter(xy, c["r"] * MM, ztop))
        elif t == "dial":
            cutters.append(parts.dial_well_cutter(xy, c["r"] * MM, ztop))
        elif t == "key":
            lib.prism_bm(cut, lib.rounded_rect(xy[0] - c["w"] * MM / 2 - 0.3 * MM, xy[1] - c["h"] * MM / 2 - 0.3 * MM,
                                               xy[0] + c["w"] * MM / 2 + 0.3 * MM, xy[1] + c["h"] * MM / 2 + 0.3 * MM,
                                               ((c.get("r", 1.2) + 0.3) * MM,) * 4, 8), ztop - 1.0 * MM, ztop + 2 * MM)
        elif t == "touchring":
            w = lib.lathe("well", [(0, ztop - 1.0 * MM), (c["r_out"] * MM + 0.3 * MM, ztop - 1.0 * MM),
                                   (c["r_out"] * MM + 0.3 * MM, ztop + 2 * MM), (0, ztop + 2 * MM)], 160)
            w.location = (xy[0], xy[1], 0)
            cutters.append(w)
        elif t == "button":
            w = lib.lathe("well", parts.well_profile(c["r"] * MM + 0.25 * MM, ztop - 1.0 * MM, ztop, 0.06 * MM), 96)
            w.location = (xy[0], xy[1], 0)
            cutters.append(w)
    for g in spec.get("grooves", []):   # thin straight separators (e.g. control strip edge)
        x0, y0 = P(g["x0"], g["y0"])
        x1, y1 = P(g["x1"], g["y1"])
        lib.prism_bm(cut, [(x0, y0), (x1, y0), (x1, y1), (x0, y1)], ztop - 0.45 * MM, ztop + 1 * MM)
    # sheet / screen recess first, on its own (its edge is coplanar with the strip groove; one EXACT
    # boolean with both fails), then all wells together - the order build_ptk670.py uses
    if sheet or screen:
        rec = bmesh.new()
        if sheet:
            sx0, sy0 = P(sheet["x0"], sheet["y0"])
            sx1, sy1 = P(sheet["x1"], sheet["y1"])
            lib.prism_bm(rec, lib.rounded_rect(sx0, sy0, sx1, sy1, (sheet.get("r", 1.6) * MM,) * 4, 8),
                         ztop - sheet.get("depth", 0.4) * MM, ztop + 2 * MM)
        else:
            cx, cy = P(screen["cx"], screen["cy"])
            hw, hh = screen["w"] * MM / 2, screen["h"] * MM / 2
            lib.prism_bm(rec, lib.rounded_rect(cx - hw, cy - hh, cx + hw, cy + hh, (screen.get("r", 1.0) * MM,) * 4, 6),
                         ztop - 0.6 * MM, ztop + 2 * MM)
        ro = lib.obj_from_bm("recess", rec, [M["well"]])
        lib.boolean(body, ro)
        lib.remove(ro)
    if len(cut.verts):
        co = lib.obj_from_bm("cut", cut, [M["well"]])
        cutters.append(co)
    else:
        cut.free()
    if cutters:
        lib.join(cutters[0], cutters[1:])
        lib.boolean(body, cutters[0])
        lib.remove(cutters[0])

    # ------------------------------------------------ add-ons merged into Body
    addons = []
    for (fx, fy) in spec.get("feet", []):
        x, y = P(fx, fy)
        zb = parts.bottom_z(spec, y)
        ft = lib.prism("foot", lib.rounded_rect(x - 9 * MM, y - 3 * MM, x + 9 * MM, y + 3 * MM, (2.9 * MM,) * 4, 6),
                       zb - 0.35 * MM, zb + 0.3 * MM)
        lib.bevel(ft, 0.2 * MM, 2, 30)
        lib.assign_material(ft, M["rubber"])
        addons.append(ft)
    for led in spec.get("leds", []):
        x, y = P(led["x"], led["y"])
        d = lib.prism("led", lib.circle_pts(x, y, led.get("r", 0.55) * MM, 24), ztop - 0.5 * MM, ztop + 0.02 * MM)
        lib.assign_material(d, M["led"])
        addons.append(d)
    for s in spec.get("accents", []):   # flat coloured inlays / bars (e.g. One by Wacom red edge)
        x0, y0 = P(s["x0"], s["y0"])
        x1, y1 = P(s["x1"], s["y1"])
        a = lib.prism("accent", lib.rounded_rect(x0, y0, x1, y1, (s.get("r", 0.6) * MM,) * 4, 6),
                      ztop - s.get("sink", 0.05) * MM, ztop + s.get("raise", 0.02) * MM)
        lib.assign_material(a, M["accent"])
        addons.append(a)
    port = spec.get("usb")
    if port:   # USB-C opening in the far edge: dark stadium inlay (cheap, reads the same from the app's distance)
        x = port["x"] * MM
        zc = (ztop + parts.bottom_z(spec, D / 2)) / 2
        ring = lib.prism("usb", [(x + u, zc + v) for (v, u) in lib.stadium(2.6 * MM, 8.4 * MM, 10)], 0, 1)
        for v in ring.data.vertices:
            px, pz, py = v.co.x, v.co.y, v.co.z
            v.co = (px, D / 2 - 0.25 * MM + py * 0.5 * MM, pz)
        lib.recalc(ring)
        lib.assign_material(ring, M["port"])
        addons.append(ring)
    if spec.get("logo"):
        lg = spec["logo"]
        cu = bpy.data.curves.new("logo_txt", 'FONT')
        cu.body = lg.get("text", "wacom")
        cu.size = lg.get("size", 16) * MM
        cu.align_x = 'CENTER'
        cu.align_y = 'CENTER'
        cu.extrude = 0.04 * MM
        tob = lib.link(bpy.data.objects.new("logo_txt", cu))
        dg = bpy.context.evaluated_depsgraph_get()
        me = bpy.data.meshes.new_from_object(tob.evaluated_get(dg))
        lib.remove(tob)
        logo = lib.link(bpy.data.objects.new("logo", me))
        lx, ly = P(lg.get("x", 0), lg.get("y", 0))
        top = lg.get("top", False)
        rot = math.radians(lg.get("rot", 0))
        for v in logo.data.vertices:
            x, y, z = v.co
            x, y = x * math.cos(rot) - y * math.sin(rot), x * math.sin(rot) + y * math.cos(rot)
            if top:
                v.co = (lx + x, ly + y, ztop + 0.005 * MM + z)
            else:   # underside, mirrored so it reads from below
                v.co = (lx - x, ly + y, parts.bottom_z(spec, ly + y) - 0.04 * MM - z)
        lib.recalc(logo)
        lib.assign_material(logo, M["logo"] if not top else M["mark"])
        addons.append(logo)
    for a in addons:
        lib.smooth(a, 35)
    if addons:
        lib.join(body, addons)
    lib.smooth(body, 35)

    # ------------------------------------------------ ActiveArea: drawing sheet or display glass
    if screen:
        cx, cy = P(screen["cx"], screen["cy"])
        hw, hh = screen["w"] * MM / 2 - 0.1 * MM, screen["h"] * MM / 2 - 0.1 * MM
        area = lib.prism("ActiveArea", lib.rounded_rect(cx - hw, cy - hh, cx + hw, cy + hh, (screen.get("r", 1.0) * MM,) * 4, 6),
                         ztop - 0.6 * MM, ztop - 0.1 * MM, [M["glass"]])
        lib.bevel(area, 0.1 * MM, 2, 30)
    elif sheet:
        cl = 0.12 * MM
        sx0, sy0 = P(sheet["x0"], sheet["y0"])
        sx1, sy1 = P(sheet["x1"], sheet["y1"])
        area = lib.prism("ActiveArea", lib.rounded_rect(sx0 + cl, sy0 + cl, sx1 - cl, sy1 - cl, (max(sheet.get("r", 1.6) - 0.1, 0.2) * MM,) * 4, 8),
                         ztop - sheet.get("depth", 0.4) * MM, ztop - 0.04 * MM, [M["sheet"]])
        lib.bevel(area, 0.12 * MM, 2, 30)
    else:   # flush active area (no separate sheet): very thin decal, same matte look
        ac = spec["active"]
        cx, cy = P(ac.get("cx", 0), ac.get("cy", 0))
        hw, hh = ac["w"] * MM / 2, ac["h"] * MM / 2
        area = lib.prism("ActiveArea", lib.rounded_rect(cx - hw, cy - hh, cx + hw, cy + hh, (0.4 * MM,) * 4, 4),
                         ztop - 0.01 * MM, ztop + 0.006 * MM, [M["sheet"]])
    marks = []
    ac = spec.get("active")
    if ac and spec.get("corner_marks", True) and not screen:
        cx, cy = P(ac.get("cx", 0), ac.get("cy", 0))
        hw, hh = ac["w"] * MM / 2, ac["h"] * MM / 2
        top_z = area.data.vertices[0].co.z
        top_z = max(v.co.z for v in area.data.vertices)
        style = spec.get("mark_style", "dot")
        for sx, sy in ((-1, -1), (1, -1), (1, 1), (-1, 1)):
            mx, my = cx + sx * hw, cy + sy * hh
            if style == "corner":   # L-shaped corner marks (Intuos / One by Wacom)
                L, t = 4 * MM, 0.5 * MM
                for poly in ([(mx, my), (mx - sx * L, my), (mx - sx * L, my - sy * t), (mx, my - sy * t)],
                             [(mx, my), (mx - sx * t, my), (mx - sx * t, my - sy * L), (mx, my - sy * L)]):
                    mk = lib.prism("mark", poly, top_z - 0.02 * MM, top_z + 0.012 * MM)
                    lib.recalc(mk)
                    lib.assign_material(mk, M["mark"])
                    marks.append(mk)
            else:
                mk = lib.prism("mark", lib.circle_pts(mx, my, 0.45 * MM, 20), top_z - 0.02 * MM, top_z + 0.012 * MM)
                lib.assign_material(mk, M["mark"])
                marks.append(mk)
    if marks:
        area.data.materials.append(M["mark"])
        lib.join(area, marks)
    lib.smooth(area, 35)

    # ------------------------------------------------ controls (selectable nodes)
    controls = []
    for c in spec.get("controls", []):
        t = c["type"]
        xy = P(c["x"], c["y"])
        if t == "keyring":
            controls += parts.key_ring(c["name"], xy, c["r"] * MM, ztop, M["key"])
        elif t == "dial":
            controls.append(parts.dial(c["name"], xy, c["r"] * MM, ztop, M["dial"]))
        elif t == "key":
            k = parts.express_key(c["name"], xy[0], xy[1], c["w"] * MM, c["h"] * MM, c.get("r", 1.2) * MM, ztop, M["key"],
                                  raise_=c.get("raise", 0.35) * MM, ridge=c.get("ridge", False))
            controls.append(k)
        elif t == "touchring":
            controls.append(parts.touch_ring(c["name"], xy, c["r_in"] * MM, c["r_out"] * MM, ztop, M["ring"], M["led"],
                                             c.get("leds", 4)))
        elif t == "button":
            controls.append(parts.round_button(c["name"], xy, c["r"] * MM, ztop, M["key"]))
    for ob in [body, area] + controls:
        if ob.location.length < 1e-9:
            lib.origin_to_bounds_center(ob)
        ob.parent = root

    names = [ob.name for ob in controls]
    print("NODES", dev_id, names)
    if RENDER:
        render_tablet(dev_id, spec, root, T, F, D)
    parts.export(root, os.path.join(HERE, f"{dev_id}.usdz"))
    return names


def render_tablet(dev_id, spec, root, T, F, D):
    sc = lib.setup_render(1600, 1000, 64)
    floor_z = -T / 2
    lib.sweep_backdrop(floor_z - 0.0001, size=2.0, back=0.55, height=1.2, radius=0.3)
    lib.area_light("Key", (-0.42, -0.38, 0.55), (0, 0.02, 0), 5.0, 0.55, 0.4, color=(1.0, 0.97, 0.93))
    lib.area_light("Fill", (0.55, -0.25, 0.25), (0, 0, 0), 1.2, 0.7, 0.5, color=(0.92, 0.95, 1.0))
    lib.area_light("Rim", (0.15, 0.55, 0.32), (0, 0, 0), 7.0, 0.8, 0.12)
    k = max(spec["body"]["w"] / 291.0, 0.6)
    cam = lib.camera("Cam", (-0.15 * k, -0.415 * k, 0.30 * k), (0, 0, 0), lens=50)
    sc.camera = cam
    sc.render.filepath = os.path.join(HERE, "check", f"{dev_id}_render.png")
    bpy.ops.render.render(write_still=True)


# ====================================================================== pens
def build_pen(dev_id, spec):
    lib.reset_scene()
    M = parts.pen_materials(spec)
    root = lib.link(bpy.data.objects.new("Pen", None))
    L = spec["length"]
    prof = spec["profile"]          # [[z, r], ...] outer radius along the body, z from the tip (mm)

    def rg(z):
        if z <= prof[0][0]:
            return prof[0][1]
        for (z0, r0), (z1, r1) in zip(prof[:-1], prof[1:]):
            if z0 <= z <= z1:
                t = (z - z0) / (z1 - z0) if z1 > z0 else 0
                t = t * t * (3 - 2 * t)
                return r0 + (r1 - r0) * t
        return prof[-1][1]

    def surf(t, z, h):
        r = rg(z)
        phi = t / r
        return ((r + h) * math.cos(phi), (r + h) * math.sin(phi), z)

    def stadium_on_surface(w, Ls, zc, h, inset=0.0):
        return [surf(u, zc + v, h) for (u, v) in lib.stadium(w - 2 * inset, Ls - 2 * inset, 16)]

    z_body0 = prof[0][0]
    z_end = spec.get("eraser", {}).get("z0", L)
    # ---- body (lathe): front shoulder -> profile -> rounded back end (or eraser seam)
    head = [(0, z_body0 + 0.4), (prof[0][1] - 0.45, z_body0 + 0.4), (prof[0][1] - 0.1, z_body0 + 0.55), (prof[0][1], z_body0 + 0.9)]
    seams = spec.get("seams", [])
    mid = []
    z = z_body0 + 1.4
    while z < z_end - 1.6:
        if not any(abs(z - sm) < 0.5 for sm in seams):
            mid.append((rg(z), z))
        z += 0.5 if z < 60 else 2.0
    for sm in seams:   # thin decorative grooves (barrel joints)
        r = rg(sm)
        mid += [(r, sm - 0.35), (r - 0.18, sm - 0.15), (r - 0.18, sm + 0.15), (r, sm + 0.35)]
    mid.sort(key=lambda p: p[1])
    if "eraser" in spec:
        tail = [(rg(z_end - 0.6), z_end - 0.6), (rg(z_end) - 0.25, z_end - 0.1), (rg(z_end) - 0.35, z_end), (0, z_end)]
    else:
        rc = min(spec.get("end_round", 1.1), rg(L) * 0.9)
        rL = rg(L - rc)
        tail = [(rL - rc + rc * math.cos((math.pi / 2) * i / 8), L - rc + rc * math.sin((math.pi / 2) * i / 8)) for i in range(9)]
        tail += [(rL * 0.5, L - 0.03), (0, L - 0.08)]
    zmax_mid = tail[0][1]
    pts = head + [p for p in mid if p[1] < zmax_mid - 0.05] + tail
    body = lib.lathe("Pen_Body", pts, 144, [M["grip"], M["barrel"], M["accent"]])
    g0, g1 = spec.get("grip", [z_body0, z_body0])
    accents = spec.get("accent_bands", [])
    for p in body.data.polygons:
        zc = p.center.z
        if any(a0 <= zc <= a1 for a0, a1 in accents):
            p.material_index = 2
        elif not (g0 <= zc <= g1):
            p.material_index = 1
    # side-switch outline groove (stadium band) around the button group
    btns = spec.get("buttons", [])
    if btns and spec.get("switch_groove", True):
        zs = [b["z"] - b["len"] / 2 for b in btns] + [b["z"] + b["len"] / 2 for b in btns]
        zc, Ls = (min(zs) + max(zs)) / 2, max(zs) - min(zs) + 1.4
        Wg = max(b["w"] for b in btns) + 1.2
        bm = bmesh.new()
        outer = lambda h: stadium_on_surface(Wg, Ls, zc, h)          # noqa: E731
        inner = lambda h: stadium_on_surface(Wg, Ls, zc, h, inset=0.16)  # noqa: E731
        loops = [outer(-0.16), outer(0.8), inner(0.8), inner(-0.16)]
        lib.loft_bm(bm, loops + [loops[0]], cap_start=False, cap_end=False)
        bmesh.ops.remove_doubles(bm, verts=bm.verts, dist=1e-6)
        bmesh.ops.recalc_face_normals(bm, faces=bm.faces)
        band = lib.obj_from_bm("groove", bm, [M["dark"]])
        lib.boolean(body, band)
        lib.remove(band)
    # wheel (airbrush) slot
    wheel = spec.get("wheel")
    lib.smooth(body, 40)
    parts.scale_mm(body)

    # ---- side buttons (stadium caps on the surface, like build_propen3.py)
    nodes = []
    for b in btns:
        bm = bmesh.new()
        w, Lb, zc, top_h = b["w"], b["len"], b["z"], b.get("h", 0.5)
        loops = [stadium_on_surface(w, Lb, zc, -0.9), stadium_on_surface(w, Lb, zc, top_h - 0.32),
                 stadium_on_surface(w, Lb, zc, top_h - 0.12, inset=0.12), stadium_on_surface(w, Lb, zc, top_h - 0.04, inset=0.3),
                 stadium_on_surface(w, Lb, zc, top_h - 0.01, inset=min(0.6, w * 0.2)),
                 stadium_on_surface(w, Lb, zc, top_h, inset=min(1.0, w * 0.3))]
        lib.loft_bm(bm, loops, cap_start=True, end_point=surf(0, zc, top_h + 0.005))
        bmesh.ops.triangulate(bm, faces=[f for f in bm.faces if len(f.verts) > 4])
        bmesh.ops.recalc_face_normals(bm, faces=bm.faces)
        ob = lib.obj_from_bm(b["name"], bm, [M["button"] if not b.get("accent") else M["accent"]])
        lib.smooth(ob, 50)
        parts.scale_mm(ob)
        nodes.append(ob)
    # ---- airbrush finger wheel: knurled disc in a slot, on the button side
    if wheel:
        zc, r, wd = wheel["z"], wheel["r"], wheel.get("w", 3.0)
        prof_w = [(0, -wd / 2), (r - 0.3, -wd / 2), (r, -wd / 2 + 0.3), (r, wd / 2 - 0.3), (r - 0.3, wd / 2), (0, wd / 2)]
        wob = lib.lathe("Pen_Wheel", prof_w, 48, [M["button"]])
        knurl = []
        for i in range(36):
            a = 2 * math.pi * i / 36
            k = lib.prism("k", [(-0.25, -wd / 2 + 0.2), (0.25, -wd / 2 + 0.2), (0.25, wd / 2 - 0.2), (-0.25, wd / 2 - 0.2)],
                          r - 0.2, r + 0.25)
            for v in k.data.vertices:   # prism along z: (u, w, radial) -> place around the axis
                u, ww, rr = v.co
                v.co = (rr * math.cos(a) - u * math.sin(a), rr * math.sin(a) + u * math.cos(a), ww)
            lib.recalc(k)
            lib.assign_material(k, M["button"])
            knurl.append(k)
        lib.join(wob, knurl)
        rb = rg(zc)
        # wheel axis across the pen (along Y), rim sticking out of the +X side
        wob.data.transform(Matrix.Rotation(math.radians(90), 4, 'X'))
        wob.data.transform(Matrix.Translation((rb + wheel.get("out", 0.8) - r, 0, zc)))
        lib.smooth(wob, 40)
        parts.scale_mm(wob)
        nodes.append(wob)

    # ---- eraser (separate, not selectable)
    if "eraser" in spec:
        e = spec["eraser"]
        z0, re = e["z0"], e.get("r", rg(e["z0"]) - 0.3)
        ep = [(0, z0 - 1.0), (re - 0.4, z0 - 1.0), (re - 0.4, z0 + 0.2), (re, z0 + 0.5)]
        zt = L
        for i in range(1, 11):
            a = (math.pi / 2) * i / 10
            ep.append((re * math.cos(a) * 0.98 + 0.02 * re, z0 + 0.5 + (zt - z0 - 0.5) * math.sin(a)))
        ep[-1] = (0, zt)
        er = lib.lathe("Pen_Eraser", ep, 96, [M["eraser"]])
        lib.smooth(er, 45)
        parts.scale_mm(er)
        nodes.append(er)

    # ---- tip: cone + nib
    tp = spec.get("tip", {})
    rb0 = prof[0][1]
    zb = z_body0
    zf = tp.get("z_front", 3.0)
    r_front = tp.get("r_front", 1.3)
    cone_prof = [(0, zb + 1.5), (rb0 - 0.6, zb + 1.5), (rb0 - 0.6, zb + 0.1), (rb0 - 0.15, zb)]
    n = 24
    for i in range(1, n + 1):
        t = i / n
        zz = zb + (zf + 0.25 - zb) * t
        r = (rb0 - 0.15) + (r_front - (rb0 - 0.15)) * t + tp.get("belly", 0.16) * math.sin(math.pi * t)
        cone_prof.append((r, zz))
    cone_prof += [(r_front - 0.1, zf + 0.05), (r_front - 0.24, zf), (0.8, zf), (0.78, zf + 0.4), (0.78, 6.0), (0, 6.0)]
    cone = lib.lathe("cone", cone_prof, 128, [M["cone"]])
    nr = tp.get("nib_r", 0.72)
    nib_prof = [(0, 0.0)] + [(nr * math.sin((math.pi / 2) * i / 8), nr * (1 - math.cos((math.pi / 2) * i / 8))) for i in range(1, 9)]
    nib_prof += [(nr, 9.0), (0, 9.0)]
    nib = lib.lathe("nib", nib_prof, 64, [M["nib"]])
    lib.smooth(cone, 40)
    lib.smooth(nib, 50)
    tip = lib.join(cone, [nib])
    tip.name = "Pen_Tip"
    tip.data.name = "Pen_Tip_geo"
    parts.scale_mm(tip)
    allp = nodes + [tip, body]
    for ob in allp:
        lib.origin_to_bounds_center(ob)
        ob.parent = root
    names = [o.name for o in allp]
    print("NODES", dev_id, names)
    if RENDER:
        sc = lib.setup_render(1600, 600, 64)
        lib.sweep_backdrop(-0.012, size=2.0, back=0.45, height=1.2, radius=0.3)
        lib.area_light("Key", (-0.30, -0.32, 0.38), (0.06, 0.0, 0.0), 3.2, 0.45, 0.3)
        lib.area_light("Rim", (0.10, 0.40, 0.22), (0.06, 0, 0), 5.0, 0.7, 0.10)
        root.rotation_euler = (0, math.radians(90), 0)   # lying along +X, buttons up
        root.location = (-L * MM / 2, 0, 0)
        cam = lib.camera("Cam", (0, -0.30, 0.10), (0, 0, 0), lens=70)
        sc.camera = cam
        sc.render.filepath = os.path.join(HERE, "check", f"{dev_id}_render.png")
        bpy.ops.render.render(write_still=True)
        root.rotation_euler = (0, 0, 0)
        root.location = (0, 0, 0)
    parts.export(root, os.path.join(HERE, f"{dev_id}.usdz"))
    return names


# ====================================================================== main
ids = [a for a in ARGS if not a.startswith("--")]
if "--all" in ARGS:
    ids = [k for k in SPECS if not k.startswith("_")]
report = {}
for dev in ids:
    spec = SPECS[dev]
    report[dev] = build_pen(dev, spec) if spec["type"] == "pen" else build_tablet(dev, spec)
nodes_path = os.path.join(HERE, "check", "built_nodes.json")
old = json.load(open(nodes_path)) if os.path.exists(nodes_path) else {}
old.update(report)
json.dump(old, open(nodes_path, "w"), indent=1, sort_keys=True)
print("DONE", list(report))
