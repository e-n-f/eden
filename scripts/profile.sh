#!/bin/sh
# Profile Eden: type an entry, trace every instruction the CPU runs while
# it runs, and print the routines that took the most time.
#
#     scripts/profile.sh SECONDS 'TYPED'
#
# TYPED is typed as testlang.sh types it ({LBRACE}, {WAIT9}, \n, ...);
# the trace starts with the last key and runs for SECONDS of emulated
# time (or until the prompt waits for a key again, if that is sooner).
# The trace is large (about 50MB a second), so keep SECONDS short: a few
# seconds of a loop is enough.  It boots build/eden.po, so os.load works.
# The trace is left in build/profile.log; tools/profile.py tallies it.
#
# Each instruction's cycles are worked out from its addressing mode,
# which matches the //e's 1.02 MHz to within 1%.
set -e
cd "$(dirname "$0")/.."
cp build/eden.po build/profile.po
rm -f build/profile.log
EDEN_MAMEDIR=build/mame EDEN_WAIT=10 EDEN_AFTER="$1" EDEN_TYPE="$2" \
    EDEN_TRACE=build/profile.log scripts/mame.sh -debug -debugger none \
    -flop1 build/profile.po -video none -sound none -nothrottle \
    -autoboot_script scripts/screen.lua 2>/dev/null |
    sed -n '/^----- screen/,/^-\{18\}$/p' | grep -v '^\s*$'
rm -f build/profile.po
python3 tools/profile.py build/eden.lbl build/eden.map build/profile.log
