# Eden

Eden is a programming language for the Apple //e, in the ROM in place of
Applesoft BASIC. It is an alternate history: what if the people who wrote the
Apple II firmware had known then what we know now? The name is for the
apple, the serpent and the garden: Apple, Python and a paradise of
programming, in 1980s spirit.

The prompt is a small editor on the screen, which runs what is typed and
prints the result; a line that leaves brackets open goes on in a new row,
and Ctrl-E brings a function's code back to edit. Numbers, strings, lists,
dicts, indexing, variables, blocks, `if`/`else`, both kinds of `for`,
list and dict comprehensions, functions and closures work, and a compacting garbage
collector reclaims memory. The packages `con`, `hw`, `to` and a small `math`
print, read lines, reach the hardware and convert values.

**Extended Eden** is Eden with EDEN.SYSTEM, a ProDOS `.system` file on
Eden's disk, which adds `os` (files), `gr` (lo-res and hi-res graphics) and
the rest of `math`.

**The RAM build** is Extended Eden for a stock Enhanced //e or //c with
128K, or a IIgs, with no new ROM: its EDEN.SYSTEM loads the whole language into the
aux language card and keeps the heap in aux memory, about 37K of it, with
main memory left for graphics pages, loaded files and file buffers.

The documentation:

| File | What it says |
|------|--------------|
| `docs/reference.md` | The language as it is now, with what each feature costs in ROM |
| `docs/syntax.md` | Why the language is the way it is |
| `docs/decisions.md` | Changes weighed, with their costs and what was decided: `if` as an expression, `//` comments, faster locals |
| `docs/implementation.md` | How the interpreter works: the ROM and memory layout, an entry from the keyboard to its result, variables and calls, the collector, EDEN.SYSTEM, the RAM build, known problems |
| `docs/values.md` | How values and heap objects are laid out, and how the garbage collector works |
| `docs/programs.md` | The tokenized code the interpreter stores and runs |
| `docs/history.md` | The log kept while Eden was built, step by step, and the plans it started from |
| `docs/vm.md` | A Sweet 16-style VM that was tried and taken out |

The source is commented throughout: each file starts with what it does
and how it fits with the rest, and each routine says what it takes,
gives and changes.

## Building

You need [cc65](https://cc65.github.io/) (ca65 and ld65), Python 3, curl,
unzip, and MAME to run it. On macOS:

```bash
brew install cc65 mame
```

Then download the stock ROMs and a ProDOS disk (into `roms/`, which is not
committed):

```bash
scripts/fetch-support-roms.sh
```

```bash
make            # build/eden.rom, the MAME chip images, and build/eden.po
make run        # MAME with Eden's ROM, no disk
make rundisk    # MAME, booting Eden's disk (Extended Eden)
make test       # headless MAME tests
make ram        # the RAM build's disk, build/ram/eden.po
make runram     # MAME with the stock ROMs, booting the RAM build's disk
make testram    # the headless tests on the RAM build
make testramc   # the same on a //c, and testramgs on a IIgs
```

## How the ROM is made

Nothing of Apple's is built here. The ROM is the stock Enhanced //e ROM
(342-0304-A and 342-0303-A, $C000-$FFFF), which
`scripts/fetch-support-roms.sh` downloads from the Internet Archive's MAME
BIOS bundle, with Eden laid over it:

* ld65 links `src/lang/` into one file for each block of the stock ROM that
  Eden replaces (`lang.cfg`): Applesoft ($D000-$F7FF), and parts of the
  internal $Cxxx firmware and the Monitor that Eden no longer needs (the
  80-column firmware's Pascal protocol, the cassette routines, the
  mini-assembler, the self-test and most of the disassembler).
* `src/lang/patches.s` lists those blocks, and patches the handful of bytes
  in the firmware that stays that would reach them.
* `tools/overlay.py` lays the files over a copy of the stock image, after
  checking its SHA-256, and `tools/romsum.py` puts the two ROM checksums
  right.

`scripts/mame.sh` runs MAME's `apple2ee` driver with `-rompath
"build/mame;roms"`, so the two chips built here override the stock ones and
the rest of the set comes from `roms/`.

## Where the code came from

The floating point (`src/lang/fp.s`) is Steve Wozniak's routines from
"Floating Point Routines for the 6502" by Roy Rankin and Steve Wozniak (Dr.
Dobb's Journal, August 1976), also listed in the 1978 Apple II Reference
Manual (the "Red Book"), with new decimal input and output. EDEN.SYSTEM's
hi-res graphics (`src/system/gr.s`) are Wozniak's routines from the
Programmer's Aid #1 manual (1978), with a few changes noted in the source. Everything else is new.

Eden's history up to its move here was in the apple2-altrom project, which
rebuilt the whole //e ROM from Apple's source; only Eden's own files were
carried over.

## Layout

| Path | Contents |
|------|----------|
| `src/lang/`      | Eden, in the ROM |
| `src/lang/patches.s` | What Eden replaces in the stock ROM, and the patches |
| `src/system/`    | EDEN.SYSTEM: `os`, `gr` and more of `math`, loaded by ProDOS |
| `src/include/`   | Assembler macros |
| `lang.cfg`       | ld65 layout of Eden's parts of the ROM |
| `system.cfg`     | ld65 layout of EDEN.SYSTEM |
| `ram.cfg`        | ld65 layout of the RAM build's language, in the aux language card |
| `systemram.cfg`  | ld65 layout of the RAM build's EDEN.SYSTEM |
| `src/lang/ramio.s` | The RAM build's code in main memory: firmware trampolines, output, ProDOS calls |
| `src/system/ramload.s` | The RAM build's loader |
| `src/system/auxcalls.s` | The RAM build's calls from EDEN.SYSTEM into the language |
| `disk/`          | Eden code put on Eden's disk as text files, for `os.load` (`qsort.eden` is `QSORT`) |
| `tools/overlay.py` | Lays Eden's parts over the stock ROM |
| `tools/romsum.py` | Fills in the two ROM checksum bytes |
| `tools/romsyms.py` | The ROM's labels, for EDEN.SYSTEM to call |
| `tools/prodos.py` | Reads and writes ProDOS disk images |
| `tools/mathcoef.py` | Fits the polynomials of EDEN.SYSTEM's `math` |
| `scripts/`       | ROM fetcher, MAME launcher, headless tests |
