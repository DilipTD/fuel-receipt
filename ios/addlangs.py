#!/usr/bin/env python3
"""Register every <lang>.lproj/Localizable.strings found in DrVittuOBD/ with the Xcode project
and Info.plist (CFBundleLocalizations). Safe to run again."""
import os, re, random, glob
root = os.path.dirname(os.path.abspath(__file__))
pbx = os.path.join(root, 'DrVittuOBD.xcodeproj', 'project.pbxproj')
plist = os.path.join(root, 'DrVittuOBD', 'Info.plist')
langs = sorted(os.path.basename(os.path.dirname(p))[:-6]
               for p in glob.glob(os.path.join(root, 'DrVittuOBD', '*.lproj', 'Localizable.strings')))
s = open(pbx).read()
def nid(): return ''.join(random.choice('0123456789ABCDEF') for _ in range(24))
vg = re.search(r'(\w{24}) /\* Localizable\.strings \*/ = \{\n\t\t\tisa = PBXVariantGroup;\n\t\t\tchildren = \(\n', s)
added = []
for l in langs:
    q = f'"{l}"' if '-' in l else l
    if f'path = {l}.lproj/Localizable.strings;' in s: continue
    fid = nid()
    s = s.replace('/* Begin PBXFileReference section */\n', '/* Begin PBXFileReference section */\n'
        f'\t\t{fid} /* {l} */ = {{isa = PBXFileReference; lastKnownFileType = text.plist.strings; name = {q}; path = {l}.lproj/Localizable.strings; sourceTree = "<group>"; }};\n', 1)
    vg = re.search(r'(\w{24}) /\* Localizable\.strings \*/ = \{\n\t\t\tisa = PBXVariantGroup;\n\t\t\tchildren = \(\n', s)
    s = s[:vg.end()] + f'\t\t\t\t{fid} /* {l} */,\n' + s[vg.end():]
    added.append(l)
m = re.search(r'knownRegions = \(\n((?:\t\t\t\t[^\n]*\n)*?)\t\t\t\);', s)
have = set(x.strip().strip(',').strip('"') for x in m.group(1).splitlines())
extra = ''.join(f'\t\t\t\t{chr(34)+l+chr(34) if "-" in l else l},\n' for l in langs if l not in have)
s = s[:m.start(1)] + m.group(1) + extra + s[m.end(1):]
open(pbx, 'w').write(s)
p = open(plist).read()
arr = '\t<array>\n' + ''.join(f'\t\t<string>{l}</string>\n' for l in langs) + '\t</array>'
p = re.sub(r'(<key>CFBundleLocalizations</key>\n)\t<array>\n(?:\t\t<string>[^<]*</string>\n)*\t</array>', lambda mm: mm.group(1) + arr, p)
open(plist, 'w').write(p)
print('languages:', len(langs), 'added:', added)
