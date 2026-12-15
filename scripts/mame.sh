#!/bin/sh
# Run MAME's Apple //e (enhanced) driver with the freshly built ROM.
#
# MAME looks for each ROM file in every directory of -rompath in order, so
# build/mame (our CD/EF chips) comes first and your own ROM directory
# supplies the rest of the apple2ee set (character, keyboard and Disk II
# ROMs).  Set ALTROM_ROMPATH to that directory (default: roms/ in this repo,
# which is where scripts/fetch-support-roms.sh puts them).
#
# ALTROM_MAMEDIR replaces build/mame, e.g. build/lang/mame for the new
# language's ROM ("make runlang").
#
# Any extra arguments are passed to MAME, e.g.
#     scripts/mame.sh -flop1 ProDOS_2_4_3.po
set -e
cd "$(dirname "$0")/.."
MAME=${MAME:-mame}
command -v "$MAME" >/dev/null 2>&1 || MAME=/usr/games/mame
ROMPATH="${ALTROM_MAMEDIR:-build/mame};${ALTROM_ROMPATH:-roms}"
exec "$MAME" apple2ee -rompath "$ROMPATH" -skip_gameinfo "$@"
