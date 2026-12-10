#!/usr/bin/env python3
"""en_part*.json → en.lproj/Localizable.strings (SwiftUI'nin tür bazlı biçim belirteçleri için varyantlarla)."""
import json, glob, itertools, os
D = os.path.dirname(os.path.abspath(__file__))
en = {}
for f in sorted(glob.glob(f'{D}/en_part*.json')): en.update(json.load(open(f)))
if os.path.exists(f'{D}/en_overrides.json'): en.update(json.load(open(f'{D}/en_overrides.json')))
def esc(s): return s.replace('\\', '\\\\').replace('"', '\\"').replace('\n', '\\n')
lines = []
for k, v in en.items():
    n = k.count('%@')
    if n == 0 or n > 3:
        lines.append(f'"{esc(k)}" = "{esc(v)}";'); continue
    for combo in itertools.product(['%@', '%lld', '%lf'], repeat=n):
        kk, vv = k, v
        for c in combo:
            kk = kk.replace('%@', '\x00' + c[1:], 1); vv = vv.replace('%@', '\x00' + c[1:], 1)
        lines.append(f'"{esc(kk.replace(chr(0), "%"))}" = "{esc(vv.replace(chr(0), "%"))}";')
for lang, body in (('en', lines), ('tr', [])):
    os.makedirs(f'{D}/{lang}.lproj', exist_ok=True)
    open(f'{D}/{lang}.lproj/Localizable.strings', 'w', encoding='utf-8').write('\n'.join(body) + '\n')
print(len(en), 'keys,', len(lines), 'lines')
