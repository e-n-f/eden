# Code

How Eden stores the code it runs: tokens, in the order they were typed.
The token numbers are in `src/lang/defs.s`; the lexer that writes them
is `src/lang/lex.s`, and the lister that prints them back is
`src/lang/listing.s`. `docs/implementation.md` describes how the
interpreter reads them.

## Requirements

* **Code can be printed back** in a form that resembles what was typed,
  so that the person can see and change it: a function prints as its
  own code. Spacing is normalized, as Applesoft's `LIST` does, but what
  the person chose (parentheses, a trailing comma) is kept.
* **Code is compact.** Memory is small, and a heap object for each node
  of a parse tree costs about 10 bytes a node in headers and pointers.
* **Code runs directly** from the stored form, with no separate compiled
  copy.
* **An edit replaces a whole function.** Ctrl-E prints a function into
  the editor as an assignment (`f = (x) => …`), the person edits the
  text, and running it parses it again into a new function.

## Tokens

Code is stored as tokens in the order they were typed, as Applesoft
stores its programs, not as a parse tree. Each token is a byte, followed
by its operands. For example:

```
x += 1    →   NAME 1 "x" FF 00   +=   INT 01 00
```

The tokens:

| Token | Number | Operands | Meaning |
|-------|--------|----------|---------|
| `T_EOF` | $00 | | The end of the code |
| `N_INT` | $01 | 2 bytes | An integer literal, 0–65535 |
| `N_HEX` | $02 | | Unused: was a `$` literal (taken out for room) |
| `N_FLOAT` | $03 | 4 bytes | A float literal, in `fp.s`'s format |
| `N_STR` | $04 | length, characters | A string literal, escapes already decoded |
| `N_TRUE`, `N_FALSE`, `N_NULL` | $05–$07 | | The constants |
| `N_CON` … `N_GR` | $08–$0D | | The packages `con`, `hw`, `to`, `math`, `os`, `gr` |
| `N_NOT`, `N_BNOT` | $0E, $0F | | `!` and `~` |
| `N_ADD` … `N_OR` | $10–$1E | | The binary operators, in precedence table order: `+ - * / & \| ^ == != < > <= >= && \|\|`. `-` is one token, unary or binary |
| `T_QUEST` … `T_DOT` | $30–$39 | | `?`, `:`, `(`, `)`, `;`, `=`, `[`, `]`, `,`, `.` |
| `T_NAME` | $3A | length, characters, 2 bytes | A name (below) |
| (unused) | $3B | | Was `T_COMMENT`, `//` and the rest of the row |
| `T_LBRACE`, `T_RBRACE` | $3C, $3D | | A dict's `{` and `}` |
| `T_LET` … `T_CONTINUE` | $3E–$45 | | `let`, `if`, `else`, `for`, `in`, `break`, `continue` |
| `T_BLOCK` | $46 | 2 bytes | A block's `{`, and how far it is to its `T_ENDBLK` |
| `T_ENDBLK` | $47 | | A block's `}` |
| `T_RETURN` | $48 | | `return` |
| `T_ARROW` | $49 | | `=>` |
| `T_FUNC` | $4A | locals, parameters, length (2 bytes) | A function's `(` |
| `T_OPEQ` + op | $50–$56 | | `+=`, `-=`, `*=`, `/=`, `&=`, `\|=`, `^=` |

The constants and packages come together as the literals ($01–$0D), and
the binary operators in the order of their precedence table (`PRECTAB`,
`expr.s`) and their handlers (`OPTAB`), so a token number is also an
index. A keyword constant's value is its token number with a fixed
exclusive or (`docs/values.md`, "Constants").

Numbers print in a standard form, as Applesoft's do, not as they were
typed: `1.50` lists as `1.5`.

### Why tokens

An earlier version stored a parse tree in prefix order (`ADD a b`),
which is a little smaller and quicker to run, since precedence is worked
out once. Tokens won for the size of the interpreter, which matters more
than the size of programs while everything has to fit in the ROM:

* **The printer is a loop over the tokens**, adding spacing. A tree
  printer needs code for each kind of node, and code to put the binary
  operators back between their operands.
* **Checking and running are one routine.** The expression routine
  climbs precedence over the tokens and either evaluates or, with a
  "skip" count set (`SKIPN`), only checks. As an entry is typed, the
  lexer feeds it tokens and also writes them to the code, with the skip
  count set: that is the syntax check, and an error points at its place
  in the row. To run the entry, the same routine reads the tokens back
  from the code. The parser doesn't build anything, insert operators in
  front of their left operands, or count list items.
* **Skipping** an operand that isn't needed (the other side of `&&`,
  `||` and `?:`) is the same routine again, with the skip count raised.
* **Everything the person typed is kept**: parentheses, a trailing
  comma.

The cost is speed: precedence is worked out again each time an
expression runs.

### Names

A name is `T_NAME`, its length and characters, then two bytes, which
the parser fills in and the interpreter may change:

* For a **local variable**, its slot and how many functions out it is,
  found when the line is parsed (`docs/implementation.md`, "Variables
  and functions"). Finding it then needs no search.
* For a **global**, `$FF, $00` until the code first runs and finds the
  name in the global dict; then the entry's number, with $80 added to
  the high byte, and later runs use that entry without searching. The
  interpreter writes this as it runs, so the code isn't strictly
  read-only, but it never changes the meaning of the code. It is safe
  because entries are never removed from the global dict. Only uses in a
  function's code keep it for long: a line without a function runs from
  the code buffer, which the next entry replaces.
* For a **key** (after `.`) or a **method name**, the bytes are unused
  (`$FF, $00`).

While a line runs, a name is passed around as a value with tag `$08`,
pointing at its length byte, so the string routines can read it as a
short string.

### Blocks and statements

Every statement that contains other statements (`if`, `else`, both
kinds of `for`, and a function's block body) has them in braces, or is
followed by another `if`. Statements are tokens too (`T_IF`, `T_FOR`,
`T_LET` and so on). A `;` ends a statement; the lexer puts one at the
end of a row that ends with something that can end a statement, in a
block or at the top level of an entry (Go's rule), so in the code every
statement is ended by a `;` or a block's `}`.

The parser marks a block's braces `T_BLOCK` and `T_ENDBLK`, apart from a
dict's, and writes the 2 bytes after `T_BLOCK` when it reaches the end
of the block: the distance from those bytes to the `T_ENDBLK`. So a
block that isn't run (an `if` whose condition is false, a loop's body
after its last pass) is jumped over at once. Loops remember where their
condition, step or body starts on the 6502 stack, as raw addresses into
the code, and `break` and `continue` read through the rest of the body
with the skip count raised.

### Functions

A function's `(` becomes `T_FUNC`, followed by the number of its local
variables (parameters included), the number of parameters, and its
length: how far the token after the function is from the first operand
byte. So making a closure jumps over the body. Then come the parameters,
`)`, `=>` and the body, an expression or a block.

A function's code stays in the line it was typed in: a line that makes
a function is copied to the heap (as a block of bytes) before it runs,
and a closure records that block, the offset of its `T_FUNC` in it, and
its environment (`docs/values.md`). Constants (floats, strings) are in
the code too, so a string literal of more than 2 characters makes a new
heap string each time it is evaluated.

### Comments

There are none: a string on its own is the language's comment, and is
an `N_STR` like any other. When it runs from the code, `STMTS` sees
that the token after it is a `;` or a block's `}` and passes over it
without making the string. The `;` must not be the last token of an
entry typed at the prompt, whose last statement is printed. (There was
a `T_COMMENT` token, for `//` comments. They cost about 99 bytes in the
lexer, the lister and the editor, and every token read while running
tested for one. `docs/decisions.md` has why they went.)

## Running the code

The interpreter reads the tokens one at a time with `NEXT`, as the
parser did when the code was typed. Its position (`CODEP`) is a raw
address into the code, which is never the code block in the heap but a
copy that stays put while it runs: `CODEBUF` for the entry, or a
function's copy on the value stack (`docs/values.md`, "Code runs from
copies, so code blocks move").

A syntax error puts a `^` under its place in the row. Errors while
running don't say where they happened.

## Not built

* A **table of names and constants** for each function, with names
  becoming an index into it and constants moving out of the code. Names
  with their slots in the code did the job, and cost no table.
* A **cache of the precedence work**, if re-reading expressions turned
  out too slow for loops.
* **Showing where a run-time error happened**, by keeping the code
  object and offset of the token being run.
