#!/usr/bin/env python3
"""patch-qt.py <Qt6Core.dll>: makes it import WaitOnAddress and its wake-ups from Qt6CoreWait.dll (waitfix.c)."""
import struct, sys

OLD, NEW = b'api-ms-win-core-synch-l1-2-0.dll\0', b'Qt6CoreWait.dll\0'
KNOWN = {b'WaitOnAddress', b'WakeByAddressSingle', b'WakeByAddressAll'}
p = sys.argv[1]
d = bytearray(open(p, 'rb').read())
u32 = lambda o: struct.unpack_from('<I', d, o)[0]
pe = u32(0x3c)
n, opt = struct.unpack_from('<H', d, pe + 6)[0], pe + 24
sec = opt + struct.unpack_from('<H', d, pe + 20)[0]


def off(rva):
    for i in range(n):
        size, va, raw = u32(sec + 40 * i + 8), u32(sec + 40 * i + 12), u32(sec + 40 * i + 20)
        if va <= rva < va + size: return raw + rva - va
    raise SystemExit(f'{p}: no section holds {rva:#x}')


text = lambda o: bytes(d[o:d.index(0, o)])
o, done, names = off(u32(opt + 112 + 8)), 0, []
while u32(o + 12):
    at = off(u32(o + 12)); names.append(text(at).lower())
    if names[-1] == OLD[:-1]:
        t, used = off(u32(o) or u32(o + 16)), set()
        while v := struct.unpack_from('<Q', d, t)[0]: used.add(text(off(v) + 2) if v < 1 << 31 else v); t += 8
        if not used <= KNOWN: raise SystemExit(f'{p}: imports more from there: {used - KNOWN}')
        d[at:at + len(OLD)] = NEW.ljust(len(OLD), b'\0'); done += 1
    o += 20
if done == 1: open(p, 'wb').write(d); print('Qt6Core: sleeps through Qt6CoreWait.dll')
elif NEW[:-1].lower() not in names: raise SystemExit(f'{p}: no such import')
