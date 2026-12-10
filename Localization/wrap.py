import re, glob, sys
CALL = re.compile(r'(?<![A-Za-z0-9_.])(Text|Label|Button|Toggle|Menu|Section|DisclosureGroup)\(|\.help\(')
def arg_end(s, i):
    depth = 0; j = i
    while j < len(s):
        c = s[j]
        if c == '"':
            j += 1
            while j < len(s) and s[j] != '"':
                j += 2 if s[j] == '\\' else 1
        elif c in '([{': depth += 1
        elif c in ')]}':
            if depth == 0: return j
            depth -= 1
        elif c == ',' and depth == 0: return j
        elif c == '\n': return -1
        j += 1
    return -1
total = 0
for f in glob.glob('Sources/WacomCompanion/*.swift'):
    if f.endswith(('Localizer.swift', 'SymbolPicker.swift')): continue
    s = open(f).read(); out = []; pos = 0; n = 0
    for m in CALL.finditer(s):
        a = m.end()
        if a < pos: continue
        e = arg_end(s, a)
        if e < 0: continue
        arg = s[a:e].strip()
        if not arg or arg.startswith('"') or re.match(r'^[A-Za-z_]+:', arg) or arg.startswith(('L(', 'LocalizedStringKey', '.', '{')):
            continue
        if not re.match(r'^(\$0\.)?[a-z]?[A-Za-z0-9_.!?]*(\(\))?( \?\? "[^"]*")?$', arg) and '?' not in arg:
            continue
        out.append(s[pos:a]); out.append(f'L({s[a:e]})'); pos = e; n += 1
    out.append(s[pos:])
    if n: open(f, 'w').write(''.join(out)); total += n; print(n, f)
print('total', total)
