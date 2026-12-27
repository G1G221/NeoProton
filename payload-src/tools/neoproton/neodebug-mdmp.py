# neodebug-mdmp.py file.mdmp: exception code, address and module from a Windows minidump
import struct, sys
d = open(sys.argv[1], 'rb').read()
_, _, n, rva = struct.unpack_from('<IIII', d, 0)
st = {}
for i in range(n):
    t, sz, r = struct.unpack_from('<III', d, rva + i * 12)
    st[t] = (sz, r)
if 6 not in st:
    print('no exception record'); sys.exit()
r = st[6][1]
code, flags, rec, addr, np = struct.unpack_from('<IIQQI', d, r + 8)
params = struct.unpack_from('<%dQ' % min(np, 2), d, r + 8 + 32)
mods = []
if 4 in st:
    r4 = st[4][1]
    for i in range(struct.unpack_from('<I', d, r4)[0]):
        o = r4 + 4 + i * 108
        base, size = struct.unpack_from('<QI', d, o)
        nr = struct.unpack_from('<I', d, o + 20)[0]
        ln = struct.unpack_from('<I', d, nr)[0]
        mods.append((base, size, d[nr + 4:nr + 4 + ln].decode('utf-16le', 'replace').split('\\')[-1]))
where = next((f'{m} +{addr - b:#x}' for b, s, m in mods if b <= addr < b + s), 'outside any module')
kind = {0xc0000005: 'access violation', 0xc000001d: 'illegal instruction', 0xc0000094: 'integer divide by zero',
        0xc00000fd: 'stack overflow', 0xe06d7363: 'C++ exception', 0x80000003: 'breakpoint'}.get(code, '')
acc = ''
if code == 0xc0000005 and len(params) == 2:
    acc = {0: ' reading', 1: ' writing', 8: ' executing'}.get(params[0], '') + f' {params[1]:#x}'
print(f'exception {code:#010x} {kind}{acc} at {addr:#x} ({where})')
