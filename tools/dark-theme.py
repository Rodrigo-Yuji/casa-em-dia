"""Gera o bloco de modo noturno do style.css invertendo a luminosidade das cores.
Uso: python dark.py style.css  (substitui o bloco entre os marcadores, se existir)."""
import re, sys, io

START, END = '/* dark:start (gerado) */', '/* dark:end */'

def dark_hex(h):
    h = h.lstrip('#')
    if len(h) in (3, 4): h = ''.join(c*2 for c in h)
    alpha = h[6:] if len(h) == 8 else ''
    if h[:6].lower() == 'ffffff': return '#2c2e28' + alpha
    r, g, b = (int(h[i:i+2], 16)/255 for i in (0, 2, 4))
    mx, mn = max(r, g, b), min(r, g, b)
    H = S = 0.0; L = (mx+mn)/2
    if mx != mn:
        d = mx-mn
        S = d/(2-mx-mn) if L > .5 else d/(mx+mn)
        if mx == r: H = (g-b)/d + (6 if g < b else 0)
        elif mx == g: H = (b-r)/d + 2
        else: H = (r-g)/d + 4
        H /= 6
    S *= (.85 if L < .85 else .3); L = .1 + (1-L)*.82
    def f(n):
        k = (n + H*12) % 12; a = S*min(L, 1-L)
        v = L - a*max(-1, min(k-3, 9-k, 1))
        return '%02x' % int(v*255 + 0.5) if False else format(round(v*255), '02x')
    return '#' + f(0) + f(8) + f(4) + alpha

NAMED = {'white': '#ffffff', 'black': '#000000'}
def dark_value(v):
    v = re.sub(r'#[0-9a-fA-F]{3,8}\b', lambda m: dark_hex(m.group(0)) if len(m.group(0)) in (4,5,7,9) else m.group(0), v)
    return re.sub(r'(?<![\w-])(white|black)(?![\w-])', lambda m: dark_hex(NAMED[m.group(1)]), v)

COLOR_PROPS = re.compile(r'^(color|background(-color|-image)?|border(-(top|right|bottom|left))?(-color)?|outline(-color)?|fill|stroke|accent-color|caret-color|text-decoration-color|column-rule)$')
COLORISH = re.compile(r'#[0-9a-fA-F]{3,8}\b|(?<![\w-])(white|black)(?![\w-])')

def split_top(s, sep):
    out, depth, cur = [], 0, ''
    for ch in s:
        if ch in '([': depth += 1
        elif ch in ')]': depth -= 1
        if ch == sep and depth == 0: out.append(cur); cur = ''
        else: cur += ch
    out.append(cur); return out

def prefix(sel):
    sel = sel.strip()
    if sel.startswith(':root'): return ':root[data-theme=dark]' + sel[5:]
    if sel.startswith('html'): return 'html[data-theme=dark]' + sel[4:]
    return 'html[data-theme=dark] ' + sel

def match_block(css, i):  # i at '{'
    depth = 0
    for j in range(i, len(css)):
        if css[j] == '{': depth += 1
        elif css[j] == '}':
            depth -= 1
            if depth == 0: return j
    raise ValueError('unbalanced')

def rules(css):
    i, out = 0, []
    while i < len(css):
        if css[i].isspace(): i += 1; continue
        if css.startswith('@import', i) or css.startswith('@charset', i):
            j = css.index('url(', i) if css.startswith('url(', css.index(' ', i) + 1) else -1
            i = (css.index(')', j) if j >= 0 else i); i = css.index(';', i) + 1; continue
        b = css.index('{', i); pre = css[i:b].strip(); e = match_block(css, b)
        if pre.startswith('@media') or pre.startswith('@supports'):
            out.append((pre, rules(css[b+1:e])))
        elif pre.startswith('@'):
            pass  # keyframes, font-face
        else:
            out.append((pre, css[b+1:e]))
        i = e + 1
    return out

def emit(items):
    parts = []
    for pre, body in items:
        if isinstance(body, list):
            inner = emit(body)
            if inner: parts.append(pre + '{' + inner + '}')
            continue
        decls = []
        for d in split_top(body, ';'):
            if ':' not in d: continue
            prop, val = d.split(':', 1); prop = prop.strip(); val = val.strip()
            if prop.startswith('--'):
                if COLORISH.search(val): decls.append(prop + ':' + dark_value(val))
            elif COLOR_PROPS.match(prop):
                decls.append(prop + ':' + dark_value(val))
        if decls:
            parts.append(','.join(prefix(s) for s in split_top(pre, ',')) + '{' + ';'.join(decls) + '}')
    return ''.join(parts)

path = sys.argv[1]
css = io.open(path, encoding='utf-8').read()
if START in css:
    css = css[:css.index(START)].rstrip() + '\n'
clean = re.sub(r'/\*.*?\*/', '', css, flags=re.S)
bg = dark_hex('#f7f8f3')
block = (START + '\n:root[data-theme=dark]{color-scheme:dark;--house-cutout:' + bg + '}' + emit(rules(clean)) +
         'html[data-theme=dark] .badge:not(.got){filter:grayscale(1) brightness(.8)}' + '\n' + END + '\n')
io.open(path, 'w', encoding='utf-8', newline='\n').write(css + block)
print('dark bg', bg, 'block chars', len(block))
