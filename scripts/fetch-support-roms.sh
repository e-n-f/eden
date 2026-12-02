#!/bin/sh
# Download the parts of MAME's apple2ee ROM set that this project does not
# build (character generator, keyboard encoder, Disk II boot and sequencer
# ROMs, Mockingboard speech ROM) into roms/apple2ee/.  These are Apple
# copyrighted binaries, so they are not committed; roms/ is in .gitignore.
# Also downloads a ProDOS 2.4.3 boot disk for the tests.
#
# Source: the BIOS bundle the Internet Archive uses for its in-browser MAME.
set -e
cd "$(dirname "$0")/.."
URL=https://archive.org/download/emularity_bios_v1/apple2e.zip
mkdir -p roms/apple2ee
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT
curl -fsSL -o "$tmp/apple2e.zip" "$URL"
for f in 342-0265-a.chr 341-0132-d.e12 341-0027-a.p5 341-0028-a.rom sc01a.bin; do
    unzip -o -q -j "$tmp/apple2e.zip" "$f" -d roms/apple2ee
done
# Stock CD/EF chips too, for comparison runs (scripts/mame.sh never uses them
# unless you point ALTROM_ROMPATH at roms/stock).
mkdir -p roms/stock/apple2ee
for f in 342-0303-a.e8 342-0304-a.e10; do
    unzip -o -q -j "$tmp/apple2e.zip" "$f" -d roms/stock/apple2ee
done
cat roms/stock/apple2ee/342-0304-a.e10 roms/stock/apple2ee/342-0303-a.e8 > roms/stock/apple2e-enhanced.rom
(cd roms && shasum -a 256 apple2ee/* stock/apple2e-enhanced.rom 2>/dev/null || sha256sum apple2ee/* stock/apple2e-enhanced.rom)

# ProDOS 2.4.3 (freely distributed; see https://prodos8.com) for boot tests.
mkdir -p roms/disks
curl -fsSL -o roms/disks/ProDOS_2_4_3.po \
    https://raw.githubusercontent.com/ProDOS-8/ProDOS8-Releases/master/ProDOS_2_4_3.po
