# Syntax for a replacement language

Working notes, following on from `docs/values.md` and `docs/programs.md`.
Nothing here is implemented. Items marked **Decided** are the user's
choices; the rest are proposals.

## Overall shape

**Decided:** the syntax is broadly JavaScript-like.

* Ordinary infix expressions with the usual precedence.
* `{` and `}` for blocks.
* Statements end with `;`. There is no automatic semicolon insertion.
  (After a `}` that closes a block, no `;` is needed.)
* Arrow functions: `(a, b) => a + b` and `(a, b) => { … }`.
* `if`/`else`, `for (init; cond; step)`, and `for (x in collection)`.
  There is no `while` and no `do`: `for (; cond;)` and `for (;;)` cover
  them.
* `.` reads and writes dict fields: `d.name` is the same as `d["name"]`.

## Iteration

**Decided:** `for (x in list)` gives the list's values, not its indexes
(JavaScript would need `of`).

Proposed for the other types:

* A string gives its characters, as 1-character strings (which are
  inline, so this allocates nothing).
* A dict gives its keys, in insertion order. `d[k]` gets the value.
  Deleted entries are skipped.
* Changing a list or dict while iterating over it: the loop sees entries
  added at the end, and skips deleted ones, which falls out naturally from
  iterating by entry number.

There is no `range()`: counting loops use `for (i = 0; i < n; i += 1)`,
which allocates nothing.

## Methods, and the problem with dicts

**Decided:** operations like `length` are methods on the value, not
global functions.

For lists and strings there is no conflict: they have no user-named
fields, so `a.length()` or `s.slice(1, 3)` looks the name up in a
built-in method dict for the type, in ROM.

Dicts are the problem, because `.` already means "field". If dicts had
methods too, a dict with a `keys` field (perhaps from data read from a
file) would hide the `keys` method, and iterating over a dict would have
to decide whether to include methods.

**Proposal:** dicts have no methods. Dict operations are functions in a
built-in `dict` object, as JavaScript does with `Object.keys(o)`:

```
dict.keys(d)      dict.has(d, k)      dict.remove(d, k)      dict.count(d)
```

So `d.anything` is always a field and nothing a program stores in a dict
can clash with a built-in name.

**Methods on numbers:** probably none; conversions such as
`str(n)` and `num(s)` are global functions, or methods on strings
(`s.num()`).

**Properties versus methods:** JavaScript has `a.length` without
parentheses. Supporting that means marking some built-in bindings as
"call when read". Proposal: everything is a method call with
parentheses, `a.length()`, at least to begin with.

## Things not yet covered

These are the questions the syntax still has to answer, with proposals.

### Declaring variables, and scope

With environments as dicts, the question is what `x = 1` does when there
is no `x` yet.

* **Proposal:** `let x = 1;` creates `x` in the current function's
  environment. `x = 1;` changes the nearest existing `x`, looking
  outward, and is an error if there is none, which catches typos.
* At the prompt, `x = 1;` with no existing `x` creates a global, so
  interactive use doesn't need `let`.
* Scope is per function, not per block. A block scope would need a new
  dict on every entry to a block, which costs an allocation per loop
  pass.
* A `let` inside a loop body therefore doesn't make a fresh variable on
  each pass. Closures made inside a loop all see the same variable,
  as with JavaScript's `var` (but unlike its `let`).

### Functions and `this`

* A named function is just a variable holding an arrow function:
  `let square = (x) => x * x;`. The function itself has no name; listing
  and editing go by the variable.
* `return` returns from the innermost function.
* **Proposal:** no `this`. Arrow functions in JavaScript don't bind
  `this` either, and closures can do what objects with methods would do.
  A function stored in a dict can still be called as `d.f(x)`; it just
  isn't told about `d`.

### Values and operators

* **nil:** spelled `null` or `nil`; there is only one (JavaScript has two,
  `null` and `undefined`).
* **Reading a missing dict field** gives `nil`. **Reading an undefined
  variable** is an error.
* **Truth:** only `false` and `nil` are false. `0` and `""` are true, as
  in Lua and Ruby, which avoids JavaScript's surprises. Alternative:
  require `if` conditions to be booleans.
* **Equality:** one `==` (and `!=`), with no type conversion. Numbers and
  strings compare by value; lists, dicts and functions by identity.
  JavaScript's `===` isn't needed.
* **No implicit conversion.** `"a" + 1` is an error, not `"a1"`; use
  `"a" + str(1)`. This needs a convenient way to print several values
  (below).
* **Arithmetic:** `/` always divides exactly (`7 / 2` is `3.5`); `%` is
  remainder; integer division is a separate operator or function.
* **Bitwise operators** (`&`, `|`, `^`, `~`, `<<`, `>>`) matter for
  hardware work. They work on 16-bit unsigned integers, matching
  addresses and bytes.
* `&&`, `||`, `!`, the conditional `c ? a : b`, and the compound
  assignments `+=`, `-=` and so on. Proposal: `++` and `--` only as
  statements, if at all.
* **Assignment is a statement, not an expression**, so
  `if (x = 1)` is a syntax error rather than a bug.

### Literals

* **Lists:** `[1, 2, 3]`. **Dicts:** `{name: "x", "two words": 2}`. A
  `{` at the start of a statement starts a block; anywhere an expression
  is expected, it starts a dict.
* **Strings:** `"…"`, with backslash escapes. Proposal: `'…'` as well,
  as in JavaScript, since quotes inside strings are otherwise awkward.
* **Hex:** `0xC000` as in JavaScript, or `$C000` as on the Apple II, or
  both. (`$` is allowed in JavaScript names, but needn't be here.) The
  printer keeps whichever form was typed.
* **Comments:** `//` to the end of the line. Proposal: no `/* */`, since
  comments inside expressions aren't planned (see `docs/programs.md`).

### Strings

* `s[i]` gives a 1-character string. Strings are immutable, so
  `s[i] = …` is an error.
* Character codes: `s.code(i)` and a global `chr(n)`, or similar.
* Proposal: negative indexes count from the end (`a[-1]`), as in Python.

### The prompt

* An expression typed at the prompt prints its value, as in a
  JavaScript or Python console, so a separate `print` is rarely needed
  interactively.
* Proposal: the final `;` is optional at the prompt.
* Printing in programs needs something short, because it is the most
  common statement: a global `print(a, b, …)` that takes any values and
  converts them. (Applesoft's `?` for `PRINT` could even survive at the
  prompt.)

### Errors and stopping

* An error, or Ctrl-C, stops the program and returns to the prompt with
  the environments intact, so the person can look at variables, as with
  Applesoft's `CONT`. Whether execution can resume depends on the
  interpreter's state being kept.
* Proposal: no `try`/`catch` at first. `os` functions return an error
  value (or `nil`) rather than raising errors, so programs can handle
  missing files and the like. `try`/`catch` can be added later.

### Not planned

`switch`, classes, `this`, `new`, labelled `break`, getters and setters,
`do`, `while`, block scope, `===`, `undefined`, and implicit type
conversion.
