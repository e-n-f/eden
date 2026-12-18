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

*Done: on each loop pass and each call.*

A program that never ends has to loop or recurse, so checking in
`RUNBODY` and `CALL` catches every such program. That costs 19 cycles a
pass, about 0.4%.

Two other places were weighed:
- **Each statement.** That would also stop a long run of straight-line
  code, but it costs more often for nothing: such code ends anyway.
- **Each token read (`NEXT`).** That is far more often again.

Neither stops a single long built-in, such as `join` of a big list.

## Fixed memory blocks

*Done (EDEN.SYSTEM): `gr.page`, `os.bload`, `os.bload_into` and
`os.bsave`.*

The goal was a safe `bload` and graphics contexts in place of a hi-res
page kept from the heap for good. A block is fixed memory that a small
heap object stands for; the heap gives the memory up while the object
is live.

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
address when a fallback is given. A string (`null` for where) is the
way to load data that can go anywhere, such as a shape table; it can't
be called as machine code, since it moves.

## Running code from copies

*Done: an entry runs from `CODEBUF`, and a call from a copy of the
function's code on the value stack, or from a copy that is running
already and holds it.*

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
