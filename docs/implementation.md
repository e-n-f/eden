# Implementation plan for the replacement language

Working notes on how to start building the language described in
`docs/values.md`, `docs/programs.md` and `docs/syntax.md`.

## Status

Steps 1 to 6 are done, and the first parts of steps 7 and 8 (`make`,
`make test`).

These notes began in the apple2-altrom project, which built the whole
//e ROM from Apple's source; Eden came out of it with its history. This
tree builds only Eden and lays it over the stock ROM image (see "The
build"), so where the notes below talk of segments of the Monitor or
the firmware being split, or of addresses such as $C4C7 and $CE3E, that
was the layout there; the addresses now are in `lang.cfg` and
`src/lang/patches.s`.

* **Step 1:** the prompt checks an expression as it tokenizes it into
  the code form, lists it back, evaluates it and prints the result. Integers, floats, strings,
  `true`/`false`/`null`, and all the operators in `docs/syntax.md` except
  assignment work, with the error messages for syntax, type, overflow,
  division by zero, nesting that is too deep and strings that are too
  long.
* **Step 2:** list literals (`[1, 2, 3]`, with an optional trailing
  comma), indexing of lists and strings (`a[i]`; negative indexes count
  from the end), method calls, and long strings (256 characters or more).
  The methods so far:

  | Method | Lists | Strings |
  |--------|-------|---------|
  | `length()` | ✓ | ✓ |
  | `push(x)`: adds `x` at the end, returns the new length | ✓ | |
  | `pop()`: removes and returns the last value (`null` if empty) | ✓ | |
  | `slice(start, end)`: both optional, as in JavaScript | ✓ | ✓ |
  | `indexOf(x)`: the first index where `x` is, or -1 | ✓ | ✓ |

  Lists compare by identity, so `[1] == [1]` is `false`. New errors:
  `bad index`, `unknown method` and `argument count`.

* **Step 3:** variables in the global environment (`let x = 1;`,
  `x = 2;`), dict literals (`{name: "x", "two words": 2, 7: true}`, with
  an optional trailing comma; a bare name as a key was later removed, so
  a key is an expression like any other, which `for` in a dict
  literal needs), fields (`d.name`, the same as
  `d["name"]`), assignment to variables, fields and list elements, and
  the compound assignments `+=`, `-=`, `*=`, `/=`, `%=`, `<<=`, `>>=`,
  `&=`, `|=` and `^=` (`<<`, `>>` and their assignments went later, to
  pay for block scope). Later, `x++` and `x--`: the lexer reads `++`
  as `+=` and writes a `1` over the second `+` in the row it is lexing,
  so they cost 20 bytes and list as `x += 1`. A line can hold several statements separated by
  `;`; the prompt prints the value of the last one if it is an
  expression. New errors: `undefined name` (reading or assigning a
  variable that was never declared) and `duplicate name` (a second
  `let`).

  Choices made along the way:

  * Reading a field a dict doesn't have gives `null`, so `d.x ?? 0`
    works.  (`??` has since been taken out.)
  * Dicts print with their keys as values: `{"a": 1, 7: true}`, which
    reads back as the same dict.
  * A `{` at the start of a statement is a block (step 4), not a dict,
    so `{"a": 1}` alone is a syntax error; `({"a": 1})` or
    `let d = {"a": 1}` work.
  * Assigning outside a list (`a[5] = 1` on a shorter list) is a
    `bad index` error; lists grow only with `push`.
  * Dicts compare by identity, like lists.

* **Step 4:** statements and blocks: `{ … }`, `if (c) { … }` with
  `else { … }` or `else if`, `for (init; cond; step) { … }` (each part
  optional), `for (x in c) { … }` and `for (let x in c) { … }` over the
  values of a list, the characters of a string or the keys of a dict,
  and `break` and `continue`. The bodies of `if`, `else` and `for` must
  be blocks. A statement that ends with a block needs no `;` after it,
  though one is allowed.

  Choices made along the way:

  * **Blocks have no length bytes** (unlike the plan in
    `docs/programs.md`). A block that isn't run is read through with the
    "check only" flag set, exactly as the parser checks it, so no
    separate code is needed to find its end. `break` and `continue` set a
    flag and skip the rest of the loop body the same way. A loop jumps
    back by remembering where its condition or body starts in the code.
    Later, a profile of a quicksort found 38% of its time going to this
    reading of code that wasn't run, so now a block skipped while code
    runs (not while it is parsed) is passed by `SKIPQ` (`stmt.s`), which
    reads only tokens, counting the blocks in it to find its end: the
    parser has marked a block's braces `T_BLOCK` and `T_ENDBLK`, apart
    from a dict's. The sort ran 40% faster, for 32 bytes. Then `T_BLOCK`
    got 2 bytes after it, the distance to its `T_ENDBLK`, which `BLOCK`
    writes when the parser reaches the end of the block, so `SKIPQ` goes
    straight there: the tokens of skipped blocks had been a third of
    those read, and the sort runs 11% faster. Room came from taking out
    `??`, and from `DDEL` moving the last entry into a removed key's
    place instead of moving all the entries after it down.
    `RDTOK` then tests for names first and leaves operators and
    punctuation, the commonest tokens, after three comparisons: 5% fewer
    instructions again, and 2 bytes smaller.
  * A `for` loop's step comes before the body in the code, so each pass
    checks the step without running it, runs the body, then goes back to
    run the step and the condition.
  * `let` at the prompt is an error if the name already existed before
    the line started, but a `let` that the same line runs again, in a
    loop, just sets the variable again.
  * The variable of `for (x in c)` is an ordinary variable, and keeps
    the last value after the loop.
  * Lines longer than 128 characters were all syntax errors, because of
    a signed loop in the prompt; that is fixed.

  It is slow: `for (let i = 0; i < 1000; i += 1) {}` takes about 7
  seconds, and adding `s += i` to the body about 14 (`s` passes 65535 at
  `i` = 362 and is a float after that), against under 1 and about 3.5
  for the same loops in Applesoft. `for (x in l) {}` over a list is
  about 2.5 ms a pass, against about 7 for the empty counting loop.
  Integer arithmetic and comparison don't go through floating point, and
  allocate nothing. Sampling the 6502's program counter shows that
  finding variables is the biggest cost: each use of a name searches the
  environment, comparing the name in the code with each key through the
  general string routines (`VIEW`, `GETCH`, `STRCMP`). That is about a
  third of the time in an empty loop and half in one whose body is
  `s += i; s -= i`. Reading tokens is about a fifth. Applesoft's `NEXT`
  keeps a pointer to the loop variable and doesn't look it up at all.
  Speeding this up is left until the rest of the steps are done.

* **Step 5:** functions and closures: `(a, b) => expression` and
  `(a, b) => { statements }`, calls `f(x)`, `return` and `return value`,
  and `d.f(x)`, which calls the function in field `f` of dict `d`
  (without telling it about `d`). A function prints as its code:
  `(x) => x * x`. A block body without `return` gives `null`. Calling
  something that isn't a function is a `type error`, and the wrong number
  of arguments an `argument count` error.

  Choices made along the way:

  * **Local variables are slots, not dict entries.** When a line is
    parsed, each name used as a variable inside a function is looked up
    among the parameters and `let`s of that function and the functions
    around it, and the code notes its slot and how many functions out it
    is (two bytes after the name's characters; $FF for a global). A call
    makes an environment: a block of values holding the parent
    environment (the closure's) and one slot per local, parameters first.
    So finding a local takes no search, and closures work as in
    JavaScript: `mk = () => { let n = 0; return () => { n += 1; return n } }`
    gives a counter. Globals are found by name in the global dict, so a
    function can use a global declared after it.
  * **Blocks scope their names while parsing only** (added later, paid
    for by `<<` and `>>`). A block, or a `for` with its header, notes
    where its names start in the parser's table (`BBASE`), and at its end
    points them at an empty name, so they can't be found but keep their
    slots: a closure made in the block may still use one, and a later
    `let` gets a new slot rather than sharing it. A duplicate is looked
    for from `BBASE`, so an inner `let` may hide an outer one. Nothing
    changes when the code runs, and a loop's passes share one variable.
  * **An entry at the prompt is a function's body, for its blocks**
    (paid for by hex literals). At the top level of an entry (`FDEPTH`
    0), a `let` inside a block or a `for`'s header (`SDEPTH` nonzero) is
    a local, its names starting at `FBASE` (0) and its uses "`FDEPTH`
    functions out". After parsing, `PENV` makes an environment with a
    slot for each (`NNAMES`), as a call does, and makes it `FENV`, so a
    function made in the entry has it as its parent. A `let` at the top
    level, outside blocks, is still a global, found by name.
  * **Globals are found by name only once.** The first time a use of a
    name finds it in the global dict, the entry's number is written into
    the same two bytes (the high byte with $80 added, so it can't be
    mistaken for a local), and from then on that use goes straight to the
    entry. This happens when the code first runs, not when the function
    is made, so it also covers a function that calls itself through the
    global it is being assigned to, and globals declared after the
    function. Entries are never removed from the global dict, and so
    never renumbered; if that changes (the collector squeezing out
    entries, say), the remembered numbers must be forgotten too. Only
    uses in a function's code are remembered for long: a line without a
    function runs from the line buffer, which the next line replaces.
    This made an empty-bodied loop on globals about twice as fast and
    `fib(15)` about a third faster.
  * A name refers to a local only after its `let` (in the text): before
    that it is the global or outer variable of that name.
  * `let` twice for the same name in one function is a `duplicate name`
    error when the line is parsed, as planned.
  * **A function's code stays in its line.** A line that makes a
    function is copied to the heap before it runs, and a closure records
    that block, the offset of the function in it, and its environment.
    The function's `(` becomes a `FUNC` token followed by the number of
    locals, the number of parameters and the function's length, so making
    a closure jumps over the body. There is no separate table of names
    and constants yet.
  * **Calls copy the 6502 stack** in use to the value stack and run the
    function with the 6502 stack empty, as planned below ("The evaluator
    and the 6502 stack"). `return` resets the stack pointer to go back to
    the call. Recursion is limited by memory: `r(300)` with
    `r = (n) => n == 0 ? 0 : 1 + r(n - 1)` works, and `r(2000)` runs out
    of memory cleanly.
  * Each call allocates its environment, and nothing frees it until the
    collector (step 6).
  * Fixed: a name in the side of `?:`, `&&`, `||` or `??` that isn't
    used replaced the result (`true ? 1 : x` gave `"x"`), since step 3.

  A call costs about 10 ms: `fib(15)`, 1,973 calls, took 20–30 seconds,
  and takes 15–20 with globals remembered (above). A 1,000-pass loop
  `for (let i = 0; i < 1000; i += 1) { s += i }` takes about 7 seconds.
  The biggest single cost is now the call itself (copying the stack and
  making the environment), then reading tokens, much of it in the side
  of `?:` that isn't used.

* **Step 6:** the garbage collector (`src/lang/gc.s`), as planned in
  "Garbage collection" in `docs/values.md`: when an allocation doesn't
  fit, it marks everything reachable and slides it to the start of the
  heap, finding the pointers to each object by Jonkers' threading, with
  no extra space in objects. "Out of memory" now means that what is
  reachable doesn't fit. A cold start (Ctrl-B from the Monitor, or
  turning the machine off) still empties the heap; Reset and Ctrl-C keep
  the variables.

  Choices made along the way:

  * **The collector is in the internal $Cxxx ROM**, in the space freed
    by removing the self-test ($C4C8–$C7FF), with the internal ROM
    switched in while it runs; about 250 bytes of it that didn't fit are
    in the main ROM. Its scratch memory is $1180–$1FFF, and $00–$01
    in zero page (which the Monitor uses only while it boots).
  * **Code blocks stay put while a line runs.** Raw addresses point into
    the code being run from zero page, the 6502 stack (loops keep where
    their condition and step start) and names in values, so a
    collection then keeps every code block where it is, filling the
    space before one that nothing else can fill with a dead object.
    After a line that collected, the prompt collects again before the
    next line, when nothing points into code but closures, and then code
    blocks move like everything else.
  * **Raw pointers into objects.** `OBJ`, `SA` and `SB` can point into an
    object across an allocation (a list being grown, the strings being
    joined). The collector finds the object each one is in, keeps it
    alive, and moves the pointer with it. They are cleared at the start
    of each statement, since a stale one could keep a large structure
    alive. Other raw pointers (such as `PTR2`) must not point into
    anything that can move when something allocates.
  * **New objects are zeroed**, so that a block of values that isn't
    full yet (a list's spare room, an environment being filled in) holds
    integers, which the collector can scan.
  * A closure's offset is now an integer value, so that a closure is
    three values like the other objects that hold values.
  * The mark bit is the low bit of the object's type, and a thread is
    the pointing value's tag without its top bit, then the value's
    address, so a header (top bit set) and a thread can't be confused.
  * The mark stack has 1,792 entries ($1200–$1FFF), more than enough for
    the widest list that fits in the heap, so it rarely overflows. When
    it does, the heap is walked again for marked objects whose values
    aren't all marked. (At first it had 256 entries, and a list of 300
    lists overflowed it in every collection; the bigger stack made a
    loop that makes garbage around such a list spend 19% of its time
    collecting instead of 24%.)
  * Allocation keeps 256 bytes free for the value stack, and a call
    collects first if under 512 are left, since it moves the 6502 stack
    in use (up to about 200 bytes) to the value stack. Without that, a
    recursive function whose calls made garbage, such as a quicksort of
    100 numbers, filled the heap to within 256 bytes of the value stack
    and then ran out of memory a few calls deep with most of the heap
    garbage. A program whose live data leaves between 256 and 512 bytes
    collects on every call.

  A collection of the full heap (24K) takes about 2 seconds. A loop
  that does nothing but make garbage spends about a fifth of its time
  collecting. A way to make it faster: finding the raw pointers' objects
  in one walk of the heap instead of one walk each.

* **Step 7, first part:** the hi-res pages ($2000–$5FFF) are a second
  heap region, used when $6000 up to the value stack is full, so the
  heap is 40K instead of 24K. The rest of step 7 is put off:

  * **Aux memory** needs the bank switched (RAMRD, RAMWRT) around each
    of the about 130 places in the interpreter and collector that read
    or write heap objects, roughly 800 bytes, and there are about 300
    left. It waits until something moves out of ROM.
  * **Reserving a hi-res page** comes with graphics (step 8), which is
    what would need it. (As built, EDEN.SYSTEM reserves nothing when
    `gr.hgr()` runs: it starts the hi-res region at page 2, `H2LO` =
    $40, so page 1 is out of the heap from the start and nothing ever
    has to move off it.)

  Choices made along the way:

  * **Objects stay in their region.** Each region is compacted on its
    own, which keeps the collector small; objects don't move from the
    hi-res region to the main one. Allocation after a collection uses
    the main region first, so the hi-res region holds only what was
    allocated while the main one was full and is still alive. Reserving
    a page while running would have to move what is left there, as
    planned ("Reserved areas" in `docs/values.md`); EDEN.SYSTEM avoids
    that by leaving page 1 out of the heap altogether (`H2LO`).
  * `HEAPNX2`, the hi-res region's next free byte, is at $85–$86. (It
    was at $4A–$4B, but ProDOS uses $3A–$4F as scratch, and a disk call
    moved the region onto EDEN.SYSTEM's file buffer. Only scratch may be
    kept there.)
  * A list's block, like any object, has to fit in one region, so a
    list still can't hold more than about 8,000 values (24K).

  Step 7 so far took about 120 bytes.

* **Step 8, first part:** the packages `con` (`print`, `write`,
  `input`), `hw` (`peek`, `poke`, `call`) and `to` (`str`, `num`, `int`,
  `chr`, `code`), described in `docs/reference.md`. They took about 500
  bytes. (`to.int` was taken out later, freeing 30 bytes: `math.floor`
  and `math.ceil` do its work.) Choices made along the way:

  * **A package is a keyword whose value is a constant** (`TG_CONST`,
    $0D–$0F). So `let con = 1` is a syntax error, as the design wants,
    and no dict is built for a package.
  * **Package functions are found the way methods are:** `con.print(x)`
    is a method call on the constant `con`, looked up in the package's
    own table (`pkgs.s`). A package function isn't a value yet:
    `con.print` without a call is a type error.
  * **`to.str` captures output** by pointing the Monitor's output hook
    (`CSW`) at a routine that stores into the input buffer, then
    printing the value the usual way. So its result is at most 255
    characters (more is a `string too long` error), and `ERROR` puts
    the hook back. A string is printed with its quotes, as the prompt
    prints it, so that `to.val` reads back what `to.str` writes.
  * **`to.str` and `to.val` carry functions.** `to.str` prints a
    function as its code, `(n) => n * 2`, and `to.val` parses that
    back into a new function that works the same, so
    `to.val(to.str(x))` copies lists, dicts, strings, numbers,
    constants and functions alike. What a function's text can't carry
    is what it captured: `to.val` makes it a closure of the global
    environment, so a copy of `mk(2)` from
    `let mk = (n) => (x) => x + n` finds no `n` (an undeclared name
    error when it runs), unless there is a global `n`.
  * **`to.val` parses its string as an entry is parsed**, to code after
    the running line's (at `CODEW`), then runs it there (`PSTART` and
    `PEND`, shared with the prompt loop; `CODERUN` copies the code to
    the heap if it makes a function). `PARSING` is $40 while it does:
    the lexer then takes rows from the string, up to each Return
    (`NEXTL`), `ERROR` puts no `^` under the error, and a syntax error
    doesn't edit the entry. It parses one expression, as if after an
    operator, so a `{` is a dict's. Names in it, outside any function it
    makes, are globals: the string is parsed at the top level, whatever
    function calls `to.val`. (Inside a function it makes, its own
    parameters and `let`s are locals, as usual.) Its caller's place in the code (`CODEP`,
    `CODEBLK`, `CODEW`, `TOK`, `TOKP`) and `NARGS` are saved on the 6502
    stack (`VALTAB`, which `CALL`'s `SAVETAB` continues). The string is
    read through a view (`VSRC`, `VLEN`) the collector doesn't know
    about, which is safe because parsing allocates nothing.
  * **Printing a function reads its code as code is read** (`RDTOK`),
    so `PRFN` goes back to the token being run afterwards (`HERE`,
    `GOTO`). Until this was fixed (with `to.val`), `to.str` of a
    function printed it but then went on running from the function's
    code: a syntax error, or worse. That was a bug in `to.str`, not a
    limit on functions.
  * **Room for `to.val`** came from the internal ROM's $C3D3–$C3F3,
    left free when the 80-column firmware's Pascal protocol went: the
    firmware's segment is split there (`CX_C3F4`; the Applesoft ROM is
    unchanged) and the language's build fills it (`LANGC3`) with the
    `length` and `pop` methods. A handler there runs with the internal
    ROM switched in, so it mustn't read a slot's ROM or print (output
    may go to a card): that rules out `hw.peek` and `con`. `STRARG0`
    raising the type error itself, and `PSTART` and `PEND`, paid for
    the rest.
  * **The prompt doesn't print `null`**, as Python's doesn't print
    `None`, so `con.print(x)` doesn't print `null` after it.

* **Step 8, second part:** the `dict` package (`keys`, `count`, `has`,
  `remove`), about 300 bytes. `dict.remove` gave the value it removed,
  as Python's `pop` does, and closed up the entries block. The key
  `dict` took the token after `to`, so `!` and `~` moved up one.
  Later, to make room for the editor, `count`, `has` and `remove` were
  taken out: assigning null to a key removes it instead (`DSET` closes
  up the entries block), and `has` is the same as `!= null` once a dict
  can't hold null. Globals are set by their own path, so `let x` still
  makes a global whose value is null. Then `keys` went too, for editing
  functions (below), and with it the `dict` keyword: `for (k in d)`
  gives the keys. Its token number and its slot in `PKGTABS` are left
  unused.

* **Step 8, third part:** the `math` package: `abs`, `floor`, `ceil`,
  `rnd` (about 200 bytes) and `sqrt` (about 75). That fills
  $D000–$F7FF. `rnd` is a 16-bit xorshift, seeded from the Monitor's
  count of time spent waiting for a key ($4E). `sqrt` is five steps of
  Newton's method; for it to be exact on perfect squares, division
  now rounds instead of truncating (13 bytes). `log`, `exp` and the
  trigonometric functions don't fit, and can go in the `.system` file.

* **Multi-line input:** if a line ends with a `(`, `[` or `{` still
  open, the entry goes on in a new row of the editor (below), and its
  rows become one line of code. Inside a
  block, it inserts a `;` at the end of a line that ends with a name, a
  literal, `)`, `]`, `}`, `return`, `break` or `continue` (Go's rule,
  so a line that ends with `,` or an operator goes on). It keeps a bit
  for each open bracket to know whether the innermost is a block: a `{`
  is one after `)`, `=>`, `else`, `;`, `{`, `}` or at the start, and is
  otherwise a dict. A comment ends a line when a function is listed.
  This took about 140 bytes, which came from moving `math.abs`,
  `floor`, `ceil` and `rnd` into the internal $Cxxx ROM: `MCALL` switches
  that ROM in for a handler below $D000, and `ERROR` switches it out.
  That leaves almost nothing free anywhere.

* **The editor** (`src/lang/edit.s`, `docs/reference.md`) replaced the
  Monitor's disassembler, the only space left. A version with its own
  text buffer (a gap buffer in the mark stack, redrawn on the screen)
  came to about 930 bytes, and one with every feature asked for (Delete
  and Return joining and splitting rows, Tab re-indenting) about 800;
  the disassembler's space is about 425. So the text is what is on the
  screen, a row for each line, and the editor only moves the cursor,
  shifts characters within a row and moves rows down to open one. To
  run the entry, Return on its last row goes back to the prompt loop,
  which reads the rows into `IN` one at a time as the lexer asks for
  them (`ENEXTL`), with `PARSING` set to $81. The top level of an entry
  counts as an open block (`NESTN` starts at 1), so the end of a row
  ends a statement there as it does in a block. If the lexer comes to
  the end of the last row with brackets still open, it goes back to the
  editor (`EMORE`) with a new row, indented by the brackets it counted:
  the parser decides whether the entry is complete, and the editor
  needs no bracket counting of its own. A syntax error edits the entry
  again, with the cursor where the error was found; the message stays
  below until the entry is run, or, with Ctrl-X, for good (`EEND`).

  At first the editor only took over when a line typed with the
  Monitor's `GETLN` left a bracket open, so the first line was typed
  one way and the rest another. Now every entry starts in the editor
  (`EGETLN`), which saved `GETLN`'s setup and the switch between the
  two, and costs lines of more than 39 characters: `GETLN` took 255.
  Rows that wrap onto the next would take about 50 bytes more. `let x`
  without a value (null) took 2 bytes, and starting `LASTT` as a `;`,
  so that an empty entry isn't an empty statement, 2 more.

  After the second shrinking pass (below), Return splits a row and
  Delete at the start of a row joins it to the one above (`EKRETX`,
  `EJOIN`), about 410 bytes in $D000–$F7FF and 3 in the Monitor. A
  split indents the new row for the brackets open before the cursor,
  which `EDEPTH` counts from the entry's first row, skipping strings
  and comments. A row holds 38 characters, so that the cursor can
  always sit after the last one. Before that, Return on a row other
  than the last opened an empty row at that row's indent.

  Up arrow in an empty new entry copies the entry above it back into
  the editor (`ERECALL`): the nearest row above with `>` in column 0,
  and the `+` rows under it. Output that starts with `>` would fool
  it. Room for it (about 75 bytes) came from routines the editor now
  shares (`ELASTNS`, `EFIRST`, `ECPROW`, and `ECLR` taking a row
  number) and from moving `EDEPTH` and `R0TOR1` into $D000–$DFFF.

  Ctrl-E edits a function again. It sets `EDITF` and runs the entry
  as Return does; after it runs, `LOOP` goes to `EPRE` instead of
  printing the value. `EPRE` puts ` = ` after the entry's last row and
  prints the value there, so `f` becomes `f = (x) => …`, then edits
  the entry, finding its first row again by the `>` (`EPROMPT`, shared
  with `ERECALL`), since the listing may have scrolled the screen. The
  rows are only what the lister prints, so no separate code turns a
  function back into rows: `LISTFROM` breaks rows itself, for the
  prompt and the editor alike (`LBREAK`, which starts a row with `+`
  for the editor). It breaks a row only after a token that can't end
  a statement (`ENDQ`, shared with the lexer's `SEMIQ`, with the
  block's `}` added), so the lexer puts no `;` there when the rows are
  read back; inside `(` and `[` that isn't needed, but it keeps the
  lister simple. At each such place it measures what comes before the
  next one by listing it with `CSW` pointing at a counter (`LCOUNT`),
  then starts a new row if that doesn't fit. Anything too long for a
  row is still wrapped by `COUT`, without a `+`: `EPRE` checks that
  each row starts with `+` and beeps if not. Rows aren't indented,
  which would cost the depth of every bracket. About 190 bytes, with
  room from `dict`'s last function and keyword (about 120 bytes),
  `to.chr` (moved to the internal $C4xx ROM, which `MCALL` switches in
  for it) and Ctrl-X's code (moved out of the Monitor's blocks, to
  make room for Ctrl-E's test there).

  Ctrl-E works only on an entry of one row holding a name, or names
  joined by `.` (`ECTRLE`); anywhere else it beeps, since running a
  half-typed entry by accident (Ctrl-E is also "end of line" in other
  editors) was confusing. Down arrow on the last row moves the cursor
  to the end of its text (`EKEND`, `ECEND`). For room, `FORGET` and
  `LCOUNT` moved into the Monitor's $FCC9 block, and the Monitor's two
  last free blocks, $FED0–$FED6 and $FEF1–$FEF5, became segments of
  their own (`MON_FED7`, `MON_FEF6`; the Applesoft ROM is unchanged):
  `ECEND` is in the first.

  An undeclared name error (once "undefined name"; the error's Return
  is now in its " error" message, which paid for the longer word)
  prints the name first (`LOOKUP`), with
  `PRRAW`, since a name is laid out like a short string. For its 6
  bytes, `ECTRLE` moved next to `EBEEPX`, to branch to it, and
  `ECTRLX`, `HCALL`, `GOTO` and `ESTR` moved into $D000–$DFFF, with
  the lister's check for a comment at the start of a row (it now
  always puts a space before `//`).

  Left out to fit: Tab, and lines longer than a row. Room came from:

  * **The disassembler** ($F882–$F8B6, $F8D0–$F93F and its tables at
    $F962–$FA3F). `TSTROM` stays at $F8B7, since the 80-column firmware
    calls it while it starts. The Monitor's `BRK` still prints the
    address, with a three-instruction `INSDS1` in the language.
  * **The `L` command** ($FE5E–$FE74) and `PCADJ` ($F953–$F961), which
    nothing else uses. `L` now does nothing.
  * The Monitor is assembled a second time for the language's build,
    with `NODISASM` defined, and split into more segments around these
    (`MON_F8B7`, `MON_F940`, `MON_FA40`, `MON_FE75`); the Applesoft ROM
    comes out byte for byte the same.

* **ProDOS comes from disk.** ProDOS support is a `.system` file,
  EDEN.SYSTEM (`src/system/system.s`), not part of the ROM. At most,
  the ROM may grow stdin/stdout pseudo-files for `con`, so that
  programs can be written the same way for the console and for files.

  As built: `make disk` assembles it against the ROM's labels
  (`tools/romsyms.py` turns ld65's label file into equates), and
  `tools/prodos.py` makes a 140K ProDOS disk with PRODOS (from the
  ProDOS 2.4.3 disk) and EDEN.SYSTEM. ProDOS loads EDEN.SYSTEM at $2000
  and runs it; it checks that the ROM's $E000 jumps to the `COLD` it
  was built with (otherwise it says so and quits), copies its resident
  part to $AF00, puts its own package tables in `PKGRAM` and starts the
  language at `COLDOS`. The ROM's side, about 40 bytes:

  * `os` and `gr` are keywords, `N_OS` ($0C) and `N_GR` ($0D, with
    `N_NOT` and `N_BNOT` moved up to $0E and $0F), so `C_GR` and `C_OS`
    are the first packages in `PKGTABS`. `COLD` copies `PKGTABS` to
    page 3 (`PKGRAM`, $0350–$035B), and `DOMCALL` finds a package's
    table there. The ROM's entries for `gr` and `os` point at an empty
    table (`NOTAB`, the 0 that ends `KWTAB`), so without the disk every
    `gr` or `os` function is an unknown method. EDEN.SYSTEM's copy has
    its own tables for those two and the ROM's for the rest; it could
    replace any of them (a bigger `math`, say) with a table in RAM that
    lists the ROM's handlers and its own.
  * Two more bytes are copied with the tables. `H2LO` ($035C) is the
    page where the heap's hi-res region starts: $20 from `COLD`, and
    $40 from EDEN.SYSTEM, so that `gr` has hi-res page 1 and the heap
    page 2 (the allocator, the collector's `START2`/`ATEND2`, `INHEAP`
    and `FINDOBJ` read it). `VSTOPH` ($035D), the value stack's top
    page, is $C0 from `COLD`, and $AA from EDEN.SYSTEM: its code
    ($AF00–$BEFF), ProDOS's file buffer ($AB00–$AEFF) and a block for
    directories, `os.save`'s output and `gr.draw`'s shape
    ($A900–$AAFF) are above it, and ProDOS's global page at $BF00.
    `COLDOS` is `COLD` after the copy. `EMPTY` moved to the Monitor's
    $FCC9 block, for room.
  * `MCALL` switches in the internal $Cxxx ROM only for a handler in
    $C000–$CFFF, not for one in RAM: `os` calls ProDOS, whose drivers
    may need a card's ROM. It moved to $E000–$F7FF, with the 4 bytes
    that cost. A RAM handler that calls the ROM's $Cxxx code (`gr`
    floors a float coordinate with `FLOOR`) switches it in itself.

  EDEN.SYSTEM's `math` table (`src/system/math.s`) lists the ROM's
  five functions and its own `sin`, `cos`, `tan`, `atn`, `log`, `exp`,
  `pow` and `pi`, which work on the FAC and ARG of `fp.s`. Each reduces
  its argument and evaluates a polynomial fitted by `tools/mathcoef.py`
  (least squares, relative error, on Chebyshev points; the script also
  writes the constants as `fp.s` keeps them): `sin(2πu)` for |u| ≤ 1/4,
  `atan` up to tan(π/12) (with 1/x and the π/6 identity before),
  `ln((1+z)/(1-z))` for `ln` of a mantissa from 1/√2 to √2, and `2^f`
  for f from 0 to 1. The fits are within about 5e-8. `exp` splits `t`
  into whole and fraction itself: `FACINT` takes −1, whose exponent is
  $7F, as a fraction. `pow` with a whole `y` multiplies by squaring, so
  its results are exact when they can be.

  `gr` (`src/system/gr.s`) is Woz's hi-res code from Applesoft
  (`romsoftj.s`), with the Applesoft side's centred lines and faster
  clear, and wrappers for the Monitor's lo-res `PLOT`, `HLINE`, `VLINE`
  and `SCRN`. Its zero page moved off the interpreter's to $15–$1F and
  $C9–$CF; the last point, the colour and the shape scale stay there
  between calls. `HMASK` left $30, so lo-res `COLOR` survives hi-res
  drawing (in Applesoft they share it). `hgr()`, `lores()` and `text()`
  set the text window as Applesoft does (`SETWND`: four rows at the
  bottom, or the whole screen) and put the cursor on the bottom row;
  the editor works in the four rows. A shape is a string, copied to the
  directory block with a 0 after it for `DRAW`/`XDRAW`.

  EDEN.SYSTEM's pages aren't marked in ProDOS's memory map: ProDOS
  refuses a buffer in a marked page ("bad buffer address"). An `os`
  function opens, uses and closes its file within the call, and closes
  every file first, in case an error stopped the last one. A failure
  is an error, with a message from EDEN.SYSTEM's own table (`OSMSGS`;
  the ROM's table has no room), printed as `ERROR` would and finished by
  the ROM's `EDERR`. A call with one argument more than it needs gives
  that argument, its fallback, in place of the error, with `os.error()`
  giving the ProDOS error number. (At first a failure was null, as
  `docs/syntax.md` decided, but a mistyped name at the prompt then
  failed in silence.) Each function sets `OBASE` to where its fallback
  would be, for `FAIL`. The messages cost the resident part a page, so it
  starts at $AF00. `os.save` points `CSW` at its own
  routine, as `to.str` does (so `ERROR` puts it back), and buffers 256
  bytes at a time; it tracks strings, escapes and comments so that it
  breaks a row only after a `, `, `; ` or `{ ` in code, none of which
  can end a statement. (At first it was only `, `, so a function with
  none for 255 characters, such as a 400-character quicksort, saved as
  a row that `os.load` couldn't read: string too long.)
  `os.load` reads the file, puts the string in place of its argument
  and goes on into `TVAL`.

  `os.bsave_hgr` and `os.bload_hgr` move hi-res page 1 ($2000–$3FFF)
  to and from a file in one 8K `WRITE` or `READ`, straight from or into
  the page; the `_hgr` says that they are for that page only, not a
  general `BSAVE`/`BLOAD` of any memory. `os.bsave_hgr` creates a BIN
  file with $2000 as its aux type, as `BSAVE` does (`CREATEX`: `CREATEF` with another type and aux type; an
  existing file keeps its own). `os.bload_hgr` asks for 8K, so a shorter
  file reads what it has and a longer one stops at $3FFF. It first
  checks that `H2LO` is above page 1, i.e. that the heap's hi-res region
  doesn't reach it, and fails with ProDOS's "bad buffer address" if it
  does: EDEN.SYSTEM always sets `H2LO` to $40 (from `HGR1` and `HGRLEN`),
  so page 1 is `gr`'s from the start, not from `gr.hgr()`, but the check
  keeps a load from ever writing over live heap objects. They cost the
  resident part 60 bytes, leaving 13 (6 after the `os.write` fix below:
  it ends at $BEFA). To fit, `GETPATH` closes files itself (every caller but `os.prefix(name)` did
  that first), `READF` and `os.bload_hgr` share `OPENARG`, the error
  messages moved to the data at the end so that `FAIL` is near enough
  for short branches, and `FAILJ` (a `jmp FAIL`) lets the other
  functions branch short too.

  A string of 2 or fewer characters is held in its value register, not
  the heap, so its view points into the register. `os.write` viewed its
  string in `R1`, which `CREATEF`'s `GETPATH` then reused for the path,
  so a 1- or 2-character string was written as the path's first
  characters. It now copies the string to `R2` first and views it there.

* **Slots as file handles, not stdin and stdout:** `os` should give a
  handle for input from or output to a slot, to write to a printer or
  read from a modem. Output to a slot points `CSW` at $Cn00 for each
  character (the BASIC protocol, which every card has, rather than
  Pascal 1.1), as `to.str` points it at its own routine; input does the
  same with `KSW`. Being small and needing no disk, this could go in
  the ROM if there is room. Slot 3 is the //e's own 80-column firmware:
  `PR#3` switches the screen to 80 columns and nothing switches it
  back, so a handle to slot 3 would fight with `con`. So slots 3 and 0
  are the console, which `os` refuses or hands back as `con`, and 40
  or 80 columns is an explicit `con` setting.

  Room for it came from:

  * **The rest of the collector moved to the internal $C800 ROM**
    ($CE3E–$CFFE), which the collector's switch shows along with
    $C4C7–$C7FF. $CE3E–$CF36 was freed by removing the 80-column
    firmware's Pascal 1.1 protocol (from the `lined` branch). Nothing
    of the collector is left in $D000–$F7FF.
  * **The Monitor's three largest free blocks** ($FCC9–$FCFC,
    $FF00–$FF09, $FF13–$FF1A). The Monitor is split into segments
    around them (`MON_FCFD`, `MON_FF0A`, `MON_FF1B`), which the
    language's build fills (`LANGM1` to `LANGM3`); the Applesoft ROM
    comes out byte for byte the same.
  * **Small savings:** the error stubs share one `JMP ERROR` (each `$2C`
    skips the next `LDX`), and `GETARG0` and `ARGINT0` fetch the first
    argument.

What is different from the plan, for now:

* **Constants are in the code.** Float literals (5 bytes) and string
  literals (a length and the characters) are stored in the code itself,
  not in a table of names and constants. The code still contains no heap
  pointers, but evaluating a string literal longer than 2 characters
  makes a new heap string each time. The table comes with functions
  (step 5).
* **Method names are in the code**, as a length and the characters, and
  are looked up in a table in ROM (`METHTAB` in `src/lang/lists.s`) each
  time the call runs. They will move to the names table with the rest.
* **The prompt listed each line back** before printing its value, to
  show the tokens, until the end of step 8. The lister is still used to
  print functions as their own text.
* **Multiplication and division** of integers go through floating point.
  An integer multiply would be faster.
* **Only `//` comments**, to the end of the line. They are kept in the
  code, and a function prints with its comments.
* **Names are in the code** too, as a length and the characters. A
  variable or field is found by comparing the name with each key of the
  dict in turn; nothing is allocated to look it up. Uses of globals
  remember the entry they found (step 5); the index of large dicts is not
  done yet.
* **A dict's count** is the number of values in its entries block (two
  for each entry), not the number of entries, so that the list code can
  grow it.

### Space

| | Bytes |
|---|---|
| Floating point (`fp.s`) | 2,382 |
| Steps 1 to 3 | about 5,780 |
| Step 4 | about 720 |
| Step 5 | about 1,270 |
| `LOG`, `SQR`, `EXP`, `RND`, `SIN`, `COS`, `TAN`, `ATN` (left out) | about −720 |
| Step 6 in $D000–$F7FF | about 380 |
| Step 7 so far | about 120 |
| Step 8 so far | about 1,240 |
| Wozniak's floating point in place of Applesoft's | about −510 |
| The collector, moved out (to the internal $C800 ROM) | about −360 |
| A second pass to shrink the code (below) | −452 |
| Splitting and joining rows, and recall, in the editor | about 450 |
| `dict.count`, `has` and `remove` out; null removes a key | about −75 |
| The rest of `dict` out | about −120 |
| `to.chr` moved to the internal $C4xx ROM | −12 |
| Ctrl-E, and breaking a function's rows to fit | about 190 |
| A third pass to shrink the code (shared tails and helpers) | −107 |
| `to.val`, `to.str` quoting strings, and printing functions while code runs | about 140 |
| `length` and `pop` moved to the internal $C3xx ROM | −33 |
| `to.num` out (`to.val` reads a number) | −49 |
| EDEN.SYSTEM's hooks: `os`, `VSTOPH`, `MCALL` for RAM | about 31 |
| `gr`'s hooks: the keyword, the tables copied to page 3, `H2LO` | about 12 |
| `<<` and `>>` out | −51 |
| Block scope (`SCOPEIN`, `SCOPEOUT`, `BBASE`) | about 50 |
| Hex literals out | about −120 |
| Block scope at the prompt (`PENV`, `SDEPTH`) | about 45 |
| `FIN` rounding on the first digit it drops | 22 |
| A call collects first when the value stack is short of room | 17 |
| The banner `EDEN` | −16 |
| `%` out | −44 |
| `for` in a list literal (`LFOR`, `BODY`, the lister's space after `)`) | 92 |
| `T_BLOCK`'s length (`BLOCK`, `SKIPQ`, `RDTOK`) | about 50 |
| `??` out | −22 |
| `DDEL` moves the last entry, not those after it | −22 |
| A size pass (e-n-f/eden#1: shared helpers and exits, `OPBIT`, `DOFTAB`, one M1 rounding) | about −190 |
| `for` in a dict literal (`LISTK`, `BODY`'s key) | 47 |
| **Free** in $D000–$F7FF | **145** |
| The collector, most of `math`, `length` and `pop` in the internal $Cxxx ROM ($C34A–$C368, $C4C8–$C7FF, $C800–$C802, $C9A8–$CA70, $CE1F–$CE25, $CED4–$CEF3, $CF37–$CFFE) | about 1,280 |
| **Free** there, in pieces (and $C84A–$C84F, 6 bytes) | **15** |
| Language code in the Monitor's free blocks | 62 |
| The editor, where the disassembler and `L` were | 424 |
| **Free** in the Monitor | **7** |

Steps 1 and 2 were first written with a parse tree, which left about
2,070 bytes free. Then the lister and some of the list code were moved
to a compact virtual machine, which cost about 360 bytes more than it
saved (`docs/vm.md`) and was taken out. Storing tokens instead of a tree
(`docs/programs.md`) saved about 300 bytes. Step 3 took about 1,030
bytes, leaving about 1,330.

A pass over the code after step 3 saved about 750 bytes:

* FIN reads numbers straight from the input line, which replaces the
  lexer's own decimal conversion. Our copy of `CHRGET` doesn't skip
  spaces, so `1 2` is still two numbers, and FIN takes `e` as well as
  `E`. One visible change: `5.length()` is a syntax error, since `5.` is
  a number (as in JavaScript); `(5).length()` works.
* Converting a float result to an integer when it is whole uses
  Applesoft's `QINT` and a comparison, instead of its own shifting.
* (`%` went in step 8, for `for` in list literals.) Unary minus is `0 - x`, `a - b` is `a + -b` for integers, and `%` on
  integers goes through floating point, whose division is exact when
  the quotient is a whole number.
* List and dict literals are built as they are read, by the same loop,
  instead of being collected on the value stack first; one routine
  makes empty lists and dicts.
* Routines that do nothing when only checking a line test for that
  themselves (`IFRUN`), instead of every caller testing.
* The error messages are one table of strings ending in a character with
  the high bit set, and `true`, `false`, `null` and `let` are printed
  from the lexer's keyword table.

Step 4 took about 720 bytes: about 670 for the statements
(`src/lang/stmt.s`) and the rest for the keywords and listing them.

Step 5 took about 1,220 bytes, about 920 of them in `src/lang/funcs.s`,
which didn't fit. So the transcendental functions and `RND` are now left
out of `fp.s` (assembled only if `FPMATH` is defined): nothing in the
language could call them yet, and the plan below was already to load
them from disk with a `math` package. That freed about 720 bytes.
What is left probably won't hold steps 5–7.
Options are in "ROM space" below.

Step 6 took about 1,160 bytes: the collector, about 1,030 of them,
mostly in the internal $Cxxx ROM, and the rest for allocation (zeroing
new objects, collecting when they don't fit) and the prompt.

A second pass, during step 8 (e-n-f/apple2-altrom#16), saved 452 bytes,
changing nothing the language does:

* Entry points that load a constant and fall into a routine (`EXPR1`
  for `lda #1` then `EXPR`, `SKIP1`, `EXPRP`, `GETCH0`, `ARG0R0` and
  others), some of them skipping the next load with a `$2C` (`BIT`) as
  the error entries do. A chain of register copies falls into `MOVR`.
* Code that appeared more than once, as one routine: a list's new block
  (`NEWBLK`), short and long strings (`NEWSTR`), two string views
  (`VIEW2`), `IDX >= LEN` (`IDXGE`), the stack check (`STKCHK`), comma
  loops (`COMMAQ`).
* The literal tables lost their eight keyword entries, for a compare,
  and `<`, `>`, `<=` and `>=` are one routine with a bit for each result
  of `COMPARE`.
* `NEXT` returns the token in A, and `TOINT` sets Z when there is no
  fraction, so callers don't test again.

## The build

**Decided:**

* The ROM is the stock Enhanced //e ROM (342-0304-A and 342-0303-A)
  with Eden laid over it. `scripts/fetch-support-roms.sh` downloads the
  stock image into `roms/`; ld65 links `src/lang` into one file for
  each block of the stock ROM that Eden replaces (`lang.cfg`), and
  `tools/overlay.py` lays those over a copy of the image, after
  checking its SHA-256. `tools/romsum.py` then puts the two checksums
  right. Nothing of Apple's is assembled.
* Eden replaces Applesoft ($D000–$F7FF), the 80-column firmware's
  Pascal 1.1 protocol and Pascal 1.0 hooks, the cassette routines, the
  mini-assembler, the self-test and most of the Monitor's disassembler.
  `src/lang/patches.s` lists each block, and patches the few bytes of
  the firmware that stays that would reach them: the reset handler's
  test for the self-test, the Pascal entry table, the mini-assembler's
  firmware function, the `BRK` handler's call of `INSDS1`, the
  cassette's `READ` and `WRITE`, and the Monitor's `!` and `L`.
* The Monitor and the internal $Cxxx firmware are otherwise stock,
  including the stock `GETLN`.
* The floating point is Steve Wozniak's (see below).

### ROM space

Applesoft is $D000–$F7FF (10K). The floating-point routines are roughly
$E7A0–$F10B: `FADD`, `FSUB`, `FMULT`, `FDIV`, `FCOMP`, `INT`,
`FIN` (text to number), `FOUT` (number to text), `SQR`, `FPWRT`, `EXP`,
`LOG`, `RND`, `SIN`, `COS`, `TAN`, `ATN`, and the routines that move
numbers between memory and the FAC. That is about 2.5K. The rest of
Applesoft (about 7.5K) is replaced by the new interpreter. Removing
cassette support, the mini-assembler and the self-test freed about 1.3K,
mostly in the internal $Cxxx ROM ($C4C8–$C7FF and $CF37–$CFFE, which are
only visible while the internal $Cxxx ROM is switched in).

**Open question: fitting the rest.** After step 3 about 2K is free in
$D000–$F7FF, and steps 4–7 need more than that. Ways to make room, from
cheapest:

* **Tighter code** as it is written: shared helpers for the repeated
  load–store sequences, shorter messages, perhaps `BRK` with an error
  number instead of `LDX #n / JMP ERROR`.
* **Load the packages from disk** (`math`, `hw`, graphics, `dict`) into
  fixed memory, as `os` will be, keeping only the core language in ROM.
* **Move the transcendental functions out of ROM** (`SIN`, `COS`, `TAN`,
  `ATN`, `LOG`, `EXP`, `SQR`: about 0.6K) into a `math` package from disk.
  Done for step 5: they are left out unless `FPMATH` is defined. The
  hope is still to bring them back into ROM once the rest is built, if
  tighter code or the $Cxxx space makes room for them.
* **The $Cxxx space** freed above (about 1K) for self-contained pieces
  that can run with the internal $Cxxx ROM switched in, such as the
  collector. Done for step 6: the collector is at $C4C8.
* **Cut features**, such as `?:` and `??`.
* **`BRK` for errors**, with the error number in the byte after it: about
  30 bytes, but it goes through the //e's interrupt handling.
* **A compact virtual machine** (in the spirit of Sweet 16) for the parts
  where speed doesn't matter. Tried and taken out: see `docs/vm.md`. It
  saves 20–40% of the code it replaces but costs about 530 bytes itself,
  so it only pays off for a lot of code.

Language code goes wherever there is room, in this order:

1. $D000–$F7FF, the language's own space.
2. The internal $Cxxx ROM ($C7D8–$C7FF and $CF37–$CFFE), for code that
   can run with that ROM switched in, as the collector does.
3. The Monitor's free blocks ($FCC9–$FCFC and smaller ones), for small
   self-contained routines. Code placed in the Monitor should preferably
   be useful to other programs too, such as the floating-point routines,
   but anything may go there if it has to.
4. Last of all, the Monitor's disassembler (about 450 bytes at
   $F882–$FA40, with its tables). It is worth keeping, but it goes if
   nothing else makes room. It went for the editor.

### Floating point

The floating-point code (`src/lang/fp.s`) is Steve Wozniak's, from
"Floating Point Routines for the 6502" by Roy Rankin and Steve Wozniak
(Dr. Dobb's Journal, August 1976). Apple also listed them in the 1978
Apple II Reference Manual (the "Red Book"), but not in the later typeset
manual. They replaced Applesoft's routines in step 8, saving about 510
bytes, at the same speed: 1000 float additions take about 12 seconds
with either, 1000 multiplications about 16 against 15, and 100 `to.str`
calls about 3.

* A number is 4 bytes, not 5: an exponent and a 24-bit two's complement
  mantissa, so about 6½ significant digits instead of 9, over the same
  range (about 1E-38 to 1E+38). Literals keep about 7 digits.
* Woz's code is add, subtract, multiply, divide, normalize and the
  conversion to and from integers. The 6-byte right shift uses the
  65C02's `ROR` on memory, which made multiplication and division
  about a third faster. Products and quotients are rounded; sums are
  truncated, as in the original.
* Decimal input (`FIN`) and output (`FOUT`) are new. `FIN` reads from
  `IN` at Y and multiplies by tables of powers of ten. `FOUT` prints 6
  digits, rounding from 7, in plain form from 0.0001 to 999999 and
  `d.dddddE±XX` otherwise; whole numbers below 2^23 print in full. It
  builds its text at $0100, the bottom of the 6502 stack page.
* Overflow and division by zero report the language's errors. A result
  too small is zero.
* Its zero page is $90–$B0 (the routines need `X2`, `M2`, `X1`, `M1`
  and `E` together, in that order).
* Woz's `LOG` and `EXP` (wozfp2, with its errata) could come back for a
  `math` package.

### Entry

To begin with there is no ProDOS. Reset (with no disk), Ctrl-B and Ctrl-C
from the Monitor enter the language at $E000 and $E003, as they enter
Applesoft now, so the stock Monitor needs no changes.

## Memory

### Memory map, as built

Main memory only; aux memory and the language card's RAM aren't used
yet. The exact addresses, with comments, are in `src/lang/zp.s`.

| Range | Size | What | Why there |
|---|---|---|---|
| $00–$4F | | The Monitor's zero page. The collector borrows a few bytes ($00–$01, $0C, $10–$11, A1–A4, $40, $4C–$4D) that the Monitor uses only while it boots or runs its own commands. ProDOS uses $3A–$4F as scratch, so nothing kept between calls goes there. The interpreter has $02–$14; EDEN.SYSTEM's `gr` uses $15–$1F, and $26–$27 as Applesoft does | |
| $50–$8F | 64 bytes | The interpreter's zero page: value registers, pointers, the lexer's and parser's state (including `HEAPNX2` at $85–$86); $87–$8F are free | |
| $90–$B0 | 33 bytes | The floating-point routines' zero page (`fp.s`) | Woz's code needs X2, M2, X1, M1 and E together |
| $B1–$B4 | 4 bytes | Multi-line input: the last token, and the open brackets | |
| $B5–$BA | 6 bytes | The editor: the entry's first and last rows, the next row to read, a flag to run it, scratch, the row below a syntax error's message | |
| $BB–$BE | 4 bytes | The editor, splitting and joining rows: the end of a row's text, a flag for strings, a row, the first column to move | |
| $BF | 1 byte | Ctrl-E: $85, halved by each pass through `LOOP`, so $42 when its entry has run, and $43 while its value is listed | |
| $C0–$C2 | 3 bytes | The lister: the last token, measuring, and the column measured to | |
| $C3–$C6 | 4 bytes | `to.val`: the rest of its string | |
| $C7–$C8 | 2 bytes | EDEN.SYSTEM: `os.cat`'s directory entry | |
| $C9–$CF | 7 bytes | EDEN.SYSTEM's `gr`: the last point, the hi-res colour, the byte in the row, a shape's scale and collisions | |
| $D0–$FF | 48 bytes | More of the interpreter's zero page | |
| $0100–$01FF | 256 bytes | The 6502 stack. `FOUT` builds a number's text and digits at its bottom ($0100–$011E) | The stack never gets that deep: `CPXERR` stops nesting at $40 left |
| $0200–$02FF | 256 bytes | `IN`, the Monitor's input buffer: the row being lexed, or a line `con.input` reads | `GETLN` reads into it |
| $0300–$03CF | | $0340–$034C: a few variables (saved string views for `indexOf`, `to.str`'s output capture, `math.rnd`'s state). $0350–$035D: `PKGRAM`, the packages' tables, then `H2LO` and `VSTOPH` (from `COLD`, or EDEN.SYSTEM). The rest is free | |
| $03D0–$03FF | | The Monitor's vectors (Reset) | |
| $0400–$07FF | 1K | Text page 1 (and aux, for 80 columns) | The screen |
| $0800–$0FFF | 2K | The code buffer: the tokens of the line, or lines, being typed and run | Close to the code that fills it; this is the limit on one entry |
| $1000–$117F | 384 bytes | The parser's tables: the names of a function's locals, and where each nested function starts | |
| $1180–$11FF | 128 bytes | The collector's variables | Not in the heap, which it moves |
| $1200–$1FFF | 3.5K | The collector's mark stack: 1,792 object addresses | Enough for the widest list the heap can hold, so it almost never overflows. It can be any size: when it fills, the collector walks the heap again, which was slow with 256 entries and a list of 300 lists |
| $2000–$5FFF | 16K | The heap's second region (the hi-res pages, from `H2LO`), used when the first is full; with EDEN.SYSTEM, page 2 only, and `gr` has page 1 | Last, so that graphics can have the pages back while there is room elsewhere |
| $6000–$BFFF | 24K | The heap, growing up from $6000, and the value stack, growing down from $C000 | |

$0800–$1FFF was planned as heap (`docs/values.md`) but holds the
interpreter's working memory instead. Making it a third heap region
would cost collector and allocator code, for which there is no room.
The bigger gain is aux memory, about 46K, which is the next region to
add. When ProDOS comes, its `.system` file loads at $2000, and its file
buffers lower the top of memory, so this map will change then.

### Zero page

Applesoft's zero page, $50–$FF, belongs to the new interpreter, except
for what the floating-point code uses (above). The Monitor keeps
$00–$4F. ProDOS can be fitted in later.

The interpreter's own zero page:

* **Value registers:** a few 3-byte values (say four), used for operands
  and results. These are roots for the collector.
* **Value stack pointer**, and the limit it can't grow past.
* **Allocation:** the "next free" pointer and the end of the current
  region.
* **Code position:** the raw address of the next byte of code, plus the
  code object and offset it came from (see "Moving objects without
  handles" in `docs/values.md`).
* **Collection count**, one byte.
* **Pointers** for reading heap objects with `(zp),Y`, and scratch bytes.

### Heap

(See the memory map above for what is where now.)

At first the heap is main memory only, using the regions from
`docs/values.md`: $0800–$1FFF, then $6000 up to the value stack. The
hi-res pages ($2000–$5FFF) are left out of the heap until reservations
are implemented, and aux memory until the aux step.

**As built (step 7)**, the heap is two regions: $6000 up to the value
stack, then the hi-res pages ($2000–$5FFF, or $4000–$5FFF with
EDEN.SYSTEM: from page `H2LO`) when an object doesn't fit there; the
collector runs only when it fits in neither. Aux
memory isn't used yet. $0800–$1FFF holds the prompt's code ($0800–$0FFF), the parser's
tables ($1000–$117F) and the collector's variables ($1180–$11FF) and
mark stack ($1200–$1FFF).

### Value stack

**Decided:** the interpreter has its own value stack in memory, separate
from the 6502 stack. All values the interpreter is holding live there or
in the value registers, so the collector can find them.

Proposal: it grows down from HIMEM ($C000 with no ProDOS; $9600 or so
under ProDOS), and the heap grows up from $6000 towards it. Pushing
checks that the stack doesn't run into the heap's "next free" pointer in
that region; allocating checks the other way. When they meet, a
collection runs, and if there still isn't room, it's an out-of-memory
error ("stack overflow" if the stack was growing).

Everything on the value stack is a 3-byte value, so the collector scans
it like any other run of values. Things that aren't values, such as code
offsets and saved 6502 stack contents (below), are stored as inline
integers or behind a marker giving their length, so the collector can
step over them.

When ProDOS file buffers arrive, they lower HIMEM, which means moving the
value stack down. Nothing points into the value stack except the stack
pointer, so it can be moved with one copy.

## The evaluator and the 6502 stack

The 6502 stack is 256 bytes. A recursive interpreter that walks the code
uses it for every level of nested expression and statement, and for every
user function call.

The problem with the obvious plan (recursion within a function, function
calls kept on the value stack) is that most calls happen in the middle of
an expression: in `return n * f(n - 1);` the call to `f` is made while
the evaluation of `n * …` is still in progress on the 6502 stack. So
calls can't avoid nesting on the 6502 stack unless the expression
evaluator also avoids it.

**Proposal: spill the 6502 stack on each call.**

* Within one function, the interpreter is an ordinary recursive walker,
  using the 6502 stack for return addresses and small bookkeeping only.
  Values (including partial results such as the left side of `*`) are
  always on the value stack, never on the 6502 stack.
* When a user function is called, the interpreter copies the part of the
  6502 stack used since the calling function started onto the value
  stack (behind a length marker), and starts the called function with
  the 6502 stack back at its base. When the call returns, the saved bytes
  are copied back.
* So the 6502 stack only ever holds one function's worth of nesting,
  typically a few dozen bytes. User recursion is limited by the size of
  the value stack, not by the 6502 stack.
* Each function's frame on the value stack holds its local dict, the
  caller's code object and offset, and the spilled bytes.

The cost is copying a few dozen bytes per call, which is small next to
allocating the local dict.

Nesting within one function is limited by the 6502 stack. The
interpreter checks the stack pointer when it recurses and reports
"too complex" rather than crashing. The parser does the same.

**Errors and Ctrl-C** reset the 6502 stack (`TXS`) and the value stack,
and return to the prompt. The environments stay as they were. Continuing
after a stop isn't planned for the first steps.

## Steps

Each step is usable on its own and tested in MAME.

1. **A prompt with simple values.** Read a line, parse an expression into
   the code byte string, print it back, evaluate it and print the
   result. Integers, short strings, `true`/`false`/`null`, arithmetic,
   comparison and bitwise operators. A bump allocator with no collector,
   so that floats and long strings work too.
2. **Lists**, indexing, and the string and list methods.
3. **Dicts and environments:** `let`, assignment, `.`, and the global
   environment.
4. **Statements and blocks:** `if`/`else`, `for`, `break`/`continue`.
   (No multi-line input at the prompt: see `docs/syntax.md`.)
5. **Functions and closures**, with the value-stack frames and stack
   spilling above.
6. **The collector.**
7. **Aux memory**, and reserving the hi-res pages.
8. **Built-in packages** (`con`, `hw`, `math`, `to`, `dict`), then ProDOS
   and `os`, which come from a `.system` file on disk rather than ROM.

## Testing

The headless MAME tests (`make test`) type input at the prompt and check
the screen. That is enough for the first steps. The collector will need
tests that fill memory and check what survives; those can still be
driven from the prompt, though a small 6502 simulator that understands
the RAMRD/RAMWRT switches may become worthwhile then.
