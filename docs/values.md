# Values

How Eden's values look in memory, how the heap is laid out, and how the
garbage collector works. The tags and layouts are in `src/lang/defs.s`;
the code that makes and reads values is in `src/lang/value.s`,
`lists.s`, `dicts.s` and `funcs.s`, and the collector is
`src/lang/gc.s`. Notes at the end of each section say what was planned
but not built.

## Goals

* Every value is the same size, 3 bytes, so variables, list elements,
  dict entries, environment slots and value stack entries are all
  uniform 3-byte slots.
* Small, common values (integers, booleans, `null`, very short strings)
  are held in the 3 bytes and never allocate.
* Everything else lives in a garbage-collected heap.
* Every value is tagged, so the collector knows exactly which values are
  pointers. That allows a precise, compacting collector, in place of
  Applesoft's O(n²) string collection.

## Layout

A value is a tag byte followed by two payload bytes:

```
  v+0   v+1   v+2
  tag   LL    HH
```

With the tag first, when a value is in zero page at `v`, `v+1`/`v+2` is
already a little-endian pointer: `LDA (v+1),Y` reads a heap object
without copying the pointer anywhere. For an inline string, the
characters are at `v+1`/`v+2`, so they can be addressed in place too.

### Tags

```
00 LL HH   integer 0 .. 65535           ┐ 24-bit two's complement,
FF LL HH   integer -65536 .. -1         ┘ the tag is the top byte
04 -- --   empty string ""              ┐
05 AA --   1-character string           │ length = tag - 4
06 AA BB   2-character string           ┘
07 nn --   constant: null, false, true, or a package
08 LL HH   internal: a name in the code (points at its length byte)
80 LL HH   float                        ┐
90 LL HH   short string (3-255 chars)   │
92 LL HH   long string (256+ chars)     │ heap pointer to the
A0 LL HH   list                         │ object's header at HHLL
B0 LL HH   dict                         │
C0 LL HH   function (a closure)         │
D2 LL HH   memory block (EDEN.SYSTEM)   │
F0 LL HH   internal: block of values    │
F2 LL HH   internal: block of bytes     ┘ (code)
```

All other tags are unused. Bytes shown as `--` are written as zero, so
that values can be compared bytewise.

Useful tests:

* **Heap pointer?** The top bit set, and not `$FF` (a negative integer).
* **Number?** `$00`, `$FF` or `$80` (`ISNUM`, `ISINT`).
* **String?** `$04`–`$06`, `$90` or `$92`. A name (`$08`) is laid out
  like a short string, so the string routines read it as one.

## Integers

Inline integers are 24-bit two's complement numbers: `HH LL` are bits
15–0 and the tag is bits 23–16, limited to values whose top byte is
`$00` or `$FF`. The range is −65536 to 65535.

* Arithmetic is an ordinary 3-byte `ADC`/`SBC` chain (low, high, tag).
  The result is still an inline integer if its top byte is `$00` or
  `$FF`; otherwise it is converted to a float.
* The whole 0–65535 range fits, so `hw.peek`, `hw.poke` and `hw.call`
  take addresses as written.
* The bitwise operators work on all 3 bytes alike. The top byte of two
  integers is `$00` or `$FF`, and so is the result's, so it is always
  an integer: they are signed, as in JavaScript.
* There are no heap integers.

## Floats

A float is a heap object: the header and Wozniak's 4-byte format, an
exponent and a 24-bit two's complement mantissa (`src/lang/fp.s`), 7
bytes in all. Every float result of an operator is a new heap object;
there is no 3-byte float, since no 16-bit float format is precise
enough to be worth having.

Numbers are canonical: a float result that is whole and from −65536 to
65535 becomes an inline integer (`FACINT`). So `1.0` and `1` are the
same value, `==` can compare them as values, and they are the same dict
key.

## Strings

Strings are immutable. A string of 0, 1 or 2 characters is always
inline; anything longer is on the heap:

* **Short strings** (tag `$90`), 3 to 255 characters: the header, a
  1-byte length, then the characters. A whole short string can be
  walked with `LDA (ptr),Y`, with `Y` counting up to the length and no
  page crossings to handle.
* **Long strings** (tag `$92`), 256 characters or more (up to 65,535):
  the header, a 2-byte length, then the characters.

The representation is canonical: a result of 0–2 characters is always
inline, 3–255 always short, and only 256 or more long, so equal strings
have one representation. Joining two short strings can make a long one,
and `slice` of a long string can give a short or inline one.

String routines work on a view of a string: a pointer and a length
(`SA`/`SAL`, `SB`/`SBL`, made by `VIEW`). For a heap string, they come
from the object; for an inline string in a register at `v`, the pointer
is `v+1` and the length is the tag less 4. So most string code never
needs to know whether a string was inline.

There is no separate character type: a character is a 1-character
string.

## Constants

Tag `$07` holds small constants, chosen by the first payload byte:

| `nn` | Value |
|------|-------|
| 0 | `null`: no value, a missing dict key, a function that returns nothing |
| 1 | `false` |
| 2 | `true` |
| $0A–$0F | the packages `gr`, `os`, `math`, `to`, `hw` and `con` |

A package's constant is its keyword's token number with a fixed
exclusive or (`C_CON = N_CON ^ N_NULL ^ C_NULL`), so a keyword becomes
its value with one instruction. Packages print as their names.

## Heap objects

Each heap object starts with a 3-byte header, the same size as a value,
which the collector relies on:

```
header:   type | mark   size low   size high
```

* The type is the tag of the values that point to the object, so the
  interpreter can dispatch on a value without reading memory. All types
  are even, and bit 0 is the collector's mark bit.
* The size is in bytes, including the header.

Objects of these types hold only 3-byte values after the header, so the
collector can scan each as a plain run of values: lists, dicts, closures
and blocks of values. Floats, strings and blocks of bytes hold none.
Where an object needs a count or an offset, it is stored as an integer
value, so that it scans like the rest.

### Lists

Lists are mutable and grow, so a list is a fixed-size object that
points to a separate block of values:

```
list:          header | length (integer) | block (TG_BLK value, or null)
value block:   header | value 0 | value 1 | …     capacity comes from the size
```

* **Growing:** when the length reaches the capacity, `push` allocates a
  block about twice the size (the first block holds 4 values), copies
  the values and repoints the list. Only the list's pointer changes, so
  no other references need fixing, and a run of `push`es costs time in
  proportion to their number.
* `slice` makes a block of exactly the size needed; a list literal
  starts empty and grows as its elements are added. An empty list has
  no block.
* **A block is contiguous**, so it has to fit in the heap, between any
  memory blocks: about 13,000 values in Eden (and `slice` refuses
  16,384 or more). `pop` doesn't shrink the block.

### Dicts

```
dict:          header | count (integer) | entries (TG_BLK value, or null)
entries:       header | key 0 | value 0 | key 1 | value 1 | …
```

* A dict is laid out as a list is: the count is of values in the
  entries block, two for each entry, and it and the block are where a
  list has its length and block, so the list code (`APPEND`, `LISTINFO`,
  growing) works on dicts too.
* **Entries are kept in the order they were added**, so a dict prints
  and loops over its keys in that order, until a key is removed.
* **Lookups are a search in order** (`DFIND`), comparing each key with
  `EQUAL`: numbers and strings by value, everything else by identity.
  Most dicts are small, and comparing two inline keys is cheap.
* **A dict never holds null**: setting a key to null removes it
  (`DDEL`), by moving the last entry into its place, so removing is
  quick but changes the order.
* The global environment is a dict too, but is set by its own path
  (`let`), and its entries are never removed or moved, which is what
  lets a use of a global remember its entry number (`docs/programs.md`).

Not built: an index (an open-addressing hash table of entry numbers and
one hash byte each, for dicts of more than about 8 entries), deleted
markers that keep entry numbers stable, and parent dicts for
environments or prototypes. (Dicts had index and parent fields for
these, always null, until they were taken out for 30 bytes of ROM and
6 of heap a dict.)

### Functions and environments

```
closure:       header | environment | code block (TG_BYTES value) | 0, offset
environment:   header | parent environment | slot 0 | slot 1 | …
```

A function's code stays in the tokens of the line it was typed in (a
block of bytes, copied to the heap before the line runs), and a closure
records that block, the offset of the function's `T_FUNC` token in it
(an integer value, so that the closure scans as three values) and the
environment it was made in. A call makes an environment, a block of
values: the closure's environment, then a slot for each local variable,
parameters first. The slots are found when the code is parsed
(`docs/implementation.md`, "Variables and functions"), so locals are
never looked up by name. The global environment is the dict `ENV`.

Not built: environments as dicts with a parent, searched by name, and a
table of names and constants for each function (`docs/history.md`). Slots
found while parsing do the job with no searching and much less
allocation.

### Blocks of bytes

Tag `$F2` is code: the tokens of a line that makes a function, copied
to the heap so that closures can point into it. It holds no values.

### Memory blocks

Tag `$D2` is EDEN.SYSTEM's memory block (`gr.page`, `os.bload`): fixed
memory outside the heap, in the hi-res pages or page 3, that the value
stands for. The object is 7 bytes, and holds no values (bit 1 of the
tag is set, which the collector reads as "bytes"):

```
  +0 D2, size (7)   +3 start (2 bytes)   +5 length (2 bytes)
```

The object moves; the memory doesn't. While the object is live, the
heap goes round the memory (below, "Memory blocks"), and EDEN.SYSTEM
finds the live blocks again after each collection
(`docs/implementation.md`, "ProDOS").

## The heap

The heap is one region of main memory, from $1F00 up, with the value
stack growing down from the top of memory ($C000, or $9E00 under
EDEN.SYSTEM) towards it.

Allocation is a bump pointer, `HEAPNX`. A new object is zeroed.
Allocating keeps 256 bytes free for the value stack.

### Memory blocks

EDEN.SYSTEM's memory blocks may be anywhere in the heap's memory from
$2000 up, in whole pages, and the heap goes round them. Over each block
that it has passed there is a dead object (a block of bytes) from the
end of the objects before the block to the block's end, so walking the
heap object by object steps over the block. It needs 3 bytes before the
block: so objects end 3 bytes short of a block at least, and the heap
starts at $1F00, a page below the hi-res pages.

* **Allocating** stops before the next block above `HEAPNX` (at
  `HEAPLIM`, the page before it). An object that doesn't fit there goes
  past it, and the rest of the space below it becomes the dead object,
  until the next collection.
* **Compacting** puts each live object at the next place where it fits
  before the next block, writing a dead object over each block it
  passes. Objects keep their order, so each still moves down, but those
  after a block can move below it when there is room.
* **The value stack** stays above the highest block (`VSFLR`).
* **Making a block** where live objects are moves them up past it,
  with all the objects after them. Each goes at the next place where it
  fits, past the new block and stepping over the other blocks, but never
  below its old place, so the bytes can be copied from the last down.
  Every value that points into them is moved as far as its object. It
  fails only if the objects don't fit below the value stack.

The hooks for this are EDEN.SYSTEM's; without it there are no blocks,
and the ROM's hooks do nothing.

The interpreter holds values only in its value registers (`R0`–`R2`,
and the environments `ENV` and `FENV`) and on its value stack, which
holds nothing but 3-byte values and call frames. So the collector can
find every value, and move objects without handles: a reference is
always a direct pointer.

Not built: aux memory as more heap regions (with a bank bit in the
tags: `$81`, `$91` and so on), $0800–$1EFF as heap (it holds the code
buffer, the parser's tables and the mark stack).

## Garbage collection

The collector is a precise, sliding mark-compact collector, which finds
the pointers to each object by Jonkers' threading. It runs when an
allocation doesn't fit.

### Why this design

* **Not reference counting.** Every copy of a value would become an
  increment and a decrement, costing cycles and ROM throughout the
  interpreter, and it leaks the cycles that lists, dicts, closures and
  environments make.
* **Not copying (semi-space).** A copying collector is simple and fast,
  but can only ever use half of memory.
* **Not mark-sweep without moving.** It would leave free space
  fragmented, and the heap is small to begin with.
* **Precise moving collection is possible** because every value is
  tagged: the collector can find and update every pointer.

### The roots

The value registers `R0`–`R2`, the global and current environments
(`ENV`, `FENV`), the code block being run (`CODEBV`), every value on the
value stack, and the environment and code block saved in each call's
frame there (the frames are found from `FRAMEV`, each of which saved
the one before; the copy of a function's code just below a frame is
stepped over, by its size in the frame). Also `OBJ`, `SA` and `SB`,
pointers that the list and string code holds across an allocation,
which may point into the middle of an object: the collector finds the
object each one is in (a walk of the heap), keeps it alive, and moves
the pointer with it.

### Marking

The collector sets the mark bit in each reachable object's header. To
avoid recursion on the 256-byte 6502 stack, it keeps a stack of objects
still to scan, 1,664 entries at $1200–$1EFF, enough for the widest list
that fits in the heap. If that fills, an object is marked but not
pushed, and a flag is set to walk the heap afterwards for marked objects
with unmarked children.

### Compaction by threading

A Lisp-2 sliding compactor stores each object's new address in a
forwarding field, which would cost 3 more bytes in every object.
Jonkers' algorithm needs no extra space. It works because a header is
the same size as a value:

* To **thread** a value that points to object O, swap the value with O's
  header. O's header now holds a thread to the value, and the value
  holds what was in the header. Threading every value that points to O
  builds a chain through all of them, ending in O's real header. A
  thread is the value's tag without its top bit, then the value's
  address; a header has the top bit set, so the two can't be confused,
  and each value's tag is put back as it was.
* To **unthread** O once its new address is known, follow the chain,
  write the new address into every value on it, and put the header
  back.

Compaction makes two passes over the heap, in address order:

1. Thread the roots. Then for each live object in order: work out its
   new address (the next free position), unthread it, which fixes every
   pointer to it seen so far, and thread its own values.
2. For each live object in order: unthread it again, which fixes the
   pointers to it from objects later in the heap, clear its mark, and
   slide it to its new address.

The new address skips memory blocks ("Memory blocks", above).

### Code runs from copies, so code blocks move

While a line runs, the interpreter holds raw addresses into the code
it is running: in zero page, in names (`TG_NAME` values), on the 6502
stack, where loops keep where their condition and step start, and in
the 6502 stacks that calls save. Rather than make all of those offsets,
code never runs from the heap: an entry runs from `CODEBUF`, and a
function from a copy of its code on the value stack, made by the call
(or one already running that holds it, such as the caller's), which
stays put until the call returns. So code blocks are like any other
object, and move at any collection; after one, every object is live.
`docs/implementation.md` ("Running from copies") has the details and
the cost.

### Cost

Marking takes time in proportion to the live data, and the two
compaction passes in proportion to the size of the heap. A collection of
the full 40K heap takes about 2 seconds; a loop that does nothing but
make garbage spends about a fifth of its time collecting.

### Rules for the interpreter

Because objects move, interpreter code (and EDEN.SYSTEM's) must not use
a raw heap address it worked out before anything that can allocate,
except through `OBJ`, `SA` and `SB`. Code that needs to hold an object
across an allocation keeps it in a value register or pushes it on the
value stack, and reloads its address afterwards. `OBJ`, `SA` and `SB`
are cleared at the start of each statement, so that a stale one doesn't
keep a large structure alive.
