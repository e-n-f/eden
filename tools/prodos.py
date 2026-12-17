#!/usr/bin/env python3
"""
Read and write ProDOS disk images in ProDOS block order (.po), enough to
build the language's boot disk and to check what a test wrote to it.

    tools/prodos.py ls IMAGE
    tools/prodos.py get IMAGE NAME [OUT]        (OUT omitted: to stdout)
    tools/prodos.py new IMAGE VOLUME --boot SRC [--copy NAME]...
                        [--add NAME=FILE[,TYPE[,AUX]]]...

`new` makes an empty 140K volume whose boot blocks (0 and 1) come from
the image SRC, copies the files named by --copy from SRC (PRODOS, say),
and adds files from the host: TYPE and AUX are hex (default 06, 0000:
BIN), e.g. --add LANG.SYSTEM=build/lang.system,FF,2000.

Only the volume directory is used (no subdirectories), and files are
seedlings or saplings (up to 128K), which is all a 140K disk needs.
"""
import sys
import time

BLOCK = 512
VOLDIR = 2          # key block of the volume directory (blocks 2-5)
NDIRBLK = 4
BITMAP = 6
ENTLEN = 0x27
PERBLOCK = 0x0D


def w16(b, i, v):
    b[i] = v & 0xFF
    b[i + 1] = (v >> 8) & 0xFF


def r16(b, i):
    return b[i] | b[i + 1] << 8


def prodos_date():
    t = time.localtime()
    d = (t.tm_year % 100) << 9 | t.tm_mon << 5 | t.tm_mday
    return bytes([d & 0xFF, d >> 8, t.tm_min, t.tm_hour])


class Volume:
    def __init__(self, data):
        self.d = bytearray(data)

    def block(self, n):
        return self.d[n * BLOCK:(n + 1) * BLOCK]

    def put(self, n, data):
        data = bytes(data) + bytes(BLOCK - len(data))
        self.d[n * BLOCK:(n + 1) * BLOCK] = data

    def total(self):
        return r16(self.block(VOLDIR), 4 + 0x25)

    # The directory's entries: (block, offset) of each, header excluded.
    def entries(self):
        n = VOLDIR
        first = True
        while n:
            b = self.block(n)
            for k in range(PERBLOCK):
                if first and k == 0:
                    continue
                yield n, 4 + k * ENTLEN
            first = False
            n = r16(b, 2)

    def files(self):
        for n, off in self.entries():
            e = self.block(n)[off:off + ENTLEN]
            if e[0] >> 4 in (1, 2, 3):
                yield n, off, e

    def find(self, name):
        name = name.upper()
        for n, off, e in self.files():
            if e[1:1 + (e[0] & 15)].decode() == name:
                return n, off, e
        return None

    def read(self, name):
        f = self.find(name)
        if not f:
            raise SystemExit(f"{name}: not found")
        _, _, e = f
        kind, key, eof = e[0] >> 4, r16(e, 17), e[21] | e[22] << 8 | e[23] << 16
        if kind == 1:
            blocks = [key]
        elif kind == 2:
            ix = self.block(key)
            blocks = [ix[i] | ix[256 + i] << 8 for i in range(256)]
        else:
            raise SystemExit(f"{name}: tree files aren't handled")
        data = b''.join(bytes(BLOCK) if b == 0 else bytes(self.block(b))
                        for b in blocks)
        return data[:eof], e[16], r16(e, 31)

    # The free-block bitmap: a 1 bit is a free block.
    def alloc(self):
        bm = self.block(BITMAP)
        for n in range(self.total()):
            if bm[n >> 3] & (0x80 >> (n & 7)):
                bm[n >> 3] &= ~(0x80 >> (n & 7)) & 0xFF
                self.put(BITMAP, bm)
                return n
        raise SystemExit("disk full")

    def add(self, name, data, ftype, aux):
        name = name.upper()
        if self.find(name):
            raise SystemExit(f"{name}: already there")
        nblk = max(1, -(-len(data) // BLOCK))
        if nblk > 256:
            raise SystemExit(f"{name}: too big")
        blocks = []
        for i in range(nblk):
            b = self.alloc()
            self.put(b, data[i * BLOCK:(i + 1) * BLOCK])
            blocks.append(b)
        if nblk == 1:
            kind, key, used = 1, blocks[0], 1
        else:
            key = self.alloc()
            ix = bytearray(BLOCK)
            for i, b in enumerate(blocks):
                ix[i], ix[256 + i] = b & 0xFF, b >> 8
            self.put(key, ix)
            kind, used = 2, nblk + 1
        for n, off in self.entries():
            b = self.block(n)
            if b[off] >> 4 == 0:
                break
        else:
            raise SystemExit("directory full")
        e = bytearray(ENTLEN)
        e[0] = kind << 4 | len(name)
        e[1:1 + len(name)] = name.encode()
        e[16] = ftype
        w16(e, 17, key)
        w16(e, 19, used)
        e[21], e[22], e[23] = len(data) & 0xFF, len(data) >> 8 & 0xFF, len(data) >> 16
        e[24:28] = prodos_date()
        e[30] = 0xE3
        w16(e, 31, aux)
        e[33:37] = prodos_date()
        w16(e, 37, VOLDIR)
        b[off:off + ENTLEN] = e
        self.put(n, b)
        h = self.block(VOLDIR)
        w16(h, 4 + 0x21, r16(h, 4 + 0x21) + 1)
        self.put(VOLDIR, h)


def new_volume(name, boot, total=280):
    v = Volume(bytes(total * BLOCK))
    v.d[0:2 * BLOCK] = boot.d[0:2 * BLOCK]
    for i in range(NDIRBLK):
        b = bytearray(BLOCK)
        w16(b, 0, VOLDIR + i - 1 if i else 0)
        w16(b, 2, VOLDIR + i + 1 if i < NDIRBLK - 1 else 0)
        v.put(VOLDIR + i, b)
    h = v.block(VOLDIR)
    name = name.upper()
    h[4] = 0xF0 | len(name)
    h[5:5 + len(name)] = name.encode()
    h[4 + 0x18:4 + 0x1C] = prodos_date()
    h[4 + 0x1E] = 0xC3
    h[4 + 0x1F] = ENTLEN
    h[4 + 0x20] = PERBLOCK
    w16(h, 4 + 0x23, BITMAP)
    w16(h, 4 + 0x25, total)
    v.put(VOLDIR, h)
    bm = bytearray(BLOCK)
    for n in range(BITMAP + 1, total):
        bm[n >> 3] |= 0x80 >> (n & 7)
    v.put(BITMAP, bm)
    return v


def main(argv):
    if len(argv) < 3:
        raise SystemExit(__doc__)
    cmd, image = argv[1], argv[2]
    if cmd == 'ls':
        v = Volume(open(image, 'rb').read())
        for _, _, e in v.files():
            eof = e[21] | e[22] << 8 | e[23] << 16
            print(f"{e[1:1 + (e[0] & 15)].decode():15} ${e[16]:02X} "
                  f"${r16(e, 31):04X} {eof:6}")
    elif cmd == 'get':
        v = Volume(open(image, 'rb').read())
        data, _, _ = v.read(argv[3])
        if len(argv) > 4:
            open(argv[4], 'wb').write(data)
        else:
            sys.stdout.buffer.write(data)
    elif cmd == 'new':
        args = argv[4:]
        boot, copies, adds = None, [], []
        while args:
            opt, val = args[0], args[1]
            args = args[2:]
            if opt == '--boot':
                boot = Volume(open(val, 'rb').read())
            elif opt == '--copy':
                copies.append(val)
            elif opt == '--add':
                adds.append(val)
            else:
                raise SystemExit(f"unknown option {opt}")
        if not boot:
            raise SystemExit("--boot is needed")
        v = new_volume(argv[3], boot)
        for name in copies:
            data, ftype, aux = boot.read(name)
            v.add(name, data, ftype, aux)
        for spec in adds:
            name, rest = spec.split('=', 1)
            parts = rest.split(',')
            ftype = int(parts[1], 16) if len(parts) > 1 else 0x06
            aux = int(parts[2], 16) if len(parts) > 2 else 0
            v.add(name, open(parts[0], 'rb').read(), ftype, aux)
        open(image, 'wb').write(v.d)
    else:
        raise SystemExit(__doc__)


if __name__ == '__main__':
    main(sys.argv)
