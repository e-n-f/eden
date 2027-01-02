# Decisions considered

Changes that were weighed, with what each would gain and cost and
what was decided, so the question can be picked up again without
working it all out afresh. Features that were built and then taken out
for room or other reasons (`%`, `<<` and `>>`, `??`, hex literals,
`to.num`, `++` and `--`) are in
`docs/syntax.md`, next to what replaced them.

Byte counts are for the ROM unless they say otherwise, and free space
is as it was when each entry was written.

## `if` as an expression, in place of `?:`

*Kept `?:`, for now.*

The idea: let `if (c) { a } else { b }` give a value, so that one
construct does the work of both the `if` statement and the conditional
operator, and take `?:` out.

**What `?:` costs:** about 60 bytes.
- About 46 in `EXPR` (`expr.s`): the test for `T_QUEST` in the operator
  loop, then `@cond` and `@else`.
- 3 for `?` in the lexer. `:` stays, because dict literals use it.
- About 12 in the lister, for the stack of bits that tells a `?:`'s
  colon from a dict's.

**Less is shared than it looks.** The real work is already common to
both: `TRUTH` checks the condition, and skipping (`SKIPN`) reads the side
not taken. What `?:` and `IF` each have of their own is mostly glue.

**What `if` as an expression would add:** about 20–25 bytes.
- `UNARY` sends `T_IF` to `IF`.
- A block gets a value: its last statement's, if that is an expression,
  and null otherwise. A false `if` with no `else` gives null. `STMTS`
  already leaves the last statement's value in R0, and `QUIET` says
  whether it is one, so this is a small fix-up.
- Statements would run in the middle of an expression. Calls already
  do, so the collector's and the stacks' rules hold as they are. Only
  `too complex` would come sooner, for the deeper 6502 stack.

**So it would save about 35–40 bytes. Against that:**
- **Length.** Bodies must be blocks, so `x < 0 ? -x : x` (15
  characters) becomes `if (x < 0) { -x } else { x }` (28). That is a
  lot on a 40-column screen, and in function listings.
- **Consistency.** Blocks would have values, but a function's block body
  would still return null without `return`: `(x) => { x }`. Making that
  consistent changes what every block-bodied function returns.
- **Precedence.** `if (c) { 1 } else { 2 } * 4` would multiply the whole
  `if` by 4, not just the `else` side's 2.
- **Statement position.** At the start of a statement `if` would stay a
  statement, as `{` is in JavaScript. So `if (c) { 1 } else { 2 } + 1`
  would not be one expression there.
- **Comprehensions.** They are not affected: in `[for (x in l) if (c)
  x]`, `BODY` takes the `if` as a filter before an expression could.
  But `[for (x in l) if (c) { 1 } else { 2 }]` still wouldn't add
  elements, which may surprise people once `if` has a value.
- **Existing code.** `?:` is used 17 times in `scripts/testlang.sh` and
  6 times in the docs. `disk/qsort.eden` doesn't use it.

**When to look again:** if blocks should have values anyway (so that
`=> { …; x }` returns `x` without `return`), this becomes part of that
larger change rather than a special case. Or if about 40 bytes are
needed and nothing cheaper can be found.

## `//` comments

*Taken out, in favour of a string on its own.*

**What comments cost:**
- **Bytes:** about 99.
  - About 35 in the lexer: finding `//`, putting the automatic `;`
    before it, and reading to the end of the row.
  - About 25 in the lister: ` //` and the text, then a new row.
  - The rest in small pieces:
    - passing over comments when running;
    - keeping them out of `LASTT`;
    - their operands, written and read;
    - a test in the editor's bracket count.
- **Speed:** every token read while running tested for one, about 4
  cycles a token.
- **EDEN.SYSTEM:** 31 bytes, for a comment state in `os.save`.
- **Complexity:** a comment had to end its row. That was a special case
  for the lister and Ctrl-E, and again for each attempt at formatting
  code.

**A string on its own** does nearly all of it. On its own it would
cost one thing: a string of more than 2 characters is made on the heap
each time it runs, so one in a loop made garbage every pass (1,448 bytes
for 50 passes).
- `STMTS` now passes over a string statement followed by `;` or `}` when
  it runs from the code, for 31 bytes. The same 50 passes make nothing.
- Net, the change saved 68 bytes of ROM. It left 164 free in
  $D000–$F7FF.

**What is lost:**
- **Placement.** A string can only go where a statement can: not inside
  a list, a dict, an argument list or a condition, and not at the end of
  a row of code without a `;` (`x = 1; "why"`).
- **Files.** A file `os.load` reads must be one expression, so its
  description goes inside the function, as its first statement.
- **Commenting out code** with `"` in it means escaping the quotes.
- **Familiarity.** People who know JavaScript will expect `//`.

None of these mattered much in practice: no comment had been written in
real use, and `disk/qsort.eden` had none.

## Faster local variables

*Open: e-n-f/eden#2, and the `classify-locals` branch.*

Reaching a function's locals by their slot, without reading the name.
The speed and the bytes for each version are in "Speed" in
`docs/implementation.md`.
- e-n-f/eden#2 takes up to 10% off `qsort` for 99 bytes. Counting gains
  only about 5%.
- `classify-locals` takes 15–19% off, but needs about 200 bytes, which
  don't fit.

## Where Ctrl-C is checked

*Done: on each loop pass and each call, and while printing.*

A program that never ends has to loop or recurse, so checking in
`RUNBODY` and `CALL` catches every such program. That costs 19 cycles a
pass, about 0.4%.

Two other places were weighed:
- **Each statement.** That would also stop a long run of straight-line
  code, but it costs more often for nothing: such code ends anyway.
- **Each token read (`NEXT`).** That is far more often again.

Neither stops a single long built-in, such as `join` of a big list.

Printing is checked too, at each value and each character of a string:
a value printed by mistake (`[for (let i in 10) a]` where `a[i]` was
meant, a big list ten times over) can take minutes to scroll past, all
in one built-in. The check is small beside printing a character.

## Fixed memory blocks

*Done (EDEN.SYSTEM): `gr.page`, `os.bload`, `os.bload_into` and
`os.bsave`.*

The goal was a safe `bload` and graphics contexts in place of a hi-res
page kept from the heap for good. A block is fixed memory that a small
heap object stands for; the heap gives the memory up while the object
is live.

(Where blocks can be, and not moving objects out of the way, were
revisited: see "One heap, with memory blocks in it", below.)

**Where blocks can be.** The collector slides objects down within
their region and never moves one up, and the value stack shares the
main region. So a block anywhere in the main region would split it in
a way the allocator and collector don't handle. Blocks can only be
where nothing else is fixed: the hi-res pages, which are the heap's
second region, and page 3's free bytes ($0300–$033F). The second
region is kept a single run of whole pages that holds no block, so
the ROM only needed its upper end (`H2HI`) to be a variable. Two
blocks can't share a page; that keeps the bookkeeping to one byte per
page.

**Not moving objects out of the way.** If the second region's live
objects are where a block is wanted, the block is refused (`?memory in
use error`) rather than made room for. The region is used only once
the main one is full, so this happens only in a nearly full heap.
Making room would mean the collector sliding the region's objects to
the end of the main region, or past the block, which it can't do as it
is. The collector is in the internal $Cxxx ROM, which has about 27
bytes free.

**Finding blocks that are no longer kept.** The collector doesn't say
which objects died, but after a collection every object in the heap is
live. So EDEN.SYSTEM walks the heap after each collection, through a
hook at the end of `COLLECT`, for the blocks that are left. Only the
hook, `H2HI` and a second hook for printing are in the ROM: 8 bytes.

**`os.bload`'s arguments.** Every other `os` function takes one more
argument than it needs as its fallback. `os.bload`'s second argument,
where to load, can be left out (the file's own address), so its
fallback is always the third, with `true` standing for the file's
address when a fallback is given. For data that can go anywhere, such
as a shape table, `os.readfile` gives any file as a string; it can't be
called as machine code, since it moves. (`os.bload(name, null)` used to
give the string too, but a function whose result was a string or a
block depending on its argument was one too many ways to say it: now
`os.bload` always gives a block, and `os.readfile` always a string, and
each reads a file of any type.)

## Running code from copies

*Done, then replaced by offsets into the code block (below): an entry
ran from `CODEBUF`, and a call from a copy of the function's code on the
value stack, or from a copy that was running already and held it.*

The goal was a heap whose objects can all move whenever it collects,
so that later work can move them out of a block's way. Code blocks
couldn't: the interpreter holds raw addresses into the running code
(`CODEP`, loop positions on the 6502 stack and in frames), so a
collection while a line ran kept every code block where it was, and
filled the space before one with a dead string, and the prompt
collected again after the line.

**Copying on every call** was measured first: `fib(15)` 16% slower,
`qsort` 12%, and recursion only about half as deep. **Reusing a running
copy** that holds the function brings that down to what is built:
`fib(15)` 4.7% slower, `qsort` 0.8%, a loop calling a small function
from another line 9.9% (it copies the function on every call), and
recursion about 7% less deep than before (the frame holds 5 more
bytes: the copy's size, its header pointer and the code block as a
value). The search walks up to 16 frames, so mutual recursion reuses
its copies too.

**What went for room.** The search and copying cost about 300 bytes
of the $D000 ROM, which had little free. To make room:
- **Up-arrow recall** at a new prompt (about 80 bytes), which could
  only bring back the entry just above.
- **Shorter error messages** (35 bytes): `div by zero`, `bad quantity`,
  `too long`, `no method`, `arg count`, `unknown name`, `dup name`.
- **A string's `indexOf`** moved to EDEN.SYSTEM (about 75 bytes), through
  a jump in page 3 (`SIDXHK`); without the disk it is a no method
  error. A list's `indexOf` stays.
- **Globals found once per copy.** A global's dict entry is written
  into the code the first time it is found; that is now the running
  copy, not the code block, so each new copy finds its globals by name
  again. Writing it back to the block too would cost more room.
- Code moved into the $Cxxx ROM's free blocks (`FINDOBJ`, `slice`).

The collector also lost its code for pinned blocks, dead strings and
filler bytes, which nothing makes any more.

## Offsets into the code block, not copies

*Done: code runs from its code block, and every place in it that is
kept is an offset from the block's start.*

Copies were one way to let code blocks move while their code runs.
The other is to keep places in the running code as offsets from its
block's start, and make them addresses again when they are used. The
places to find were:
- `CODEP` and `TOKP` in zero page, which the collector's caller makes
  offsets while it runs, and EDEN.SYSTEM while it moves objects out of
  a memory block's way;
- loops' places on the 6502 stack, which `HERE` gives as offsets and
  `GOTO` takes;
- the caller's `CODEP` in a call's frame, and what `to.val` saves;
- names waiting on the value stack (an assignment's target, a `for`'s
  variable) and a method's name while its arguments are worked out.

A name in a register stays an address: making every name an offset,
and back at each use, made counting loops 5% slower, against 2.7% when
only names on the value stack are offsets.

Against copies (#13, MAME): counting and summing loops 2.5–2.7% slower,
`qsort` 0.6% slower, a garbage-making loop 1.2% slower, `fib(15)` 4.3%
faster, and a loop calling a small function from another line 7.5%
faster. Frames are 4 bytes smaller, so recursion goes about 10% deeper
(`r(1000)` works; with copies 900 did and 950 didn't). A global's dict
entry, once found, is written in the block, so every later call finds
it at once. Removing the copies and their search freed about 245 bytes
of the $D000 ROM (about 275 are free there now). The cost is the
discipline: anything new that keeps a place
in the code across an allocation must keep it as an offset.

## One heap, with memory blocks in it

*Done: the heap is one region, from $1F00 to the value stack, and
memory blocks may be anywhere in it from $2000 up; objects in a new
block's way are moved past it.*

The goal was a single heap with no special place for the hi-res pages,
so that `os.bload` can load code where it was written to run (say at
$7000) as well as `gr.page` getting its page, with the heap trying to
move what is in the way.

**Over a block, a dead object.** Every walk of the heap (the
collector's, `FINDOBJ`'s, EDEN.SYSTEM's) goes object by object. So the
heap steps over a block with a dead object (a block of bytes) from the
end of the objects before it to the block's end, and nothing that walks
the heap needs to know about blocks. The cost is 3 bytes before each
block, so the heap starts at $1F00, a page below the hi-res pages, and
the mark stack is 128 entries shorter (1,664).

**Hooks, not ROM.** Without EDEN.SYSTEM there are no blocks, so the
ROM has only two hooks in page 3 (in the allocator and where the
compactor places each object) and two zero-page limits (`HEAPLIM` for
the allocator and `VSFLR` for the value stack); EDEN.SYSTEM has the
rest. Removing the second region freed more ROM than this costs.

**Compacting round blocks.** Sliding compaction is safe because each
object moves down, into space already vacated. Keeping objects in
order and skipping a block whenever the next object doesn't fit before
it keeps that true: an object never goes past its own place. Objects
from above a block still move below it when there is room.

**Moving objects out of a block's way.** Moving objects up is what
sliding can't do. But making a block collects first, and then the live
objects are end to end: everything from the first object in the way to
the heap's end can be moved up past the block in one copy (from the
last byte down), with every value that points into it moved by the
same distance, using the collector's walkers for the roots and the
objects' values. But a block among those objects can't move, so the
objects are planned one by one instead: each goes at the next place
past the new block where it fits before the next block, stepping over
the others, and never below its old place, so copying from the last
byte down still overwrites nothing before it is copied. Objects next to
each other that move as far are one run, and a table of runs (in the
mark stack's memory, free outside a collection) says how far each
pointer moves. Only a request for memory another block has, or objects
that don't fit, fail.

**Space.** EDEN.SYSTEM grew by about 1,000 bytes (the hooks, moving
objects round blocks, and a page table covering all of memory), so its
code starts at $A400 instead of $A800; with the heap starting at $1F00,
Extended Eden's heap is 31.75K ($1F00–$9DFF), three quarters of a K
less than before.

## Classes through a `"class"` field

*Done.* Graphics functions read better as `g.hplot(x, y)` than as
`gr.hplot(g, x, y)`, but dicts have no methods: `.` on a dict is always
a field, and `d.f(x)` calls the function in field `f` without passing
`d`. Rather than give dicts a second kind of member, a call whose field
is missing falls back to the dict's `"class"`: `d.f(x)` is then
`d.class.f(d, x)`. A dict of functions taking the object first is a
class; a class's own `"class"` is tried next, which gives inheritance;
and a package can be a class, so `gr.page` only has to add `"class": gr`
to each context.

**What it costs:** about 110 bytes of the ROM (the fallback in
`DMCALL`, putting a value under the dict on the value stack, the key),
and 12 bytes of EDEN.SYSTEM for `gr.page`'s extra field. Calls that find
their field, and every other call, are as fast as before.

**What is odd about it:** a field holding a function still shadows the
class's, and isn't passed the dict; the class is an ordinary field, so
`for (k in d)` and `to.str(d)` show it (a context prints with
`"class": gr`); and a class chain that loops back on itself looks for
ever. A missing method with no class is now an unknown name error,
where it was a type error (calling null).

**A memory block's methods.** A block (`gr.page`'s `mem`, `os.bload`'s
result) isn't a dict, so it can't have a `"class"` field, but the
dispatcher treats it as if its class were `os`: `b.addr()` is
`os.addr(b)`, and so for every `os` function that takes a block first
(`length`, `bsave`, `bload_into`). 17 bytes of the ROM; the `os`
functions stay as they were.

## The screen, keys and slots

*Done.* Applesoft's HTAB, VTAB, POS, HOME, GET, PDL and INVERSE/NORMAL
are in the ROM's `con` and `hw` (`con.at`, `con.home`, `con.get`,
`con.inverse`, `hw.pdl`), 199 bytes. (`con.at` later moved to
EDEN.SYSTEM, for room for the editor's rows as heap objects.) TEXT moved there too, from
`gr.text()` to `con.text()` (18 bytes), as it is about the screen,
and a program that leaves graphics on can be undone without the disk. PR#, IN#, ROT= and SCALE= are
EDEN.SYSTEM's, which moved its code down a page, to $A300, for room
(Extended Eden's heap was 31.5K), until PR #24's smaller code let it go
back to $A400. The ellipses (`gr.oval`, `gr.hoval`, `gr.xoval`,
about 460 bytes) took it back down to $A300.

**Inverse, not FLASH.** The Monitor's 40-column output only masks each
character with `INVFLG`, which turns inverse small letters into
symbols. The //e's alternate character set has inverse small letters,
but in place of the flashing ones, so `con.inverse` switches it on and
there is no FLASH. Inverse goes back to normal at each prompt, because
the editor reads the screen as its buffer.

**Slots for one call.** PR#n and IN#n point the output and input hooks
at a card until told otherwise. Eden's editor needs the keyboard and the
40-column screen, so `os.write(slot, x)` and `os.gets(slot)` point a
hook at the card only for the call. Slot 3, the 80-column firmware, is
refused. Slot 0 is the keyboard and screen, so that a program can read
and write through `os` whether it talks to a person, a card or a file;
`con.input`, `con.get` and `con.write` stay in the ROM for Eden without
the disk.

**ROT= and SCALE= as fields.** A graphics context is a dict, so `g.rot`
and `g.scale` are its state, as `g.hcolor` is; `gr.draw`'s own `rot` and
`scale` arguments still win for that call.

## Entries longer than the screen

*Done.* The editor's text was the screen, so an entry was at most 23
rows, and Ctrl-E couldn't bring back a longer function. Now the rows
scrolled off the top or the bottom are kept in the free memory just
above the heap, and Up and Down at the screen's edge bring them back,
up to 120 rows. About 380 bytes of ROM.

**Free memory, not heap objects.** Keeping the rows as a heap list of
strings cost about 545 bytes: the list had to be a root for the
collector, made only when needed, and kept apart from the code buffer.
But nothing allocates while an entry is edited or checked (checking
only checks: literals, lists and environments are made when it runs),
so the memory above `HEAPNX` is free all that time, and a row there is
a fixed 40 bytes at a computed address. The screen's rows are still the
text being edited, so the rest of the editor is unchanged.

**Rows, not longer lines.** Rows are still 38 characters. The one case
that needs longer lines is a long string constant, and it can be
written as strings joined with `+`.

**Room for it.** The ROM had 151 bytes free. Some package handlers
(`con.home`, `con.inverse`, `con.text`, `con.get`, `hw.pdl`) moved to
the internal $Cxxx ROM, which `MCALL` switches in for them, and
`to.val` moved to EDEN.SYSTEM: reading back what `to.str` writes is
mostly for `os.load`, which is EDEN.SYSTEM's anyway.

## `to.str(x, true)` for plain text

`to.str` writes what the prompt prints, so that `to.val` can read it
back: a string comes out quoted, with its escapes. That is wrong for
building text, such as a `join` written in Eden, where a string should
go in as it is and anything else as it prints.

**An argument, not a new name.** A second argument, `true`, gives the
plain form: a string is itself, and anything else is unchanged. A new name
would cost its table entry in both tables (the ROM's and EDEN.SYSTEM's)
as well as the code. The argument must be a boolean, as conditions
must, so a mistaken `to.str(x, 1)` is a type error, not a guess.

**Only the top level is plain.** A string inside a list is still
quoted, as `con.print` shows it: `con.print([1, "b"])` prints
`[1, "b"]`, and so does `to.str([1, "b"], true)`. Plain text for a
whole list would need a second printer; a `join` can loop over the
elements instead.

## Open files as memory blocks

*Done.* `os`'s functions each open a file, use it and close it in one
call, with ProDOS's buffer at a fixed 1K. Reading a file a line at a
time, or writing a log as a program runs, needs a file that stays open:
`os.open` and `os.creat` give one, with `read`, `gets`, `write`,
`lseek` and `close`, named as in Unix (`creat` included). ProDOS has no
read-only open, and it isn't faked. `os.append` went: opening the
file, `lseek(0, 2)` and `write` do the same.

**Whole files are `os.readfile` and `os.writefile`.** `os.read` and
`os.write` once took a name and read or wrote the whole file. With
slots and handles they mean what Unix's `read` and `write` do, on
something already open, so the whole-file pair was renamed rather
than left as a third meaning of the same name. `os.open(name).read()`
isn't the same: the file stays open until the handle is collected, so
opening it again before then is "file open".

**A handle is a block object.** A block's methods are already `os`'s
functions with the block first, so a handle is a block object, told
from the others by one more byte: the reference number. It has no
memory of its own (start and length 0).

**Each file's buffer moves with the heap.** ProDOS needs 1K of its own
for each open file, page-aligned, which it keeps using until the file
is closed. At first it was a memory block, which never moves, placed
past the heap's values and above the hi-res pages; but a block is
fixed memory the heap must go round. Now the buffer is in the heap,
in a dead object (a block of bytes) after the handle, at the first
page that leaves room for the dead object's header: the handle and its
buffer take up to 1,290 bytes, about 1.25K. ProDOS is told where it
goes (`SET_BUF`) whenever it moves:

- The collector slides objects down. Its hook sees the handle before it
  moves, puts the buffer after the handle's new place, and once it is
  past the old buffer (everything before has moved, nothing after has)
  makes ProDOS copy it there; the ROM moves only the 8-byte handle. A
  test in MAME showed that `SET_BUF` copies from the first byte up, so
  a buffer may move down onto part of itself; but ProDOS refuses a new
  buffer over pages its memory bitmap ($BF58) has as used, as the old
  buffer's are, so they are freed first, and the new ones marked after
  (ProDOS frees the old after marking the new).
- Making a block moves objects up out of its way (`SHIFT`), and an
  upward copy from the first byte would overwrite what it hasn't copied
  yet. So a handle that moves at all goes $500 up at least, clear of its
  old buffer, as a run of its own, and ProDOS copies its buffer as soon
  as that run is copied.

The internal $Cxxx ROM is switched out around those calls, as the
collector runs with it in and ProDOS may call a card's firmware.

**The collector closes what is dropped.** A handle nothing refers to
would leave its file open, with ProDOS still writing into memory the
heap has taken back. So the collector's hook closes the file of any
handle it finds dead in its first pass, before anything moves, while
the buffer is as ProDOS left it. If the close fails (a disk taken out),
ProDOS keeps the file open and its buffer in use, so the collector
keeps the handle and its buffer, as if it were live, and tries again
at the next collection; `h.close()` that fails leaves the handle open
too. Otherwise ProDOS's buffer would become heap memory, still marked
in its bitmap, and another file's buffer could not be moved onto it
(`SET_BUF` refuses, and ProDOS goes on using the old one). Errors and Ctrl-C don't close handles,
so a file stays open while a program is fixed and run again; closing
is still the program's job, as ProDOS has room for only 8 files, won't
open one twice, and writes the last block only at the close. But a
dropped handle holds its file only until a collection, so `os.open`
and `os.creat` collect and try again when ProDOS says the file is open
already, or that too many are.

**Space.** About 1,700 bytes of EDEN.SYSTEM (the handlers, the
messages for files not open, too many files and positions out of range,
and the collector's and `SHIFT`'s parts, of which moving buffers is
about 700), so its code starts at $9C00 instead of $A300, and Extended
Eden's heap was 29.75K.

**The one-shot functions' buffers are in the heap too.** `os.readfile`,
`os.bload` and the others that open a file and close it in one call had
a fixed 1K buffer below EDEN.SYSTEM's code, and `os.cat` and `os.save`
a fixed 512 bytes. Now a one-shot file is opened as a handle is, with
its buffer in the heap, and the collector keeps that handle while it is
the call's file, though nothing refers to it; the heap moving in the
middle of the call is then nothing new. `os.cat` reads the directory an
entry at a time into `IN`, and `os.save` collects its output there, so
neither needs a buffer, and the ellipses' 46 bytes went to the
collector's mark stack, which is free while `gr` draws. The heap is
31.25K, 1.5K more. A one-shot call needs about 1.25K free while it runs,
and can fail for want of it when memory is nearly full, but that is
memory the fixed buffers always took: a program never has less room
than before. EDEN.SYSTEM fitted at $9C00 only by moving 85 bytes of its
variables to free memory at $1110–$117F, outside the heap. (A sweep for
space later took about 700 bytes out of EDEN.SYSTEM, so its code starts
at $9E00 and the heap is 31.75K.)

## `to.str` of any length

*Done.* `to.str` captured its output in `IN`, so it stopped at 255
characters. Growing a heap string as the characters come isn't safe:
making room may collect, and move the very values being printed. So it
prints twice: once only counting, then into a string made that long
before the second pass starts. The printer allocates nothing, so the
second pass prints what the first counted. A result of 64K or more is
"too long", found by the count, before anything is allocated. The
second pass stores through `A4L` ($42), which nothing that prints uses,
so there is no pointer to save and restore.

**Rows broken so that `to.val` reads them back.** `to.val` reads rows
of at most 255 characters, as the lexer does. While `to.str` prints,
its hook keeps the row's length so far (`CAPCOL`), and `COMMA`, the
`, ` between a list's or a dict's items, prints `,` and a Return in
place of the space once the row is 128 long. A Return after a `,`
doesn't end anything, and doing it in the printer rather than in the
reader needs no tracking of strings and escapes: a `, ` inside a
string isn't printed by `COMMA`. So a row is at most 127, a space, one
item and a `,`: it reads back as long as no single item is longer than
125 characters, which a long string or a function can be. 128 rather
than 200 (as `os.save` used) makes that limit useful, and testing one
bit is shorter than comparing; `os.save` now breaks at 128 too, which
made its routine 7 bytes shorter. Short results are unchanged, and the
prompt's own printing never breaks (`CAPCOL` stays 0 outside
`to.str`). In all, `to.str` of any length with the breaking cost about
130 bytes of ROM, leaving 20 in $D000–$F7FF.

**Long strings, later.** That left a string longer than about 125
printed characters unreadable whenever it started late in a row, and
one longer than 255 (a 64-character string of `\xHH` escapes is) always.
XTYPER, saved again with `os.save`, came back as a `too long` error:
its cursor shapes, a string printed as 160 characters, followed 98 on
their row. Rows can't simply be longer: the lexer indexes a row with
one byte, in the 256 bytes of `IN`. Breaking rows later in the reader
would need to follow strings and escapes there, and still couldn't
split one string. So the printer splits it: `PRQSTR`, while `CAPCOL`
is 240 or more, ends the string, prints ` +` and a Return, and starts
it again. A Return after a `+` ends no statement, and a dict's key is
an expression too, so the pieces read back as the same string, in a
list, a dict or a function's code. 240 leaves room for one more
escape (4 characters) and the ` " +` (3). `os.save` now keeps its row
length in `CAPCOL` too, so the same code serves it, and its `, ` breaks
come from `COMMA` as well as from its own. 24 bytes of ROM.

Ctrl-E had the same trouble on the screen: XTYPER's `xt.cur` printed as
one string of 160 characters, which the screen wrapped by itself, so
Ctrl-E beeped instead of editing it. `PRQSTR` now splits a string for
Ctrl-E too (`EDITF` $43), once the cursor is at column 33, with
`LBREAK`'s Return, `+` and indent, so a string in a function's code
lines up with its statement. 33 leaves room for one escape and the
` " +` before column 39. It splits only if the rest of the string
can't end by column 37, so a string that fits stays whole, and never
while the lister measures a statement, which would print the break
into the measuring (`EQSPLIT`, `edit.s`). 47 bytes more.

A list had the same trouble, and a dict's entries, and `os.save` could
still write a statement of a function's code as a row too long to read
back, when it had no `, `, `; ` or `{ ` for 255 characters (a long sum,
say); `to.str` didn't break a function's code at all.

**One rule for every row.** By then there were four sets of rules: the
lister's for a function on the screen (measure what comes before the
next place to break), Ctrl-E's (split a string at column 33, break a
list at column 25), `to.str`'s (at 128 and 240 in `CAPCOL`), and
`os.save`'s own, in EDEN.SYSTEM, which followed strings and escapes in
its output to break after `, `, `; ` and `{ `. They differed in only two
things, how wide a row is and how a new row starts, and `LBREAK`
already knew the second. So now one question, the room left on the row
(`ROWROOM`: 40 less the cursor's column on the screen, 255 less
`CAPCOL` while the output is captured), serves them all, and the
lister's measuring serves lists as well as code: `MEASURE` prints the
next item with the output counting, and `PRLIST` breaks the row before
it if it doesn't fit. A dict's key is measured with its value, so a
key never ends a row. Measuring stops as soon as the room runs out
(the counter returns straight to `MEASURE`, through a kept stack
pointer), so a long item costs no more than a row of it, however deep
the nesting.

A fixed rule (break when fewer than 16 columns are left, room for the
longest number) was tried first, and was 28 bytes smaller than the
rules it replaced; but it broke lists that fit, such as four of
`math`'s results on one row, and a fixed margin can't be right for a
dict entry, whose key and value may each be long. Measuring costs 78
bytes more than that. Measuring every item printed it twice, which
made `to.str` of a list or dict about a third slower; so it measures
only with fewer than 64 columns left, which on the screen is always,
and `to.str` is as fast as before. Asking whether to split a string at
each character was slower too, by about a third for a long string, so
`PRQSTR` counts down the characters that surely fit (`QCNT`), 20 bytes
more: 70 bytes more than the separate rules in all. Now the prompt and `con.print` break a long list
too, after a `,` instead of the screen wrapping it mid-number. And as
the lister breaks `to.str`'s rows, `os.save`'s breaking routine and
its state went from EDEN.SYSTEM's resident part, 61 bytes.

**A list or a dict in a list or a dict starts a row.** Lists and dicts
break by one rule, from the same code: an item (in a dict, a key) whose
value is a list, a dict or a function starts a new row, the first too, and other
items stay on the row as long as they fit. A list or dict that took
more than one row ends with its bracket on a row of its own. So a short
dict prints on one row, as a list does, and nesting shows at a glance.
Looking at the value's tag is cheaper than measuring the item's width,
which was tried first (a new row after an item of 16 columns or more):
that kept a flag in the bracket's bit 7 and needed the room before and
after each item. 10 bytes fewer than that, leaving 14 in $D000–$F7FF.
A new row after every `[` and `{` would save only a few bytes more,
but `[1, 2]` would then take three rows.

As each item is now measured, a Ctrl-C (or a "too complex" error) was
likely to come while `MEASURE` measured, with the output going to its
counter: the error message went there too, and the counter then
returned to a stack that was gone. Now `OUTRST`, which every error
calls, sends the output back to the screen (the Monitor's `SETVID`) if
it was measuring. 6 bytes.

## Deeper nesting: a smaller reserve while parsing, leaner frames

`os.load` and `to.val` parse on the same 6502 stack as the program that
calls them. A program with deeply nested functions (BEAGLESORT, at
about 164 bytes of the stack to parse) then loaded at the prompt but
not from inside a function with a `for` and an `if` (about 46 bytes):
`too complex`.

**A smaller reserve while parsing.** `STKCHK` stopped nesting with $40
left, for the operators, `ERROR` and the firmware below it, and because
`FOUT` builds a number's text at the bottom of the page. While parsing
no operator runs (`SKIPN` is 1) and no number is printed: only the
lexer (`FIN` for a float) and `ERROR` go deeper. So parsing may go down
to $28. Measured in MAME at the limit: a float lexed there leaves $21,
and the error message (with the editor's `^`) $13 or more. Above $40,
`STKCHK` takes the same cycles as before; its slow path sits near
`CPXERR`, and its RTS is `PENVRTS`'s.

**Leaner frames.** `BLOCK` pushed where its length goes even when
running, where it isn't used: now only while parsing, 2 bytes less for
each running block (and a little faster). `LBLOCK` is gone: `RUNBODY`
and `SKIPBODY` call `BODY` themselves, 2 bytes less for each loop,
running or parsed.

BEAGLESORT now loads from inside a function, a loop and an `if`. The
`LBLOCK` bytes paid for the calls; the reserve check took 8 bytes in
$D000–$DFFF, made room for by moving `QUOTE` to the Monitor's hole at
$FCC9. 11 bytes are left in $D000–$F7FF.

## `to.val` runs in a frame, as a call does

A call already moves the 6502 stack in use to the value stack (a frame)
and runs the function with the 6502 stack empty, so that recursion
doesn't fill it. `to.val` (and `os.load`, which goes into it) now does
the same: what it reads nests as deeply as an entry at the prompt,
wherever it is called from, rather than in what the caller left.

The frame is laid out as a call's: `TVTAB` (EDEN.SYSTEM) starts with
the bytes of `CALL`'s `SAVETAB` in the same order, so the collector
(`ROOTS`), which finds frames by `FRAMEV` and the code block and
`FENV` at fixed places in each, moves the caller's code block and
environment there; then the rest the caller still needs (`CODEW`,
`TOK`, `TOKP`, `NARGS`, `NNAMES`, `CODEPG`). So `to.val` no longer
keeps its own copies of the code block and `FENV` on the value stack,
and the ROM's `VALTAB` went (6 bytes, leaving 17 in $D000–$F7FF).

The copy is `CALL`'s, in EDEN.SYSTEM, rather than shared with it:
`CALL` is the hottest path in calls (22% of `fib(15)`), and running a
routine given by address would slow every call. EDEN.SYSTEM's resident
part grew 19 bytes. `to.val` collects first if there are fewer than 4
pages free (the frame may take one), not 3.

## Assigning a name at the prompt makes it a global

Having to type `let` before the first assignment of each global at the
prompt was more annoying than it was worth. So at the prompt, outside
any function, `name = value` makes the global if there is none, even
in a block (an `if` or a loop at the prompt). Everything else with a
name that doesn't exist is still an unknown name error, so that a typo
anywhere else is still caught:

- reading it, and `name += 1`, `name.x = …` and `name[0] = …`, which
  read it first;
- assigning it in a function, even one typed at the prompt: it runs
  later, perhaps from a program;
- assigning it in what `to.val`, `os.load` and `os.run` read, so a
  program on disk declares its globals;
- a `for`'s variable: a loop's variable is usually a temporary that
  isn't wanted afterwards, and wanting it kept is the unusual case,
  which should say so with a `let` before the loop.

The parser decides (`RESOLVE` marks such a name), and only plain
assignment (`SETNEW`) acts on the mark, so finding a variable that is
already known costs nothing more.

## `for (n)`: a loop with no variable

To run something `n` times, a counter had to be named, declared and then
never used: `for (let i in 10) { … }`. Now `x in` can be left out:
`for (10) { … }`, and likewise with a start (`for (2, 10)`) and
over a collection (`for (l)`, once for each element). It is
listed as typed. A loop's variable is usually a temporary; with no name
there is nothing to make up, and nothing to declare or leave behind.

`for (in 10)` was tried first, and dropped for this: the `in` says
nothing once there is no name before it. `for (x < 10)` reads like Go's
while loop, but a boolean isn't a count or a collection, so it is a
type error rather than a surprise; `for (; cond;)` is the while loop.
An assignment there (`for (x = 3)`) is a syntax error.

The cost is 30 bytes and 4 cycles a pass in loops with a variable, which
check for one.

## Counting and ranges in `for (x in …)`, `join` in place of `slice`

*Done.* `for (let i = 0; i < n; i += 1)` parses and runs three
expressions and an assignment each pass. `for (let i in n)` reuses
`for (x in c)`'s loop: the "collection" is the integer `n`, and
`NEXTEL` gives the position itself until it reaches `n`. A pass with an
empty body takes about a fifth of the time (1.12 s against 5.44 s for
1,000), and one with `s += i` a bit over half. `for (x in b, c)` starts
the position at `b` in place of 0, for any collection: with a count,
`b` up to `n - 1`; with a list, string or dict, its values, characters
or keys from position `b` on. A `b` past the end runs nothing; a
negative one is made a large position, so it runs nothing too, rather
than counting from the end; a `b` that isn't whole is a type error, as
an index is.

That makes `slice` a comprehension: `l.slice(b, e)` is
`[for (let i in b, e) l[i]]` and `l.slice(b)` is
`[for (let x in b, l) x]`. A string needs its characters put back
together, which had no way to be done in linear time (`s += c` copies
the string so far each time), so lists got `join`. `slice` (115 bytes)
went to pay for both: the range and the count about 40, `join` about
88. Negative positions, which `slice` took, are gone with it.

**`join` is `to.str`'s capture.** It prints each element where
`to.str` prints one value, so it is linear, works for any length up to
64K, and needs no buffer of its own: a string as it is, anything else
as `to.str` writes it (so `["a", [1]].join()` is `"a[1]"`), as
`con.print` does. A first `join` that added strings one at a time was
quadratic: 200 strings of 10 characters took several seconds, against
0.74 s. The capture had kept 7 bits of each character, which is all
printing sends; `join` sends a string's characters with the top bit
flipped and the capture flips it back, so `join` keeps all 8 bits
(costing 17 bytes; `to.str` itself escapes such characters).

There is no `join(separator)`: a comprehension can add one to each
element before the `join`. The
`for` comprehension with a range could have a string form, `'for (…) c'`
for a string, as `[…]` is for a list; `join` does the same with one
word and no new syntax.

## Colour lines on cells, and a flood fill kept in history

Green, violet, orange and blue light only one dot of each pair, so a
line in one of them drawn on the 280 dots (as Applesoft draws it, through
the colour's pattern) lights only the dots of its walk that happen to be
the colour's: a steep green line at an even x has a gap as tall as the
step. Lines and ovals in those colours are walked on the 140 colour
cells (pairs of dots, 2k and 2k + 1) instead, lighting the colour's dot
of each cell they pass through, so they are solid and one cell thick.
It is about 160 bytes of EDEN.SYSTEM, so its code starts a page lower,
at $9800, and Extended Eden's heap is 30.25K.

This came from a flood fill, which needs it: a fill working on cells
leaks through a colour line drawn on dots (a model of Eden's drawing,
checked against it byte for byte, leaked out of about 95% of random
colour polygons and ovals) and out of none drawn on cells. Plotting the
colour's dot of each cell that the dot walk passes through closed the
gaps too, but lights some cells on two rows, thickening lines up and
down; walking the cells keeps them thin.

**The fill itself was left out.** `gr.hfill(g, x, y)` and `gr.fill(x,
y)` were built and tested (a span fill on the cells, about 730 bytes,
2.5 seconds for a whole screen), but with no use for them yet they
weren't worth 1K of the heap. They are commit 02d0c03, on the branch
`e-n-f/fill`, to bring back if they are wanted (for pictures stored as
drawing commands, say). Shape fills (an oval's or a convex polygon's
rows, written a byte at a time) would be smaller and faster, but fill
only shapes, not areas already on the screen.

## Lo-res back out of the ROM, for 80 columns

Lo-res (`gr.lores`, `gr.color`, `gr.plot`, `gr.scrn`, `gr.mix`) went
into the ROM so that plain Eden had some graphics. It cost 256 bytes of
ROM, which left too little for anything else: an editor that works in
80 columns as well as 40 needs about 250-290 bytes there. Lo-res
matters less than the editor, so it is EDEN.SYSTEM's again
(`src/system/lores.s`), and plain Eden has no `gr`. That made the
resident part 203 bytes bigger, so its code starts a page lower, at
$9700, and Extended Eden's heap is 30K. The RAM build's resident part
had the room.
