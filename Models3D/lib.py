"""Shared helpers for the Wacom Companion Blender model scripts (headless, Blender 5.x).

Scene units are metres. Models are built Z-up in Blender; the USD export converts to
Y-up (Blender +Y -> USD -Z, Blender +Z -> USD +Y, X unchanged).
"""
import math
import bpy
import bmesh
from mathutils import Vector

MM = 0.001


# ---------------------------------------------------------------- scene basics
def reset_scene():
    bpy.ops.wm.read_factory_settings(use_empty=True)
    sc = bpy.context.scene
    sc.unit_settings.system = 'METRIC'
    sc.unit_settings.scale_length = 1.0
    return sc


def link(ob):
    bpy.context.scene.collection.objects.link(ob)
    return ob


def obj_from_bm(name, bm, mats=None):
    me = bpy.data.meshes.new(name + "_geo")
    bm.normal_update()
    bm.to_mesh(me)
    bm.free()
    ob = link(bpy.data.objects.new(name, me))
    for m in (mats or []):
        me.materials.append(m)
    return ob


def apply_all_modifiers(ob):
    vl = bpy.context.view_layer
    for o in vl.objects:
        o.select_set(False)
    vl.objects.active = ob
    ob.select_set(True)
    for md in list(ob.modifiers):
        bpy.ops.object.modifier_apply(modifier=md.name)
    ob.select_set(False)


def bevel(ob, width, segments=3, angle=35.0, apply=True, harden=False):
    md = ob.modifiers.new("Bevel", 'BEVEL')
    md.width = width
    md.segments = segments
    md.limit_method = 'ANGLE'
    md.angle_limit = math.radians(angle)
    md.use_clamp_overlap = True
    md.harden_normals = harden
    if apply:
        apply_all_modifiers(ob)


def boolean(ob, cutter, op='DIFFERENCE', solver='EXACT', transfer=True, apply=True):
    md = ob.modifiers.new("Bool", 'BOOLEAN')
    md.operation = op
    md.object = cutter
    md.solver = solver
    if solver == 'EXACT' and transfer:
        try:
            md.material_mode = 'TRANSFER'
        except Exception:
            pass
    if apply:
        apply_all_modifiers(ob)


def remove(ob):
    me = ob.data if ob.type == 'MESH' else None
    bpy.data.objects.remove(ob, do_unlink=True)
    if me is not None and me.users == 0:
        bpy.data.meshes.remove(me)


def join(target, others):
    vl = bpy.context.view_layer
    for o in vl.objects:
        o.select_set(False)
    for o in others:
        o.select_set(True)
    target.select_set(True)
    vl.objects.active = target
    bpy.ops.object.join()
    target.select_set(False)
    return target


def smooth(ob, angle=35.0):
    me = ob.data
    me.shade_smooth()
    me.set_sharp_from_angle(angle=math.radians(angle))


def origin_to_bounds_center(ob):
    """Move the object origin to the centre of its own bounding box (world location kept)."""
    me = ob.data
    xs = [v.co.x for v in me.vertices]
    ys = [v.co.y for v in me.vertices]
    zs = [v.co.z for v in me.vertices]
    c = Vector(((min(xs) + max(xs)) / 2, (min(ys) + max(ys)) / 2, (min(zs) + max(zs)) / 2))
    me.transform(__import__('mathutils').Matrix.Translation(-c))
    ob.location = ob.location + c
    return c


def parent_keep(child, parent):
    child.parent = parent
    child.matrix_parent_inverse = parent.matrix_world.inverted()


def assign_material(ob, mat):
    ob.data.materials.clear()
    ob.data.materials.append(mat)


# ---------------------------------------------------------------- 2D outlines
def rounded_rect(x0, y0, x1, y1, radii, seg=10):
    """CCW rounded rectangle. radii = (bl, br, tr, tl)."""
    bl, br, tr, tl = radii
    pts = []

    def arc(cx, cy, r, a0, a1):
        if r <= 0:
            pts.append((cx, cy))
            return
        for i in range(seg + 1):
            a = a0 + (a1 - a0) * i / seg
            pts.append((cx + r * math.cos(a), cy + r * math.sin(a)))

    arc(x0 + bl, y0 + bl, bl, math.pi, 1.5 * math.pi)
    arc(x1 - br, y0 + br, br, 1.5 * math.pi, 2 * math.pi)
    arc(x1 - tr, y1 - tr, tr, 0, 0.5 * math.pi)
    arc(x0 + tl, y1 - tl, tl, 0.5 * math.pi, math.pi)
    return pts


def circle_pts(cx, cy, r, n=64, a0=0.0):
    return [(cx + r * math.cos(a0 + 2 * math.pi * i / n), cy + r * math.sin(a0 + 2 * math.pi * i / n)) for i in range(n)]


def stadium(w, L, n_half=16):
    """Stadium outline centred at origin: width w along u, length L along v (L >= w). CCW in (u,v)."""
    r = w / 2
    h = L / 2 - r
    pts = []
    for i in range(n_half + 1):  # top cap
        a = math.pi * i / n_half
        pts.append((r * math.cos(a), h + r * math.sin(a)))
    for i in range(n_half + 1):  # bottom cap
        a = math.pi + math.pi * i / n_half
        pts.append((r * math.cos(a), -h + r * math.sin(a)))
    return pts


def annular_sector(cx, cy, r_in, r_out, a_center, half_span, gap, n=40):
    """Ring segment with parallel-sided gaps of width `gap` to its neighbours."""
    do = math.asin((gap / 2) / r_out)
    di = math.asin((gap / 2) / r_in)
    a0o, a1o = a_center - half_span + do, a_center + half_span - do
    a0i, a1i = a_center - half_span + di, a_center + half_span - di
    pts = []
    for i in range(n + 1):
        a = a0o + (a1o - a0o) * i / n
        pts.append((cx + r_out * math.cos(a), cy + r_out * math.sin(a)))
    for i in range(n + 1):
        a = a1i + (a0i - a1i) * i / n
        pts.append((cx + r_in * math.cos(a), cy + r_in * math.sin(a)))
    return pts


def arc_band(cx, cy, r, w, a0, a1, n=32, cap=6):
    """Thin arc band (groove) with round ends."""
    pts = []
    ro, ri = r + w / 2, r - w / 2
    for i in range(n + 1):
        a = a0 + (a1 - a0) * i / n
        pts.append((cx + ro * math.cos(a), cy + ro * math.sin(a)))
    # round end at a1
    ex, ey = cx + r * math.cos(a1), cy + r * math.sin(a1)
    for i in range(1, cap):
        t = a1 + math.pi * i / cap
        pts.append((ex + (w / 2) * math.cos(t), ey + (w / 2) * math.sin(t)))
    for i in range(n + 1):
        a = a1 + (a0 - a1) * i / n
        pts.append((cx + ri * math.cos(a), cy + ri * math.sin(a)))
    sx, sy = cx + r * math.cos(a0), cy + r * math.sin(a0)
    for i in range(1, cap):
        t = a0 + math.pi + math.pi * i / cap
        pts.append((sx + (w / 2) * math.cos(t), sy + (w / 2) * math.sin(t)))
    return pts


# ---------------------------------------------------------------- 3D builders
def prism_bm(bm, poly, z0, z1):
    """Add a closed prism (poly extruded from z0 to z1) to an existing bmesh."""
    if _signed_area(poly) < 0:
        poly = list(reversed(poly))
    bot = [bm.verts.new((x, y, z0)) for x, y in poly]
    top = [bm.verts.new((x, y, z1)) for x, y in poly]
    n = len(poly)
    bm.faces.new(list(reversed(bot)))
    bm.faces.new(top)
    for i in range(n):
        j = (i + 1) % n
        bm.faces.new((bot[i], bot[j], top[j], top[i]))
    return bm


def prism(name, poly, z0, z1, mats=None):
    bm = bmesh.new()
    prism_bm(bm, poly, z0, z1)
    return obj_from_bm(name, bm, mats)


def _signed_area(poly):
    a = 0.0
    for i in range(len(poly)):
        x0, y0 = poly[i]
        x1, y1 = poly[(i + 1) % len(poly)]
        a += x0 * y1 - x1 * y0
    return a / 2


def loft_bm(bm, loops, cap_start=True, cap_end=True, end_point=None, start_point=None):
    """Connect equal-length closed loops of 3D points with quads.

    Loops should be ordered so that faces point outward when the loop is CCW seen from the
    end side (we recalc normals afterwards anyway)."""
    vloops = [[bm.verts.new(p) for p in lp] for lp in loops]
    n = len(loops[0])
    for a, b in zip(vloops[:-1], vloops[1:]):
        for i in range(n):
            j = (i + 1) % n
            bm.faces.new((a[i], a[j], b[j], b[i]))
    if start_point is not None:
        c = bm.verts.new(start_point)
        for i in range(n):
            bm.faces.new((vloops[0][(i + 1) % n], vloops[0][i], c))
    elif cap_start:
        bm.faces.new(list(reversed(vloops[0])))
    if end_point is not None:
        c = bm.verts.new(end_point)
        for i in range(n):
            bm.faces.new((vloops[-1][i], vloops[-1][(i + 1) % n], c))
    elif cap_end:
        bm.faces.new(vloops[-1])
    return vloops


def lathe(name, profile, segments=128, mats=None):
    """Revolve (r, z) profile around Z. Profile should start and end on the axis (r=0)."""
    bm = bmesh.new()
    rings = []
    for (r, z) in profile:
        if r <= 1e-9:
            rings.append([bm.verts.new((0, 0, z))])
        else:
            rings.append([bm.verts.new((r * math.cos(2 * math.pi * i / segments),
                                        r * math.sin(2 * math.pi * i / segments), z))
                          for i in range(segments)])
    for a, b in zip(rings[:-1], rings[1:]):
        if len(a) == 1 and len(b) == 1:
            continue
        for i in range(segments):
            j = (i + 1) % segments
            if len(a) == 1:
                bm.faces.new((a[0], b[j], b[i]))
            elif len(b) == 1:
                bm.faces.new((a[i], a[j], b[0]))
            else:
                bm.faces.new((a[i], a[j], b[j], b[i]))
    bmesh.ops.recalc_face_normals(bm, faces=bm.faces)
    return obj_from_bm(name, bm, mats)


def recalc(ob):
    bm = bmesh.new()
    bm.from_mesh(ob.data)
    bmesh.ops.recalc_face_normals(bm, faces=bm.faces)
    bm.to_mesh(ob.data)
    bm.free()


def triangulate(ob):
    bm = bmesh.new()
    bm.from_mesh(ob.data)
    bmesh.ops.triangulate(bm, faces=bm.faces)
    bm.to_mesh(ob.data)
    bm.free()


# ---------------------------------------------------------------- materials
def principled(name, color, rough=0.45, metallic=0.0, spec=0.5, coat=0.0, coat_rough=0.1,
               rough_noise=0.0, noise_scale=400.0, bump=0.0, bump_scale=2500.0, emission=None):
    """Principled material. rough_noise/bump add render-only micro variation in Blender;
    the USD preview surface gets the plain base values."""
    m = bpy.data.materials.new(name)
    m.use_nodes = True
    nt = m.node_tree
    bsdf = nt.nodes.get("Principled BSDF")
    bsdf.inputs["Base Color"].default_value = (*color, 1.0)
    bsdf.inputs["Roughness"].default_value = rough
    bsdf.inputs["Metallic"].default_value = metallic
    if "Specular IOR Level" in bsdf.inputs:
        bsdf.inputs["Specular IOR Level"].default_value = spec
    if coat > 0 and "Coat Weight" in bsdf.inputs:
        bsdf.inputs["Coat Weight"].default_value = coat
        bsdf.inputs["Coat Roughness"].default_value = coat_rough
    if emission is not None:
        bsdf.inputs["Emission Color"].default_value = (*emission[0], 1.0)
        bsdf.inputs["Emission Strength"].default_value = emission[1]
    m.diffuse_color = (*color, 1.0)
    m.roughness = rough
    if rough_noise > 0:
        tc = nt.nodes.new("ShaderNodeTexCoord")
        nz = nt.nodes.new("ShaderNodeTexNoise")
        nz.inputs["Scale"].default_value = noise_scale
        nz.inputs["Detail"].default_value = 4.0
        nt.links.new(tc.outputs["Object"], nz.inputs["Vector"])
        mr = nt.nodes.new("ShaderNodeMapRange")
        mr.inputs["To Min"].default_value = rough - rough_noise
        mr.inputs["To Max"].default_value = rough + rough_noise
        nt.links.new(nz.outputs["Fac"], mr.inputs["Value"])
        nt.links.new(mr.outputs["Result"], bsdf.inputs["Roughness"])
    if bump > 0:
        tc = nt.nodes.new("ShaderNodeTexCoord")
        nz2 = nt.nodes.new("ShaderNodeTexNoise")
        nz2.inputs["Scale"].default_value = bump_scale
        nz2.inputs["Detail"].default_value = 2.0
        nt.links.new(tc.outputs["Object"], nz2.inputs["Vector"])
        bp = nt.nodes.new("ShaderNodeBump")
        bp.inputs["Strength"].default_value = bump
        bp.inputs["Distance"].default_value = 0.00002
        nt.links.new(nz2.outputs["Fac"], bp.inputs["Height"])
        nt.links.new(bp.outputs["Normal"], bsdf.inputs["Normal"])
    return m


# ---------------------------------------------------------------- studio
def setup_render(width=1600, height=1000, samples=192):
    sc = bpy.context.scene
    sc.render.engine = 'CYCLES'
    try:
        prefs = bpy.context.preferences.addons['cycles'].preferences
        prefs.compute_device_type = 'METAL'
        prefs.get_devices()
        for d in prefs.devices:
            d.use = True
        sc.cycles.device = 'GPU'
    except Exception as e:  # CPU fallback
        print("GPU setup failed:", e)
    sc.cycles.samples = samples
    sc.cycles.use_denoising = True
    sc.cycles.max_bounces = 8
    sc.render.resolution_x = width
    sc.render.resolution_y = height
    sc.render.resolution_percentage = 100
    sc.render.film_transparent = False
    sc.render.image_settings.file_format = 'PNG'
    try:
        sc.view_settings.view_transform = 'AgX'
        sc.view_settings.look = 'AgX - Medium High Contrast'
    except Exception:
        pass
    world = bpy.data.worlds.new("StudioWorld")
    world.use_nodes = True
    bg = world.node_tree.nodes.get("Background")
    bg.inputs["Color"].default_value = (0.55, 0.57, 0.6, 1)
    bg.inputs["Strength"].default_value = 0.06
    sc.world = world
    return sc


def area_light(name, loc, target, power, size, size_y=None, color=(1, 1, 1)):
    ld = bpy.data.lights.new(name, 'AREA')
    ld.energy = power
    ld.color = color
    if size_y:
        ld.shape = 'RECTANGLE'
        ld.size = size
        ld.size_y = size_y
    else:
        ld.shape = 'DISK'
        ld.size = size
    ob = link(bpy.data.objects.new(name, ld))
    ob.location = Vector(loc)
    d = Vector(target) - Vector(loc)
    ob.rotation_euler = d.to_track_quat('-Z', 'Y').to_euler()
    return ob


def camera(name, loc, target, lens=60, dof_dist=None, fstop=5.6, sensor=36):
    cd = bpy.data.cameras.new(name)
    cd.lens = lens
    cd.sensor_width = sensor
    cd.clip_start = 0.005
    cd.clip_end = 20
    if dof_dist:
        cd.dof.use_dof = True
        cd.dof.focus_distance = dof_dist
        cd.dof.aperture_fstop = fstop
    ob = link(bpy.data.objects.new(name, cd))
    ob.location = Vector(loc)
    d = Vector(target) - Vector(loc)
    ob.rotation_euler = d.to_track_quat('-Z', 'Y').to_euler()
    return ob


def sweep_backdrop(z_floor, size=3.0, back=1.2, height=1.5, radius=0.35, color=(0.42, 0.43, 0.45)):
    """Seamless studio sweep: floor at z_floor, curving up behind (+Y)."""
    bm = bmesh.new()
    prof = []
    prof.append((-size, z_floor))
    prof.append((back - radius, z_floor))
    for i in range(1, 16):
        a = -math.pi / 2 + (math.pi / 2) * i / 16
        prof.append((back - radius + radius * math.cos(a), z_floor + radius + radius * math.sin(a)))
    prof.append((back, z_floor + height))
    left = [bm.verts.new((-size, y, z)) for y, z in prof]
    right = [bm.verts.new((size, y, z)) for y, z in prof]
    for i in range(len(prof) - 1):
        bm.faces.new((left[i], right[i], right[i + 1], left[i + 1]))
    mat = principled("Backdrop", color, rough=0.85)
    ob = obj_from_bm("Backdrop", bm, [mat])
    smooth(ob, 60)
    return ob
