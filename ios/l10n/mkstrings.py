import json, sys, os, re
order = json.load(open(__import__('os').path.join(__import__('os').path.dirname(__file__),'order.json')))
base = __import__('os').path.join(__import__('os').path.dirname(__file__), '..', 'DrVittuOBD')
def esc(v):
    v = v.replace('\\n', '\x00')          # keep typed \n
    v = v.replace('\\', '\\\\').replace('"', '\\"')
    return v.replace('\x00', '\\n')
for lang in sys.argv[1:]:
    tr = {}
    for line in open(__import__('os').path.join(__import__('os').path.dirname(__file__), lang + '.txt'), encoding='utf-8'):
        line = line.rstrip('\n')
        if not line.strip(): continue
        i, _, t = line.partition('|')
        tr[int(i)] = t.strip()
    import os.path as op
    old = {}
    pth = f'{base}/{lang}.lproj/Localizable.strings'
    if op.exists(pth):
        for ln in open(pth, encoding='utf-8'):
            mm = re.match(r'^"((?:[^"\\]|\\.)*)"\s*=\s*"((?:[^"\\]|\\.)*)";', ln)
            if mm: old[mm.group(1)] = mm.group(2)
    for i, k in enumerate(order):
        if i not in tr and k in old: tr[i] = old[k].replace('\\"', '"')
    missing = [i for i in range(len(order)) if i not in tr]
    out = ['/* Machine translation – native review recommended. Keys are the English text. */']
    for i, k in enumerate(order):
        t = tr.get(i)
        if not t: continue
        # keep leading/trailing spaces & separators of the English key
        lead = re.match(r'^\s*', k).group(0); trail = re.search(r'\s*$', k).group(0)
        out.append(f'"{k}" = "{lead}{esc(t)}{trail}";')
    os.makedirs(f'{base}/{lang}.lproj', exist_ok=True)
    open(f'{base}/{lang}.lproj/Localizable.strings', 'w', encoding='utf-8').write('\n'.join(out) + '\n')
    print(lang, len(tr), 'missing', missing[:10], len(missing))
