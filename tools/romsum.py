#!/usr/bin/env python3
"""
Fill in the two ROM checksum bytes, as Apple's DOCSUM program did.

The //e self-test (Open-Apple + Solid-Apple + Reset) checks that:
  * the bytes $C100-$DFFF, except $C400, add up (mod 256) to the byte at
    $C400; $CFFF is adjusted to make this true;
  * the bytes $E000-$FFFF, except $F7FF, add up to the byte at $F7FF;
    $E006 (an unused byte in Applesoft) is adjusted to make this true.

    tools/romsum.py IN.rom OUT.rom
"""
import sys

BASE = 0xC000


def fix(rom, start, end, ref, fixup):
    rom[fixup - BASE] = 0
    s = sum(rom[start - BASE:end - BASE]) - rom[ref - BASE]
    rom[fixup - BASE] = (rom[ref - BASE] - s) & 0xFF


def main():
    rom = bytearray(open(sys.argv[1], 'rb').read())
    assert len(rom) == 0x4000
    fix(rom, 0xC100, 0xE000, 0xC400, 0xCFFF)
    fix(rom, 0xE000, 0x10000, 0xF7FF, 0xE006)
    open(sys.argv[2], 'wb').write(rom)


if __name__ == '__main__':
    main()
