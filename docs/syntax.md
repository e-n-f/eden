# Syntax, and why

The reasons for the shape of Eden's language. `docs/reference.md` says
exactly what the language does; this says why it does it that way, and
notes the ideas that were tried or proposed and then dropped.

## Overall shape

The syntax is broadly JavaScript's:

* Ordinary infix expressions with the usual precedence.
* `{` and `}` for blocks.
* Statements end with `;`, or with the end of a row when it can end one
  (Go's rule, below). After a `}` that closes a block, no `;` is needed.
* Arrow functions: `(a, b) => a + b` and `(a, b) => { … }`.
* `if`/`else`, `for (init; cond; step)`, and `for (x in collection)`.
  There is no `while` and no `do`: `for (; cond;)` and `for (;;)` cover
  them.
* `break`, `continue` and `return`. No labelled `break` or `continue`,
  and no `goto`.
* `.` reads and writes dict fields: `d.name` is the same as `d["name"]`.
* Assignment is a statement, not an expression, so `if (x = 1)` is a
  syntax error rather than a bug.
* No comments: a string on its own does their work
  (`"why this works"`), and costs nothing at run time. `//` comments
  were built and then taken out (`docs/decisions.md`).

Not wanted: `switch`, classes, `this`, `new`, getters and setters,
`===`, `undefined`, `do`, `while`, and implicit type conversion.

## Rows and statements

Everything is typed in a small editor on the screen, a row for each
line. An entry goes on in a new row while a `(`, `[` or `{` is open.
Inside a block, and at the top level of an entry, the end of a row ends
a statement when the row ends with something that can end one (a name,
a literal, `)`, `]`, `}`, `return`, `break` or `continue`), as in Go;
inside `(`, `[` and a dict's `{`, it is only a space. So a list, a dict
or a call can be spread over rows, and the rows of a block read like
statements without `;`. (Multi-line entries were first decided against,
then taken up so that functions of more than a row could be typed at
all.)

A `{` starts a block after `)`, `=>`, `else`, `;`, `{` or `}`, or at the
start of a statement; anywhere else it starts a dict. So a dict literal
can't start a statement: `({"a": 1})` shows one at the prompt.

## Variables and scope

* `let x = 1` declares `x`: a local in a function, or a global at the
  top level of an entry at the prompt. Globals are declared with `let`
  like everything else. A `let` needs a value (`let x = null` for one
  set later): `let x;` was allowed, until `for (let …)` made it
  unneeded.
* `x = 1` changes the nearest existing `x`: a local of this function or
  an enclosing one, or the global. If there is no `x` anywhere, it is an
  error. This catches misspelled names. Whether a global exists is
  decided when the assignment runs, since globals can be declared at any
  time.
* **Blocks have their own scope.** A `let` in a block, or in a `for`'s
  header, is known only until the block ends, and may hide one of the
  same name outside. Since locals are slots that the parser finds, the
  parser only has to forget a block's names at its end (keeping their
  slots), so block scope costs nothing when the code runs. At the
  prompt, an entry is parsed whole before it runs, as a function's body
  is, so a `let` in one of its blocks is a slot in an environment made
  for the entry; only a `let` at its top level makes a global. (Scope
  was per function while environments were to be dicts, when a block
  scope would have meant a new dict on every pass through a loop.)
* Declaring a name twice in the same scope is a `dup name` error:
  twice in one block or function (found when it is parsed), or, at the
  prompt, a global that already existed when the entry started. A `let`
  that one entry runs again, in a loop, just sets the variable again.
* Inside a function, a name means a local only after its `let` in the
  text; before it, the name is the outer or global variable.
* Redefining a function after changing it is an ordinary assignment to
  the existing global: `f = (x) => …`. Ctrl-E writes it that way.
* A `let` inside a loop body doesn't make a fresh variable on each pass,
  so closures made inside a loop all share one variable (as with
  JavaScript's `var`, unlike its `let`).

## Built-in names

All built-in functions are in packages: `con`, `hw`, `to` and `math` in
the ROM, and `os`, `gr` and the rest of `math` from EDEN.SYSTEM. A
package name is a keyword, so declaring a variable with that name is a
syntax error, and a built-in can never be hidden by accident, which is
the problem with Python's `str`, `list` and `len`. Grouping the
built-ins into a few packages keeps this from using up names people
want for their own variables: only the package names are reserved.

There are no built-in functions outside packages, not even `print`.
Printing is `con.print(a, b, …)`, which converts its arguments itself;
at the prompt, the value of an expression is printed anyway, which
covers most interactive printing.

(The plan was a dict of built-ins that would be the parent of the
global environment. Packages as keywords whose values are constants
need no dicts at all.)

## Functions

There is no `this`.

* A named function is a variable holding an arrow function:
  `let square = (x) => x * x`. The function itself has no name; listing
  and editing go by the variable.
* `me` is the function running, so a function can call itself, or pass
  itself on, without knowing what it is called: one loaded from a file
  into some other name (`os.load`), or called with none (`os.run`),
  still works. (HyperTalk's
  `me` was the object whose script ran; here, a function is the
  object.) It is a local of every function rather than a keyword: that
  costs no lexer, evaluator or lister code, which the ROM had no room
  for, and outside a function the name is free.
* A one-parameter function still needs its parentheses (`(x) => x`),
  and its parameters and `=>` must be on one row: the lexer decides
  whether a `(` starts a function by looking ahead in the row.
* `return` returns from the innermost function.
* A function stored in a dict can be called as `d.f(x)`; it just isn't
  told about `d`. Closures do what objects with methods would do.
* A dict with no field `f` but a `"class"` field: `d.f(x)` is
  `d.class.f(d, x)`, so a dict of functions taking the object first acts
  as a class, and a package can be a class too (graphics contexts have
  `gr` as theirs).

## Values and operators

### null and truth

The empty value is spelled `null`.

Conditions must be booleans. `if`, `for` conditions, `!`, `&&`, `||` and
`?:` accept only `true` and `false`, and anything else is a type error.
`0`, `""` and `null` are neither true nor false. This removes the class
of bugs that comes from guessing what counts as false.

* Reading a missing dict key gives `null`.
* Reading a variable that was never declared is an error.

(Since `a || b` can't supply a default for a missing value, there was a
`??` operator, as in JavaScript; it was taken out to make room for
faster block skipping. `a == null ? b : a` does its work.)

### Equality and comparison

One `==` (and `!=`), with no type conversion.

* Numbers and strings compare by value; lists, dicts and functions by
  identity.
* Numbers are canonical (`docs/values.md`): a float that is a whole
  number from −65536 to 65535 is always an integer. So `1.0 == 1` is
  true because `1.0` *is* the integer 1, and only `<`, `>`, `<=` and
  `>=` need to convert an integer to a float when the kinds are mixed.
* Comparing values of different types with `==` gives `false`. With `<`
  and the like it is a type error; strings compare by character code.

### Conversions

There is no implicit conversion, so `"a" + 1` is a type error.
Conversions are explicit, in the `to` package, so a conversion reads as
what it gives: `to.str(x)`, `to.val(s)`, `to.chr(n)`, `to.code(s)`.
`to.str` writes a value as the prompt prints it, and `to.val` reads
that back, so between them they are a text form for saving values,
functions included.

(`to.num` and `to.int` were taken out for room: `to.val` reads a number,
and `math.floor` and `math.ceil` round.)

### Arithmetic and bitwise operators

* `/` divides exactly (`7 / 2` is `3.5`).
* `&`, `|`, `^` and `~` work on integers, signed as in JavaScript
  (`~5` is -6, `-1 & 255` is 255), and on nothing else. They do the
  same thing to every byte of the integer's two's complement, so they
  can't leave the integer range. (They were unsigned, on the low 16
  bits, until signed turned out 8 bytes cheaper: masks for addresses
  and bytes give the same answers either way.)
* `&&`, `||`, `!`, and the conditional `c ? a : b`.
* Compound assignments `+=`, `-=`, `*=`, `/=`, `&=`, `|=` and `^=`, which
  find the variable, element or field once, apply the operator and
  store the result: that matters for `a[f()] += 1`, where `f` must only
  be called once. There are no `++` and `--`: write `x += 1`. (They
  were built as statements that the lexer read as `+= 1` and `-= 1`,
  so a function listed them that way, not as they were typed. They
  were taken out for that, and saved 20 bytes.)

(`%`, `<<` and `>>` were built and then taken out for room. Write
`a - b * math.floor(a / b)` for `%`, or use `math.mod` in Extended Eden,
and multiply or divide by a power of 2 for the shifts.)

## Literals

* **Numbers:** decimal only. Hex (`$C000`, as on the Apple II) was built
  and then taken out for room; `\xHH` in strings stays.
* **Lists:** `[1, 2, 3]`, with an optional trailing comma.
* **Dicts:** `{"name": "x", "two words": 2, 7: true}`. A key is an
  expression like any other, so `{k: 1}` uses `k`'s value and a string
  key needs its quotes. (A bare name as a string key, `{name: "x"}`,
  was taken out when `for` in dict literals needed keys to be
  expressions.)
* **`for` in a list or dict literal**, as in Dart:
  `[for (let x in l) if (x > 0) x * x]` and `{for (let k in l) k: 0}`.
  This took the place of `%`, which went for room.
* **Strings:** `"…"` only; there are no `'…'` strings.

## Strings

Strings hold bytes. Text is plain ASCII, with the high bit clear; the
console sets the high bit when it sends characters to the screen, as the
Apple II expects.

C-style backslash escapes:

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
* Negative indexes count from the end (`a[-1]`), as in Python.

## Iteration

`for (x in list)` gives the list's values, not its indexes (JavaScript
would need `of`).

* A string gives its characters, as 1-character strings (which are
  inline, so this allocates nothing).
* A dict gives its keys, in the order they were added. `d[k]` gets the
  value.

The loop goes by position, counted afresh each pass, so it sees values
added at the end during the loop. Removing a dict's key moves its last
entry into the removed one's place, so removing the current key during
`for (k in d)` skips the key moved there; to remove keys as you go,
first put them in a list. (The plan was for removed entries to leave a
marker, keeping the order and the positions; moving the last entry was
smaller and faster.)

There is no `range()`, but `for (let i in n)` counts from 0 up to
`n - 1`, and `for (let i in b, n)` from `b`. The same `b` before a
list, string or dict, `for (x in b, c)`, skips its first `b` values,
characters or keys: `b` is where the loop's position starts, and for a
count the position is the value. Neither allocates anything, and the count is
about five times faster than `for (let i = 0; i < n; i += 1)` for an
empty body. With a list literal they take the place of `slice`:
`[for (let x in 1, l) x]` is all of `l` but its first element.

## Methods

Operations like `length` are methods on the value, not global
functions: `a.length()`, `l.join()`. Lists and strings have no
fields of their own, so the name is looked up in a table in ROM, and
nothing a program does can hide these. Every method is called with
parentheses; `a.length` would need some built-ins marked "call when
read". As in JavaScript, `push` returns the new length and `pop` of an
empty list gives `null`.

Dicts have no methods, because `.` always means a field on a dict, so
`d.anything` is always a field and iterating over a dict gives exactly
its own entries. (A call `d.f()` with no field `f` goes to the dict's
`"class"`, if it has one: see "Classes" in the reference.) Assigning null to a key removes it, so a dict never
holds null and `d.k != null` tests for a key; `for (k in d)` gives the
keys. (A `dict` package, with `keys`, `count`, `has` and `remove`, was
built and then taken out for room.)

## The prompt

* An expression typed at the prompt prints its value, as in a
  JavaScript or Python console, unless it is null. There is no `?`
  shortcut for printing.
* The final `;` is not needed.

## Errors and stopping

An error stops the program and returns to the prompt with the
variables intact, so the person can look at them. There is no `try` or
`catch`.

`os` functions that fail are errors, unless the call gives a fallback
value, one more argument, which the function then gives instead, with
`os.error()` saying why. That handles missing files and the like
without `try`. (The plan was for `os` functions to give an error value;
but then a mistyped name at the prompt failed in silence.)

Ctrl-C stops a running program with a `break` error, and Ctrl-Reset
returns to the prompt; both keep the variables. Not built: continuing
after a stop, as with Applesoft's `CONT`.
