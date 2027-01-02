# How Eden is built

This describes the interpreter as it is now: where its code and data
live, how an entry at the prompt is read, checked and run, and how the
pieces fit. `docs/reference.md` describes the language itself;
`docs/values.md` how values are laid out in memory and how the
garbage collector works; `docs/programs.md` the tokenized code that the
interpreter runs; and `docs/syntax.md` the reasons for the language's
choices. The source files have a header each, and comments on every
routine, which go into more detail than this.

`docs/history.md` is the log kept while Eden was built, step by step,
with the plans it started from; `docs/vm.md` describes a VM that was
tried and taken out.

## The pieces

Eden is 65C02 assembly for ca65. The language is one assembly,
`src/lang/lang.s`, which includes the rest:

| File | What it does |
|---|---|
| `zp.s` | Zero page and other fixed memory (addresses only) |
| `defs.s` | Value tags, tokens, error numbers, object layouts (constants only) |
| `fp.s` | Wozniak's floating point, and decimal input and output |
| `main.s` | Cold and warm start, the prompt loop, errors, messages |
| `lex.s` | The lexer, and `NEXT`, which gives every routine its tokens |
| `listing.s` | Printing tokenized code back as text (functions print as their code) |
| `stmt.s` | Statements and blocks: `let`, `if`/`else`, both `for`s, `break`, `continue`, `for` in literals |
| `funcs.s` | Functions: parsing them, closures, calls, `return`, finding variables |
| `expr.s` | Expressions: one routine both checks and evaluates them |
| `value.s` | The value stack, the heap allocator, strings, numbers and the arithmetic operators, type checks |
| `ops.s` | The bitwise and comparison operators, and printing values |
| `lists.s` | Lists, indexing, and methods (`length`, `push`, `pop`, `indexOf`, `join`'s entry) |
| `dicts.s` | Dicts, variables and assignment |
| `pkgs.s` | The packages `con`, `hw`, `to` and the ROM's `math`; `join`, which is `to.str`'s capture |
| `gc.s` | The garbage collector |
| `edit.s` | The screen editor at the prompt |
| `patches.s` | The bytes of the stock firmware that change |

EDEN.SYSTEM, which ProDOS loads from Eden's disk, is a second assembly,
`src/system/system.s`, which includes `math.s` and `gr.s` (see
"ProDOS" below).

## The ROM

Nothing of Apple's is built here. The ROM is the stock Enhanced //e ROM
(342-0304-A and 342-0303-A, $C000–$FFFF), and ld65 links Eden into one
file for each block of it that Eden replaces (`lang.cfg`);
`tools/overlay.py` lays those over a copy of the stock image, after
checking its SHA-256, and `tools/romsum.py` puts the ROM's two checksum
bytes right.

Eden takes over:

* **$D000–$F7FF**, Applesoft's 10K: most of the language. `LANG` is
  $D000–$DFFF, then Applesoft's entry points at $E000 (`JMP COLD`,
  `JMP WARM` and the checksum byte at $E006), so that the Monitor's
  Ctrl-B and Ctrl-C and the autostart ROM start Eden as they started
  Applesoft, and `LANG2` is the rest, $E007–$F7FF.
* **Blocks of the internal $Cxxx ROM** that the stock firmware no longer
  needs once the 80-column firmware's Pascal protocols, the
  mini-assembler, the cassette routines and the self-test are gone:
  $C34A, $C4C8–$C7FF, $C800, $C84A, $C9A8, $CE1F, $CED4 and
  $CF37–$CFFE. They hold the collector, most of `math`, the
  `length` and `pop` methods and a list's `indexOf`, and the `to.str`, `join` and
  `con.home` handlers and what only `join` uses (`TSTRP`,
  `LJOIN`, `CHOME`, `PRJOIN`): their output only ever goes to the capture, never
  to a card's ROM, which this one hides while it is in. This ROM is visible at $C100–$CFFF only
  while it is switched in (`SETCXROM`), so code there runs only with it
  switched in: `COLLECT` switches it in to call the collector, `MCALL`
  for a method or package handler in $C000–$CFFF, and `ERROR` switches
  it out again. Such code must not print or read a slot's ROM, since
  output may go to a card.
* **The Monitor's disassembler** ($F882–$FA3F, apart from two pieces the
  80-column firmware still calls) and **its free blocks** (the `L`
  command, and pieces of the cassette routines and the mini-assembler):
  the editor, and small routines that fit.

`src/lang/patches.s` lists each block and what it was, and patches the
few bytes of the firmware that stays that would reach them: a reset
with both Apple keys down no longer runs the self-test, the Pascal 1.1
entries return "bad request", the video firmware's mini-assembler
function returns at once, the `BRK` handler calls the language's
`INSDS1`, and the Monitor's cassette commands and `!` give an error
while `L` does nothing.

Code goes wherever there is room, so a file often switches segments
for a routine or two; `lang.cfg` lists every segment.

### Space

From the linker's map (`build/eden.map`):

| Where | Used | Free |
|---|---|---|
| $D000–$F7FF (with the entry points at $E000) | 10,222 | 18 |
| The internal $Cxxx ROM: the collector, most of `math`, `length`, `pop`, and some package handlers | 1,237 | 67 |
| The Monitor's and the disassembler's free blocks: the editor and more | 497 | 5 |
| **All** | **11,956** | **90** |

The floating point is about 2,400 bytes of it. `docs/reference.md`
("What each feature costs") estimates what each feature costs, and
`docs/history.md` what each step took.

## Memory

In the ROM, only main memory is used; aux memory and the language
card's RAM are not. (The RAM build uses them: see "The RAM build".)
`src/lang/zp.s` has every address, with comments.

| Range | What |
|---|---|
| $00–$01 | The collector's mark stack pointer (`GSP`): the Monitor uses these only while it boots |
| $02–$14 | The interpreter: the value registers `R0`–`R2`, `SKIPN`, `math.rnd`'s state (`RNDS`, $0C–$0D), `TOKP`, `IV`; the collector's `GV` |
| $15–$1F | EDEN.SYSTEM's `gr` (lo-res's `LOX`, `LOY`, a line's state and `LONX` are $15–$1C), which keeps nothing there between calls |
| $20–$4F | The Monitor. ProDOS uses $3A–$4F as scratch, so nothing kept between calls may be there. The collector borrows A1–A4 ($3C–$43) and $4C–$4D, the editor A1 ($3C–$3D, `SCP`: its address of a screen column), and `gr` uses $26–$27 as Applesoft does |
| $50–$87 | The interpreter (Applesoft's old zero page): `ENV`, `FENV`, the method and loop state, `HEAPLIM` and `VSFLR` ($85, $86: the heap's and the value stack's limits at memory blocks), `LISTV` and `LISTK` ($83, $84: `LISTK` is `LISTV + 1`); the running code (`CODEBV`, `CODEBLK`, `FRAMEV`) at $60–$62 and $65–$66; the collector's `GTAG` and `GQ` at $67–$69 and `fp.s`'s `INDEX` at $5E. EDEN.SYSTEM's `MP` (a memory block, or its heap walk) and `HP` (its hooks' pointer) at $88–$8B. The editor's `ENA` and `ENB` at $8E–$8F (and the lister's `LDEP` and `LBLK` at $EB–$EC, `LHB` at $6F and `LHF` at $F6). `JOINF` at $54 (bit 7 set while `to.str`'s capture is `join`'s). `LROWS` at $59 and `CODEPG` at $5B. `MSP` at $5A, the stack pointer of the lister's `MEASURE` (and its `MLIM` at $BC), and `QCNT` at $63, `PRQSTR`'s count of the characters before it asks `QSPLIT`. The editor's `EWB` at $64, `EINDENT`'s last place to wrap a row, `EMAX` at $87 (a row's last column, 39 or 79) and `EDLT` at $EA (`EMOVE`'s offset). EDEN.SYSTEM uses $8C–$8D |
| $90–$AD | The floating point (`fp.s`); $A0, $A2, $AA and $AB in it are free |
| $AE–$B0 | Free |
| $B1–$C6 | The parser's brackets, the editor, the lister and `to.val` |
| $C7–$CF | EDEN.SYSTEM: `gr`'s point, colour and shape state ($C7–$C8 are free) |
| $D0–$FF | The interpreter: pointers, string views, the value stack pointer, the heap's next free byte, the lexer, scratch; `GOVF` at $FF |
| $0100–$01FF | The 6502 stack. `FOUT` builds a number's text at its bottom. Nesting stops with `too complex` well before it fills: with $40 left while running, $28 while parsing (`STKCHK`) |
| $0200–$02FF | `IN`: the row being lexed, or a line `con.input` or `os.gets(slot)` reads (or keys `os.read(slot, n)` does), or what `to.str` captures |
| $0340–$034E | `indexOf`'s saved views, `to.str`'s capture state, the parser's `BBASE` and `SDEPTH`, and `E80` at $034A (bit 7: `con.text`'s width is 80) ($034B–$034C are free) |
| $0350–$036C | `PKGRAM`: the six packages' tables, then `VSTOPH` and the hooks: `GCHOOK`, `PRHOOK`, `SIDXHK` (a string's `indexOf`), `METHHK` (a list's or string's method `METHTAB` hasn't), and the heap's for memory blocks, `HOLEHK` and `PLACEHK` (copied from the ROM by `COLD`, or put there by EDEN.SYSTEM) |
| $0400–$07FF | Text page 1: the screen, which is also the editor's text |
| $0800–$0FFF | `CODEBUF`: the tokens of the entry being parsed and run (the limit on one entry; `to.val`'s code goes in the heap) |
| $1000–$110F | The parser's tables: where each local's name is in the code (`SCOPES`) and where each nested function's names start (`FBASE`) |
| $1110–$117F | Free in Eden; EDEN.SYSTEM keeps most of its variables there (`LOWV`), which its loader zeroes |
| $1180–$11FF | The collector's variables |
| $1200–$1EFF | The collector's mark stack: 1,664 object addresses |
| $1F00–$BFFF | The heap, growing up from $1F00 (`HEAPLO`), and the value stack, growing down from `VSTOPH` × 256: $C000, or $9800 with EDEN.SYSTEM, whose memory is $9800–$BEFF. With EDEN.SYSTEM, memory blocks (a page `gr` draws on, or a file `os.bload` loaded) may be anywhere from $2000 up, and the heap goes round them |

So the heap is about 40K in Eden and 30.25K in Extended Eden, less
8K for each hi-res page `gr` has and about 1.25K for each open file
(a one-shot function's too, while it runs). In the ROM, aux memory
(another 46K or so) would need the bank switched around the roughly
130 places that read or write heap objects, which there has not been
room for; the RAM build gets it by running the whole language with aux
memory switched in.

## Values and the heap

Every value is 3 bytes: a tag and two bytes. Integers from −65536 to
65535, strings of up to 2 characters, `true`, `false`, `null` and the
package constants are held in the 3 bytes; floats, longer strings,
lists, dicts and closures are on the heap, and the value points to
them. `docs/values.md` has the layouts.

The interpreter holds values only in its value registers (`R0`, `R1`,
`R2`, and `ENV` and `FENV` for the environments) and on its value stack,
never on the 6502 stack, so that the collector can find and move every
one. By convention a routine takes its operand in `R0` (and `R1`, `R2`)
and leaves its result in `R0`.

The heap is a bump allocator (`ALLOCH`, `value.s`). A new object is
zeroed, so that a block of values not yet filled holds integers the
collector can scan. A new object goes at `HEAPNX` if it fits below the
value stack (keeping 256 bytes for it) and below page `HEAPLIM` (the
next memory block, with EDEN.SYSTEM; otherwise $FF). If it doesn't fit
below the block, `HOLEHK` (EDEN.SYSTEM's) steps the heap over it and
the allocator tries again. Only when it doesn't fit at all does the
collector run (`COLLECT`), and then the allocation is tried again; if
it still doesn't fit, it is an out of memory error. Pushing on the value
stack checks that it doesn't run into the heap, or below page `VSFLR`
(the highest block's end), and is an out of memory error if it would.

## An entry, from the keyboard to its result

`LOOP` (`main.s`) is the prompt loop that every entry, error and
Ctrl-Reset comes back to. An entry goes through it like this:

1. **Editing.** `EGETLN` (`edit.s`) runs the screen editor. The screen
   is the editor's text: each row of the entry is a line, with `>` or
   `+` in column 0, and the editor moves the cursor, shifts characters
   within a row and moves rows to open or close one. When Return asks
   for the entry to run, the editor sets `ERUN` and goes back to `LOOP`.
   An entry longer than the screen keeps its rows off the screen in
   the free memory just above the heap: `ENA` rows above the screen and
   `ENB` below, the nth above at `HEAPNX` + 80n and the nth below 40
   bytes after it (`EADDR`; twice that in 80 columns). Nothing allocates while an entry is edited
   or checked, so that memory stays free until it runs; `EROOM` checks
   there is room below `HEAPLIM` and the value stack. Nor may anything
   collect, since a collection moves `HEAPNX`, so `LOOP` collects before
   a new entry (`ERUN` clear) if the free memory is short of about 4
   pages (`ECHK`'s test), while nothing but the variables refers to
   anything: garbage up to the top of the heap would otherwise leave no
   room for the entry's second row, and typing in a full row would beep.
   `LOOP` also collects before every Ctrl-E run, whose entry is one
   row with none kept: its listing may need room for many rows (in 80
   columns, 160 bytes each for `EROOM`), which garbage, such as the
   text of a file `os.load` read, would otherwise keep, and Return in
   the listing would do nothing.
   (With the heap that full of live objects, or ending within 4 pages
   below a memory block, each prompt collects, which takes a time in
   proportion to the live objects.)
   Scrolling copies a
   row between the screen and there (`EPUSH`, `EPOP`); the lexer and
   `EDERR` count rows from the entry's first, above the screen or not
   (`EVROW`). Return runs the entry only on its last row, so `ENB` is 0
   when it runs, and `EPRERUN` scrolls it so that a syntax error's
   message can't scroll its rows off the top.

   **80 columns.** `con.text(80)` (`CTEXT`, `pkgs.s`) sets `E80` and
   turns on `80STORE`, 80-column video and the alternate character
   set (the firmware's cursor is its character in inverse, and the
   primary set has flashing characters for inverse lowercase), and
   sets the 80-column firmware's mode byte, as PR#3 would; the Monitor's text routines
   then print through the firmware, which keeps the window 80 wide
   (`WNDWDTH`), and Eden's `CSW` stays `COUT1`. The editor's rows are
   `WNDWDTH` wide: `LOOP` sets `EMAX`, a row's last column, from it
   before each entry, and everything that knew a row was 40 columns
   reads `EMAX` or `WNDWDTH`. Every screen access goes through
   `SLDA` and `SSTA` (`SRDBASL` and so on): with `80STORE` on
   (`RD80COL`), column c is byte c / 2 of the row, in aux memory
   (`PAGE2` on) for an even c and main memory for an odd one. Whole
   rows, which move when a row opens or closes, are copied faster
   (`ECOPY`): from one screen row to another, 40 bytes at a time in a
   loop of their own, in 80 columns the aux half and then the main
   half; a row kept off the screen a column at a time. The
   firmware keeps its own cursor column, `OURCH`, in a screen hole,
   and leaves `CH` 0 after printing or reading a key; it takes a `CH`
   set since (one that isn't `OLDCH`) as the column. `ECOL` makes all
   three the column, and the editor calls it around `RDKEY`
   (`EKEY`) and before reading `CH` (`ROWROOM`, `LOOP`, `ERROR`,
   `con.at`). Graphics turn `80STORE` and 80-column video off, and
   `con.text()` turns them back on when `E80` says 80; the //e's Reset
   turns them off itself.
2. **Checking.** `LOOP` calls `EGETLN` again, which now puts the first
   row in `IN` and returns. `PSTART` sets `PARSING` and `SKIPN`, and
   `LINE` (`stmt.s`) goes through the whole entry: each time it asks
   for a token, `NEXT` (`lex.s`) lexes one from `IN` and writes it to
   the code buffer, `CODEBUF`, and with `SKIPN` set the statement and
   expression routines only check, evaluating nothing. At the end of a
   row the lexer asks the editor for the next (`ENEXTL`); after the last,
   if brackets are still open, the editor gets the entry back with a new
   row (`EMORE`). So a syntax error is found before anything runs, and
   `ERROR` puts the editor's cursor where it was found (`EDERR`).
3. **Running.** `PEND` clears `PARSING` and `SKIPN` and points `CODEP`
   at the start of the tokens. If the entry makes a function, `CODERUN`
   first copies the tokens to the heap, as a block of bytes, for the
   closures to hold; the entry itself still runs from `CODEBUF`. `PENV` makes an environment for the
   entry's block-local variables, if it has any. Then `LINE` runs again,
   and `NEXT` now reads the tokens back from the code.
4. **Printing.** The last statement's value, in `R0`, is printed unless
   it is null or the statement was not an expression (`QUIET`). After
   Ctrl-E (`EDITF`), `EPRE` puts ` = ` and the value after the entry and
   edits it again instead.

The same routines both check and run, so there is no separate parser.
`docs/programs.md` describes the tokens.

### The lexer

`LEX` reads `IN` at `LEXP` and writes the token to the code with its
operands: integers and floats as their binary value (`FIN` reads a
number straight from `IN`), strings with their escapes decoded, names
with two more bytes for the variable's slot. It looks up keywords and
operators in tables (`KWTAB`, `LEXOPS`), turns a `(` that starts a
function into `T_FUNC` (it looks ahead in the text for names, commas,
`)` and `=>`, so a function's parameters and its `=>` must be on one
row).

It also applies Go's rule for the end of a row: in a block, or at the
top level of an entry (which counts as an open block), a row that ends
with something that can end a statement gets a `;` (`SEMIQ`). For that
it keeps the last token (`LASTT`) and a bit for each open bracket
(`NESTN`, `NEST`), telling whether the innermost is a block. A `{` is a
block after `)`, `=>`, `else`, `;`, `{`, `}` or at the start, and a dict
otherwise; the parser marks a block's braces `T_BLOCK` and `T_ENDBLK`.

`to.val` uses the same lexer, with `PARSING` $40: it then takes its
rows from a string (`NEXTL`) rather than the editor, puts no `^` under
an error, and doesn't edit the entry on a syntax error.

### Statements and expressions

`LINE` runs statements up to `T_EOF`; `STMT` dispatches on the first
token. An expression at the start of a statement may be assigned to
(`STMTOK`): `POSTFIX` keeps what it has read as a reference (a
variable's name, or a key or index with its list or dict on the value
stack) until it knows whether `=` or `op=` follows, so the target is
found once and `a[f()] += 1` calls `f` once.

A string on its own is the language's comment. When `STMTS` runs one
from the code, followed by a `;` or a block's `}`, it passes over it
without making the string, so a comment in a loop makes no garbage. The
exception is a `;` that ends an entry at the prompt, because the
entry's last statement is printed.

`EXPR` (`expr.s`) climbs precedence over the tokens: a unary operand,
then while the next token is a binary operator at least as tight as the
current minimum, the left operand goes on the value stack, the right is
read with a higher minimum, and `APPLY` dispatches through `OPTAB`
(to `value.s` and `ops.s`). `&&`, `||` and `?:` read the side they don't need with
`SKIPN` raised, which checks it without evaluating, so skipping uses
the same code as parsing. `IFRUN` is how a routine that does something
only when running returns early while checking.

Integer arithmetic stays in 24 bits and doesn't allocate; a result
outside −65536..65535, or a division that isn't whole, goes through
floating point (`FLOATOP`), and a float result that is whole and in
range becomes an integer again. Every other float result is a new heap
object.

### Blocks and loops

The parser writes 2 bytes after `T_BLOCK`: the distance to its
`T_ENDBLK`, which `BLOCK` fills in when it reaches the end. A block that
is skipped while code runs (an `if` whose condition is false, a loop's
body after its last check) is jumped over at once (`SKIPQ`). Anything
else that isn't run (an `else if` not taken, the rest of a loop body
after `break` or `continue`, and everything while parsing) is read
through with `SKIPN` raised.

A loop keeps where its condition, step or body starts in the code on
the 6502 stack, as raw addresses (code doesn't move while a line runs:
see "The collector" below), and jumps back by pointing `CODEP` there
(`GOTO`). A counting `for`'s step comes before its body in the code, so
each pass reads past the step, runs the body, then goes back to run the
step and the condition. `break` and `continue` set `LOOPF` and raise
`SKIPN`, so the rest of the body is read without running; `RUNBODY`
then stops skipping and tells the loop whether to stop. `LOOPD` counts
the loop bodies the parser is in, so that `break` and `continue`
outside one are syntax errors.

`for (x in c)` keeps the collection and a position on the value stack,
and `FORIN` takes the next value, character or key each pass. The
position (an integer) starts at 0, or at `b` in `for (x in b, c)`
(`STARTV`: a negative `b` becomes a large position, past any end); a
collection that is an integer is a count, and `FORIN` takes the
position itself until it reaches it. `for` in
a list or dict literal (`LFOR`) is the same loop, with `BODY` taking an
element (or a key and value) instead of a block: `LISTV` says where the
list or dict being built is on the value stack, and `LISTK` which kind
it is.

### Variables and functions

A function's code is the tokens of the line it was typed in. Its
`(` becomes `T_FUNC`, followed by the number of locals, the number of
parameters and the function's length, so that making a closure skips
the body. A closure is the environment it was made in, the code block
and the offset of its `T_FUNC` there. A call runs the function from the
block itself, which may move at any collection ("Running from the code
block", below).

**Locals** are found when the line is parsed. While parsing, `SCOPES`
lists where in the code each name that can be a local is declared, and
`FBASE` where each nested function's names start. Each use of a name
(`T_NAME`) has two bytes after its characters, which the parser fills
with the variable's slot and how many functions out it is. A call makes
an environment, a block of values: the closure's environment, then one
slot per local. So finding a local is a walk out a known number of
environments and an index, with no search.

**`me`** is slot 0 of every function: `FUNCDEF` declares it before the
parameters, from a name in the ROM (`MENAME`), as `SCOPEOUT` points a
hidden name at `NOTAB`, and `CALL` puts the closure being called there.
So `me` is found and read as any local is, and is listed and saved as
the name it is, with nothing in the lexer, the evaluator or the lister.
The parameters are slots 1 on. It costs 3 bytes an environment, and 34
bytes of ROM; a keyword, the first try, would have cost 59.

**A global made by assigning it** at the prompt: when `RESOLVE` finds
no local for a name in an entry from the editor (`PARSING` bit 7)
outside any function (`FDEPTH` 0), it writes $FF, 1 after the name in
place of the lexer's $FF, 0. `LOCAL` reads that as it reads $FF, 0 (not
known: search), leaving the 1 in X, so `name = value` (`SETNEW`, from
`STORE`) adds the name to the global dict, as `let` does, when it
isn't there. Everything else goes through `GLOBAL`, which gives the
unknown name error: reading a name, `op=` (which reads first), and a
`for`'s variable (`SETVAR`). 29 bytes, and nothing on the paths that
find a variable already known.

**`for (c)`**, with no variable: when `FOR`'s init statement is an
expression (`QUIET` 0) followed by `)` or `,`, its value is the
collection or the start. `FOR` pushes that value itself where `FORIN`
expects the name (a value is never a `TG_NAME`), and goes on into
`FORIN` after its `EXPR1` (`FORVAL`). `FORIN` sets the variable only when there is a name there
(a `CMP`/`BNE` on the tag `PEEKY` leaves in A: 4 cycles a pass in the
other loops). 30 bytes.

**Block scope** costs nothing at run time. A block, or a `for` with its
header, notes where its names start in `SCOPES` (`BBASE`, `SCOPEIN`) and
at its end points them at an empty name (`SCOPEOUT`), so they can't be
found but keep their slots. A loop's passes share one slot, so closures
made in a loop all see its last value.

**The entry at the prompt** is parsed like a function's body. A `let`
at its top level, outside any block, is a global; a `let` in a block or
a `for`'s header (`SDEPTH` nonzero) is a slot in an environment `PENV`
makes for the entry before it runs, which becomes `FENV`, so a function
made in the entry has it as its parent.

**Globals** are in a dict, `ENV`. The first time a use of a name finds
it there, the entry's number is written into the name's two bytes (with
$80 added to the high byte, so it can't be taken for a local), and
later runs of that code use the entry directly (`LOOKUP`, `GLOBAL`).
That is safe because entries are never removed from the global dict.
The bytes are written in the code block itself, so every later run of
the code finds the global at once. `os.new()` doesn't empty the
dict: it makes a new one (`NEWENV`, as `COLD` does) and goes back to
`LOOP`, so no code that knows the old entry numbers runs again (only
the old globals held it). `to.keys()` copies the dict's keys into a
new list (`TKEYS`, which does the same for any dict); it never gives the
dict itself, which a program could remove entries from.
A `let` of a name that already existed when the entry started is a
`dup name` error (`LETBASE`); one that the same entry runs again,
in a loop, just sets it.

### The evaluator and the 6502 stack

The 6502 stack is only 256 bytes, and most calls happen in the middle
of an expression, with the evaluation of the caller's expression
still on it. So a call (`CALL`, `funcs.s`) copies the part of the 6502
stack in use to the value stack, as a frame (a length byte, then the
bytes), and starts the function with the 6502 stack empty. The bytes
include the caller's place in the code (`CODEP`, as an offset in its
code block), its code block (`CODEBV`, a value), its environment
(`FENV`), the previous frame (`FRAMEV`), `LOOPD` and `QUIET` (`SAVETAB`;
`defs.s` has the offsets, `FR_CODEP` and on). `return` (or the end of
the body) puts the stack back from the frame. So the 6502 stack only
ever holds one function's nesting, and recursion is limited by memory,
not by the 6502 stack: `r(1000)` with `r = (n) => n == 0 ? 0 : 1 +
r(n - 1)` works, and deeper recursion runs out of memory cleanly. A call collects first if less
than 512 bytes are left between the heap and the value stack.

### Running from the code block

Code runs from where it is: an entry with no function from `CODEBUF`,
and anything else (a function, or an entry that makes one) from its
code block, a heap object the collector may move at any collection.
`CODEBLK` is the running block's address (0 for code in `CODEBUF`), and
every place in the code that is kept while other code may run, or a
collection come, is an offset from it, which stays right when the
block moves:
- **Loops** keep where their condition, step or body starts on the 6502
  stack as offsets: `HERE` gives the current token's offset, and `GOTO`
  adds `CODEBLK` back (`stmt.s`).
- **A call's frame** keeps the caller's `CODEP` as an offset, and its
  code block as a value, which the collector moves; on return `CODEP`
  is the block's new address plus the offset.
- **Names on the value stack.** A `TG_NAME` value points at a name in
  the code. In a register it is an address, but while it waits on the
  value stack (an assignment's target while the right side is worked
  out, a `for`'s variable) it is an offset (`NAMEOFS`, `NAMEABS`,
  `dicts.s`).
- **A method's name** waits on the 6502 stack as an offset while its
  arguments are worked out (`POSTFIX`).
- **`to.val`** saves `CODEP` and `TOKP` as offsets, and the code block
  in its frame on the value stack, as a call does.
- **`CODEP` and `TOKP`** themselves are offsets while the collector runs
  (`COLLECT` calls `UNBASE` before it and `REBASE` after, from
  `CODEBV`'s new address), and while EDEN.SYSTEM moves objects out of a
  memory block's way (`SHMOVE`).

Closures already kept their code as a block and an offset. A global's
dict entry, once found, is written into the block itself, so every
later call finds it at once.

The cost, against code copied for each call (the times in "Speed"):
loops about 2.5% slower (`HERE` and `GOTO` work out offsets, and an
assignment's target is made an offset and back), `qsort` 0.6% slower,
`fib(15)` 4.3% faster and a loop calling a small function from another
line 7.5% faster (no copy, and frames 4 bytes smaller). Recursion goes
about 10% deeper than with copies.

Nesting within one function is limited by the 6502 stack: the parser
and the evaluator check the stack pointer as they go in (`STKCHK`) and
give `too complex` rather than overflow it; printing a value checks too,
so that a list that contains itself is `too complex`.

### Errors

`ERROR` (`main.s`) takes the error number in X. It puts `CSW` back if
`to.str`, `os.save` or `os.write` to a slot had pointed it elsewhere, and
text back to normal (`NORMAL`), switches the internal
$Cxxx ROM out, prints `?`, the message and ` error`, resets the 6502
stack and the value stack, and goes back to `LOOP`, so nothing has to
unwind; variables stay as they were. A syntax error while parsing an
entry puts a `^` under where it was found and goes back to the editor
instead. The error stubs (`SYNERR`, `TYPERR` and the rest) share one
`JMP ERROR`, each skipping the next one's `LDX` with a `BIT` opcode.
The messages are one table of strings, each ending with its high bit
set (`MSGS`).

Ctrl-C stops a running program with a `break` error (`CHKBRK`,
`stmt.s`). A program that runs for ever loops or recurses, so the
keyboard is looked at on each pass of a loop (`RUNBODY`) and in each
call (`CALL`). With no key waiting the check is 19 cycles, against
thousands for a pass or a call: the empty counting loop in "Speed" is
0.4% slower for it, and `fib(15)` 0.2%. A key other than Ctrl-C is left
waiting for the editor or `con.input`. Printing checks too, at each
value (`PRVAL`) and each character of a string (`PRQSTR`, `PRSA`, and
`join`'s), so a long print stops, whether to the screen, `to.str` or
`os.save`. Otherwise a long built-in, such as `join` of a big list,
isn't stopped until it ends. 29 bytes, and 12 for printing.

### Methods and packages

A method call `x.name(args)` pushes its arguments on the value stack and
looks the name up (`DOMCALL`, `lists.s`) in `METHTAB`, which gives for
each method its argument counts and a handler for lists and one for
strings. On a dict, `.name(…)` is a field holding a function instead.

A package is a keyword (`con`, `hw`, `to`, `math`, `os`, `gr`) whose
value is a constant, so `let con = 1` is a syntax error and no dict is
built for a package. `con.print(x)` is a method call on the constant
`con`: `DOMCALL` finds the package's table through `PKGRAM` in page 3,
which `COLD` copies from the ROM's `PKGTABS` and EDEN.SYSTEM replaces
with its own. The ROM's `gr` table is empty (`NOTAB`), and its `os`
table has only `os.new` (`OSTABR`); EDEN.SYSTEM's `os` table has it too,
with the ROM's handler, so without the disk the other functions are
unknown name errors. A
handler (`MCALL`) gets the number of arguments (already checked against
the table) and the arguments on the value stack, and leaves its result
in `R0`. A package function isn't a value: `con.print` without a call
is an unknown name error. A string's `indexOf` is EDEN.SYSTEM's too, for room:
`METHTAB` names `SIDXHK`, 3 bytes in `PKGRAM` that are a jump to the no
method error until EDEN.SYSTEM puts a jump to its `SINDEXOF` there.
A method `METHTAB` hasn't goes the same way, through `METHHK`: EDEN.SYSTEM's
`METHX` looks for it in its own table, `METHTAB2`, laid out as `METHTAB`
is (with `DMFIND`), for `toUpperCase`, `toLowerCase`, `repeat`,
`padStart`, `padEnd`, `slice` and `split`. `METHX` tells a second miss, in its own
table, from the first by where `DMFIND` stopped (below $C000: its own).
`repeat`, `padStart` and `padEnd` make their strings with `MKREP`, which
fills a new string of a given length by going round a view of another
(the padding, then joined to the string with `CONCAT`, as `+` does);
`slice` moves the view `SA` and copies it with `MKSTR`, and the case
methods copy the string and change its letters in place. `split` shares
`indexOf`'s search (`SFIND`) and builds its list on the value stack, as
`os.cat` does, with `NARGS` one more meanwhile so that `GETARG` still
finds the arguments under it. It fetches the string and the separator
again for each piece, keeping only an offset into the string
(`SPLITP`): a string of 2 characters or fewer is held in its register,
not on the heap, and making a piece changes `R0`.

**The screen and keyboard** (`con.at`, `con.home`, `con.text`,
`con.get`, `con.inverse`, `hw.pdl`) are the Monitor's: `CH` and `CV`
and `VTAB`, `HOME`, `SETTXT`, `RDKEY` and `PREAD`. Inverse is the Monitor's `INVFLG` ($32),
the mask `COUT1` puts each character through: $3F for inverse. That
leaves small letters as the primary character set's inverse symbols,
so `con.inverse(true)` switches the alternate set on (`ALTCHARSET`,
$C00F), which has inverse small letters at $60–$7F, and `PRCH` prints
a small letter in inverse with `INVFLG` $7F, which keeps bit 6 (as the
80-column firmware does for PR#3). The alternate set has MouseText
where the primary one flashes, so there is no FLASH. `NORMAL` puts
`INVFLG` back at each prompt (`LOOP`) and in `ERROR`: the editor reads
its rows back from the screen with the top bit cleared, and an error
message in inverse is garbled.

`to.str` points the Monitor's output hook (`CSW`) at a routine of its
own and prints the value the usual way, twice: first only counting the
characters, then, with a string made that long (in `IN` for 255 or
fewer, else on the heap), storing them in it. Printing allocates
nothing, so nothing moves between the passes; the second stops at the
count whatever happens, so it can't write past the string. In both
passes the hook keeps `CAPCOL`, the row's length so far, which the
printer breaks rows by as it does on the screen ("Printing", below), so
that `to.val` can read the rows back; `OUTRST` sets it back to 0.
Characters
reach the hook with their top bit set, and it flips the bit back.
`l.join()` is the same capture, printing each element in turn (`JALL`)
in place of one value: a string goes to `COUT` a character at a time
with its top bit flipped (`PRJOIN`), so all 8 bits come back, and
anything else is printed as `to.str` prints it. The position is kept on
the 6502 stack, and the list found afresh from the value stack each
time, as `to.str` may collect between its passes. `to.val` parses its string as an entry is
parsed, but into the heap rather than `CODEBUF`: into the free memory
past `HEAPNX`, up to the next memory block or a page below the value
stack (`TVROOM`), collecting first if that is less than the string's length and 4 pages more (its code is usually shorter than its text, and its frame may take a page). Nothing is
allocated while it parses, so once it has, `TVAL` makes that memory a
block of bytes there, as long as the code, and runs it as a code block,
as a function's code runs. It parses and runs it as a call runs a
function: `TVAL` saves the caller's state (`TVTAB`, which starts as
`CALL`'s `SAVETAB` does, so that the collector reads the frame as a
call's), moves the 6502 stack in use to the value stack as a frame, and
parses and runs with the 6502 stack empty. So a string nests as deeply
as an entry at the prompt, wherever `to.val` or `os.load` is called
from. as a function's code runs. `EMIT` counts the pages the code may still
start in `CODEPG` (8 for `CODEBUF`, set by `LOOP`). The caller's place in
the code is saved on the 6502 stack, and its environment on the value
stack: the string's code gets its own (`PENV`), for its locals. Names in
it are otherwise globals, whatever function calls it.

### Printing

`PRVAL` (`ops.s`) prints a value as the prompt shows it: strings in
quotes with their escapes (`PRQSTR`), lists and dicts with their
contents, functions as their code. The lister (`listing.s`) prints a
function by reading its tokens back with `RDTOK` and adding spaces
between them. It starts a new row after a block's `{`, before its `}`,
and in place of a `;` whose innermost bracket is a block's (the end of
the row then ends the statement, as the lexer reads it back), indenting each row two
spaces for each bracket open (the lister counts them in `LDEP` as it lists each bracket, with a bit
for each in `LBLK`: 1 for a block). A function inside a list or dict
is indented inside it too: `PRLIST` counts its brackets in `LDEP`, which
the lister starts from. An item (in a dict, a key) whose value is a list,
a dict or a function (`NESTQ`: tags $A0–$C0) starts a row (`LBREAK`, or `COMMA` with C set), and
a list or dict that took more than one row (`LBREAK` counts them in
`LROWS`) ends with its `]` or `}` on a row of its own. The `)` of an `if`'s or a `for`'s header (a
bit for each bracket in `LHB`, 1 for those; `LHF` marks the keyword
before) is followed by a space, and what follows starts an expression,
so `[for (x in l) -x]` doesn't list as `(x in l) - x`. Otherwise it breaks rows only after
a token that can't end a statement (`ENDQ`, shared with the lexer), so
that what it prints reads back as the same code: at each such place it
measures what comes before the next one, and starts a new row if that
doesn't fit. `PRLIST` likewise measures each item after the first (in
a dict, a key and its value) before its `, `, and puts `,` and a new row
in its place if it doesn't fit. `PRQSTR` splits a string that doesn't
(`QSPLIT`), asking only for the characters printed with fewer than 8
columns left: a character is at most 4 columns (`\xHH`), so it counts
down how many surely have more (`QCNT`). The room on a row is the same question everywhere
(`ROWROOM`, `edit.s`): 40 less the cursor's column on the screen,
which Ctrl-E's editing uses too, or 255 less `CAPCOL` while `to.str`
or `os.save` takes the output.

`MEASURE` (`listing.s`) measures by printing with `CSW` pointing at a
counter (`LCOUNT`) that counts down the room left. When it runs out,
the text doesn't fit, and the counter returns straight to `MEASURE`'s
caller: the 6502 stack pointer is kept (`MSP`), and the zero-page bytes
the printing moves (`LSAVES`: the lister's state, `PRLIST`'s `IDX` and
`OBJ`, and `CODEP` and `TOKP`, which listing a function moves) are
saved on the stack and put back. So measuring a long item costs no more
than a row of it. When `LBREAK` would start a new row, what comes
before fits, and it returns the same way. Measuring is never nested:
while it measures, `MEASURE` says it fits. An error while it measures
(Ctrl-C, or "too complex") finds the output going to the counter:
`OUTRST`, which every error calls, sends it back to the screen
(`SETVID`). Nor does it measure with 64
columns or more left, which happens only in `to.str`'s rows: what can't
break its own rows is shorter than that, and measuring every item there
made `to.str` of a list about a third slower.

### The collector

The collector (`gc.s`) is a sliding mark-compact collector that finds
the pointers to each object by Jonkers' threading, so objects need no
extra field. It lives in the internal $Cxxx ROM. `docs/values.md`
("Garbage collection") describes it.

Code blocks move like everything else, whenever a collection comes,
even while their code runs: the places kept in them are offsets
("Running from the code block"). The running block is a root
(`CODEBV`, and `FR_CODEB` in each frame). So after a collection every
object is live, and they lie end to end.

`OBJ`, `SA` and `SB`, pointers that the list and string code holds
across an allocation (the list being grown, the strings being joined),
may point into the middle of an object; the collector finds the object
each one is in, keeps it alive and moves the pointer with it. They are
cleared at the start of each statement, so that a stale one doesn't
keep a large structure alive. `CODEP` and `TOKP` point into the running
code, and are offsets while the collector runs. No other raw pointer
may be held across anything that allocates.

A collection of the full 40K heap takes about 2 seconds.

### Floating point

`fp.s` is Steve Wozniak's routines from "Floating Point Routines for the
6502" by Roy Rankin and Steve Wozniak (Dr. Dobb's Journal, August 1976),
also in the 1978 Apple II Reference Manual: add, subtract, multiply,
divide, normalize, and conversion to and from integers. A number is 4
bytes, an exponent and a 24-bit two's complement mantissa: about 6½
significant digits, from about 1E-38 to 1E+38. The 6-byte right shift
uses the 65C02's `ROR` on memory. Sums, differences, products and
quotients are each the exact result rounded once (`RNDE`): half to even,
but quotients half up. (Woz's sums were truncated, his quotients lost a
bit when under 1, and his subtraction shifted one number before lining
the two up, so x - x wasn't always 0.)  Every float result is checked
for being a whole number in the integer range (`FACINT`); most have a
fraction bit in M1's low byte, so that is looked at first, before
`TOINT` shifts the fraction out, a byte at a time while it can.

Decimal input (`FIN`) and output (`FOUT`) are new. `FIN` reads from `IN`
at Y and scales by a table of powers of ten (multiplying, or dividing
for a negative power, so 10^1 to 10^8 are exact), rounding on the first
digit it drops, and leaves a whole number with no exponent as the
integer it read, unnormalized, so the lexer takes it with no shifting;
`FOUT` scales once to 6 or 7 digits (an estimate of the
power of ten that can only be one too small, after Russ Cox's
research.swtch.com/fp), rounds once to 6 digits by adding 5 in binary,
and gets the digits with no table (doubling a buffer of decimal digits
for each bit, small rather than fast: input matters more). They are printed in plain form from
0.0001 to 999999 and as `d.dddddE±XX` otherwise, and whole numbers below
2^23 in full. Overflow and division by zero are the language's errors;
a result too small is 0.

The ROM's `math` has only `floor`, `ceil`, `rnd` (a 16-bit xorshift,
seeded from the Monitor's count of time spent waiting for a key) and
`sqrt` (Newton's method, exact for perfect squares). The rest of `math`
is in EDEN.SYSTEM.

## ProDOS

ProDOS support is not in the ROM. It is EDEN.SYSTEM
(`src/system/system.s`), a ProDOS `.system` file on Eden's disk, which
adds the packages `os`, `gr` and the rest of `math` (`docs/reference.md`,
"Extended Eden").

`make disk` assembles it against the ROM's labels (`tools/romsyms.py`
turns ld65's label file into equates), and `tools/prodos.py` makes a
140K ProDOS disk with PRODOS (from the ProDOS 2.4.3 disk), EDEN.SYSTEM
and the Eden code in `disk/`. ProDOS loads EDEN.SYSTEM at $2000 and runs
it. It checks that the ROM's $E000 jumps to the `COLD` it was built with
(otherwise it says so and quits), copies its resident part to
$9700–$BEFF, puts its own package tables in `PKGRAM` with `VSTOPH` $97
(the value stack starts below its memory) and its hooks (below), and
starts the language at `COLDOS`, which makes the heap, empty, over the
loader. Its memory is its code ($9700–$BEFF; `RUN` is the lowest page
it fits below) and most of its variables, at $1110–$117F (`LOWV`),
which the loader zeroes; every file's buffer is in the heap (below).
`os.cat` reads the directory a piece at a time (a block's links, an
entry, the rest of the block) into `IN`, and `os.save` collects its
output there, 256 bytes at a time: the printer doesn't use `IN`. These pages
aren't marked in ProDOS's memory map, since ProDOS refuses buffers in
marked pages.

**Memory blocks.** A block (`gr.page`, `os.bload`) is fixed memory that
a heap object of type `TG_MEM` ($D2) stands for: the header, then the
memory's start and length. The collector moves the object but not the
memory, and finds no values in it (bit 1 of its tag is set, as a
string's is). Blocks are in page 3's free bytes ($0300–$033F) or in the
heap's memory, from $2000 up to a page below the value stack, in whole
pages; EDEN.SYSTEM marks each page a block has (`USED`).

The heap goes round the blocks in its memory. Over each block it has
passed there is a dead object, a block of bytes from the end of the
objects before it to the block's end, so every walk of the heap steps
over it as over any object; it needs 3 bytes before the block, which is
why the heap starts at $1F00, a page below the first block's place.
The ROM's part is two hooks in `PKGRAM` and two limits in zero page:
- **Allocating.** An object must end below page `HEAPLIM`, the page
  before the next block above `HEAPNX`. If it doesn't, `ALLOCH` calls
  `HOLEHK`: EDEN.SYSTEM's `STEPBLK` makes the dead object from `HEAPNX`
  to the block's end, moves `HEAPNX` there, and the allocator tries
  again. The ROM's `HOLEHK` is `SEC`, `RTS`, in page 3.
- **Compacting.** The collector's `UNTHR` calls `PLACEHK` for each
  object before working out where it goes: EDEN.SYSTEM's `PLACE`
  moves `GF`, the next free place, past each block the object doesn't
  fit below (with 3 bytes to spare), and in pass 2, when objects move,
  writes the dead object over it. A live object's header may be
  threaded then, so `PLACE` finds its size at the end of the chain. So
  objects from above a block move down below it when there is room, and
  `GF` never passes an object's old place, as sliding needs.
- **The value stack** mustn't go below page `VSFLR`, the end of the
  highest block (`VALLOC`).

EDEN.SYSTEM sets `HEAPLIM` and `VSFLR` from `USED` (`SETLIM`) whenever
they change. Making a block (`MKBLOCK`) makes its object first (in
`R2`, a root), collects, and then checks that no block has its pages.
If live objects are in its way (`INWAY`: after a collection they are
end to end), `SHIFT` moves them, and all the objects after them, up
past it. First it plans, with the new block's pages marked: walking
the objects in order, each goes at the next place where it fits before
the next block (with 3 bytes to spare), never below its old place; the
dead objects over the old blocks are dropped. The plan is two tables
in the mark stack's memory, which is free outside a collection: the
runs of objects that move as far (each a start and end, in the old
addresses, and a distance), and the gaps between the new places, which
become dead objects. Every value that points into a run, in the roots
and in the heap, is moved by its run's distance (`RUNOF` finds the
run), with the collector's own `ROOTS`, `WALK` and `FIELDS` (with the
internal ROM switched in), and so are `OBJ`, `SA` and `SB`; then the
runs are copied, from the last byte of the last run down (no object
moves down, so nothing is overwritten before it is copied), and the
gaps' dead objects written. If the objects don't fit a page below the
value stack, or a table is full, it is a memory in use error and
nothing has moved. The ROM calls
EDEN.SYSTEM back at the end of each collection (`COLLECT` ends with
`JMP (GCHOOK)`, an `RTS` in the ROM's own table): after a collection
every object in the heap is live (but the dead objects over blocks), so
`MEMHOOK` walks the heap for `TG_MEM` objects and marks their pages
again. A block given up in that collection was still stepped over by
it, so `MKBLOCK` collects again if one was (`FREED`). A flag skips the
walk when no block can be live. `PRVAL` sends any value it doesn't know
to `PRHOOK` (the ROM's is `PRFN`, which prints a function), where
EDEN.SYSTEM prints a block as `<length bytes at start>`, and an open
file as `<file n>`.

`MCALL` switches the internal $Cxxx ROM in only for a handler in
$C000–$CFFF, not for one in RAM, since ProDOS's drivers may need a
card's ROM; a handler in RAM that calls the ROM's $Cxxx code (as `gr`
does `FLOOR`) switches it in itself.

**`os`.** Each function closes any file an error left open (its own:
`ONEREF`), and opens, uses and closes its file within the call, with
ProDOS's buffer at a fixed 1K. A ProDOS failure is an error,
with a message from EDEN.SYSTEM's own table (`OSMSGS`), unless the call
was given one more argument than it needs, its fallback, which it then
gives instead (`FAIL`); either way `os.error()` gives the ProDOS error
number. A block that can't be had (224, memory in use) or a file too
long for one (225, file too big) is reported the same way. `os.bload`
reads the file's type and aux type (`GET_FILE_INFO`) and length, makes
the block and reads the file into it; `os.bsave` destroys any old file
and creates a binary one with the block's address as its aux type.
`os.writefile` takes a string or a block (`ARG1BYTES`).
`os.copy` takes the same for its source (`ARGBYTES`), checks both ranges
against their lengths before it writes anything, and copies a page at a
time with Y as the index: forwards, or backwards if the destination is
above the source, so that overlapping bytes in one block are copied as
they were. It allocates nothing, so the raw pointers it copies through
stay good.
`os.write` to a slot points `CSW` at $Cn00, as PR# does, and `os.gets`
and `os.read` from one point `KSW` at it while `GETLN` reads a line or
`RDKEY` keys, as IN# does (slot 0 leaves both hooks alone); each puts the hook back before it returns, so the card's firmware
starts afresh each time and the editor always has the keyboard and the
40-column screen. `os.save` points `CSW` at its own routine, as `to.str` does, and
writes 256 bytes at a time; it tracks strings and escapes so
that it breaks a row only after a `, `, `; ` or `{ ` in code, none of
which can end a statement, once the row is 128 long, as `to.str` does. `os.load` reads the file, puts the string in
place of its argument and goes on into `to.val`.

**Open files.** `os.open` and `os.creat` give a handle: a block object
of 8 bytes, a block's 7 (start and length 0) and the file's reference
number (0 once it is closed), which is how it is told from other
blocks. After it in the heap is a dead object (a block of bytes) with
ProDOS's 1K buffer for the file in it, at the first page at least 11
bytes past the handle (`BUFPG`: the handle and the dead object's
header). `HADDR` has each open handle's address, by reference number.
The collector's hook `PLACE` keeps the buffer after its handle: it
notes each handle as the collector comes to it (`NEXTH`, the next in
the heap, from `HADDR`), lets the ROM move the 8 bytes, and once the
collector is past the old buffer moves `GF` past the new one, makes the
space a dead object and, with ProDOS's bitmap freed under the old
buffer, has ProDOS copy it (`PENDGO`, `BUFMOVE`: `SET_BUF`, which
copies from the first byte up, so the new buffer, never above the old,
may overlap it). If the heap ends with a handle and its buffer,
`MEMHOOK` finishes the move. In its first pass `PLACE` closes the file
of a handle that isn't live, keeping `GF` across the call (it is $42,
where ProDOS puts a driver call's command and unit); if ProDOS can't
close it, the handle is marked live and kept, with its buffer, for a
later collection to try again. `OCLOSE` likewise leaves a handle open if
ProDOS does. `SHIFT` moves a handle that is in a new
block's way (or whose buffer is: `INWAY`) $500 up at least, as a run of
its own, drops the old dead object, leaves a gap to the new buffer's
end, and has ProDOS copy the buffer as soon as the run is copied
(`SHHAND`). `os.open` and `os.creat` collect and try again once if
ProDOS says the file is open already or too many are. The functions
that open a file, use it and close it in one call (`os.readfile`,
`os.bload` and the others) open it the same way (`OPENF`, `HMAKE`),
with nothing keeping the handle; while it is the one-shot file
(`ONEREF`), `PLACE` keeps it as if it were live, until `CLOSE1` closes
it (if ProDOS can't, it is left in `HADDR` as a dropped handle is, for
the collector). So the heap may move while one runs: `os.writefile`
takes its view of a string after opening the file. Its methods are `os`'s
functions, as any block's are; `os.read` and `os.write` with a handle
first read and write at the file's mark, `h.read(n)` asks for no more
than is left (`GET_EOF` less `GET_MARK`), so the string is the right
size before it is read, and `h.gets()` reads into `IN` with ProDOS's
newline mode (`NEWLINE`) on for that read. `h.lseek` takes a 24-bit
offset from the FAC (`TOINT`), and gives a place of 64K or more as a
float. The other functions close
only their own file, so handles stay open through them and through
errors; `os.quit` closes everything.

**`hw`**: EDEN.SYSTEM's table lists the ROM's four functions and its
own `hw.sleep`, which multiplies its argument by 100 and waits that
many hundredths, each the Monitor's `WAIT` with A = 61 (10,184 cycles
with the loop, 9.98 ms at the //e's 1.0205 MHz), checking for Ctrl-C
(`CHKBRK`) between them.

`hw.beep(f, s)` clicks the speaker (reading $C030) 2*f*s* times, a
24-bit count, with a cycle-counted wait between: a fixed 45 cycles of
loop (counting down, the click, a Ctrl-C check that costs the same
whether or not a key is waiting) and `dex`/`dey` loops of 5*n* + 4*Y*
cycles more. *n* has a fractional part, in 256ths, added up each half
period; a carry costs 5 cycles more, so the average half period is
exact to a fraction of a cycle and the pitch to about half a cent, from
about 1.6 Hz (where *n* is 65,535) to 9,448 Hz (where it is 1). It is worked out in floating point
from the //e's average clock, 1,020,484 Hz, with interrupts off and,
on a IIgs (the Monitor's `IDROUT` at $FE1F clears C there), its speed
register at $C036 set to 1 MHz meanwhile. The loop is all in one page,
as a branch to another page would take a cycle more.

`hw.button(n)` is bit 7 of $C061 + *n*, as `PEEK(-16287)` and on read
it, with the range checked by the ROM's `ARGLT0`, as `hw.pdl`'s is.

**`con`**: EDEN.SYSTEM's table lists the ROM's functions, but its
`con.get` (`CGETT`) takes a timeout. Without one it is the ROM's;
with one it is `hw.sleep`'s loop, which, before each hundredth, looks
at the keyboard and, with a key waiting, reads it with the ROM's
`con.get`. `con.clreol` is the Monitor's `CLREOL` ($FC9C), and `con.clreop` its
`CLREOP` ($FC42), which the //e's ROM sends to its 80-column firmware,
as `con.home`'s `HOME` is.

**`math`** (`math.s`): EDEN.SYSTEM's table lists the ROM's four
functions and its own `abs`, `sin`, `cos`, `tan`, `atn`, `log`, `exp`,
`pow`, `mod` and `pi`, which work on `fp.s`'s FAC and ARG. Each reduces
its argument and evaluates a polynomial fitted by `tools/mathcoef.py`
(least squares, relative error, on Chebyshev points): `sin(2πu)` for
|u| ≤ 1/4, `atan` up to tan(π/12) (with 1/x and the π/6 identity
before), `ln((1+z)/(1-z))` for the log of a mantissa from 1/√2 to √2,
and `2^f` for f from 0 to 1. The fits are within about 5e-8. `pow` with
a whole `y` multiplies by squaring, so its results are exact when they
can be.

**`gr`** (`gr.s`): hi-res is Wozniak's routines from the Programmer's
Aid #1 manual, with a faster clear and `DRAW` and `XDRAW` sharing their
start; lo-res is the Monitor's `PLOT` and `SCRN`, and but for `gr.oval`
is `lores.s`'s: its lines (`LOLINE`) are the same walk as `GLINE`,
below, with bytes for lo-res's small numbers. (Lo-res was in the ROM for
a while; it came back to EDEN.SYSTEM to make room for the 80-column
editor.) Hi-res
lines are one walk (`GLINE`), in place of Woz's `HLIN`, which moves
only across or only up or down at each step and so plots a dot at each
corner. `GLINE` is Bresenham's for any direction at once, as Alois
Zingl's is: from the deltas and one error term it decides before each
step whether to move across, up or down, or both, then plots the dot
(`GDOT`) in hcolor, inverted (`gr.xplot`) or as a lo-res block; Woz's
`LFTRT` and `UPDWN` do the hi-res moves. The error term and its second
bound start at half the deltas, so a line is centred. The walk doesn't
plot the line's start, the last point, so that `gr.xplot` inverts a
point where two lines meet once. Ellipses (`ELLIPSE`) are Zingl's too:
a quarter is walked from (a, 0) to (0, b), moving across, down or both
at each step from a 32-bit error term, and each point is plotted in the
four quarters (`EDOT4`), once where two of them are the same dot (on an
axis), and not where it is off the screen. The terms (`EV`) are kept in
the collector's mark stack (`MSTK`), which is free while `gr` draws, as
drawing allocates nothing, and set up
by repeated adding (`ESTEPS`), since the radii are bytes. In green,
violet, orange and blue (`GXOR`'s bit 5, set by `GCTXC`), both walk the
140 colour cells, pairs of dots: `GLINEC` halves the line's x's for
`GLINE`, whose moves across are then two dots, and puts the end's x
back; `EDOT4` doubles a cell's x (`ECELL`); and the dot is the
colour's of its pair (`SNAPX`: odd for green and orange). Its zero page is $15–$1F and $C9–$CF. Its `HMASK` is not at $30, so lo-res
`COLOR` survives hi-res drawing. Each hi-res function starts by reading
its graphics context (`GCTX`): the dict's `"mem"`, which must be a
block of exactly page 1 or 2, sets the page the routines draw on
(`HPAGV`, a constant in Woz's), and its `"hcolor"` the colour.
`gr.hplot`, `gr.hto`, `gr.draw` and `gr.xdraw` keep their last point in
the context's `"x"` and `"y"` (`GKEEP`), where `gr.hto` starts and a
shape without a point is drawn (`GLAST`): each context has its own.
Woz's shape routines move the pen by its row address, byte and mask
only, so its x and y at the end are worked out from those (`HWHERE`,
the inverse of `HPOSN`). The keys
are looked up with `GETC`, the names being kept in EDEN.SYSTEM as the
code keeps them, as `TG_NAME` values. `gr.show()` for page 1,
`gr.lores()` (the Monitor's `SETGR`, as GR) and `con.text()` (the Monitor's `SETTXT`) set the text window as Applesoft does and
put the cursor on the bottom row, so the editor works in the four rows
of text. A shape is found in its table in place, a string or a block,
after the arguments that could allocate (and so move a string) are
read.

## The RAM build

The RAM build (`make ram`, into `build/ram`) is the language and
EDEN.SYSTEM for a stock Enhanced //e or //c with 128K, or a IIgs: no
new ROM. The
sources are the same, assembled with `RAMBUILD`; what differs is in
`ram.cfg`, `systemram.cfg`, `src/lang/ramio.s`,
`src/system/ramload.s` and `src/system/auxcalls.s`, and in the
`.ifdef RAMBUILD` pieces elsewhere.

**Where things are.** The language runs from the aux language card,
with the aux zero page and stack (`ALTZP` on) and with aux memory
switched in for both reading and writing (`RAMRD` and `RAMWRT` on), so
its data, heap and value stack are all aux memory. `80STORE` is off, so
`PAGE2` shows page 2 (`gr`'s second page) and the screen is main
memory's. EDEN.SYSTEM runs with main memory in, next to ProDOS and the
screen; the two share zero page and the 6502 stack, which `ALTZP`
keeps aux's either way.

| Range | Aux memory | Main memory |
|---|---|---|
| $0000–$01FF | Zero page and the stack, as in the ROM | ProDOS's, while it runs (`MLIX`) |
| $0200–$03FF | `IN`, page 3 and `PKGRAM`, as in the ROM | `IN` for `GETLN` and ProDOS; page 3's memory blocks ($0300–$033F) |
| $0400–$07FF | Unused | The screen |
| $0800–$1EFF | `CODEBUF`, the parser's tables and the collector's, as in the ROM | `RAMSAVE` ($0800–$09FF: /RAM's driver's aux part, kept); EDEN.SYSTEM's variables (`LOWV`, $1110); `BOUNCE` ($1400–$1FFF) |
| $1F00–$AFFF | The heap, and the value stack down from $B000 | Memory blocks and file buffers ($2000–$89FF), EDEN.SYSTEM's resident code ($8A00–$AFFF) |
| $B000–$BBFF | `MIRROR` | `MIRROR` (the same) |
| $BC00–$BEFF | `ramio.s` | `ramio.s` (the same) |
| $BF00–$BFFF | | ProDOS's global page |
| $D000–$FFFF | The language (bank 1) | ProDOS |

`ram.cfg` links `LANG` into the card's $D000–$DFFF as in the ROM, and
everything else, the parts the ROM build puts in the $Cxxx ROM and the
Monitor's free blocks too, into $E000–$FFF9; `RAMMAIN`, `ramio.s`, is
linked at $BC00–$BEFF. So the heap and stack have $1F00–$AFFF, 36.25K,
and blocks and file buffers never meet them.

**Loading.** EDEN.SYSTEM carries the language (`part.lc1`, `part.lce`
and `part.main`, `ramio.s`) as well as its own code. Its loader
(`ramload.s`) refuses a machine without 128K (ProDOS's `MACHID`) or an
unenhanced //e (the 6502); keeps a copy of aux memory's $0200–$03FF, where /RAM's
driver has the part of it that runs in aux memory, at $0800 in main
memory (`RAMSAVE`, through the firmware's `AUXMOVE`); disconnects /RAM,
whose memory the language takes, as the ProDOS Technical Reference
Manual says to, keeping its driver's address and its place in the
device list; copies
`ramio.s` to $BC00 and `MIRROR` to $B000, in both memories; copies the
language into the aux card (reading the ROM while writing the card's
RAM); points Reset (`SOFTEV`, in main memory's page 3) at `RESETV`; and
starts the language at `COLDOS` with aux memory in (`AUXGO`).
`os.quit` puts it all back before it quits (`RAMQUIT`): main memory's
zero page, stack and language card, Reset, and /RAM, its driver's aux
part copied back and the disk formatted afresh through the driver.

**The firmware.** With the card's RAM in, $D000–$FFFF is the language,
not the Monitor. Each firmware routine the language calls (`zp.s`,
`FWENTRY`) is a 13-byte trampoline at $BC00 + 13 × its number:
`JSR FWMAIN`, which switches to main memory (for the screen) and
leaves under the return address which memory was in and `FWBACK`'s
address; `STA ROMIN`; the routine; `STA LCBANK1`; `RTS`, to `FWBACK`,
which switches back. (`MOVE`'s skips `FWMAIN`: it moves the language's
own memory.) `FW_name` is always the routine's own address. ProDOS
calls go through `MLIX`, which switches `ALTZP` off and makes the call
on main memory's zero page and stack (`MAINSP`, kept between calls).

**Output.** `CSW` may be called with the language in or with the ROM in
(the Monitor's `CROUT`, `PRBYTE` and `PRBL2`, and `GETLN`'s echo), and
with either memory in. So it always points at a routine in `ramio.s`,
in both memories, that works either way, and `CSWWRAP` turns what
`SETCSW` is given into one of them: `SCREEN` (the Monitor's `COUT1`,
with the ROM and main memory in), `LCWRAP` (a routine in the language
card: `to.str`'s capture), `SLOTW` (a card's firmware, with main memory
in, as the card may use the screen's holes) and `MAINW` (one of
EDEN.SYSTEM's, such as `os.save`'s `SAVOUT`, with main memory in).
`MEASURE` (`listing.s`) uses `MCOUNT`. The targets they jump through
are kept in both memories (`SETTGT`).

**EDEN.SYSTEM and the language.** EDEN.SYSTEM is linked with
`systemram.cfg`. What the language reads or runs of it is in `MIRROR`,
$B000–$BBFF, in both memories: the package tables, the floats `math`'s
routines name (`MIRFLT`, first, so they start a page), the string
methods (`s.indexOf`, `METHX` and `METHTAB2`'s, which use the language's
routines by their `L_` names, as its own code does), the hooks, and the
thunks below. `romsyms.py --prefix L_` gives the
language's routines `L_` names, and each that EDEN.SYSTEM calls has a
thunk with its plain name (`auxcalls.s`): `TOAUX`, the routine, `TOMAIN`.
The language's `MCALL` calls a handler from $0400 up to `MIRLO` ($B000:
EDEN.SYSTEM's) with main memory in, and switches back after; one in
`MIRROR` runs as the language's own do. `b.copy` reads a string source
through `CPRD`, in `MIRROR`. EDEN.SYSTEM reads the heap
and the value stack through helpers in `MIRROR` (`AUXLDA`: `RDMP`,
`RDSA`, `RDVSP` and the like, which switch `RAMRD` on for one `LDA`) and
writes them with `RAMWRT` on around each `STA` (`AUXSTA`). Strings made
from main memory go to aux memory's `IN` first (`INSTR`), and the heap's
bytes go to and from ProDOS through `BOUNCE`, 3K of main memory, 3K at
a time. A string's shape table stays where it is: `draw` and `xdraw`
copy the one shape to be drawn to `BOUNCE` (`SHCOPY`), as a table of one
shape, so a table of any length works, and only a shape of 3K or more
doesn't. `os.save`'s row count is main memory's,
copied to the language's `CAPCOL` as it goes, as the printer breaks
rows by it.

**Memory blocks and files.** Blocks are in main memory, from $2000 up
to `RUN`, or in page 3, so the heap never steps over them and its hooks
are the ROM's own (`HOLEHK` and `PLACEHK`); `STEPBLK`, `SHIFT` and their
kind aren't assembled. After each collection `MEMHOOK` walks the heap
for the live blocks and file handles, marks the blocks' pages in
`USED`, and closes the files of handles no longer kept. A handle is
only its 8 bytes in the heap; ProDOS's 1K buffer is 4 free pages of
main memory (`BUFFIND`, marked $40 in `USED`) until the file is closed
(`HFREE`). `os.open` collects and tries again once if no 4 pages are
free.

**Aux blocks.** `gr.dpage` (`gr.s`) makes a block of aux memory, a
double hi-res page's aux half, which is the heap's memory (`auxblk.s`).
Its object is a block object with bit 15 of its length set: `MEMR0`
takes it for no block (so nothing reads or writes it as main memory),
`PRMEM` prints it with "aux", and `MARKMP` marks its pages in `AUSED`
rather than `USED`. The heap goes round the pages in `AUSED` as the ROM
build's goes round its blocks, with copies of its routines made simpler
(no file buffer is in this heap), reading and writing the heap through
`RDMP`, `RDHP`, `RDGV` and `AUXSTA`: `MKABLK` (`MKBLOCK`'s), `AINWAY`
and `ASHIFT` (`INWAY` and `SHIFT`, with `RUNS` and `GAPS` in `BOUNCE`),
`ASHMOVE` (`SHMOVE`; the runs are copied by `ACOPYDN`, in `MIRROR`, with
aux memory in), `ASTEP` (`STEPBLK`) and `APLACE` (`PLACE`). `ASETLIM`
sets `HEAPLIM` and `VSFLR` from `AUSED`, and points the two hooks in
aux memory's `PKGRAM`, `HOLEHK` and `PLACEHK`, at `ASTEPH` and
`APLACEH`, thunks in `MIRROR` to `ASTEP` and `APLACE`, while there is an
aux block, and puts the ROM's `SEC`, `RTS` and `RTS` back when there is
none, so a program without one pays nothing. The collector's calls to
`ASHMOVE`'s routines go through thunks too (`ASHVALH`, `ASHOBJH`).
`MEMHOOK` marks `AUSED` afresh after each collection, as `USED`, and
sets `GPASS` back for `APLACE`.

**Double hi-res.** `GCTXP` (`gr.s`) checks a context's `"aux"` too
(`GDBL`, `dhgr.s`): an aux block of the page's aux half sets `DFLAG`'s
bit 7, and then the hi-res routines go to `dhgr.s`'s from their
start: `HPOSN` to `DPOSN` once it has the row (`HNDX` is the byte
column, 0–79, `HMASK` the bit and `DPHASE` x mod 4), `GDOT` to `DDOT`,
`LRUD2` (shapes) to `DLRUD`, `gr.clear` to `DCLEAR` and `gr.show` to
`DSHOW`. `LFTRT` is a `JMP` that `GDBL` points at the hi-res one or at
`DLFTRT`. Byte column c of a row is aux memory's for even c, main
memory's for odd, at the row's address + c / 2: `DWR` writes aux memory
with `RAMWRT` on (`STA` only, with nothing of EDEN.SYSTEM's touched
meanwhile), and `DRD` reads it through `DAUXRD`, in `MIRROR`. Colour
cells (`GCTXC`, `SNAPX`, `GLINEC`, `GELL2` and `ECELL`, as for hi-res)
are 4 dots, and `DDOT` plots a whole cell; `DLFTRT` moves two dots for
each of `GLINE`'s moves across in cell mode, which come in pairs.

Showing it needs 80-column video (`SET80VID`), and with that on the
firmware's text routines take the screen as 80 columns and switch
`80STORE` on to reach its aux half, which would turn the language's
switching of memory upside down. So the language's `COUT` (`pkgs.s`)
turns 80-column video off while it prints (unless `80STORE` is on:
that is `con.text(80)`'s 80-column text, which the firmware prints as
its own), and `FWMAIN` (`ramio.s`)
goes to main memory through `FWIN`, a `JMP` at `MIRLO` (`math.s`) to
`DFWIN`, which does the same for the firmware's routines, `FWBACK`
puts it back through `FWOUT` (`DFWOUT`) (both only with `80STORE`
off), and while it is off the
keyboard's `KSW` is `DKEYIN`, which waits for a key with it on and so
with the picture shown. `con.text`, `gr.lores` and `gr.show` of a hi-res
page turn 80-column video and `DHIRES` off, and Reset 80-column video
(`RESETV`; the firmware's Reset turns `DHIRES` off). For room, `CSWWRAP`
moved from `ramio.s` to the language card (`pkgs.s`), and the resident
part starts at $8A00.

**The rest.** The editor reads and writes its rows through `SLDA` and
`SSTA` (`edit.s`), which switch main memory in for one access to the
screen, $0400–$07FF, and leave aux memory in for an entry's rows kept
off the screen, in the heap's free memory. In 80 columns `80STORE`
chooses the screen's memory there as `PAGE2` says, whatever `RAMRD`
and `RAMWRT` say, so they only set `PAGE2` (and the language has
nothing else in aux memory's $0400–$07FF).
`hw.peek` and `hw.call` (`ROMPEEK`, `ROMCALL`) run with the ROM and main
memory in, as under Applesoft, and `hw.poke` writes main memory.
`con.input` copies its line from main memory's `IN`, where `GETLN` put
it. Reset comes to `RESETV`, in both memories, which switches the card
and aux memory back in and goes to `WARM`.

## The build

`make` assembles `src/lang/lang.s` (ca65, `--ignore-case`), links it with
`lang.cfg` into one file for each block (`build/part.XXXX`), lays them
over the stock ROM (`tools/overlay.py`), fixes the checksums
(`tools/romsum.py`) and splits the result into the two 8K chip images
MAME wants (`build/mame/apple2ee/`). `make disk` builds EDEN.SYSTEM
(`system.cfg`) and the disk. `make ram` builds the RAM build into
`build/ram` ("The RAM build"). `scripts/fetch-support-roms.sh` downloads
the stock ROM and the ProDOS disk into `roms/`, which is not committed.

## Testing

`make test` (`scripts/testlang.sh`) runs MAME headless with a Lua script
(`scripts/screen.lua`) that types entries at the prompt and checks what
appears on the screen, in plain Eden and booted from the disk. `make
testram` runs the same tests on the RAM build's disk, on the stock
Enhanced //e: it skips the tests of the ROM without a disk, and those of
memory blocks making room in the heap, which they never share in the
RAM build. `make testramc` runs them on a //c (MAME's `apple2c`, with
its ROMs in `roms/apple2c`), and `make testramgs` on a IIgs (`apple2gs`,
ROM 3, in `roms/apple2gs`). On those the test of a slot is skipped (it
uses the //e's), and paddle 0 and the ROM's ID bytes may read
differently. On the IIgs the keys are typed more slowly, as its ADB
keyboard loses a key pressed again within about 0.2 seconds, and MAME
draws the screen to a dummy video driver, as it crashes there going
from graphics back to text with `-video none`.

## Speed

Times on `main` as built, in seconds of emulated time from the Return to
the result, measured in MAME:

| | Seconds |
|---|---|
| `for (let i = 0; i < 1000; i += 1) {}` | 5.5 |
| The same loop on a global (`for (; i < 1000; i += 1) {}`) | 5.7 |
| Summing 0 to 999 in a function (`n += i` in that loop) | 9.4 |
| 1000 float additions (`x += 1.5`) | 12.7 |
| `fib(15)`: 1,973 calls | 19.3 |
| `qsort` of 100 numbers (`disk/qsort.eden`) | 17.6 |

Applesoft runs the empty loop in under a second (`docs/history.md`). The
biggest costs are calls (copying the stack and making the environment),
reading tokens, and finding variables: each use of a name reads its
characters and looks them up. Integer arithmetic and comparison don't
allocate.

> **Faster locals, not merged yet.** Recent work makes a function's
> locals cheaper to reach. It was measured on `qsort`, and it helps simple
> counting too, because a `for`'s `let` is a local, even at the top level.
> It is kept off `main` while it is decided how much ROM speed is worth:
>
> | | Counting | Summing | `qsort` | `fib(15)` | Bytes |
> |---|---|---|---|---|---|
> | `main` | 5.47 | 9.39 | 17.59 | 19.25 | |
> | Reading a local straight from its slot (`FASTVAR`, e-n-f/eden#2) | −2% | −3% | −9% | −4% | 59 |
> | And assigning to it by slot (`TG_SLOT`, the rest of e-n-f/eden#2) | −5% | −6% | −10% | −4% | 40 more |
> | Marking each local, as a read or an assignment, when the line is entered (branch `classify-locals`, in place of #2) | −16% | −19% | −15% | −5% | about 200 |
>
> * **Why counting gains less than `qsort` with #2.** Most of `qsort`'s
>   uses of locals are reads. A counting loop also assigns, with
>   `i += 1`, and #2's assignments still go through `STORE`, `POPREF`,
>   `SETVAR` and `SETP2`; only finding the slot got cheaper.
> * **Why `classify-locals` gains most on counting.** It stores straight
>   into the slot.
> * **Space.** `classify-locals` doesn't fit yet: it needs about 58 bytes
>   more than are free in $D000–$F7FF, so it links only with a temporary
>   commit that writes over the Monitor's lo-res routines.
> * **Where nothing changes.** A loop on a global is about 2% slower,
>   paying for the test that sends locals the fast way. `fib` gains
>   little, because its time goes into calls.
> * **How these were measured.** The times use a `qsort` with a fixed
>   middle pivot (`a[math.floor((lo + hi) / 2)]`). `math.rnd` is seeded
>   from time spent waiting for keys, which differs between builds. The
>   instruction counts in #2 (60 values, random pivots) agree: −8.9%,
>   −9.4%, and −14.4% for `classify-locals`.

### Where the time goes

`scripts/profile.sh SECONDS 'TYPED'` types an entry, traces every
instruction the CPU runs for that many seconds, and prints the routines
that took the most cycles (`tools/profile.py`). For example:

```
scripts/profile.sh 2 'for (let i = 0; i < 1000; i += 1) {LBRACE}{RBRACE}\n'
```

Sixteen programs were profiled this way:
- a counting loop, and one on a global;
- a loop in a function;
- `fib(15)` and `qsort`;
- float additions, and dividing integers (`(i * 7) / 3`, and
  `math.floor(i / 2)`, as `qsort` might find a middle);
- list indexing, dict fields, `push` and `pop`, and slicing strings;
- making garbage, with nothing live and with 300 lists live;
- printing integers, with `to.str(i)` and with `con.print(i)` (where
  half the time is the 80-column firmware putting characters on the
  screen).

The routines that took the most:

| Routine | Share | Where |
|---|---|---|
| `RDTOK` (reading a token from the code) | 7–15% | every program |
| `POSTFIX` (a name, a call, an index, an assignment) | 5–12% | every program |
| `CALL` | 22% | `fib` |
| `RTLOG1` (shifting a float right), `TOINT`, `LOADF`, `MOVMF` | 13%, 6%, 3%, 2% (`RTLOG1` 5% once `TOINT` moved whole bytes) | float additions |
| `LOCAL`, `EXPR` | 2–6% | every program |
| `DOMCALL` | 5% | method calls |
| `VIEW`, `GETCH`, `STRCMP` (comparing a name with a dict's keys) | 4%, 3%, 2% | dict fields |
| `VIEW`, `GETCH`, `GETP2`, `LFIND` | 9%, 7%, 6%, 5% | XTYPER's Ctrl-E, which finds fields by name for each dot it probes |
| `ALLOCH`, `APPEND`, `ROOM` (now part of `APPEND`) | 2–4% | making garbage |
| `DIGITS` (the digits of the number in M1) | 14% | `to.str(i)` |
| `NORME` (normalizing), `DIV3` and `DIV1` (dividing), `WFMUL`, `WSWAP` | 12%, 6%, 5%, 3%, 3% | `(i * 7) / 3` |
| `PUSH`, `PEEKY`, `MOVR`, `IFRUN`, `GETP2` | 1–4% | every program |
| The collector (`FIELDS`, `GSIZE`, `UNTHR`, `GC`, `FINDOBJ`, `ADDGS`), and the Monitor's `MOVE` it slides objects with | about 12% together | with 300 lists live; 3% with nothing live |

Every routine that took 1.5% or more of any of these programs has a
`HOT:` comment above it in the source, saying how much and where: 50 of
them. Check with `scripts/profile.sh` before making one slower, even by
a cycle or two, and say what it costs in the pull request. Some hot
paths already have code copied in for speed rather than shared:
`RDTOK` reads its bytes and moves `CODEP` on by itself, and `GOTO` has
its own copy of `ADDBASE`, `LOCAL` of `SLOTOF`, `NAMEABS` of `ONEBASE`
and `INTCHK` of `ISINT`.

Finding a key in a dict (`LFIND`, `dicts.s`) has a path of its own for
a string or name key, the usual case: it views the key once, steps a
pointer through the entries rather than finding each from its index,
and compares the characters only of keys of the same length. Most keys
differ in length from the one looked for, so most cost a view and two
compares. With it, `d.dd += 1` with four keys takes 13% less time, a
method found through a class 5% less, and XTYPER's Ctrl-E 17% less
(3.55 to 2.96 seconds; the original, in Applesoft, takes 2.0). It costs
86 bytes; `==` on two strings compares their lengths first too (14
bytes).

## Known problems

* `math.pow` with a large negative whole `y` works out `x` to the `|y|`
  first, then divides 1 by it, so `math.pow(2, -200)` is an overflow
  error rather than 0, and `math.pow(0.5, -200)` a div by zero error
  rather than an overflow.
* The editor keeps the rows of an entry that are off the screen, and
  the row a wrap adds, in the free memory at `HEAPNX` (`EROOM`), and
  nothing collects garbage before an entry is edited. So when garbage
  fills the heap nearly to the value stack, or to a block above
  `HEAPNX` (a RAM build's double hi-res page, say), typing in a full
  row beeps rather than wrapping it, until something collects. The
  beeps also take time in which keys typed are lost.

Fixed after they were found while commenting the code (`make test` has
a test for each): `&&` and `||` skipping a right side that starts with
a dict literal (the test of the right side took the carry `NEXT` left); the collector's
rescan after its mark stack overflows, which walked nothing after the
first collection (`WALK`); −1.0 not taken as whole (`TOINT`); exponents
of 128 or more wrapping round, and a third exponent digit dropped
(`FIN`), and `0e64` and more an overflow (`SCALE`); `os.write` (now `os.writefile`) of a 1-
or 2-character string writing the path's bytes; and `math.pow(x,
-65536)` giving 1.

## Not built

Planned, but not built for want of room or time (`docs/history.md` has
the plans):

* **Aux memory** as more heap in the ROM (see "Memory"; the RAM build
  has it).
* **Moving objects out of a block's way:** the collector only slides
  objects down within their region, so a block over the hi-res
  region's live objects is refused rather than made room for.
* **Dict indexes:** dicts are searched in order.
* **Slots as `os` handles**, to write to a printer or read from a modem.
* **Continuing after Ctrl-C**, as Applesoft's `CONT` does.
