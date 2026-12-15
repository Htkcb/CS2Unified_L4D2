#!/usr/bin/env python3
"""check_site.py -- offline proof that the patch site is unique and correct.

Scans client.dll exactly like the DLL does at runtime (`FindSite` in
cs2u_client.c): a `lea eax,[ecx+disp32]; ret` whose disp32 equals
m_Local.m_vecPunchAngle.  Prints the hit address and exits non-zero unless the
match count is exactly one.

Usage:
    python check_site.py ["<GAME_DIR>\\left4dead2\\bin\\client.dll"]
ASCII only.
"""

import os
import struct
import sys

DEFAULT = os.environ.get("CS2U_CLIENT_DLL", "")
PUNCH_LEN = 7
PUNCH_DISP = 0x00001204


def text_section(data):
    e = struct.unpack_from("<I", data, 0x3C)[0]
    nsec = struct.unpack_from("<H", data, e + 6)[0]
    optsz = struct.unpack_from("<H", data, e + 20)[0]
    opt = e + 24
    base = struct.unpack_from("<I", data, opt + 28)[0]
    secs = []
    st = opt + optsz
    for i in range(nsec):
        o = st + i * 40
        name = data[o:o + 8].rstrip(b"\0").decode("latin1")
        vs, va, rs, rp = struct.unpack_from("<IIII", data, o + 8)
        secs.append((name, va, vs, rp, rs))
    for name, va, vs, rp, rs in secs:
        if name == ".text":
            return base, va, data[rp:rp + rs]
    raise SystemExit("no .text section")


def main():
    path = sys.argv[1] if len(sys.argv) > 1 else DEFAULT
    if not path:
        print("usage: python check_site.py <path to client.dll> (or set CS2U_CLIENT_DLL)")
        return 2
    data = open(path, "rb").read()
    base, va, text = text_section(data)
    hits = []
    i = 0
    while True:
        i = text.find(b"\x8D\x81", i)
        if i < 0:
            break
        if i + PUNCH_LEN <= len(text) and text[i + 6] == 0xC3:
            disp = struct.unpack_from("<I", text, i + 2)[0]
            if disp == PUNCH_DISP:
                hits.append((i, disp))
        i += 1
    print("file    %s" % path)
    print("size    %d" % len(data))
    print("text    va=0x%08x size=0x%x" % (base + va, len(text)))
    for off, disp in hits:
        print("hit     rva=0x%x va=0x%08x disp=0x%x" % (off, base + va + off, disp))
    print("count   %d" % len(hits))
    if len(hits) != 1:
        print("RESULT  FAIL (need exactly one)")
        return 1
    print("RESULT  PASS")
    return 0


if __name__ == "__main__":
    sys.exit(main())
