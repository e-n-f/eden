# Program representation for a replacement language

Working notes, following on from `docs/values.md`. Nothing here is
implemented yet. The syntax is sketched in `docs/syntax.md`; the set of
node kinds here is still only a sketch.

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

* **Code** is the function's parse tree, stored as a byte string in
  prefix order (below). It contains no heap pointers, so the collector
  never scans it.
* **Names** is the function's table of names and constants: every
  variable name it uses, and every constant that can't be written inline
  (floats, strings longer than 2 characters). The code refers to them by
  index. Each name appears once, so every use of a name within the
  function is the same string (see "Environments" in `docs/values.md`).
* **Environment** is the dict the function was defined in, which becomes
  the parent of each call's local dict. This is what makes functions
  closures.

## Code: a parse tree in prefix order

Each node is a byte giving its kind, followed by its operands and then its
children, in order. For example:

```
x = x + 1;  →   ASSIGN  VAR n c  ADD  VAR n c  SMALLINT 1
```

where `n` is the index of `x` in the names table and `c` is the remembered
entry number for the lookup. That is about 10 bytes, compared with about
25 for the same tree as separate heap objects, and about 9 for the same
line in Applesoft.

### Operands

| Node | Operands | Meaning |
|------|----------|---------|
| `SMALLINT` | 2 bytes | An integer literal, 0–65535 |
| `VALUE` | 3 bytes | Any inline value: negative integer, short string, constant |
| `CONST` | 1 byte | Entry `n` of the names table (a float or long string) |
| `VAR` | 2 bytes | Name `n` from the names table, and the remembered entry number |

**Remembered entry numbers.** A `VAR` node's second byte is where the
lookup found the name last time (see "Environments" in
`docs/values.md`). The interpreter writes it as it runs, so the code
isn't strictly read-only, but changing it never changes the meaning of
the program. A value of 255 means "nothing remembered", which is also
what happens for dicts too big to have entry numbers that fit in a byte.

### Expressions

Operators are nodes with their operands as children: `ADD a b`,
`NEG a`, `CALL f nargs args…`, `INDEX a i`, `FIELD d n`. A method call
`obj.name(args)` is `MCALL n name obj args…`, where `n` counts the
object and the arguments.

Parentheses the person typed are kept as a `PAREN e` node. The printer
works out from precedence where other parentheses are needed, so the tree
doesn't need to remember them. A `PAREN` node costs nothing at run time
beyond skipping one byte.

How a number literal was written is kept where it matters. For example, a
`HEX` node in front of a literal makes it print as `$C000` and not
`49152`. Otherwise numbers print in a standard form, as Applesoft's do.

### Blocks and statements

Every statement that contains other statements (`if`, `else`, both
kinds of `for`, and the body of a function) has its statements in a
block:

```
BLOCK  length (2 bytes)  statement statement …
```

The length is the size of the block in bytes, so the interpreter can find
the end of any block without walking through its contents:

* an `IF` whose condition is false skips its block;
* a loop finds its end when it starts, and jumps back to its start at
  the end of each pass;
* `break` and `continue` go to the end or the start of the innermost
  loop;
* `return` leaves the function.

The interpreter keeps the start and end of each loop or block it is in on
its own stack, as offsets into the code, so none of these need to
search.

Examples:

```
if (c) {…} else {…}          →  IF  c  BLOCK …  ELSE  BLOCK …
for (i = 0; i < n; i += 1) {…}
                             →  FOR  init  cond  step  BLOCK …
for (x in a) {…}             →  FOR_IN  VAR n c  a  BLOCK …
```

`for (;;)` stores empty `init`, `cond` and `step` as a one-byte `EMPTY`
node each.

A 2-byte length allows blocks up to 64K, more than any function can be,
since a whole function has to fit in one heap region.

### Comments

Comments are nodes, with their text stored in the code itself:

```
COMMENT  length  text…
```

* A comment on a line of its own is a statement.
* A comment at the end of a line (after a statement) is a
  `TRAILING_COMMENT` node, which the printer puts on the same line as the
  statement before it. At run time it is skipped.

Comments inside expressions aren't planned, which keeps the expression
nodes simple.

## Running the code

The interpreter walks the code recursively: evaluating a node evaluates
its children, then does the node's own work. Because the tree is in
prefix order, evaluating a node also moves the interpreter's position
past it.

The interpreter's position is a raw address into the code's byte block,
which can move during a collection. The interpreter therefore keeps the
code object and the offset as well, and uses the collection count (see
"Moving objects without handles" in `docs/values.md`) to work the address
out again after anything that may have allocated.

A run-time error reports the offset of the node that failed. The printer
can then show the function with that position marked, since printing
walks the same nodes in the same order.

## Open questions

* The rest of the syntax (`docs/syntax.md`), which decides the real set
  of node kinds.
* How programs are entered and edited, and whether there is a notion of
  a "program" beyond the functions in the global environment.
* Whether the printer keeps any other choices the person made, such as
  blank lines between statements.
* Whether short names should be inline in `VAR` nodes (3 bytes for the
  name and 1 for the remembered entry) rather than in the names table.
