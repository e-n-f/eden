#!/usr/bin/env python3
"""
Lay the parts of the ROM that ld65 made (lang.cfg) over the stock
Enhanced //e ROM.

    tools/overlay.py STOCK.rom OUT.rom PART...

STOCK.rom is the 16K $C000-$FFFF image (342-0304-A then 342-0303-A).
Each PART is a file whose name ends in its start address in hex, as
ld65 writes them (the Makefile has it write build/part.XXXX):
build/part.C4C8 goes at $C4C8.
"""
import hashlib
import os
import sys

BASE = 0xC000
SIZE = 0x4000

# The stock image's SHA-256, so that a different ROM is not patched.
STOCK_SHA256 = 'aab38a03ca8deabbb2f868733148c2efd6f655a59cd9c5d058ef3e0b7aa86a1a'


def main():
    stock, out, parts = sys.argv[1], sys.argv[2], sys.argv[3:]
    rom = bytearray(open(stock, 'rb').read())
    if hashlib.sha256(rom).hexdigest() != STOCK_SHA256:
        sys.exit('%s is not the stock Enhanced //e ROM' % stock)
    done = []
    for part in parts:
        start = int(os.path.splitext(part)[1][1:], 16)
        data = open(part, 'rb').read()
        end = start + len(data)
        if start < BASE or end > BASE + SIZE:
            sys.exit('%s is outside $C000-$FFFF' % part)
        for s, e, p in done:
            if start < e and s < end:
                sys.exit('%s overlaps %s' % (part, p))
        done.append((start, end, part))
        rom[start - BASE:end - BASE] = data
    open(out, 'wb').write(rom)


if __name__ == '__main__':
    main()
