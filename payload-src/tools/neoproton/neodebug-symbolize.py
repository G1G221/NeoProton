# neodebug-symbolize.py LIBDIR < lines: turns "ntdll.so+0x26720" into "ntdll.so:server_select" using the
# library's own symbol table (local symbols included, which the in-game profiler cannot see); our own PE
# DLLs ("xtajit.dll+0x1234", an offset from the image base) are looked up the same way, C++ names demangled
import bisect, os, re, subprocess, sys
libdir = sys.argv[1]
tables = {}
def table(mod):
    if mod not in tables:
        path = next((os.path.join(d, mod) for d in libdir.split(':') if os.path.isfile(os.path.join(d, mod))), None)
        syms = []
        if path:
            base = 0
            if mod.endswith(('.dll', '.exe')):
                hdr = subprocess.run(['objdump', '-p', path], capture_output=True, text=True).stdout
                m = re.search(r'ImageBase\s+([0-9a-fA-F]+)', hdr)
                base = int(m.group(1), 16) if m else 0
            out = subprocess.run(['nm', '-n', '-C', path], capture_output=True, text=True).stdout
            for l in out.splitlines():
                p = l.split(None, 2)
                if len(p) == 3 and p[1] in 'tT':
                    name = p[2] if base else p[2].lstrip('_')
                    syms.append((int(p[0], 16) - base, name.split('(')[0]))
        tables[mod] = ([a for a, _ in syms], [n for _, n in syms])
    return tables[mod]
def sym(m):
    mod, off = m.group(1), int(m.group(2), 16)
    addrs, names = table(mod)
    i = bisect.bisect_right(addrs, off) - 1
    return f'{mod}:{names[i]}' if i >= 0 else m.group(0)
for line in sys.stdin:
    sys.stdout.write(re.sub(r'([\w.\-]+\.(?:so|dylib|dll))\+0x([0-9a-f]+)', sym, line))
