#!/bin/sh
# Download MAME's apple2ee ROM set: the stock Enhanced //e ROM (CD and EF
# chips), which the build lays Eden over (roms/stock/apple2e-enhanced.rom),
# and the rest of the set that MAME needs (character generator, keyboard
# encoder, Disk II boot and sequencer ROMs, Mockingboard speech ROM, and
# the Super Serial Card's firmware, which the test of os.write to a slot
# uses), into roms/, and MAME's //c and IIgs sets (roms/apple2c,
# roms/apple2gs).  These are Apple's copyrighted binaries, so they are
# not committed; roms/ is in .gitignore.  Also downloads a ProDOS 2.4.3 boot disk, for
# Extended Eden's disk and the tests.
#
# Source: the BIOS bundle the Internet Archive uses for its in-browser MAME.
set -e
cd "$(dirname "$0")/.."
URL=https://archive.org/download/emularity_bios_v1/apple2e.zip
mkdir -p roms/apple2ee
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT
curl -fsSL -o "$tmp/apple2e.zip" "$URL"
for f in 342-0265-a.chr 341-0132-d.e12 341-0027-a.p5 341-0028-a.rom sc01a.bin \
         341-0065-a.bin; do
    unzip -o -q -j "$tmp/apple2e.zip" "$f" -d roms/apple2ee
done
# The stock CD/EF chips, which the Makefile patches (tools/overlay.py checks
# the image's SHA-256).  scripts/mame.sh runs them only if you point
# EDEN_MAMEDIR at roms/stock/apple2ee.
mkdir -p roms/stock/apple2ee
for f in 342-0303-a.e8 342-0304-a.e10; do
    unzip -o -q -j "$tmp/apple2e.zip" "$f" -d roms/stock/apple2ee
done
cat roms/stock/apple2ee/342-0304-a.e10 roms/stock/apple2ee/342-0303-a.e8 > roms/stock/apple2e-enhanced.rom
(cd roms && shasum -a 256 apple2ee/* stock/apple2e-enhanced.rom 2>/dev/null || sha256sum apple2ee/* stock/apple2e-enhanced.rom)

# MAME's apple2c set, for the RAM build's tests on a //c (make testramc).
curl -fsSL -o "$tmp/apple2c.zip" https://archive.org/download/emularity_bios_v1/apple2c.zip
mkdir -p roms/apple2c
unzip -o -q -j "$tmp/apple2c.zip" -d roms/apple2c
# And MAME's apple2gs set (a IIgs, ROM 3), for make testramgs.  (Its
# older ROMs are in folders of their own in the zip, which -j would put
# over ROM 3's, so only ROM 3's files are taken.)
curl -fsSL -o "$tmp/apple2gs.zip" https://archive.org/download/emularity_bios_v1/apple2gs.zip
mkdir -p roms/apple2gs
for f in 341s0632-2.bin apple2gs.chr 341-0728 341-0748; do
    unzip -o -q -j "$tmp/apple2gs.zip" "$f" -d roms/apple2gs
done

# ProDOS 2.4.3 (freely distributed; see https://prodos8.com) for boot tests.
mkdir -p roms/disks
curl -fsSL -o roms/disks/ProDOS_2_4_3.po \
    https://raw.githubusercontent.com/ProDOS-8/ProDOS8-Releases/master/ProDOS_2_4_3.po
