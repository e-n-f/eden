# Syntax for a replacement language

Working notes, following on from `docs/values.md` and `docs/programs.md`.
Nothing here is implemented. Items marked **Decided** have been agreed;
the rest are proposals.

## Overall shape

**Decided:** the syntax is broadly JavaScript-like.

* Ordinary infix expressions with the usual precedence.
* `{` and `}` for blocks.
* Statements end with `;`. There is no automatic semicolon insertion in
  programs. (After a `}` that closes a block, no `;` is needed.)
* Arrow functions: `(a, b) => a + b` and `(a, b) => { … }`.
* `if`/`else`, `for (init; cond; step)`, and `for (x in collection)`.
  There is no `while` and no `do`: `for (; cond;)` and `for (;;)` cover
  them.
* `break`, `continue` and `return`. No labelled `break` or `continue`,
  and no `goto`.
* `.` reads and writes dict fields: `d.name` is the same as `d["name"]`.
* Assignment is a statement, not an expression, so `if (x = 1)` is a
  syntax error rather than a bug.
* `//` comments to the end of the line. There is no `/* */`.

**Not planned:** `switch`, classes, `this`, `new`, getters and setters,
`===`, `undefined`, labelled `break`/`continue`, `goto`,
`do`, `while`, and implicit type conversion.

## Variables and scope

**Decided:**

* `let x = 1;` creates `x` in the current function's environment, or in
  the global environment at the prompt. `let x;` created it with null,
  for a variable set later, such as a loop's, until `for (let …)` made
  that unneeded: now a `let` needs a value. Globals are declared with `let`
  like everything else; there is no exception for the prompt.
* `x = 1;` changes the nearest existing `x`: in the current function, in
  an enclosing function, or in the global environment, in that order. If
  there is no `x` anywhere along that chain, it is an error. This
  catches misspelled names.
* Scope was per function, not per block, while environments were
  dicts: a block scope would have needed a new dict each time a block
  was entered, an allocation on every pass through a loop. Since locals
  became slots found while parsing, a block's names are simply
  forgotten by the parser at its end (keeping their slots), so blocks
  and `for`'s header have their own scope inside functions, at no cost
  when running. At the prompt, the entry is parsed whole before it
  runs, as a function's body is, so a `let` in one of its blocks (or a
  `for`'s header) is a slot in an environment made for the entry; only
  a `let` at its top level, outside blocks, makes a global, in the
  global dict, which keeps growing from entry to entry.
* Declaring a name with `let` when it is already declared in the same
  scope is an error: twice in one block (or as two parameters), or, at
  the prompt, a global that already exists.

Consequences and details:

* Within a function, the duplicate-`let` check is made by the parser,
  when the function is entered, since both declarations are in the same
  function's code. At the prompt, it is made when the `let` runs.
* (Step 5) Inside a function, a name means a local only after its `let`
  in the text; before it, the name is the outer or global variable.
* Redefining a function after changing it is an ordinary assignment to
  the existing global: `f = (x) => …;`.
* Typing (or pasting) the same `let` at the prompt a second time is an
  error. The value is left as it was. A `let` that one line runs more
  than once, in a loop, isn't: the second time it just sets the
  variable.
* Whether an assignment is an error is decided when it runs, not when
  the function is entered, because globals can be declared at any time.
* A `let` inside a loop body doesn't make a fresh variable on each pass,
  so closures made inside a loop all share one variable (as with
  JavaScript's `var`, unlike its `let`).

## Built-in names

Built-ins (`os`, `hw`, `dict` and the rest) are in their own environment,
which is the parent of the global environment. It can't be changed by
programs.

**Decided:** declaring a variable with the same name as a built-in, at
any level, is an error. So a built-in can never be accidentally hidden,
which is the problem with Python's `str`, `list` and `len`. To keep this
from using up names people want for their own variables, built-ins are
grouped into a few packages, and only the package names are reserved.

## Functions

**Decided:** there is no `this`.

* A named function is a variable holding an arrow function:
  `let square = (x) => x * x;`. The function itself has no name; listing
  and editing go by the variable.
* `return` returns from the innermost function.
* A function stored in a dict can be called as `d.f(x)`; it just isn't
  told about `d`. Closures do what objects with methods would do.

## Values and operators

### null and truth

**Decided:** the empty value is spelled `null`.

**Decided:** conditions must be booleans. `if`, `for` conditions, `!`,
`&&`, `||` and `?:` accept only `true` and `false`, and anything else is
an error. `0`, `""` and `null` are neither true nor false. This
removes the class of bugs that comes from guessing what counts as false.

Since `a || b` can then no longer supply a default for a missing value,
proposal: a `??` operator, as in JavaScript: `a ?? b` is `a` unless `a`
is `null`, in which case it is `b`.

* Reading a missing dict field gives `null`.
* Reading an undefined variable is an error.

### Equality and comparison

**Decided:** one `==` (and `!=`), with no type conversion, except that
integers and floats compare as numbers.

* Numbers and strings compare by value; lists, dicts and functions by
  identity.
* Integers and floats compare easily because numbers are canonical (see
  "Dicts" in `docs/values.md`): a float that is a whole number from
  -65536 to 65535 is always stored as an inline integer. So an integer
  and a float are never equal, and `1.0 == 1` is true because `1.0` *is*
  the integer 1. Only `<`, `>`, `<=` and `>=` need to convert an integer
  to a float when the two kinds are mixed.
* Comparing values of different types (other than numbers) with `==`
  gives `false`. With `<` and the like it is an error.

### Conversions

**Decided:** no implicit conversion, so `"a" + 1` is an error.
Conversions are explicit, and are in a package rather than being global
functions, so they can't be hidden by a variable of the same name.

Proposal: a package called `to`, so a conversion reads as what it gives:

| Function | Result |
|----------|--------|
| `to.str(x)` | `x` as it would be printed (a string with quotes) |
| `to.val(s)` | the value of the expression written in `s`: `to.val(to.str(x))` copies `x` |
| `to.chr(n)` | the 1-character string with character code `n` |
| `to.code(s)` | the character code of the first character of `s` |

Output generally needs no conversions, because the console's print
function converts its arguments itself.

**Decided:** there are no built-in functions outside packages, not even
`print`. Printing is in the console package (proposed name `con`):
`con.print(a, b, …)`. At the prompt, the value of an expression is
printed anyway, which covers most interactive printing.

### Arithmetic and bitwise operators

* `/` always divides exactly (`7 / 2` is `3.5`); `%` is remainder.
  Integer division is a separate operator or function.
* `&`, `|`, `^`, `~` work on 16-bit unsigned integers,
  matching addresses and bytes.
* `&&`, `||`, `!`, and the conditional `c ? a : b`.

**Decided:** compound assignments `+=`, `-=`, `*=` and so on. They are
cheap: one node each, which finds the variable, element or field once,
applies the operator and stores the result. Finding it once matters for
`a[f()] += 1`, where `f` must only be called once.

## Literals

* **Numbers:** decimal only. Hex (`$C000`, as on the Apple II, printed
  as typed) was built and then taken out for room, to scope blocks at
  the prompt; `\xHH` in strings stays.
* **Lists:** `[1, 2, 3]`.
* **Dicts:** `{"name": "x", "two words": 2}` (a bare name as a key was
  taken out: a key is an expression, so `{k: 1}` uses `k`'s value). **Decided:** a `{` at the
  start of a statement starts a block; anywhere an expression is
  expected, it starts a dict.
* **Strings:** **Decided:** `"…"` only; there are no `'…'` strings.

## Strings

Strings hold bytes. Text is plain ASCII, with the high bit clear; the
console sets the high bit when it sends characters to the screen, as the
Apple II expects.

**Decided:** C-style backslash escapes:

| Escape | Character |
|--------|-----------|
| `\n` | end of line: carriage return, $0D |
| `\r` | carriage return, $0D (the same as `\n`) |
| `\t` | tab, $09 |
| `\a` | bell, $07 (Ctrl-G, which beeps) |
| `\e` | escape, $1B |
| `\0` | NUL, $00 |
| `\\` and `\"` | `\` and `"` |
| `\xHH` | the byte with hex value `HH` |

The Apple II, ProDOS text files and `BASIC.SYSTEM` all end lines with a
carriage return, so `\n` means a carriage return: what a program writes
with `\n` is a line ending wherever it goes on this machine, and
programs written with C or JavaScript habits work unchanged. A real line
feed (for a serial port or a file for another computer) is `\x0A`.

Indexing:

* `s[i]` gives a 1-character string. Strings are immutable, so
  `s[i] = …` is an error.
* Negative indexes count from the end (`a[-1]`), as in Python. (This was
  a proposal; step 2 does it, and `slice` takes them too, as in
  JavaScript.)

## Iteration

**Decided:** `for (x in list)` gives the list's values, not its indexes
(JavaScript would need `of`).

* A string gives its characters, as 1-character strings (which are
  inline, so this allocates nothing).
* A dict gives its keys. `d[k]` gets the value.

**Dicts are always iterated in insertion order**, including after they
grow:

* Entries are stored in the order they were added. Growing copies them
  into a bigger block in the same order, and the hash index is rebuilt
  to match.
* Deleting leaves a marker in place, which iteration skips. When the
  block is next copied, the markers are squeezed out and the remaining
  entries keep their order.
* A key that is deleted and then added again goes at the end, as in
  JavaScript and Python.

Changing a list or dict during a loop over it: the loop sees entries
added at the end and skips deleted ones, which falls out of iterating by
entry number. If the block is copied while squeezing out deleted entries,
the entry numbers change, so the loop keeps its position in a way that
survives this (for example, by counting live entries rather than
positions). The details are for the implementation.

There is no `range()`: counting loops use `for (i = 0; i < n; i += 1)`,
which allocates nothing.

## Methods

**Decided:** operations like `length` are methods on the value, not
global functions, except on dicts.

* Lists and strings have no user-named fields, so `a.length()` or
  `s.slice(1, 3)` looks the name up in a built-in method dict for the
  type, in ROM. Nothing a program does can hide these.
* **Decided:** dicts have no methods, because `.` always means "field" on
  a dict. Dict operations are functions in a built-in `dict` object, as
  JavaScript does with `Object.keys(o)`:

  ```
  dict.keys(d)      dict.has(d, k)      dict.remove(d, k)      dict.count(d)
  ```

  (Later these were all taken out, with the `dict` keyword, for room:
  assigning null removes a key, and `for (k in d)` gives the keys.)

  So `d.anything` is always a field, and iterating over a dict gives
  exactly its own entries.

Proposal: every method is called with parentheses, `a.length()`. A
JavaScript-style `a.length` would need some built-ins marked as "call
when read". Step 2 does it this way. As in JavaScript, `push` returns
the new length and `pop` of an empty list gives `null`.

## The prompt

**Decided:**

* An expression typed at the prompt prints its value, as in a
  JavaScript or Python console. There is no `?` shortcut for printing.
* The final `;` is optional at the prompt.

**Decided: an entry goes on while brackets are open.** Everything is
typed in a small editor on the screen, a row for each line, from the
first row on, so typing and deleting work the same everywhere. A line
that leaves a `(`, `[` or `{` open goes on in a new row until they close
(`docs/reference.md`). Inside a block, and at the top level of an entry,
the end of a row ends a statement when it can (Go's rule). Editing a
function that is already defined is a separate question
(`docs/programs.md`). (This was first decided against, then taken up so
that functions of more than a line can be typed at all.)

## Errors and stopping

**Decided:** `os` functions return an error value rather than raising
errors, so programs can handle missing files and the like. That removes
the main need for `try`/`catch`, which isn't planned for now.

* An error, or Ctrl-C, stops the program and returns to the prompt with
  the environments intact, so the person can look at variables, as with
  Applesoft's `CONT`. Whether execution can resume depends on the
  interpreter's state being kept.
