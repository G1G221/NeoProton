#!/usr/bin/env python3
# SPDX-License-Identifier: GPL-3.0-or-later
"""make-update.py <new NeoProton.app> <NeoProton.dmg> <output folder> [older NeoProton.app ...]

Writes update.json and one small patch per older app (only the changed files). Upload all of it, with the DMG, to the
GitHub release. The app checks the result against our signature, so a patch can only ever produce exactly this app."""
import filecmp, hashlib, json, os, plistlib, shutil, stat, subprocess, sys, tempfile

def info(app):
    with open(f'{app}/Contents/Info.plist', 'rb') as f: return plistlib.load(f)

def entries(app):
    out = {}
    for d, dirs, files in os.walk(app):
        for n in dirs + files:
            p = os.path.join(d, n); s = os.lstat(p)
            out[os.path.relpath(p, app)] = ('l', os.readlink(p)) if stat.S_ISLNK(s.st_mode) else \
                ('d', 0) if stat.S_ISDIR(s.st_mode) else ('f', s.st_mode & 0o777)
    return out

def record(path, **more):
    h = hashlib.sha256()
    with open(path, 'rb') as f:
        while b := f.read(1 << 20): h.update(b)
    return dict(name=os.path.basename(path), size=os.path.getsize(path), sha256=h.hexdigest(), **more)

new, dmg, out, *olds = [os.path.abspath(a) for a in sys.argv[1:]]
os.makedirs(out, exist_ok=True)
i = info(new); build = i['CFBundleVersion']; have = entries(new); patches = []
for old in olds:
    before = info(old)['CFBundleVersion']; had = entries(old)
    if int(before) >= int(build): sys.exit(f'{old} is not older')
    gone = sorted(p for p in had if p not in have or had[p][0] != have[p][0] or (had[p][0] == 'l' and had[p] != have[p]))
    changed = [p for p, e in have.items() if e[0] != 'd' and (had.get(p) != e or
        (e[0] == 'f' and not filecmp.cmp(f'{old}/{p}', f'{new}/{p}', shallow=False)))]
    changed += [p for p, e in have.items() if e[0] == 'd' and had.get(p) != e]
    with tempfile.TemporaryDirectory(dir=out) as t:
        os.mkdir(f'{t}/files')
        with open(f'{t}/removed.txt', 'w') as f: f.write(''.join(p + '\n' for p in gone))
        for p in changed:
            q = f'{t}/files/{p}'
            if have[p][0] == 'd': os.makedirs(q, exist_ok=True); continue
            os.makedirs(os.path.dirname(q), exist_ok=True); shutil.copy2(f'{new}/{p}', q, follow_symlinks=False)
        name = f'{out}/NeoProton-{before}-{build}.tar.xz'
        subprocess.run(['/usr/bin/tar', '--no-mac-metadata', '--uid', '0', '--gid', '0', '--options', 'xz:compression-level=6,xz:threads=3',
                        '-cJf', name, '-C', t, 'removed.txt', 'files'], check=True)
    r = record(name, **{'from': before})
    print(f'{before} -> {build}: {len(changed)} changed, {len(gone)} removed, {r["size"] / 1e6:.1f} MB')
    patches.append(r)
manifest = dict(version=i['CFBundleShortVersionString'], build=build, minimumSystem=i['LSMinimumSystemVersion'], dmg=record(dmg), patches=patches)
# The donation goal shown in the app: real numbers, kept by hand in support.json next to this script.
goal = os.path.join(os.path.dirname(os.path.abspath(__file__)), 'support.json')
if os.path.exists(goal):
    with open(goal) as f: s = json.load(f)
    assert isinstance(s['goal'], str) and isinstance(s['target'], int) and isinstance(s['raised'], int) and s['target'] > 0 <= s['raised']
    assert all(isinstance(n, str) for n in s.get('supporters', []))
    manifest['support'] = dict(goal=s['goal'], target=s['target'], raised=s['raised'], supporters=s.get('supporters', []))
with open(f'{out}/update.json', 'w') as f:
    json.dump(manifest, f, indent=1)
