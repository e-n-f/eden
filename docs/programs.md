# Program representation for a replacement language

Working notes, following on from `docs/values.md`. The syntax is
sketched in `docs/syntax.md`. Expressions are implemented as described
under "Code" below (steps 1 and 2 of `docs/implementation.md`); the rest
is still a plan.

## Requirements

* **Programs can be printed back** in a form that resembles what was
  typed, so the person can review or change them. Spacing is normalized,
  as Applesoft's `LIST` does, but things the person chose (explicit
  parentheses, comments, how a number was written) are kept.
* **Programs are compact.** Memory is small, and a separate heap object
  for every node of a parse tree costs about 10 bytes a node in headers
  and pointers.
* **Programs run directly** from the stored form, with no separate
  compiled copy.
* **An edit replaces a whole function.** The function is printed, the
  person edits the text, and the result is parsed again into a new
  function object. How editing looks to the person is a separate,
  later question.

## Functions

A function is a heap object (tag `$C`):

```
function:  header | code (F2/F3 byte block) | names (F0/F1 value block)
         | parameters (list) | environment (dict: where it was defined)
```

**As built (step 5):** a function is a closure, `header | environment |
code block | offset`: the environment it was made in, the byte block
holding the line it was typed in, and the offset of its `FUNC` token
there (an integer value, so the collector sees a closure as three
values). The parameters and the number of locals are operands of that
token. Environments are blocks of values (the parent, then one slot per
local), not dicts. See step 5 in `docs/implementation.md`.

* **Code** is the function's text as tokens (below), stored as a byte
  string. It contains no heap pointers, so the collector never scans
  it.
* **Names** is the function's table of names and constants: every
  variable name it uses, and every constant that can't be written inline
  (floats, strings longer than 2 characters). The code refers to them by
  index. Each name appears once, so every use of a name within the
  function is the same string (see "Environments" in `docs/values.md`).
* **Environment** is the dict the function was defined in, which becomes
  the parent of each call's local dict. This is what makes functions
  closures.

## Code: tokenized text

**Decided:** code is stored as tokens in the order they were typed, as
Applesoft stores its programs, not as a parse tree. Each token is a byte,
followed by its operands. For example:

```
x = x + 1;  →   VAR n c  ASSIGN  VAR n c  ADD  INT 1 0  SEMI
```

where `n` is the index of `x` in the names table and `c` is the remembered
entry number for the lookup. That is 12 bytes, against about 10 for a
parse tree in prefix order, about 25 for the tree as separate heap
objects and about 9 for the same line in Applesoft.

An earlier version stored a parse tree in prefix order (`ADD a b`), which
is a little smaller and quicker to run, since precedence is worked out
once. Tokens won for the size of the interpreter, which matters more than
the size of programs while everything has to fit in the ROM:

* **The printer is a loop over the tokens**, adding spacing. A tree
  printer needs code for each kind of node, and code to put the binary
  operators back between their operands.
* **Checking and running are one routine.** The expression routine climbs
  precedence over the tokens and either evaluates or, with a "skip"
  count set, only checks. As a line is typed, the lexer feeds it tokens
  and also writes them to the code, with the skip count set: that is the
  syntax check, and errors point at the place in the line. To run the
  line, the same routine reads the tokens back from the code. The parser
  no longer has to build anything, insert operators in front of their
  left operands, or count list items.
* **Skipping** an operand that isn't needed (the other side of `&&`,
  `||`, `??` and `?:`) is the same routine again, with the skip count
  raised.
* **Everything the person typed is kept** for free: parentheses, how a
  number was written, comments, a trailing comma.

The cost is speed: precedence is worked out again each time an
expression runs. For the prompt this doesn't matter; for loops, see
"Running the code".

### Tokens

The token numbers are in `src/lang/lang.s`.

| Token | Operands | Meaning |
|-------|----------|---------|
| `INT` | 2 bytes | An integer literal, 0–65535 |
| `HEX` | digits, 2 bytes | A `$` literal, and how many digits were typed |
| `FLOAT` | 5 bytes | A packed float |
| `STR` | length, characters | A string literal, escapes already decoded |
| `TRUE`, `FALSE`, `NULL` | | |
| operators and punctuation | | One byte each: `-` is one token, unary or binary |
| `NAME` | length, characters | A method name (for now) |
| `COMMENT` | length, text | `//` and the rest of the line |

Floats and strings are in the code for now. The plan was for them to
move to a names table with functions (step 5), and for names to become a
`VAR` token with the name's index in the table and a remembered entry
number, as below. **As built (step 5)**, names stay in the code, followed
by two bytes: the slot of a local variable and how many functions out it
is, found when the line is parsed, or $FF for a global or a key (see
step 5 in `docs/implementation.md`). Locals then need no lookup at all.
A global's use is $FF, 0 until it runs and finds the name in the global
dict; then the two bytes become the entry number, with $80 added to the
high byte, and later runs use that entry without searching.

**Remembered entry numbers.** A `VAR` token's second byte is where the
lookup found the name last time (see "Environments" in
`docs/values.md`). The interpreter writes it as it runs, so the code
isn't strictly read-only, but changing it never changes the meaning of
the program. A value of 255 means "nothing remembered", which is also
what happens for dicts too big to have entry numbers that fit in a byte.

How a number literal was written is kept where it matters: `$C000`
prints as typed, with its number of digits. Otherwise numbers print in a
standard form, as Applesoft's do.

### Blocks and statements

Every statement that contains other statements (`if`, `else`, both
kinds of `for`, and the body of a function) has its statements in braces.

**As built (step 4), blocks have no length.** A block that isn't run is
read through with the "check only" flag set, the same way the parser
checks it; `break` and `continue` set a flag and skip the rest of the
body that way too. Loops remember where their condition or body starts,
on the 6502 stack. This needs no code to find the end of a block, at the
cost of reading the tokens of a skipped block. The plan was:

The `{` token is followed by the length of the block in bytes (2
bytes), which the parser fills in when it reaches the `}`. So the
interpreter can find the end of any block without reading through it:

* an `if` whose condition is false skips its block;
* a loop finds its end when it starts, and jumps back to its start at
  the end of each pass;
* `break` and `continue` go to the end or the start of the innermost
  loop;
* `return` leaves the function.

The interpreter keeps the start and end of each loop or block it is in on
its own stack, as offsets into the code, so none of these need to
search. Statements are tokens too (`IF`, `FOR`, `LET` and so on), and
printing them is the same loop as for expressions, with line breaks and
indentation at braces and semicolons.

A 2-byte length allows blocks up to 64K, more than any function can be,
since a whole function has to fit in one heap region.

### Comments

A comment is a token with its text, and always ends the line. The
printer puts it on the same line as what came before it, if anything
did. When running, `NEXT` passes over it.

## Running the code

The interpreter reads the tokens one at a time, as the parser did when
the code was typed. Its position is a raw address into the code's byte
block, which can move during a collection. The interpreter therefore
keeps the code object and the offset as well, and uses the collection
count (see "Moving objects without handles" in `docs/values.md`) to work
the address out again after anything that may have allocated.

A run-time error reports the offset of the token where it happened. The
printer can then show the function with that position marked, since it
reads the same tokens.

If re-reading expressions turns out too slow for loops, the first thing
to try is a cache of the precedence work, not a return to a tree.

## Open questions

* The rest of the syntax (`docs/syntax.md`), which decides the real set
  of tokens.
* How programs are entered and edited, and whether there is a notion of
  a "program" beyond the functions in the global environment.
* Whether the printer keeps any other choices the person made, such as
  blank lines between statements.
* Whether short names should be inline in `VAR` tokens (3 bytes for the
  name and 1 for the remembered entry) rather than in the names table.
