"""Writes ../device_specs.json (geometry for build_device.py). Units mm, origin body centre, +y = far edge.

Sources (see README "Desteklenen modeller"): outer size / active area from Wacom spec pages; control
positions of the 2025 Intuos Pro from libwacom's mm-scaled layout SVGs; 2017 Intuos Pro, Intuos and
displays from libwacom's schematic SVGs scaled to the official outer size (approximate).
"""
import json, os
S = {}

# PTK-670 reference (build_ptk670.py artwork): sheet margins 2.1 mm sides, 2.0 mm front, top edge of the
# sheet 31.9 mm from the far edge; active area 14 mm from the front edge; ring/dial radius 13.22 mm.
R = 13.22
def ptk(W, D, AW, AH, rings, dials, led_x, usb_x):
    yc = D / 2 - 16.0
    top = D / 2 - 31.9
    ay0 = -D / 2 + 14.0
    ctr = [{"type": "keyring", "name": n, "x": x, "y": yc, "r": R} for n, x in rings]
    ctr += [{"type": "dial", "name": n, "x": x, "y": yc + 0.0, "r": R} for n, x in dials]
    return {"type": "tablet",
            "body": {"w": W, "d": D, "t_back": 7.0, "t_front": 4.0, "corners": [5, 5, 2.2, 2.2]},
            "sheet": {"x0": -W / 2 + 2.1, "y0": -D / 2 + 2.0, "x1": W / 2 - 2.1, "y1": top},
            "grooves": [{"x0": -W / 2 + 2.7, "y0": top, "x1": W / 2 - 2.7, "y1": top + 0.28}],
            "active": {"cx": 0, "cy": ay0 + AH / 2, "w": AW, "h": AH},
            "controls": ctr, "leds": [{"x": led_x, "y": yc}], "usb": {"x": usb_x},
            "feet": [[sx * (W / 2 - 23.5), sy * (D / 2 - 21)] for sx in (-1, 1) for sy in (-1, 1)],
            "logo": {"text": "wacom", "size": 16}}

S["ptk470"] = ptk(215, 163, 187, 105, [("LeftRing", 91.7 - 107.5)], [("LeftDial", 123.0 - 107.5)], 107.5 - 24.9, 107.5 - 10.1)
S["ptk870"] = ptk(377, 253, 349, 195, [("LeftRing", 115.0 - 188.5), ("RightRing", 261.9 - 188.5)],
                  [("LeftDial", 146.3 - 188.5), ("RightDial", 229.8 - 188.5)], 188.5 - 24.9, 188.5 - 10.1)

# 2017 Intuos Pro: uniform 8 mm slab, key column on the left, Touch Ring at mid-height.
def pth(W, D, T, AW, AH, n_side, key_w, key_h, pitch, ring_out, cen_r, col_inset):
    cx = -W / 2 + col_inset
    ri = cen_r + 1.6
    ctr = []
    first = ring_out + 3.6 + key_h / 2
    tops = [first + i * pitch for i in range(n_side)]
    k = 1
    for y in reversed(tops):            # top group, top to bottom
        ctr.append({"type": "key", "name": f"Key_{k}", "x": cx, "y": y, "w": key_w, "h": key_h,
                    "r": 3.2 if k == 1 else 1.2}); k += 1
    for i, y in enumerate(tops):        # bottom group
        ctr.append({"type": "key", "name": f"Key_{k}", "x": cx, "y": -y, "w": key_w, "h": key_h,
                    "r": 3.2 if i == n_side - 1 else 1.2}); k += 1
    ctr.append({"type": "touchring", "name": "TouchRing", "x": cx, "y": 0, "r_in": ri, "r_out": ring_out})
    ctr.append({"type": "button", "name": "TouchRing_Center", "x": cx, "y": 0, "r": cen_r})
    m = 5.0
    return {"type": "tablet",
            "body": {"w": W, "d": D, "t_back": T, "t_front": T, "corners": [10, 10, 10, 10], "bevel": 2.0},
            "sheet": {"x0": -AW / 2 - m, "y0": -AH / 2 - m, "x1": AW / 2 + m, "y1": AH / 2 + m, "r": 3.0, "depth": 0.3},
            "active": {"cx": 0, "cy": 0, "w": AW, "h": AH}, "mark_style": "corner",
            "controls": ctr, "usb": {"x": W / 2 - 40},
            "feet": [[sx * (W / 2 - 25), sy * (D / 2 - 22)] for sx in (-1, 1) for sy in (-1, 1)],
            "logo": {"text": "wacom", "size": 18}}

S["pth460"] = pth(269, 170, 8.45, 160, 100, 3, 16.0, 10.0, 11.4, 15.0, 7.4, 27.0)
S["pth660"] = pth(338, 219, 8.0, 224, 148, 4, 17.8, 10.6, 11.9, 17.3, 8.5, 28.0)
S["pth860"] = pth(430, 287, 8.0, 311, 216, 4, 17.8, 10.6, 11.9, 17.3, 8.5, 30.0)

# Intuos (2018): 4 keys on the top edge in two pairs (libwacom schematic, scaled to the S); same key size on M.
def ctl(W, D, AW, AH):
    y = D / 2 - 9.5
    keys = [(-56.2, 26.5, 5.0), (-26.5, 30.5, 1.2), (26.5, 30.5, 1.2), (56.2, 26.5, 5.0)]
    ctr = [{"type": "key", "name": f"Key_{i+1}", "x": x, "y": y, "w": w - 1.0, "h": 11.0, "r": r, "raise": 0.25}
           for i, (x, w, r) in enumerate(keys)]
    ay1 = D / 2 - 27.0
    return {"type": "tablet",
            "body": {"w": W, "d": D, "t_back": 8.8, "t_front": 8.8, "corners": [12, 12, 12, 12], "bevel": 2.4},
            "active": {"cx": 0, "cy": ay1 - AH / 2, "w": AW, "h": AH}, "mark_style": "dot",
            "grooves": [{"x0": -W / 2 + 8, "y0": D / 2 - 19.0, "x1": W / 2 - 8, "y1": D / 2 - 18.7}],
            "controls": ctr, "leds": [{"x": 0, "y": y, "r": 0.7}], "usb": {"x": W / 2 - 30},
            "feet": [[sx * (W / 2 - 20), sy * (D / 2 - 18)] for sx in (-1, 1) for sy in (-1, 1)],
            "logo": {"text": "wacom", "size": 14}}

S["ctl4100"] = ctl(200, 160, 152, 95)
S["ctl6100"] = ctl(264, 200, 216, 135)

def onebw(W, D, AW, AH):
    return {"type": "tablet",
            "body": {"w": W, "d": D, "t_back": 8.7, "t_front": 8.7, "corners": [12, 12, 12, 12], "bevel": 2.4},
            "active": {"cx": 0, "cy": -2.0, "w": AW, "h": AH}, "mark_style": "corner",
            "controls": [], "usb": {"x": W / 2 - 30},
            "feet": [[sx * (W / 2 - 20), sy * (D / 2 - 18)] for sx in (-1, 1) for sy in (-1, 1)],
            "logo": {"text": "wacom", "size": 14}}

S["ctl472"] = onebw(210, 146, 152, 95)
S["ctl672"] = onebw(277, 189, 216, 135)

# Pen displays: slab, glass over the display (active area + border), bezel = body.
def display(W, D, T, AW, AH, glass_margin, corners, cy=0.0, body=None, t_front=None):
    sp = {"type": "tablet", "speckle": False,
          "body": {"w": W, "d": D, "t_back": T, "t_front": t_front or T, "corners": [corners] * 4, "bevel": min(3.0, T * 0.3)},
          "screen": {"cx": 0, "cy": cy, "w": AW + 2 * glass_margin, "h": AH + 2 * glass_margin, "r": 1.5},
          "active": {"cx": 0, "cy": cy, "w": AW, "h": AH}, "corner_marks": False, "controls": [],
          "feet": [[sx * (W / 2 - 40), sy * (D / 2 - 30)] for sx in (-1, 1) for sy in (-1, 1)],
          "logo": {"text": "wacom", "size": 18}}
    if body:
        sp["colors"] = {"body": body}
    return sp

S["dtk1660"] = display(422, 285, 24.5, 344, 194, 3.0, 10)
S["dtk2260"] = display(570, 359, 40, 476, 268, 3.0, 12)
S["dth167"] = display(410, 266, 22, 344, 194, 10.0, 8)
S["dth227"] = display(517, 312, 30, 476, 268, 8.0, 8)
S["dth135"] = display(319.5, 205.2, 6.6, 294, 165, 2.5, 6, t_front=4.0)
S["dtc133"] = display(357, 225, 14.6, 294, 166, 4.0, 10)

# Pens: z from the nib tip (mm), profile = outer radius. Wacom publishes no pen drawings: lengths and
# maximum diameters from retailers where known, the rest estimated (README lists which).
def pen(L, profile, grip, buttons, eraser=None, seams=(), colors=None, wheel=None, accent_bands=()):
    sp = {"type": "pen", "length": L, "profile": profile, "grip": grip, "buttons": buttons, "seams": list(seams),
          "accent_bands": [list(a) for a in accent_bands]}
    if eraser: sp["eraser"] = eraser
    if colors: sp["colors"] = colors
    if wheel: sp["wheel"] = wheel
    return sp

def btn(name, z, ln, w, h=0.55):
    return {"name": name, "z": z, "len": ln, "w": w, "h": h}

S["propen2"] = pen(157, [[13.5, 4.7], [19, 5.7], [30, 6.25], [48, 6.2], [62, 5.6], [70, 5.25], [110, 5.1], [145, 4.9]],
                   [13.5, 66], [btn("Pen_Lower", 41.5, 10.2, 4.6), btn("Pen_Upper", 52.2, 10.2, 4.6)],
                   eraser={"z0": 146.5, "r": 4.55}, seams=[66.5])
S["propen3d"] = pen(157, [[13.5, 4.7], [19, 5.7], [30, 6.25], [48, 6.2], [62, 5.6], [70, 5.25], [110, 5.1], [157, 4.9]],
                    [13.5, 66], [btn("Pen_Lower", 40.0, 9.0, 4.6), btn("Pen_Upper", 49.6, 9.0, 4.6), btn("Pen_Third", 60.0, 8.0, 4.2, 0.3)],
                    seams=[66.5], colors={"grip": [0.05, 0.05, 0.055]})
S["propenslim"] = pen(157, [[13.5, 3.95], [18, 4.6], [40, 4.75], [70, 4.5], [145, 4.3]],
                      [13.5, 62], [btn("Pen_Lower", 41.0, 8.8, 3.8), btn("Pen_Upper", 50.4, 8.8, 3.8)],
                      eraser={"z0": 147.0, "r": 3.95}, seams=[62.5])
S["pen4k"] = pen(155, [[13.5, 4.1], [20, 4.7], [45, 4.8], [80, 4.6], [155, 4.2]],
                 [13.5, 13.5], [btn("Pen_Lower", 44.0, 8.0, 3.6, 0.4), btn("Pen_Upper", 52.6, 8.0, 3.6, 0.4)],
                 colors={"barrel": [0.02, 0.02, 0.022]})
S["lp190"] = pen(150, [[13.5, 4.1], [20, 4.7], [45, 4.8], [80, 4.6], [150, 4.2]],
                 [13.5, 13.5], [btn("Pen_Upper", 47.0, 12.0, 3.8, 0.45)],
                 colors={"barrel": [0.02, 0.02, 0.022]})
S["onepen"] = pen(147, [[13.5, 4.6], [22, 5.6], [45, 6.0], [80, 5.7], [147, 5.2]],
                  [13.5, 60], [btn("Pen_Lower", 40.0, 9.0, 4.2), btn("Pen_Upper", 49.6, 9.0, 4.2)],
                  seams=[60.5], colors={"grip": [0.035, 0.035, 0.037]})
S["artpen"] = pen(156.3, [[13.5, 5.0], [20, 6.3], [35, 7.3], [60, 7.75], [90, 7.2], [140, 6.4], [146, 6.2]],
                  [13.5, 70], [btn("Pen_Lower", 45.0, 10.0, 5.0), btn("Pen_Upper", 55.6, 10.0, 5.0)],
                  eraser={"z0": 146.5, "r": 5.8}, seams=[70.5], accent_bands=[(13.5, 15.5)],
                  colors={"accent": [0.35, 0.36, 0.38], "accent_metal": 1.0})
S["airbrush"] = pen(162.5, [[13.5, 5.0], [25, 6.6], [45, 8.3], [70, 8.75], [110, 8.0], [150, 7.0], [152, 6.9]],
                    [13.5, 46], [btn("Pen_Upper", 56.0, 9.0, 5.0)],
                    eraser={"z0": 152.5, "r": 6.5}, seams=[46.5], wheel={"z": 72.0, "r": 6.0, "w": 3.6, "out": 1.6})

json.dump(S, open(os.path.join(os.path.dirname(__file__), "..", "device_specs.json"), "w"), indent=1)
print(len(S), "specs")
