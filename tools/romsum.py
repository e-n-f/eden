#!/usr/bin/env python3
"""
Fill in the two ROM checksum bytes, as Apple's DOCSUM program did.

The stock //e self-test (Open-Apple + Solid-Apple + Reset) checked that:
  * the bytes $C100-$DFFF, except $C400, add up (mod 256) to the byte at
    $C400; $CFFF is adjusted to make this true;
  * the bytes $E000-$FFFF, except $F7FF, add up to the byte at $F7FF;
    $E006 (an unused byte in Applesoft) is adjusted to make this true.
This ROM no longer has the self-test, but keeps the checksums right in case
other software checks them.

    tools/romsum.py IN.rom OUT.rom
    tools/romsum.py --check ROM       (exit status 1 if they are wrong)
"""
import sys

BASE = 0xC000


def fix(rom, start, end, ref, fixup):
    rom[fixup - BASE] = 0
    s = sum(rom[start - BASE:end - BASE]) - rom[ref - BASE]
    rom[fixup - BASE] = (rom[ref - BASE] - s) & 0xFF


def check(rom, start, end, ref):
    return (sum(rom[start - BASE:end - BASE]) - rom[ref - BASE]) & 0xFF == rom[ref - BASE]


def main():
    if sys.argv[1] == '--check':
        rom = open(sys.argv[2], 'rb').read()
        ok = check(rom, 0xC100, 0xE000, 0xC400) and check(rom, 0xE000, 0x10000, 0xF7FF)
        print('checksums ' + ('right' if ok else 'WRONG'))
        sys.exit(0 if ok else 1)
    rom = bytearray(open(sys.argv[1], 'rb').read())
    assert len(rom) == 0x4000
    fix(rom, 0xC100, 0xE000, 0xC400, 0xCFFF)
    fix(rom, 0xE000, 0x10000, 0xF7FF, 0xE006)
    open(sys.argv[2], 'wb').write(rom)


if __name__ == '__main__':
    main()
