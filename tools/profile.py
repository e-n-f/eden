#!/usr/bin/env python3
"""Tally a MAME instruction trace by Eden's routines.

    tools/profile.py build/eden.lbl build/eden.map TRACE [N]

TRACE is what MAME's debugger writes for "trace FILE,maincpu,noloop" (as
scripts/profile.sh runs it): one instruction a line, "PC: mnemonic
operand".  Each instruction is counted for the routine it is in: the
nearest global label at or below its address, within one of the
language's segments (from the linker's map).  Other ROM addresses are
counted by page, as "(ROM FCxx)", and RAM as "(RAM)".  The count stops
where the prompt waits for a key (RDKEY, $FD0C), so a trace that runs
past the end of the program counts only the program.

Cycles are worked out from each instruction's addressing mode, as the
65C02 takes them (a taken branch adds one; a page crossed adds nothing,
so they are a little low).  Prints the N routines (default 45) that took
the most cycles, with their share of the total.
"""
import bisect
import collections
import re
import sys

RDKEY = 0xFD0C
BRANCHES = {"bra", "bcc", "bcs", "beq", "bne", "bmi", "bpl", "bvc", "bvs"}
RMW = {"inc", "dec", "asl", "lsr", "rol", "ror", "trb", "tsb"}
IMPLIED = {"pha": 3, "php": 3, "phx": 3, "phy": 3, "pla": 4, "plp": 4,
           "plx": 4, "ply": 4, "rts": 6, "rti": 6, "brk": 7}


def cycles(m, o):
    """The 65C02's cycles for mnemonic m with operand o (as MAME writes it)."""
    if o in ("", "a"):
        return IMPLIED.get(m, 2)
    if o.startswith("#") or m in BRANCHES:
        return 2
    if m == "jsr":
        return 6
    if m == "jmp":
        return 3 if o.startswith("$") else 6
    if o.startswith("<"):                           # a zero page name
        o = "$00" + (o[o.find(","):] if "," in o else "")
    if re.fullmatch(r"\$[0-9a-f]{2}", o):
        return 5 if m in RMW else 3
    if re.fullmatch(r"\$[0-9a-f]{2},[xy]", o):
        return 6 if m in RMW else 4
    if re.fullmatch(r"[$\w]+", o):                  # absolute (or a name)
        return 6 if m in RMW else 4
    if re.fullmatch(r"[$\w]+,[xy]", o):
        return 7 if m in RMW else (5 if m == "sta" else 4)
    if o.endswith("),y"):
        return 6 if m == "sta" else 5
    if o.endswith(",x)"):
        return 6
    if o.startswith("("):
        return 5
    return 3


def main():
    lbl, mapfile, trace = sys.argv[1:4]
    top = int(sys.argv[4]) if len(sys.argv) > 4 else 45
    names = {}
    for line in open(lbl):
        parts = line.split()
        addr, name = int(parts[1], 16), parts[2][1:]
        if addr >= 0xC000 and not name.startswith(("@", "__")):
            names.setdefault(addr, name)
    addrs = sorted(names)
    text = open(mapfile).read()
    text = text[text.index("Segment list"):]
    segs = [(int(m.group(1), 16), int(m.group(2), 16)) for m in
            re.finditer(r"^LANG\w*\s+([0-9A-F]{6})\s+([0-9A-F]{6})", text, re.M)]

    def routine(pc):
        if pc < 0xC000:
            return "(RAM)"
        if not any(a <= pc <= b for a, b in segs):
            return "(ROM %02Xxx)" % (pc >> 8)
        i = bisect.bisect_right(addrs, pc) - 1
        return names[addrs[i]] if i >= 0 else "?"

    ins = collections.Counter()
    cyc = collections.Counter()
    prev = None                                     # (mnemonic, pc, routine)
    for line in open(trace):
        m = re.match(r"([0-9A-F]{4}): (\w+)\s*(.*)", line)
        if not m:
            continue
        pc = int(m.group(1), 16)
        if pc == RDKEY:
            break
        if prev and prev[0] in BRANCHES and pc != prev[1] + 2:
            cyc[prev[2]] += 1                       # a branch taken
        name = routine(pc)
        ins[name] += 1
        cyc[name] += cycles(m.group(2), m.group(3).replace(" ", ""))
        prev = (m.group(2), pc, name)
    total = sum(cyc.values())
    print("%d instructions, about %d cycles (%.2f s at 1.02 MHz)"
          % (sum(ins.values()), total, total / 1020484))
    run = 0
    for name, c in cyc.most_common(top):
        run += c
        print("%-12s %5.1f%%  (to here %5.1f%%)  %d instructions"
              % (name, 100 * c / total, 100 * run / total, ins[name]))


main()
