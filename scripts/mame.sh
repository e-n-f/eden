#!/bin/sh
# Run MAME's Apple //e (enhanced) driver with Eden's ROM.
#
# MAME looks for each ROM file in every directory of -rompath in order, so
# build/mame (our CD/EF chips) comes first and your own ROM directory
# supplies the rest of the apple2ee set (character, keyboard and Disk II
# ROMs).  Set EDEN_ROMPATH to that directory (default: roms/ in this repo,
# which is where scripts/fetch-support-roms.sh puts them).
#
# EDEN_MAMEDIR replaces build/mame.  EDEN_MACHINE is MAME's driver
# (default apple2ee; apple2c for the RAM build on a //c, with the stock
# ROMs, EDEN_MAMEDIR=roms/stock).
#
# Any extra arguments are passed to MAME, e.g.
#     scripts/mame.sh -flop1 ProDOS_2_4_3.po
set -e
cd "$(dirname "$0")/.."
MAME=${MAME:-mame}
command -v "$MAME" >/dev/null 2>&1 || MAME=/usr/games/mame
ROMPATH="${EDEN_MAMEDIR:-build/mame};${EDEN_ROMPATH:-roms}"
exec "$MAME" "${EDEN_MACHINE:-apple2ee}" -rompath "$ROMPATH" -skip_gameinfo "$@"
