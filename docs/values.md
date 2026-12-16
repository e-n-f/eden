# Value representation for a replacement language

Working notes for the language that would eventually replace Applesoft.
Nothing here is implemented yet; this is the starting point for the
design, beginning with what a value looks like in memory.

## Goals

* Every value is the same size, 3 bytes, so variables, list elements,
  dict entries and stack slots are all uniform 3-byte slots.
* Small, common values (integers, booleans, very short strings, nil) are
  stored inline and never allocate.
* Everything else lives in a garbage-collected heap that spans both main
  and auxiliary memory on a 128K //e.
* Every value is tagged, so the collector knows exactly which words are
  pointers. This allows a precise, compacting, linear-time collector, in
  place of Applesoft's O(n²) string garbage collection.

## Layout

A value is a tag byte followed by two payload bytes:

```
  v+0   v+1   v+2
  tag   LL    HH
```

Putting the tag first means that when a value sits in zero page at `v`,
`v+1`/`v+2` is already a little-endian pointer: `LDA (v+1),Y` reads a heap
object without copying the pointer anywhere. For an inline string, the
characters are at `v+1`/`v+2`, so they can be addressed in place too.

### Tags

```
00 LL HH   integer 0 .. 65535           ┐ 24-bit two's complement,
FF LL HH   integer -65536 .. -1         ┘ tag is the top byte
04 -- --   empty string ""              ┐
05 AA --   1-character string           │ length = tag & 3
06 AA BB   2-character string           ┘
07 nn --   constant: nn = nil, false, true, eof, …
8b LL HH   float                        ┐
9b LL HH   short string (3–255 chars)   │ heap pointer to address HHLL
9c LL HH   long string (256+ chars)     │ b = bank: 0 main, 1 aux
Ab LL HH   list                         │ c = 2 + bank: 2 main, 3 aux
Bb LL HH   dict                         │
Cb LL HH   function / closure           │
Db LL HH   native code binding          │
Eb LL HH   byte buffer (reserved)       ┘
F0/F1      internal: block of values    ┐ never visible to programs
F2/F3      internal: block of bytes     ┘ (bank in bit 0)
```

All other tags are unused for now. Bytes shown as `--` are ignored and
should be written as zero so values can be compared bytewise.

Useful tests:

* **Heap pointer?** Tag in `$80`–`$EF`: `CMP #$80 / BCC immediate /
  CMP #$F0 / BCS immediate`. A jump table indexed by the tag's high nibble
  works as well.
* **Bank:** `LDA tag / LSR` puts the bank bit in carry.
* **String length (inline):** `LDA tag / AND #3`.
* **Long string?** Tag `$92` or `$93`: within the string family, bit 1
  of the tag. Dispatch on the high nibble still sees one string type.

## Integers

Inline integers are 24-bit two's-complement numbers stored as
`HH LL` = bits 15–0 and the tag byte = bits 23–16, limited to values whose
top byte is `$00` or `$FF`. The range is -65536 to 65535.

* Arithmetic is an ordinary 3-byte `ADC`/`SBC` chain (low, high, tag).
  The result is still an inline integer if its top byte is `$00` or `$FF`;
  otherwise the result is converted to a float.
* The whole 0–65535 range fits, so `PEEK`, `POKE` and `CALL` take
  addresses as written, with no negative-address workaround.
* There are no boxed (heap) integers. Applesoft's 5-byte float has a
  32-bit mantissa, so it represents every integer up to ±2³² exactly.
  Boxed integers would only make 17–32-bit integer arithmetic faster, at
  the cost of a fourth numeric representation in every arithmetic routine.

No 16-bit float format is precise enough to be worth having inline.

## Strings

Strings are immutable. A string of 0, 1 or 2 characters is always inline;
anything longer is on the heap (or static in ROM, below).

There are two heap string types:

* **Short strings** (tag `$90`/`$91`), 3 to 255 characters, have a 1-byte
  length. A whole short string can be walked with `LDA (ptr),Y`, with
  `Y` counting up to the length and no page crossings to handle. This is
  the case nearly every string will be, as in Applesoft.
* **Long strings** (tag `$92`/`$93`), 256 characters or more, have a
  2-byte length. Code that walks one has to advance the pointer's high
  byte each time `Y` wraps.

Applesoft's 255-character limit goes away without slowing down the
common case. As with inline strings, the representation is canonical: a
result of 255 characters or fewer is always a short string, and only a
result of 256 or more is long. So concatenation can turn two short
strings into a long one, and `MID$` of a long string can give a short
or inline one.

String routines work on a view of a string: (pointer, length, bank).

* For a heap string, the pointer and length come from the object. The
  length is 16 bits, with a high byte of zero for short strings, so
  routines that can only handle short strings can check one byte.
* For an inline string held in zero page at `v`, the pointer is `v+1`, the
  length is `tag & 3` and the bank is main.

Most string code then never needs to know whether a string was inline.
Results of 0–2 characters must always be stored inline, so that equal
strings have one representation.

There is no separate character type: a character is a 1-character string.

## Constants

Tag `$07` holds small constants, chosen by the first payload byte:

| `nn` | Value |
|------|-------|
| 0 | `nil`: no value, a missing field, a function that returns nothing |
| 1 | `false` |
| 2 | `true` |
| 3 | end of file |

Further constants can be added as needed.

## Heap objects

### Where the heap lives

(This is the plan. As built so far, the heap is main $6000 up to the
value stack, then the hi-res pages; $0800–$1FFF holds the interpreter's
code buffer and the collector's mark stack instead, and aux memory isn't
used yet. See "Memory map, as built" in `docs/implementation.md`.)

The heap is a few separate regions, and no object crosses from one to
another.

* **Main:** $0800 up to HIMEM, which sits below the ProDOS file buffers.
* **Aux:** $0800–$BFFF. Aux $0400–$07FF is the other half of the
  80-column text screen and is never heap. ProDOS's /RAM driver must be
  disconnected, as BASIC.SYSTEM users already do.
* The graphics pages in both banks are heap until a program reserves
  them (see "Reserved areas" below).
* **Language card RAM is not used for the heap.**
  * Main LC belongs to ProDOS.
  * Aux LC needs ALTZP, which also swaps zero page and the stack.
  * LC RAM overlays the ROM the interpreter runs from, so only code in
    $C100–$CFFF or in RAM could reach it.
  * It may be useful later for something specific, such as a code cache.

Reading and writing aux memory is cheap for the interpreter. RAMRD and
RAMWRT switch $0200–$BFFF but not the ROM at $D000–$FFFF, so code running
from ROM can switch banks freely. The interpreter's own state has to be
in main zero page, though, not in main $0200–$BFFF, or it disappears
whenever RAMRD selects aux.

### Reserved areas

Some memory is heap only until something else needs it:

| Area | Main | Aux | Needed for |
|------|------|-----|------------|
| Hi-res page 1 | $2000–$3FFF | $2000–$3FFF | `HGR` (main); double hi-res (both) |
| Hi-res page 2 | $4000–$5FFF | $4000–$5FFF | `HGR2` (main); double hi-res page 2 (both) |
| File buffers | top of main, 1K each | — | each open ProDOS file |

Text page 2 ($0800–$0BFF in each bank) could be handled the same way if
it turns out to be wanted.

To keep reserving cheap, the heap is divided into fixed regions whose
boundaries fall on the edges of the reservable areas, and no object
crosses a region boundary. In each bank the regions are:

```
$0800–$1FFF   $2000–$3FFF   $4000–$5FFF   $6000–top
              (hi-res 1)    (hi-res 2)
```

where top is HIMEM in main and $BFFF in aux.

The compactor fills regions in a fixed order, which puts the reservable
areas last:

1. main $0800–$1FFF, main $6000–HIMEM
2. aux $0800–$1FFF, aux $6000–$BFFF
3. aux hi-res 2, aux hi-res 1
4. main hi-res 2, main hi-res 1

Objects only move to earlier positions in this order, so compaction
remains a single sliding pass even though objects can move between
regions and between banks. A program that doesn't use graphics gets all
of its memory, and the graphics pages only fill up after everything
else is full.

**Reserving an area** (for example, when the program enters a hi-res
mode) takes two steps:

1. Run an ordinary collection. Compaction slides everything as early in
   the order as it can, and the reserved regions are near the end, so
   usually they end up empty.
2. If objects are still left in the reserved region, everything before
   it is full. Copy them into the free space, which compaction has put
   at the end of the order, and update the pointers to them. This is
   another pass over the heap, but it only happens when memory is
   tight, and the copies never overlap anything live.

The region is then removed from the places compaction may put objects.
If the free space isn't big enough for step 2, the reservation fails
with an out-of-memory error and the heap is still valid. Clearing the
screen happens after the area is empty.

Putting the reserved regions strictly last isn't possible in every case.
For example, `HGR2` reserves main hi-res 2, which comes before main
hi-res 1. Step 2 is what keeps those cases correct.

**Releasing an area** returns it to the heap. This is explicit, or done
by `NEW`/`RUN`, not automatic when the program goes back to text mode,
because a program can switch to text and back and expect the picture to
still be there.

**File buffers** use the same mechanism from the other end. Opening a
file lowers the top of the main $6000–HIMEM region by 1K, evacuating
anything in the way, and puts the file buffer in the space freed.
Closing the file raises it again once the buffers above it are also
closed. This is how BASIC.SYSTEM already places file buffers below
HIMEM. The buffers are then outside the heap, so the collector never
moves memory that ProDOS is using.

**When objects move between banks**, the bank bit in every tag that
points to them changes along with the address. Compaction updates whole
tagged values, so this costs nothing extra.

### Static objects

A main-memory pointer to an address at or above $C000 points into ROM.
Keywords, error messages and other constant strings can be static objects
there. They take no heap space, and the collector skips any pointer at or
above $C000.

### Object header

Each heap object starts with a header giving at least its size and type.
Compaction walks the heap object by object, so it needs the size; it also
needs the type to know whether the body contains values to scan:

* floats, strings, byte buffers and byte blocks contain no values;
* lists, dicts, value blocks and closures contain only 3-byte values.

Where an object needs a count or a pointer to another object, it stores
it as a 3-byte value too (an inline integer, or an internal block tag), so
the collector can scan every object of these types as a plain run of
values.

The type in a pointer's tag duplicates the type in the header. Keeping the
copy lets the interpreter dispatch on a value without fetching from
memory, which can mean a bank switch.

The header is 3 bytes, the same size as a value, which the collector
relies on (see "Garbage collection"):

```
header:   type/mark | size low | size high
```

* The first byte holds the object's type and the mark bit. Its values
  never overlap the internal "thread" tags `$F4`/`$F5` that the collector
  uses, so the collector can always tell a header from a thread pointer.
* The size is in bytes, including the header. The largest object is
  limited by the largest region (24K), so 15 bits are enough.

### Floats

A heap float is the header plus Applesoft's 5-byte format. Every
arithmetic result that is a float would otherwise allocate, so
intermediate results stay in FAC/ARG in zero page. A float is boxed only
when it is stored into a variable, list element or dict entry.

### Lists

Lists are mutable and have to be able to grow, so a list is a fixed-size
header that points to a separate block of elements:

```
list:          header | length (inline integer) | block (F0/F1 pointer, or nil)
value block:   header | value 0 | value 1 | …     capacity comes from the size
```

* **Growing:** when the length reaches the capacity, allocate a block
  about twice the size, copy the values and repoint the header. Only the
  header's pointer changes, so no other references need fixing, and a
  run of appends costs time in proportion to the number of appends.
* **Access** costs one extra 3-byte read compared with elements stored in
  the list itself: about 20–30 cycles, small next to the interpreter's
  own overhead per operation.
* The header and the block can be in different banks. An empty list has
  no block. The collector can shrink blocks that have spare capacity.
* **A block is always contiguous**, so it has to fit in one heap region.
  The largest region is 24K ($6000–$BFFF in aux), which is room for about
  8,000 values; the others are 6K and 8K. That is the limit on the size of
  a list, and on the number of entries in a dict (each entry is two
  values). Growing a list that is already that large fails with an
  out-of-memory error, even if there is free space in total.

The alternative considered was to grow a list by copying it and leaving
a forwarding stub in the old object, which the next collection removes
by rewriting every reference. Ordinary access would be slightly faster,
but every access, comparison and primitive would have to check for
forwards, and chains build up when a list grows more than once between
collections. Linked chunks were ruled out because indexing would get
slower the further into the list it goes.

### Dicts

This is an interactive environment, so a program (or the person at the
keyboard) can add a field to any dict at any time. There are no
fixed-shape structs: dicts do that job.

```
dict:          header | count (inline integer) | entries (F0/F1 or nil) | index (F2/F3 or nil) | parent (dict or nil)
entries:       header | key 0 | value 0 | key 1 | value 1 | …
index:         header | slot | slot | …     (hash table: entry number + hash byte)
```

* **Entries are kept in insertion order**, so listing a dict shows its
  fields in the order they were added. The entries block grows the same
  way a list's block does.
* **Small dicts have no index** and are searched linearly. Most dicts
  will be small, and comparing two keys is cheap when both are inline
  (3 bytes) or are the same object.
* **Larger dicts** (more than about 8 entries) get an index: an
  open-addressing hash table whose slots hold an entry number (1 byte
  while there are fewer than 255 entries, 2 bytes after that) and one
  byte of the key's hash. The
  index holds no values, so the collector never scans it, and it can be
  rebuilt from the entries at any time, for example after compaction or
  when it gets too full.
* **Deleting** a key replaces it in the entries block with an internal
  "deleted" constant (tag `$07`), so entry numbers stay valid. The
  deleted entries are squeezed out the next time the block is copied.
* **Key equality:** numbers and strings compare by value, everything else
  by identity. This needs numbers to be canonical: a float result that
  is an integer from -65536 to 65535 is stored as an inline integer, so
  `1.0` and `1` are the same key.
* **Hashes are kept in the index, not in the strings.** Only dicts that
  are big enough to have an index pay for them, one byte per slot; heap
  strings in general carry no hash. The hash byte in a slot does two
  jobs:
  * While probing, a slot whose hash byte doesn't match is skipped without
    reading its key. Reading the key would mean following a pointer,
    perhaps into the other bank, and comparing a string. Only about 1 in
    256 non-matching slots gets that far.
  * When the index grows, it is rebuilt from the old index's slots, and
    each key's hash is already there. No key needs hashing again. One
    byte only places keys well in a table of up to 256 slots; past that,
    either the slots hold 2 hash bytes (as they already need 2-byte entry
    numbers) or the keys are hashed again.

  The key being looked up is hashed once per lookup. Constant keys in a
  program (`d.name`) can have their hash worked out once, when the
  program is entered. Comparing lengths first rejects most mismatched
  string keys without reading their characters.

The parent field is for environments (below). Whether ordinary dicts can
have parents too, which would give prototype-style inheritance, is a
language decision; their lookups ignore it for now.

### Environments

Environments are dicts. There is one way to associate a name with a
value, and the same operations that list, change or search a dict work
on variables.

* **The global environment** is a dict. Each function call creates a
  dict for its locals, whose parent is the environment the function was
  defined in. (As built in step 5, a call's environment is a block of
  values, one slot per local, with the slots found when the code is
  parsed; only the global environment is a dict. See step 5 in
  `docs/implementation.md`.) Looking up a name searches the local dict, then its
  parent, and so on out to the global dict.
* **Names are strings.** A name of 1 or 2 characters (`I`, `X1`) is an
  inline string, so comparing it with a key is a 3-byte comparison.
  Longer names are heap strings, and there is no global intern table:
  * Within a function, each name is stored once, in the function's table
    of names, so all of that function's uses of a name are the same
    string. Its local variables get that string as their key, and its
    lookups of them match by comparing the 3-byte values.
  * Other lookups (a global used from several functions, a key built at
    run time) compare characters. That is cheap in practice: lengths are
    compared first, a remembered entry number (below) means the key
    being checked is almost always the right one, and in an indexed dict
    the hash byte rejects almost every wrong key.
  * When a program is entered, the parser can reuse the key strings
    already in the global environment for names it finds there, which
    makes most global lookups match by comparing values too. This needs
    no table of its own.

  A global intern table was considered. It would be a dict like any
  other, but it would keep every name ever used alive, unless the
  collector treated it as weak: after marking, remove the entries whose
  strings nothing else marked. That is easy for one known table (no
  general weak references are needed), so it remains an option if
  comparing characters turns out to be a measurable cost.
* **Lookups can remember where they found a name.** Entry numbers in a
  dict are stable, because deleting leaves a marker in place. A variable
  reference in the program can store the entry number where it found its
  name last time, and check that entry's key first. A function's locals
  are created in the same order on every call, so the remembered entry
  number is usually right on every call, not just the first. Where this
  is stored depends on the program representation.
* **Each call allocates** a dict (and an entries block once it has a
  local variable). This is the main extra allocation cost of having
  environments be dicts; small dicts are cheap to allocate, and the
  collector is designed around many short-lived objects.

### Built-in objects

The global environment starts with a few dicts of built-in operations,
whose values are native code bindings (tag `$D`):

* `os`: ProDOS calls, from thin wrappers around MLI calls up to
  friendlier file operations built on them. This probably isn't in ROM
  but loaded from disk by the language's equivalent of `BASIC.SYSTEM`
  (see below);
* `hw`: hardware operations: memory access (`peek`, `poke`, `call`, and
  access to aux memory), soft switches, paddles and buttons (including
  Open-Apple and Solid-Apple), the annunciators, the speaker, and reading
  the keyboard directly;
* `con`: the console: printing, the cursor, and reading input through
  the input hook;
* `math`: the maths functions and random numbers;
* `to`: conversions (see `docs/syntax.md`);
* `dict`: dict operations (see `docs/syntax.md`);
* probably a separate object for graphics.

Keyboard input comes in two forms, one in each package:

* `con` reads through the input hook (`KSW`), so it follows `IN#`-style
  redirection: a serial card, `BASIC.SYSTEM`-style hooks, or an input
  hook doing completion. The hook protocol only has "wait for a
  character", so `con` input always waits.
* `hw` reads the keyboard at $C000/$C010 directly. It can check whether a
  key is waiting without stopping, which games need, but it ignores
  redirection.

Built-ins in ROM (`hw`, and probably graphics and console) can be static
objects: they take no heap space and no time to set up at startup, and
the collector skips them. A dict in ROM can't be changed, so adding to or
changing one of these needs either an error or a copy made in the heap.
A native code binding in ROM can point straight at its routine, with the
number of arguments and other details stored in a few bytes just before
the routine's entry point.

Native code loaded from disk, like `os`, can't go in the heap, because
its code contains absolute addresses and the collector moves heap
objects. It goes in fixed memory at the top of main, below the ProDOS
global page, the way `BASIC.SYSTEM` sits at $9A00–$BEFF. This is the same
mechanism as the file buffers: loading it lowers the top of the main
$6000–HIMEM region. Its dict is an ordinary heap dict, built when it is
loaded, whose native bindings point into that fixed memory.

### Byte buffers

Tag `$E` is reserved for mutable byte buffers: `BLOAD`/`BSAVE`, file I/O
and screen data. They might turn out to be no different from strings
except for mutability, in which case strings and buffers could share a
representation with a flag in the header. If so, buffers would get the
same short/long split, distinguished by bit 1 of the tag.

ProDOS can only read and write main memory:

* **`READ`/`WRITE` data buffers** can be at any address, but only in
  main memory. The allocator needs a "main only" request. A buffer in aux
  would have to be copied through a staging area in main. A buffer in
  main can still be moved by the collector, because no collection
  happens while a ProDOS call is in progress.
* **`OPEN` file buffers** are 1024 bytes, page-aligned, in main memory,
  and stay in use for as long as the file is open. They are not heap
  objects; they come from the top of main memory (see "Reserved areas"
  above).

## Garbage collection

The collector is a precise, sliding mark-compact collector with
Jonkers-style pointer threading. Allocation is a bump pointer.

### Why this design

* **Not reference counting.** Every copy of a value would become an
  increment and decrement, sometimes with a bank switch, which costs
  cycles and ROM bytes throughout the interpreter. It also leaks the
  cycles that lists, dicts, closures and environments create.
* **Not copying (semi-space).** A copying collector is simple and fast
  but can only ever use half of memory.
* **Not mark-sweep without moving.** It would leave free space
  fragmented, the heap regions are small to begin with, and reserving a
  hi-res page needs objects to move anyway.
* **Precise moving collection is possible** because every value is
  tagged: the collector can find and update every pointer.

### Allocation

After a collection, the live objects are packed at the start of the
region order and all the free space is after them (plus a small tail at
the end of each region, since objects can't cross region boundaries).
Allocating is then a compare and add on a "next free" pointer, moving to
the next region when an object doesn't fit, about 20 cycles. When no
region has room, the collector runs, and if there still isn't room the
allocation fails with an out-of-memory error.

Cheap allocation matters because floats, environments and list blocks
allocate often.

### Marking

Marking starts from the roots:

* the global environment;
* the interpreter's value stack, which holds the environments of active
  calls and intermediate results;
* the value registers in zero page;
* the program, if it isn't already reachable from the global
  environment.

The collector sets the mark bit in each reachable object's header. To
avoid recursion on the 256-byte 6502 stack, it keeps a small fixed mark
stack of objects still to scan. If that overflows, it sets a flag and
keeps going; afterwards it walks the heap looking for marked objects
with unmarked children and resumes from there, repeating until nothing
is left. This is simpler than pointer reversal (Deutsch–Schorr–Waite),
and deep structures that overflow the stack should be rare.

### Compaction by threading

Lisp-2 style sliding compaction stores each object's new address in a
forwarding field, which would cost 3 more bytes in every object. Jonkers'
algorithm needs no extra space. It works because a header is the same
size as a value:

* To **thread** a pointer field that points to object O, swap the field's
  contents with O's header. O's header now holds a thread pointer (tag
  `$F4`/`$F5`) to the field, and the field holds what was in the header.
  Threading every pointer to O builds a chain through all of them,
  ending in O's original header.
* To **unthread** O once its new address is known, follow the chain,
  write the new address (as a value with O's type tag and new bank) into
  every field on it, and put the original header back.

Compaction makes two passes over the heap, in region order:

1. Thread the roots. Then for each live object in order: work out its new
   address (the next free position in region order), unthread it, which
   fixes every pointer to it seen so far, and thread its own pointer
   fields.
2. For each live object in order: unthread it again, which fixes the
   pointers to it from objects later in the order, and slide it to its
   new address.

Because objects move only towards the start of the region order, and
the bank is part of the rewritten value, objects can move between
regions and between banks in the same passes. Copying between banks
sets RAMRD to the source bank and RAMWRT to the destination, so the copy
loop itself doesn't switch banks.

**As built (steps 6 and 7)**, in `src/lang/gc.s`, with these details:

* There are two regions so far, main $6000 up to the value stack and
  main $2000–$5FFF (the hi-res pages), and each is compacted on its own:
  objects don't move from one region to another.

* The mark bit is the low bit of the type byte (all types are even). A
  thread in a header is the pointing value's tag without its top bit,
  then the value's address; headers have the top bit set. So the tag of
  each pointer is put back as it was, and the thread tags `$F4`/`$F5`
  aren't needed.
* The roots are the value registers `R0`–`R2`, the global and current
  environments, every value on the value stack, and the environment
  saved in each call's frame there (the frames are found from
  `FRAMEV`, each of which saved the one before).
* Code blocks don't move while a line runs: see "Moving objects without
  handles" below.
* Space that a code block keeps from being filled becomes a dead
  string, or bytes of `$01` if there are only 1 or 2, which the heap
  walks skip.
* The mark stack is 1,792 entries in memory ($1200–$1FFF).

### Cost

Marking takes time in proportion to the live data; the two compaction
passes are proportional to the size of the heap. As a rough guess, a
full collection of a 100K heap might take a few seconds at 1 MHz. That
is much better than Applesoft's string collection, which can take
minutes, but still noticeable. The interpreter can reduce how often it
happens at awkward times by collecting while it waits at the prompt.

### Moving objects without handles

Objects can move without any indirection through handles because every
reference to a heap object is a tagged value in a place the collector
knows about: a value field in another heap object, or a root. Compaction
finds every one of them and rewrites it with the object's new address
(threading is just the way it finds them without needing extra memory).
So a reference is always a direct pointer, and the only cost is
discipline in the interpreter.

**As built (step 6)**, there are exceptions:

* **Code.** While a line runs, the interpreter holds raw addresses into
  the code it is running: in zero page, in names (`TG_NAME` values),
  and on the 6502 stack, where loops keep where their condition and
  step start, and in the 6502 stacks that calls save. Rather than make
  all of those offsets, a collection while a line runs keeps every code
  block (`TG_BYTES`) alive and where it is. Then, after a line that
  collected, the prompt collects again before the next line, when only
  closures point at code, and code blocks move like any object. The
  cost is the space that can't be filled before a code block until the
  prompt; usually little, since a code block is made when its line
  starts, and the line's own objects come after it.
* **`OBJ`, `SA` and `SB`**, pointers that the list and string code holds
  across allocations (the list being grown, the strings being joined),
  may point into the middle of an object. The collector finds the
  object each one is in (a walk of the heap), keeps it alive and moves
  the pointer with it. They are cleared at the start of each statement,
  so that a stale one doesn't keep a large structure alive.

### Rules for the interpreter

Because objects move, interpreter code (and native code bindings) must
not use a raw heap address it worked out before anything that can
allocate. Heap references live only in the roots: the value registers and
the value stack. Code that needs to hold an object across an allocation
pushes it on the value stack and reloads its address afterwards.

Some raw addresses are too useful to give up, the main one being the
interpreter's position in the code it is running. (As built, these are
handled by keeping code blocks where they are while a line runs: see
above.) For these, the plan was that the
collector counts collections in a byte in zero page. The interpreter
keeps the raw address together with the object and offset it came from;
after anything that may have allocated, it compares the count with the
one it saved, and only if a collection has happened does it work the
address out again. That is one compare in the usual case.

## Open questions

* How programs are stored and edited: see `docs/programs.md`.
* Whether a program can get at environments as dicts (for example, list
  the global variables), and whether ordinary dicts can have parents.
* The size of the mark stack.
* Names for the graphics and console objects, and what happens when a
  program changes a built-in dict that is in ROM.
* Whether byte buffers and strings share a representation.
* What happens to the region order when a program allocates many
  main-only buffers: they would want to come before aux regions.
* The language statements that reserve and release graphics pages.
* The exact numbers: the dict size at which an index is built, and the
  growth factor for blocks.
* What a closure captures and how.
