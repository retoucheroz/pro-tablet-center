#!/usr/bin/env python3
"""Swift kaynaklarındaki Türkçe arayüz metinlerini çıkarır. Interpolasyonlar %@ olur.
Çıktı: Localization/keys.json (benzersiz anahtarlar, kaynak dosya:satır ile)."""
import re, glob, json, os, sys
ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
TR = re.compile(r'[çğıöşüÇĞİÖŞÜ]|\b(ve|ile|bir|için|yok|Kapalı|Açık|Ayarlar|Kalem|Tuş|Ekran|Uygula|Sil|Ekle|Yeni|Genel|Yön|Pil|Hız|Kayıt|Kapat|Etiket|Önizle|Yenile|Vazgeç|Tamam|Varsayılan|Özel|Yatay|Dikey)\b')
SKIP_FILES = {'SymbolPicker.swift'}

def literals(src):
    i, n, line = 0, len(src), 1
    while i < n:
        c = src[i]
        if c == '\n': line += 1; i += 1; continue
        if src.startswith('//', i):
            j = src.find('\n', i); i = n if j < 0 else j; continue
        if src.startswith('/*', i):
            j = src.find('*/', i); line += src[i:j].count('\n'); i = j + 2; continue
        if src.startswith('"""', i):
            j = src.find('"""', i + 3); line += src[i:j].count('\n'); i = j + 3; continue
        if c == '"':
            start_line = line
            i, text, ok = parse_string(src, i + 1)
            if ok: yield start_line, text
            continue
        i += 1

def parse_string(src, i):
    out, n = [], len(src)
    while i < n:
        c = src[i]
        if c == '"': return i + 1, ''.join(out), True
        if c == '\n': return i, '', False
        if c == '\\':
            d = src[i + 1]
            if d == '(':
                # interpolasyonu atla (iç içe parantez ve string'ler)
                depth, j = 1, i + 2
                while j < n and depth:
                    if src[j] == '"':
                        j, _, _ = parse_string(src, j + 1); continue
                    if src[j] == '(': depth += 1
                    elif src[j] == ')': depth -= 1
                    j += 1
                out.append('%@'); i = j; continue
            out.append({'n': '\n', 't': '\t', '"': '"', '\\': '\\'}.get(d, d)); i += 2; continue
        if c == '%': out.append('%%'); i += 1; continue
        out.append(c); i += 1
    return i, '', False

IDENT = re.compile(r'^[A-Za-z0-9_.\-/:@&;#=+*<>\[\]{}()$^|~]+$')
def looks_ui(t):
    # Türkçe karakter içermeyen ama arayüzde görünen kelimeler (ör. "Temizle", "Sert")
    if '/' in t or '\\' in t or t.startswith(('com.', 'http', '.', '-', '%')) or '_' in t: return False
    if IDENT.match(t) and not re.match(r'^[A-ZÇĞİÖŞÜ][a-zçğıöşü]+$', t): return False
    return bool(re.search(r'[A-Za-z]{3}', t)) and (t[0].isupper() or ' ' in t)
keys = {}
for f in sorted(glob.glob(f'{ROOT}/Sources/WacomCompanion/*.swift') + glob.glob(f'{ROOT}/Sources/CompanionCore/*.swift')):
    if os.path.basename(f) in SKIP_FILES: continue
    src = open(f, encoding='utf-8').read()
    for ln, t in literals(src):
        plain = t.replace('%@', '').replace('%%', '%')
        if len(plain.strip()) < 2: continue
        if not TR.search(plain) and not looks_ui(plain): continue
        keys.setdefault(t, f'{os.path.basename(f)}:{ln}')
json.dump(keys, open(f'{ROOT}/Localization/keys.json', 'w'), ensure_ascii=False, indent=1)
print(len(keys), 'keys')
