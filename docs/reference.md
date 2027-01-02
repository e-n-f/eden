# Eden: reference

This describes the language as it is built now. `docs/syntax.md` gives the reasons for
its choices, and `docs/implementation.md` how it works inside.

Eden comes in three forms:

- **Eden** is in the ROM, in place of Applesoft, and is there whenever the machine
  starts without booting a disk: the language, its editor, and the packages `con`,
  `hw`, `to` and a small `math`. The sections before
  "Extended Eden" describe this (with Extended Eden's smaller heap under "Memory").
- **Extended Eden** is Eden with EDEN.SYSTEM loaded from its ProDOS disk (`make
  disk`), which adds the packages `os` (files) and `gr` (lo-res and hi-res graphics), and the
  rest of `math`. It takes about 8K of the heap for itself and ProDOS, and a hi-res page that
  `gr` draws on takes 8K more while it is in use. See "Extended Eden" below.
- **The RAM build** is Extended Eden for a stock Enhanced //e or //c with 128K, or a
  IIgs, with no new ROM: its disk (`make ram`) loads the whole language into the aux language
  card, and keeps the heap in aux memory. It has the same language and packages as
  Extended Eden, and more room: about 36K of heap, which hi-res pages and open files
  don't take from. See "The RAM build" below.

A program that uses only the first works in all three, and one that uses Extended
Eden's packages works in the RAM build too. In plain Eden, a function of `os` or
`gr`, or of `math` beyond the ROM's, is an unknown name error.

Byte counts are the ROM a feature costs, from the assembler listing, to help decide
what to cut. The ROM language is about 12,000 bytes, in $D000–$F7FF, the internal $Cxxx
ROM and the Monitor's free blocks; about 350 bytes are free, in pieces (282 of them in
$D000–$F7FF). EDEN.SYSTEM is in
RAM, so its size doesn't count against that.

## The prompt

You type at the `>` prompt in a small editor on the screen. There is no stored program:
an entry runs as soon as you press Return on its last row, unless a `(`, `[` or `{` is
still open. Then the entry goes on in a new row, with a `+` at its start, until the
brackets close:

```
>let sum = (l) => {
+  let s = 0
+  for (let x in l) { s += x }
+  return s
+}
```

In the editor:

- Typing inserts at the cursor. The arrow keys move it, within the entry's rows. Down
  arrow on the last row moves it to the end of the row's text, ready for Return.
- Delete deletes the character before the cursor. At the start of a row, it joins the
  row to the one above, without its indent and with a space between; if the two don't
  fit in one row, it beeps. So Delete at the start of an empty row removes it.
- Return with the cursor after the end of the last row runs the entry if its brackets
  are closed. If they aren't, it starts a new row, indented two spaces for each bracket
  still open. Return on an empty entry only gives a new prompt.
- Return anywhere else splits the row at the cursor: what is after the cursor goes on a
  new row below, indented two spaces for each bracket open before it (not counting
  brackets in strings), and one level less if it starts with a closing
  bracket. With nothing after the cursor, that is a new empty row. The rows below
  move down (on a full screen, the last goes below it); only on the screen's bottom
  row does the screen scroll up instead.
- Tab indents the cursor's row as Return would have: two spaces for each bracket open
  before it, one level less if it starts with a closing bracket. The cursor goes to the
  start of its text.
- `}` typed with only spaces before it in its row does the same, for the row it then
  starts: so after Return, typing `}` moves it out a level. After other text, or in
  the row's first column, `}` is typed as any character is.
- A syntax error shows its message and puts the cursor where the error was found, to
  fix it and press Return at the end of the last row again.
- Up arrow on the screen's top row scrolls the entry down, to show the row above it
  if the entry goes on above the screen; on the entry's first row it only beeps: there
  is no recall of earlier entries (Ctrl-E, below, brings back a function to edit).
  Down arrow likewise scrolls up rows below the screen.
- Ctrl-E, when the entry is one row holding only a name or names joined by `.` (`f`,
  `d.f`), runs it, then puts ` = ` and its value after it, to edit and run again: type a
  function's name and press Ctrl-E, and the entry becomes `f = (x) => …`, with
  the function's code on as many rows as it needs. The code is listed the way the
  prompt prints a function (below): a statement to a row, indented. A function longer
  than the screen scrolls,
  with its first rows above the screen. Its rows are broken as the prompt breaks them
  (a long list after a `,`, a long string into pieces joined by `+`: "Values", above),
  each starting with `+`, and Return runs them back as they were. If a row
  doesn't fit even so (a name too long for what is left), or the code is
  too long (below), Ctrl-E beeps and leaves it printed, with a new prompt below.
  In any other entry, Ctrl-E only beeps.
- Ctrl-X abandons the entry, as Ctrl-Reset does. After a syntax error, the message
  stays on the screen, and the new prompt goes below it.
- Each row is a line, of up to 38 characters. Typing in a full row wraps it: what
  follows its last `,`, `;`, `(`, `[` or `{`, or operator followed by a space (`+ `,
  `== `, `=> `), goes on a new row below, indented as Return would indent it, and the
  typing goes on there (or stays where it was, if the cursor was before that). None
  of these count in a string, or as the row's last character. With none of them in
  the row, typing in it beeps (as in `1+2+3+…` written without spaces): split a long
  line over rows yourself, after an operator or between statements. (A row isn't
  wrapped anywhere else, as the end of a row can end a statement.) A space typed in
  the row's last column fills it too: the next character wraps the row, so that the
  space stays, between the words it separates.
- The editor works in 40 columns, or in 80 after `con.text(80)` (below), with rows as
  wide as the screen. It keeps the entry's last row above the bottom of the
  screen, scrolling up as rows are added. An entry can be longer than the screen: the
  rows scrolled off it are kept in the free memory above the heap, 80 bytes for each
  row on the screen or off it (160 in 80 columns), up to 120 rows. With no room for another row, Return
  beeps.

How the rows read:

- The rows of an entry, and the lines inside a block, are like statements in a block:
  the end of a row ends a statement, as `;` does, when the row ends with something that
  can end one: a name, a literal, `)`, `]`, `}`, `return`, `break` or `continue`. A row
  that ends with an operator, `,`, `=>` or an opening bracket goes on to the next row.
  (This is Go's rule.)
- Inside `(`, `[` and a dict's `{`, the end of a row is only a space, so a list, a dict
  or a function call can be spread over rows.
- So `} else {` must be on one row, and `return` followed by a row with a value
  returns null. A `{` starts a block after `)`, `=>`, `else`, `;`, `{` or `}`, or at the
  start; otherwise it starts a dict.
- A function's parameters and its `=>` must be on one row.

At the prompt:

- Statements are separated by `;`.
- If the last statement is an expression (not an assignment), its value is printed,
  unless it is `null`. Values of earlier statements are not printed.
- There are no comments: write a string on its own instead (`"why this works"`). When a
  function or a loop runs it again, a string statement on its own is passed over, so it
  makes nothing on the heap. At the prompt, a string that is the last statement is
  printed, as any value is. `//` is a syntax error.
- An error prints `?` and its message and abandons the entry. A syntax error also
  prints a `^` under the place it was found, and goes back to the editor (above).
- Ctrl-C stops a running program with a break error. Variables keep the values it
  gave them. Ctrl-Reset returns to the prompt.

## Values

| Type | Literals | Prints as |
|---|---|---|
| integer | `42` (decimal only) | `42` |
| float | `1.5`, `.5`, `1e10` | 6 digits: `0.333333`, `1E+10`, `1E-05` |
| string | `"hi\n"` | with quotes and escapes: `"hi\n"` |
| boolean | `true`, `false` | `true`, `false` |
| null | `null` | `null` |
| list | `[1, "a", [2]]` | `[1, "a", [2]]` |
| dict | `{"a": 1, "b c": 2, 7: true}` | as written (`{}` if empty); on rows of its own as a list is (below) |
| function | `(x) => x * 2` | its own text: `(x) => x * 2`, with rows broken to fit (below) |

**Numbers.** Integers run from -65536 to 65535. A result outside that range, or a
division that isn't whole, becomes a float, so `7/2` is `3.5` and `6/2` is `3`. Floats
that come out whole become integers again. Floats are Wozniak's 4-byte format: about 6½
significant digits, from about 1E-38 to 1E+38. A result too large is an `?overflow
error`; one too small is 0. They print with 6 digits, in plain form from 0.0001 to
999999 and as `d.dddddE±XX` otherwise; whole numbers below 8,388,608 print in full. A
literal keeps its first 6 or 7 digits and rounds on the next one, so `985788.6898`
reads as `985789` and `8388607` as `8388610`; a literal too large is an overflow error, and
one too small is 0. The number functions are in the `math`
package (below); `sin`, `log`, `exp` and the rest come with Extended Eden.

**Strings** hold up to 65,535 characters; a literal holds up to 255. Escapes: `\n` and
`\r` (both Return), `\t`, `\a`, `\e`, `\0`, `\\`, `\"`, `\xHH`. Strings are immutable.

**Lists and dicts** may have a trailing comma. A list holds up to about 8,000 values.

**`for` in a list or dict literal** builds a list or dict from a loop, as in Dart: an element may be a
`for`, with either kind of header, whose body is an element in place of a block. Each
pass adds that element; an `if` (with an optional `else`) before it chooses whether to
add it, or what:

```
[for (let x in l) x * x]
[for (let x in l) if (x > 0) x]
[0, for (let i = 1; i < 4; i += 1) i, 9]      → [0, 1, 2, 3, 9]
[for (let r in m) [for (let x in r) -x]]
[for (let i in 2, 5) l[i]]                → l[2], l[3] and l[4]
[for (let c in 1, s) c].join()            → s but its first character
```

A range and `join` stand in for slicing: `[for (let x in b, l) x]` is a list's
elements from `b` on, and `[for (let i in b, e) s[i]].join()` a string's characters
from `b` up to `e` (in Extended Eden, `s.slice(b, e)`).

A dict literal may have a `for` too, whose body is a key and value:

```
let squares = {for (let x in l) x: x * x}
let pos = {"zero": 0, for (let k in d) if (d[k] > 0) k: d[k]}
```

As in a `for` statement, the variable needs `let` (or must exist), and is known only in
the loop. A `{` after the header starts a block, so a dict element needs parentheses:
`[for (let k in ks) ({"key": k})]`. A `for` statement still needs a block for its body,
and a statement that starts with `{` is a block, so a dict literal can't start a
statement: `let d = {for …}` works, a bare `{for …}` at the prompt doesn't.
Dict keys may be any value, and a key is an expression like any other, so a string
key needs its quotes: `{"a": 1}`, while `{k: 1}` uses the value of `k`. Dicts keep
their keys in the order added, except that removing a key moves the last key into its
place. Lists and dicts print by the same rules. An item of a list, or an entry of a
dict, whose value is itself a list, a dict or a function starts a new row (the first too, right
after the `[` or `{`), indented two spaces for each bracket open; other items stay on
the row. A list or dict that takes more than one row ends with its `]` or `}` on a row
of its own:

```
>[1, {"a": 2, "b": [3]}]
[1,
  {"a": 2,
    "b": [3]
  }
]
```

 A `{` at the start of a statement opens a block, so
write `({"a": 1})` to show a dict literal there.

The same rules break every printed row that would be too long: at the prompt, by
`con.print`, for Ctrl-E's editing, and in what `to.str` and `os.save` write. A row is 40
columns on the screen (80 after `con.text(80)`), and 255 characters in `to.str`'s and `os.save`'s text, as
`to.val` reads rows of up to 255. A list's or a dict's row breaks after a `,` when its
next item (in a dict, the key and its value) doesn't fit on the row, onto a row indented
two spaces for each bracket open; and then the `]` goes on a row of its own. A long
string goes on onto the next row as `"…" +` and `"…"` when fewer than 8 columns are
left, if the rest of it doesn't fit, which reads back as the same string. A function's
code breaks the same way as a list, where what comes before the next place to break
doesn't fit (below). (In `to.str`'s rows of 255, an item with 64 columns or more left
isn't measured, for speed: if it is longer, it breaks its own rows, as only a list, a
dict, a string or code can be that long.) The end of a row inside brackets, or after a `+`, reads back as a space, so
everything printed reads back as it was:

```
>[for (let i in 12) i * 1111]
[0, 1111, 2222, 3333, 4444,
  5555, 6666, 7777, 8888, 9999,
  11110, 12221
]
```

## Operators

From tightest to loosest:

| Precedence | Operators | Notes |
|---|---|---|
| unary | `-x` `!x` `~x` | `!` needs a boolean; `~x` is `-x - 1`, so `~5` is -6 |
| 12 | `*` `/` | there is no `%`: write `a - b * math.floor(a / b)`, or `math.mod(a, b)` in Extended Eden |
| 11 | `+` `-` | `+` also joins two strings |
| 9 | `<` `>` `<=` `>=` | numbers, or strings (by character code) |
| 8 | `==` `!=` | |
| 7 | `&` | bitwise, on integers, which are signed (17-bit two's complement), as in JavaScript: `-1 & 255` is 255, `-1 \| 0` is -1. Anything else, a float included, is a type error |
| 6 | `^` | bitwise exclusive or |
| 5 | `\|` | bitwise or |
| 4 | `&&` | booleans only; right side only if needed |
| 3 | `\|\|` | booleans only; right side only if needed |
| 1 | `c ? a : b` | `c` must be a boolean |

There is no conversion between types: `"a" + 1`, `[1] + [2]`, `"ab" * 2` and `1 && 2`
are type errors. `==` is true for equal numbers (`1 == 1.0`) and equal strings; lists,
dicts and functions are equal only if they are the same object. Values of different
types are never equal (`1 == "1"` is false).

**Indexing:** `a[i]` for lists and strings, `d[k]` or `d.k` for dicts. A negative index
counts from the end (`"abc"[-1]` is `"c"`); an index past the end is a bad index
error. A missing dict key gives null, and assigning null to a key removes it (assigning
null to a missing key adds nothing), so a dict never holds a null value. Removing the
current key during `for (k in d)` skips the next one: to remove keys as you go, first
put them in a list (`let ks = [for (let k in d) k]`) and loop over that. Indexing a
string gives a one-character string.

## Statements

| Statement | Meaning |
|---|---|
| `expr` | evaluates; the line's last one is printed |
| `let x = expr` | declares a variable (it needs a value: `let x = null`) |
| `x = expr` | assigns to a variable, element or field |
| `x op= expr` | `+= -= *= /= &= \|= ^=` |
| `if (c) { … }` | with optional `else { … }` or `else if …` |
| `for (init; cond; step) { … }` | every part optional; `cond` must be boolean |
| `for (x in c) { … }` | over a list's values, a string's characters or a dict's keys; `let x` also allowed |
| `for (x in n) { … }` | counts: `x` is 0, 1, … up to `n - 1` (`n` a whole number) |
| `for (x in b, n) { … }` | counts from `b`: `x` is `b`, `b + 1`, … up to `n - 1` |
| `for (x in b, c) { … }` | as `for (x in c)`, but from position `b` to the end: it skips the first `b` values, characters or keys |
| `for (n) { … }` | any of the four above without `x in`: `for (10)` runs the body 10 times, `for (2, 10)` 8 times, `for (l)` once for each of `l`'s values |
| `break`, `continue` | in a loop |
| `return expr` | in a function; `return` alone returns null |
| `{ … }` | a block |

The two forms with `b` are one rule: `for (x in c)` keeps a position, from 0 up to
`c`'s length, and `b` is where it starts instead of 0. For a count, the position is
the value, so that is a range; for a list, a string or a dict, it skips the start.
There is no form that stops before the end: count over the positions you want
instead (`for (i in b, e)` with `l[i]` or `s[i]`). A `b` at or past the end runs
nothing, and so does a negative one (it doesn't count from the end); a `b` that isn't
a whole number is a type error.

Bodies of `if`, `else` and `for` must be blocks in braces, or another `if` (so
`else if` works, as does `for (x in l) if (x > 0) { … }`); in a list or dict literal
the body may also be an element (see "`for` in a list or dict literal"). Assignment is a statement,
not an expression: `a = b = 1` is a syntax error, and so is `let a, b`.

## Variables

Variables declared at the prompt are global. They survive errors and Ctrl-Reset;
only a cold start clears them.
Declaring one twice is a dup name error. Only a `let` at the top level of an
entry, outside any block, makes a global. At the prompt, outside any function, assigning
a name that doesn't exist makes it a global too, without a `let`, even in a block:
`n = 5`. Nothing else does: anything else with a name that doesn't exist (`n += 1`,
`n.x = 1`, reading it, `for (n in …)`, or assigning it in a function, or in what
`to.val` and `os.load` read) is still an unknown name error. Inside a function, `let` and parameters are
local, and a local must be declared before it is used. A `let` in a block, or in a
`for`'s header, at the prompt or in a function, is only known until the block or loop
ends, and may hide a variable of the same name outside it; twice in one block is a
dup name error. So `for (let i = 0; …)` at the prompt leaves no `i` behind, and
can be typed again; to create a global inside a block at the prompt, assign it
there without `let` (in a function, it must be declared first, at the top level of an entry). A closure made in the block keeps it. A
loop's passes share the one variable (in JavaScript each pass has its own), so closures
made in a loop all see its last value. Using a name that exists nowhere is an unknown
name error. A `let` run again by a loop sets the variable again.

## Functions

`(a, b) => expr` returns the expression's value; `(a, b) => { … }` runs a block and
returns what `return` gives, or null. A one-parameter function still needs the
parentheses: `x => x` is a syntax error. Functions are values: store them in variables, lists or dict fields. They
are closures: they keep the variables of the functions they were made in. They may be
recursive. Calling with the wrong number of arguments is an arg count error.

**`me`** is the function running, whatever it is called, or if it has no name:
`(n) => n < 2 ? 1 : n * me(n - 1)` works under any name it is given, and can pass
itself on as a value. In a function made inside another, `me` is the inner one. It is
a local of every function, declared before the parameters, so a parameter can't be
called `me` (a dup name error); a `let me` in the body hides it. Outside any function
it is an ordinary name.
`d.f(x)` calls the function in field `f` of `d`, which isn't told about `d`.

**Classes.** If `d` has no field `f` but has a field `"class"`, `d.f(x)` is
`d.class.f(d, x)`: `d` is passed as the first argument. A class that is a dict is
searched the same way, so its own `"class"` is tried next if it has no `f` (a class
that leads back to itself looks for ever). A class may also be a package:
`{"class": math}` makes `d.sqrt()` `math.sqrt(d)`; graphics contexts are made this
way (`g.hplot(x, y)`). No `f` and no class is an unknown name error.

```
let point = {"len": (p) => math.sqrt(p.x * p.x + p.y * p.y),
  "scale": (p, k) => { p.x = p.x * k; p.y = p.y * k }}
let p = {"x": 3, "y": 4, "class": point}
p.len()                              → 5
p.scale(2)
p.len()                              → 10
```

A function prints as its code, with its own spacing. A block's statements are on rows
of their own: a new row starts after a block's `{` and in place of the `;` between two
statements, and its `}` is on a row of its own, lined up with the row its `{` is on,
with what follows it (`} else {`, `}, 3)`). An empty block stays `{ }`, and a `;` just
before a `}` is left out: a block has no value, so `return s; }` is `return s }`. Each
row is indented two spaces for each bracket still open, as the editor indents. A row too
long (39 columns on the screen, 254 in `to.str`'s text) is broken only after something
that can't end a statement (an operator, `,`, `=>`, `else`, an opening bracket), so
that the rows read back as the same code; a long string in it is split as above.

```
>let f = (n) => { let s = 0
+  for (let i = 0; i < n; i += 1) {
+    if (i > 2) { s += i } }
+  return s }
>f
(n) => {
  let s = 0
  for (let i = 0; i < n; i += 1) {
    if (i > 2) {
      s += i
    }
  }
  return s
}
```

## Methods

| Method | On | Gives |
|---|---|---|
| `length()` | list, string | its length |
| `push(v)` | list | adds `v` at the end; gives the new length |
| `pop()` | list | removes and gives the last value; null if the list is empty |
| `join()` | list | the elements one after another, as a string: a string as it is, anything else as `to.str` gives it (`["a", 1, [2]].join()` is `"a1[2]"`); `""` for an empty list |
| `indexOf(v)` | list, string | the first position of `v`, or -1 (on a string, Extended Eden only) |
| `slice(b, e)`, `slice(b)` | string | the characters from position `b` up to, not including, `e` (or to the end): `"Hello".slice(1, 3)` is `"el"`. Either counts from the end if negative (`"Hello".slice(-3)` is `"llo"`), and is kept within the string; `""` if `e` isn't after `b`. Extended Eden only |
| `split(t)` | string | a list of the pieces of the string that the copies of `t` separate, in order: `"a,b,,c".split(",")` is `["a", "b", "", "c"]`. There is always one more piece than copies of `t`, so `"".split(",")` is `[""]`. If `t` is `""`, each character is a piece: `"abc".split("")` is `["a", "b", "c"]`. A type error if `t` isn't a string. Extended Eden only |
| `toUpperCase()`, `toLowerCase()` | string | a copy with `a`–`z` as capitals, or `A`–`Z` as small letters; anything else as it is. Extended Eden only |
| `repeat(n)` | string | the string `n` times over: `"ab".repeat(3)` is `"ababab"`. A negative `n` is a bad quantity error, and over 65,535 characters a too long error. Extended Eden only |
| `padStart(n, f)`, `padEnd(n, f)` | string | the string with copies of `f` before or after it to make it `n` long (the last copy cut short if need be): `"7".padStart(3, "0")` is `"007"`. `f` is `" "` if left out; the string itself if it is `n` long already, or longer, or `f` is `""`. Extended Eden only |

Anything else, or a method on another type (`(5).length()`, a dict's `length()`), is a
no method or type error.

## What works on which type

| Type | Works with | Type error |
|---|---|---|
| integer, float | arithmetic `+ - * /`, unary `-`, comparison `< > <= >=`, `==`; as an index (if whole) | `.length()` and other methods |
| integer | bitwise `& \| ^ ~` (signed) | bitwise on a float (a whole float in the integer range is already an integer) |
| string | `+` joins two strings; `+=`; `< > <= >=` by character code; `==`; `s[i]` (a one-character string); `length()`, `indexOf()` (finds a substring), `slice()`, `split()`, `toUpperCase()`, `toLowerCase()`, `repeat()`, `padStart()`, `padEnd()` (all but `length()` Extended Eden only); `for (c in s)` gives each character as a one-character string | `-`, `*` (`repeat()` repeats), assigning `s[i] = …` (strings can't be changed) |
| list | `l[i]` and `l[i] = …`; `length()`, `push()`, `pop()`, `indexOf()`, `join()`; `for (x in l)` gives each value; `==` (same list only) | `+` (no joining), `<` and the other comparisons |
| dict | `d[k]`, `d.k`, and assigning to either; `for (k in d)` gives each key, in the order added (removing one moves the last into its place); assigning null removes a key; `==` (same dict only); `d.f(x)` calls the function in field `f`, or its class's (`d.class.f(d, x)`) | methods such as `length()` |
| boolean | `! && \|\|`, `c ? a : b`, conditions of `if` and `for`, `==` | arithmetic, comparison |
| null | `==` | anything else |
| function | calling, `==` (same function only) | everything else |

Any value can be a dict key: strings, numbers (`1` and `1.0` are the same key),
booleans, null, and even lists, though a list key only matches the same list. A name
after `.` is a string key: `d.a` is `d["a"]`. A name before `:` in a dict literal is an
expression like any other: `{a: 1}` uses the value of the variable `a`.
`==` and `!=` work on any two values and never give a type error.

## Packages

All other built-in functions are in packages. A package name is a keyword, so it can't
be used as a variable (`let con = 1` is a syntax error). Its functions can only be
called: `con.print` without `(…)` is an unknown name error, as is a function the
package doesn't have (`math.foo()`); either prints the name first, as for a variable.

| Function | Gives |
|---|---|
| `con.print(a, b, …)` | prints each value with nothing between, then a Return; strings without quotes, anything else as the prompt prints it; gives null |
| `con.write(a, b, …)` | the same without the Return |
| `con.input()` | reads a line from the keyboard and gives it as a string (print a prompt first with `con.write`) |
| `con.at(x, y)`, `con.at(x)` | moves the cursor to column `x` (0–39, or 0–79 in 80 columns) of row `y` (0–23), or of its own row, for what is printed next (HTAB and VTAB, counting from 0); gives null. Either out of range is a bad quantity error, and the cursor stays put |
| `con.at()` | where the cursor is, as a list `[x, y]` (POS, and the row too) |
| `con.home()` | clears the screen, with the cursor at the top left (HOME); gives null |
| `con.text()` | text on the whole screen, after graphics, with the cursor on the bottom row (TEXT); gives null. The text is as wide as `con.text(w)` set it last: 40 columns, unless it was 80 |
| `con.text(w)` | text `w` columns wide, 40 or 80, on the whole screen, cleared, with the cursor at the top (TEXT, and PR#3 for 80, with the //e's 80-column firmware printing, and the alternate character set, as `con.inverse(true)` chooses, so that the cursor shows lowercase in inverse); gives null. Any other `w` is a bad quantity error. 80 columns needs an 80-column card in the //e's auxiliary slot (a //c and a IIgs have their own); graphics (`gr.lores`, `gr.show`) and Reset go back to 40 columns, and `con.text()` back to 80 (where text printed below the graphics, in 40 columns, comes back jumbled: `con.home()` clears it) |
| `con.clreol()` | clears the cursor's row from the cursor to its end (the Monitor's CLREOL); the cursor stays where it is. Gives null. Extended Eden only |
| `con.clreop()` | clears the screen from the cursor to its end: the rest of the cursor's row and every row below it (the Monitor's CLREOP, `CALL -958`); the cursor stays where it is. Gives null. Extended Eden only |
| `con.get()` | waits for one key and gives it as a one-character string, without showing it or waiting for Return (GET). Return is `to.chr(13)`, the arrows 8, 21, 10 and 11, Delete 127; Ctrl-C stops the program, as it does anywhere |
| `con.get(t)` | as `con.get()`, but waits at most `t` seconds (0 to 655.35, to a hundredth) and gives null if no key comes: `con.get(0)` gives a key already typed, or null without waiting. A negative `t` is a bad quantity error. Extended Eden only |
| `con.inverse(b)` | prints in inverse text from now on if `b` is true, normal if false (INVERSE, NORMAL); gives null. Every prompt and error message goes back to normal |
| `os.new()` | forgets every global variable and goes straight back to the prompt, as BASIC's NEW: the rest of the entry isn't run, and what only the globals held is freed. The one `os` function without EDEN.SYSTEM (see "os", below) |
| `hw.peek(address)` | the byte at that address |
| `hw.poke(address, byte)` | stores the byte; a value over 255 is an bad quantity error |
| `hw.call(address)` | runs the machine code there (`JSR`); gives null |
| `hw.pdl(n)` | paddle `n` (0–3), 0–255 (PDL). Read two paddles straight after each other and the second may be off: the timers need a moment to run down |
| `hw.sleep(n)` | waits about `n` seconds, to a hundredth: `hw.sleep(0.5)` is half a second. `n` is 0 to 655.35; a negative `n` is a bad quantity error. Ctrl-C stops it, as it stops the program anywhere. Gives null. Extended Eden only |
| `hw.beep(f, s)` | plays a tone of `f` hertz (about 1.6 to 9,448) for `s` seconds on the speaker, to within a fraction of a percent: `hw.beep(440, 0.5)` is half a second of A above middle C. A frequency out of range, a negative `s`, or 2^23 or more clicks (466 seconds at 9 kHz) is a bad quantity error. Interrupts are off meanwhile. Ctrl-C stops it. Gives null. Extended Eden only |
| `hw.button(n)` | true while button `n` (0–2) is down, false if not (`PEEK(-16287)` and on, bit 7). On a //e, button 0 is also the Open-Apple key and button 1 the Solid-Apple key; on a //c, Open-Apple and Option. Read it as a key comes in to see whether one was held with it: `con.get()`, then `hw.button(0)`. Extended Eden only |
| `to.str(x)` | `x` as the prompt would print it, so a string is quoted; functions are printed as their code. Of any length (up to 65,535 characters); a list's or dict's row is broken after a `,` once it is 128 long, so that `to.val` can read it back (see below) |
| `to.str(x, plain)` | with `plain` true, a string `x` is itself, as `con.print` shows it, of any length: `"a" + to.str("b", true)` is `"ab"`. Anything else is as `to.str(x)` writes it, so a string in a list is still quoted. With `plain` false, as `to.str(x)`; neither is a type error |
| `to.val(s)` | the value of the expression written in `s`, as `to.str` writes it: `to.val(to.str(x))` is a copy of `x`. `s` may have several rows, each ending with a Return (`to.chr(13)`); names in it are globals. A statement, or anything after the expression, is a syntax error. A function's copy has lost what it captured (see below). Extended Eden only |
| `to.keys(d)` | a list of the dict `d`'s keys, in the order they were added (until a key is removed: the last key takes its place). Anything but a dict is a type error |
| `to.keys()` | a list of the names of the global variables, as strings, in the order they were declared |
| `to.chr(code)` | the one-character string with that code (0–255) |
| `to.code(s)` | the code of the first character of `s`; `""` is an bad quantity error |
| `math.floor(x)`, `math.ceil(x)` | the whole number at or below `x`, or at or above it (there is no `to.int`: for rounding towards zero, `floor` a positive number and `ceil` a negative one) |
| `math.sqrt(x)` | the square root; a negative `x` is an bad quantity error. Exact for perfect squares |
| `math.rnd()`, `math.rnd(n)` | a random float from 0 to 1, never exactly either, or `math.floor(math.rnd() * n)`. So a positive `n` gives a whole number from 0 to `n` - 1, a negative one a whole number from `n` to -1, and 0 gives 0; a float `n` works the same way. A 16-bit generator, seeded from the time spent waiting for keys |

Addresses and bytes are integers; a negative address counts as its low 16 bits
(`-1` is 65535).

`con.inverse(true)` switches the //e's alternate character set on, for inverse small
letters, and leaves it on. That set has no flashing characters, so there is no FLASH.
It also has MouseText where the other set flashes, and a checkerboard cursor. Text
printed in inverse is still inverse on the screen after the program ends, but the
editor can't read inverse capitals back if you move up into them.

`to.str` and `to.val` are a text form for saving values: lists, dicts, strings,
numbers, constants and functions. What the text can't hold: a function's captured
variables (a copy of `mk(2)` from `let mk = (n) => (x) => x + n` has no `n`), shared
structure (a list in two places becomes two lists), cycles (`too complex`), and float
digits past the sixth. `to.val` reads rows of at most 255 characters, so `to.str` and
`os.save` break their rows to fit, by the same rules as the screen's ("Values", above)
with rows of 255, and `to.val` and `os.load` read them back as they were. A typed entry's code must fit in 2K, but `to.val`'s and `os.load`'s goes
in the heap: it can be as long as there is memory for it beside the text (past that,
`too complex`). A file of 10K reads back with about 30K free, as EDEN.SYSTEM's heap is.
`to.val` and `os.load` parse and run with the 6502 stack to themselves, as a function
call runs, so what they read may nest as deeply as an entry at the prompt, wherever
they are called from. Parsing may nest more deeply than running (it needs less room left
on the 6502 stack), so a program whose functions nest deeply can still be loaded.

## Errors

syntax, type, overflow, div by zero, bad quantity (a number out of range), out of
memory, too complex (nesting too deep), too long (a string), bad index, no method,
arg count, unknown name, dup name (declared twice), break (Ctrl-C); each prints as
`?` and its name and ` error`.

A syntax error in an entry puts a `^` under where it was found. An unknown name error
prints the name on the row above the message (after anything the entry printed on its
last row, if it didn't end the row).

## Memory

Values live in a heap from $1F00 up to the value stack (which grows down from the top
of memory). When a new value doesn't fit, a garbage collector tidies the heap, with a
pause of about 2 seconds:

- **Eden:** about 40K: $1F00 up to the value stack, which grows down from $C000.
- **Extended Eden:** 30K: $1F00 up to the value stack, which grows down from $9700,
  less any memory blocks (below), and about 1.25K for each open file (a file an `os`
  function opens and closes in one call too, while it runs). EDEN.SYSTEM takes
  $9700–$BEFF and ProDOS $BF00 up.
- **The RAM build:** 36.25K: $1F00 up to the value stack, which grows down from $B000,
  in aux memory. Memory blocks and open files' buffers are in main memory, so they
  don't take from it.

**Memory blocks** (Extended Eden). A memory block is memory at a fixed address that a
value stands for: a hi-res page from `gr.page`, or a file loaded by `os.bload`. It
prints as `<8192 bytes at 8192>` (its length and address), and `b.addr()` and
`b.length()` give them. Its methods are `os`'s functions that take a block first, as if
its class were `os` (see "Classes"): `b.length()` is `os.length(b)`, `b.bsave(name)`
is `os.bsave(b, name)`, `b.bload_into(name)` is `os.bload_into(b, name)`. While the block is kept,
its memory is its own: the heap goes round it, and no other block can have it. Once
nothing refers to the block any more, the next garbage collection gives its memory
back to the heap. A block can be anywhere in the heap's memory from $2000 up to a page
below the value stack, or in page 3's free bytes, $0300–$033F. In the heap's memory it
takes whole 256-byte pages: two blocks can't share one.

Making a block collects garbage first (the pause), so that memory only garbage holds
is free. Values still in use where the block goes are moved up past it, with all the
values after them, stepping over any other blocks, so the block can be had if they fit
below the value stack. It is a `?memory in use error` if the memory is still another
block's, or if those values don't fit.

Out of memory means the live data really doesn't fit; the entry is abandoned and its
data freed.

## Extended Eden

Booting Eden's ProDOS disk (`make disk` builds it as `build/eden.po`; `make
rundisk` boots it in MAME) runs EDEN.SYSTEM, which installs the packages below and
starts Eden, with the same banner and prompt. It works only with this ROM, as it
starts the language in it and calls its routines. Everything above works the same, except that the heap
is smaller (see "Memory").

| Package | Adds |
|---|---|
| `os` | files: read, write, save and load values, load and save memory blocks, delete, list a directory, the prefix, quit to ProDOS |
| `math` | `sin`, `cos`, `tan`, `atn`, `log`, `exp`, `pow`, `mod`, `abs` and `pi`, next to the ROM's `floor`, `ceil`, `rnd` and `sqrt` |
| `gr` | Applesoft's graphics: hi-res pages as graphics contexts, hi-res and lo-res plotting and lines, shape tables, colours, and mixed screens (`con.text()` goes back to text) |

The disk also holds Eden code, as text files that `os.load` reads: each is one value,
usually a function. They come from `disk/*.eden` in the source (`disk/qsort.eden` is
the file `QSORT`). A function that calls itself as `me` can be loaded into any name;
one that calls itself by a global name needs to be loaded into that name. Binary data comes from `disk/*.bin`, as binary files without a load
address: read one with `os.readfile`, or load it with `os.bload(name, address)`.

| File | Load it with | Is |
|---|---|---|
| `QSORT` | `let qsort = os.load("QSORT")`, or any name | `qsort(a, lo, hi)`: sorts list `a` from `lo` up to but not including `hi` in place, by quicksort; numbers or strings. `qsort(a, 0, a.length())` sorts it all |
| `GARAMOND` | `let font = os.readfile("GARAMOND")` | a shape-table font, Garamond, of 100 characters: shape `to.code(c) - 31` is character `c`, from space (shape 1) through all of printable ASCII, each in a cell 7 dots high from the pen down. A character leaves the pen 7 dots below the line, at its right edge; shape 99, which draws nothing, moves it 1 right and 7 up, to where the next character starts (97 and 98 are the same shape). So `g.xdraw(font, to.code(c) - 31)` then `g.xdraw(font, 99)` for each character writes a line, and the next line is 8 dots down. Shape 100 draws nothing and ends where it starts: Applesoft's `XDRAW 100 AT X,Y` put the pen at X,Y, which is `g.x = x; g.y = y` here |
| `DRAW.TEXT` | `os.load("DRAW.TEXT")()` | a demonstration: writes "Hello world" in `GARAMOND` on hi-res page 1, which it clears and shows, and waits 2 seconds (`con.text()` for text again) |
| `WALKING.LINES` | `os.load("WALKING.LINES")()` | a demonstration: 40 lines on hi-res page 1, which it clears and shows, each drawn with `gr.xplot` a step on from the one before and erased 40 lines later, their ends bouncing off the edges, until Ctrl-C (`con.text()` for text again) |
| `XTYPER` | `let xt = os.load("XTYPER")`, then `xt.run()` | a port of Beagle Bros' XTYPER (Bert Kersey, 1982, from *Apple Mechanic*): type onto hi-res page 1 in up to three shape-table fonts in Beagle's layout, such as `GARAMOND`, from a menu that also clears, loads and saves the picture and lists the disk. Return from the menu starts typing; Ctrl-R goes back to it. While typing: the arrows (or Ctrl-H and Ctrl-U) move a character, Ctrl-K and Ctrl-L a dot left and right, Ctrl-A and Ctrl-Z a line up and down, Ctrl-S and Ctrl-X a dot; Esc switches capitals to small letters; Ctrl-P, Ctrl-Q and Ctrl-T type `[`, `\` and `_`; Ctrl-B erases a column of dots and moves back one, Ctrl-E the character the cursor touches, Ctrl-W the line; Ctrl-F changes the font, Ctrl-O the colour, and Ctrl-G draws a grid, or removes it. Q in the menu returns; `xt.run()` again goes on with the fonts loaded, which are in `xt`'s fields, as the rest of its state is. (The original's drive number is the prefix here, and it can't lock files) |
| `MAGICMENU` | `let mm = os.load("MAGICMENU")`, then `mm.run()` | a port of MAGIC MENU (Bruce Tognazzini, Apple, 1982), the Applesoft programming example of a computer identifier, a word-wrapping screen formatter, a menu maker, a flashing-underline input routine and a wait for Return, as an introduction and a sample menu. Each is a method of `mm`: `mm.say(s, left)` prints `s` a word at a time, wrapping at column 39 to column `left`; `mm.input(default, n)` reads a field of up to `n` characters, with the arrows, Delete, Esc and the Apple keys (in `mm.esc`, `mm.oa`, `mm.sa`); `mm.wait()` waits for Return; and `mm.menu(title, sub, from, items, help)` shows a menu and gives the choice. In 40 columns only |

### os

Names are ProDOS pathnames, relative to the prefix, and may be typed in small letters.

**Failures.** A function that fails (a missing file, a full disk) is an error, with
ProDOS's reason: `?file not found error`, `?disk full error`, `?write protected error`,
`?path not found error`, `?volume not found error` and so on, or `?ProDOS 82 error` for
one without a message. To handle a failure instead, give one more argument, the
fallback: the function then gives it in place of the error, and `os.error()` says why.

```
let qsort = os.load("QSORT")         → missing: ?file not found error
let cfg = os.load("CONFIG", null)    → missing: null
os.delete("TEMP", false)             → delete it if it is there
if (os.readfile("NOTES", null) == null && os.error() == 70) { … }
```

The fallback is for ProDOS's failures, and for a memory block's (`?memory in use
error`, 224 from `os.error()`, and `?file too big error`, 225). These are errors even
with one: a file that `os.load` can't read as a value (a syntax error in it), a file too
long for a string (`os.readfile` of 64K or more: too long), and a name or contents
of the wrong type (type error).

| Function | Gives | Fallback |
|---|---|---|
| `os.readfile(name)` | the file's contents, as a string (less than 64K), whatever the file's type | `os.readfile(name, f)` |
| `os.writefile(name, x)` | writes `x`, a string or a memory block's bytes, as the file's contents (a new file is a text file; `b.bsave` writes a binary one, with the block's address); true | `os.writefile(name, x, f)` |
| `os.save(name, x)` | writes `x` as `to.str` would, with no limit on length, a row broken after a `, `, `; ` or `{ ` once it is 128 characters long (as `to.str` breaks a list's rows), and a Return at the end; true | `os.save(name, x, f)` |
| `os.load(name)` | `to.val` of the file: what `os.save` wrote | `os.load(name, f)` |
| `os.bload(name)` | a memory block holding the file, at the address it was saved from (a binary file's aux type, as `os.bsave` and BSAVE write it); a file that isn't binary has no such address: a wrong file type error | `os.bload(name, true, f)` |
| `os.bload(name, a)` | the same, at address `a`, for a file of any type | `os.bload(name, a, f)` |
| `b.bload_into(name)`, `os.bload_into(b, name)` | reads the file into block `b`, from its start; a file longer than the block is a file too big error. True | `b.bload_into(name, f)` |
| `b.bsave(name)`, `os.bsave(b, name)` | writes block `b` as a binary file whose aux type is its address, replacing any file of that name; true | `b.bsave(name, f)` |
| `b.addr()`, `b.length()` (or `os.addr(b)`, `os.length(b)`) | block `b`'s address, and its length in bytes (an open file's buffer isn't a block to these, nor to `os.bsave` and `os.bload_into`: a type error) | |
| `b.copy(at, src)`, `b.copy(at, src, from)`, `b.copy(at, src, from, n)` (or `os.copy(b, …)`) | copies `n` bytes of `src`, a block or a string, starting at its position `from` (0 if not given), into block `b` at its position `at`; without `n`, all of `src` from `from` on. Both ranges must lie wholly inside `b` and `src`: anything else, a negative number included, is a bad quantity error, and nothing is written. The two may overlap, in one block: the bytes are copied as they were before, as memmove copies them. A page of hi-res takes about a seventh of a second: `p2.mem.copy(0, p1.mem)` copies page 1 to page 2. Gives null | |
| `os.delete(name)` | removes the file; true | `os.delete(name, f)` |
| `os.cat()` | a list of the names of the files (and subdirectories) in the prefix's directory | `os.cat(f)` |
| `os.gets(slot)` | a line read from slot 0, the keyboard (as `con.input` reads one), or from the card in slot 1–7 (as IN# reads one): what comes is shown on the screen, and the line is given without its Return | |
| `os.read(slot, n)` | the next `n` characters (up to 255) from slot 0, the keyboard (as `con.get` reads keys: not shown, and Ctrl-C stops the program), or from the card in slot 1–7 | |
| `os.write(slot, x)` | prints `x` to slot 0, the screen (as `con.write` does), or to the card in slot 1–7 (as PR# would, and as `con.write` prints it); add `"\n"` (a Return) for a new line. True | |
| `os.prefix()`, `os.prefix(name)` | the prefix, as `"/EDEN/"` (`""` if none is set); or sets it (true) | `os.prefix(name, f)` (getting it has none) |
| `os.error()` | the last `os` function's ProDOS error, or 0 if it worked (70 is "file not found"); 224 or 225 for a memory block's failure | |
| `os.quit()` | leaves the language, for ProDOS's launcher | |
| `os.new()` | forgets every global variable and goes straight back to the prompt, as BASIC's NEW forgets the program (here the globals hold it): the rest of the entry isn't run, and what only the globals held is freed (memory blocks too, and open files are closed at the next collection). The one `os` function Eden has without EDEN.SYSTEM | |
| `os.open(name)` | an open file, `h`, that must be there (below) | `os.open(name, f)` |
| `os.creat(name)` | an open file, `h`, made (a text file) if it isn't there and emptied if it is | `os.creat(name, f)` |
| `h.read(n)`, `os.read(h, n)` | the next `n` bytes of the file as a string, or as many as are left (`""` at the end); `h.read()` the rest | `h.read(n, f)` |
| `h.gets()` | the next line, up to a Return, without it; null at the end. A line longer than 255 characters comes in pieces of 255, so a piece of exactly 255 means the line goes on (a line of exactly 255 is that piece, then `""`) | `h.gets(f)` |
| `h.write(x)`, `os.write(h, x)` | writes `x`, a string or a memory block's bytes, where the file is at, over what is there or at the end; true | `h.write(x, f)` |
| `h.lseek(off, whence)` | moves to `off` bytes from the file's start (`whence` 0), from where it is (1) or from its end (2), and gives where that is: `h.lseek(0, 1)` is where it is, `h.lseek(0, 2)` its length. Before the start or past the end is `?position out of range error` | `h.lseek(off, whence, f)` |
| `h.close()` | closes the file; true (again, too, once it is closed) | `h.close(f)` |

Slots and open files take the same calls: `os.gets`, `os.read` and `os.write` work
on either, with slot 0 the keyboard and screen (Unix's 0 and 1 in one). A
card's slot is only used for that call: `os.gets(2)` and `os.write(1, x)` start the
card's firmware afresh each time, and the keyboard and screen are back as soon as
they return. What else happens is the card's firmware's, as under PR# and IN#: a
Super Serial Card in slot 2 echoes what it sends on the screen, and while
`os.gets(2)` waits it takes keys typed at the keyboard as well as from the line.
Slot 3 is the //e's 80-column firmware, which would take the screen from the editor,
so it is a bad quantity error, as is 8 up (`con.text(80)` is 80 columns). None has a fallback. Whole files by name are `os.readfile` and
`os.writefile`, as in Unix, where `read` and `write` take a descriptor; a name given to
`os.read` or `os.write` is a type error.

**Open files.** The other functions open their file, use it and close it again in one
call (with a buffer in the heap while they run, as below, so they need about 1.25K
free). `os.open` and `os.creat` give a file that stays open for as many reads and
writes as you like, from where the last one left off, until `h.close()`. It prints as
`<file 1>` (ProDOS's number for it), and as `<file closed>` once it is closed; using a
closed one is `?file not open error` (67). Each open file has a 1K buffer of its own,
which ProDOS keeps the file's current block in, in the heap: it moves with the heap's
values, and out of a new memory block's way, as they do. To add to the end of a file, move to its end first: `let f = os.open(name)`,
`f.lseek(0, 2)`, `f.write(x)`, `f.close()`. Writes reach the disk when the buffer is full and at `h.close()`, so close a
file you have written before you switch the computer off. If ProDOS can't close it (the disk
was taken out, say), `h.close` fails and the file stays open, to be closed again once
it can. A file nothing refers to
any more is closed by the next garbage collection, but close files yourself all the
same: ProDOS has room for only 8 open files (`?too many files error`), and won't open
one that is already open (`?file open error`, 80). `os.open` and `os.creat` collect
garbage and try once more when ProDOS says either, so a file whose handle was dropped
can be opened again; but `os.open("NOTES")` while an earlier `os.open("NOTES")` is
still kept fails. There is no read-only mode: a file
opened with `os.open` can be written too. A place of 64K or more is a float, exact up
to ProDOS's limit of 16M.

```
let f = os.creat("LOG")
f.write("one\n"); f.write("two\n")
f.close()
let g = os.open("LOG")
let s = g.gets()
while (s != null) {
  con.print(s); s = g.gets()
}
g.close()
```

`os.bload`'s fallback is always its third argument, as its second can be left out;
to give one for a file's own address, pass `true` as the second. Machine code loaded
with `os.bload` runs where it was saved for: `hw.call(code.addr())`. For data
that can go anywhere, such as a shape table, `os.readfile` gives the file as a string;
code in a string, which can move, can't be called.

```
let g = gr.page(1)
g.mem.bload_into("MY.PIC")           → a picture on page 1
g.mem.bsave("COPY.PIC")
let shapes = os.readfile("SHAPES")       → a shape table, anywhere
let code = os.bload("SOUND")         → at the address it was saved from
```

### More of math

These join the ROM's `math` functions. Results
are within about one part in a million of the true value, near the floats' own
precision; `sin` and `cos` of a big angle lose more, as the angle itself is only that
precise.

| Function | Gives |
|---|---|
| `math.abs(x)` | the absolute value (in ROM-only Eden, write `x < 0 ? -x : x`) |
| `math.sin(x)`, `math.cos(x)`, `math.tan(x)` | of an angle in radians |
| `math.atn(x)` | the angle whose tangent is `x`, from -π/2 to π/2 |
| `math.log(x)` | the natural logarithm; `x` must be more than 0 |
| `math.exp(x)` | e to the `x`; above about 88 it is an overflow, below about -88 it is 0 |
| `math.pow(x, y)` | `x` to the `y`. A whole `y` multiplies (so `math.pow(2, 10)` is exactly 1024, and `x` may be negative); otherwise `x` must be at least 0 |
| `math.mod(a, b)` | `a - b * math.floor(a / b)`: the remainder, with `b`'s sign (as Python's `%`), so `math.mod(-7, 3)` is 2. Works on floats; a `b` of 0 is a div by zero error |
| `math.pi()` | π |

### gr

Hi-res is Wozniak's routines from the Programmer's Aid #1 manual (the ones Applesoft
uses), with some changes: a line is Bresenham's, centred, with one dot in each column or row
along its length and none at its corners (every dot within half a dot of the true line, and
mostly the same dots drawn either way round), and clearing is 3.5 times faster.

**Colour cells.** Green, violet, orange and blue each light every other dot: a colour is
really 140 cells across, each a pair of dots (x = 2k and 2k + 1), of which violet and
blue light the even dot and green and orange the odd one. So lines and ovals in those
colours are drawn on the 140 cells: each cell the line passes through gets its colour's
dot, and the line is one cell thick. (Applesoft draws them on the 280 dots and keeps
only the dots of the colour, so a steep green line at an even x has gaps as tall as the
line is long there.) White, black and the inverting `xplot` and `xoval` are drawn on the
dots as before. A point keeps the x it was given, as `g.x`, but a dot in one of the four
colours is lit on its colour's side of the cell, so `gr.hplot(g, 100, 0)` in green
lights x = 101.

Hi-res drawing goes through a **graphics context**, `gr.page(n)`: a dict whose `"mem"`
is the memory block of hi-res page `n` (1, $2000–$3FFF, or 2, $4000–$5FFF), whose
`"hcolor"` is the colour to draw in, 0–7: black, green, violet, white, black, orange,
blue, white (3, white, at first), and whose `"x"` and `"y"` are the last point plotted
(0, 0 at first), where `gr.hto` starts and where a shape is drawn if no point is
given. Its `"class"` is `gr`, so each hi-res function can be called on the context:
`g.hplot(0, 0)` is `gr.hplot(g, 0, 0)` (see "Classes"). Each hi-res function takes the
context first, and draws on its page in its `hcolor`; the fields are read each time, so `g.hcolor = 1`
changes the colour and setting `g.x` and `g.y` moves the pen. The page is the
context's while it is kept (see "Memory blocks"): asking for a page that is in use is
a `?memory in use error`, unless a fallback is given.

Coordinates may be floats (they are floored); one off the screen is an bad quantity
error. A context that isn't a dict with a page's block as its `"mem"` is a type error.
Each function but `page`, `scrn` and the shapes gives null.

| Function | Does |
|---|---|
| `gr.page(n)` | a graphics context for hi-res page `n`, 1 or 2. Neither shows nor clears it |
| `gr.page(n, f)` | the same, or `f` if the page can't be had |
| `gr.show(g)` | shows `g`'s page: page 1 with four rows of text below (HGR: the text is those four rows, and the cursor goes to the bottom), page 2 on the whole screen (HGR2) |
| `gr.clear(g)`, `gr.clear(g, c)` | `g`'s page to black, or to colour `c` |
| `gr.hplot(g, x, y, x2, y2, …)` | a dot at (x, y), 0–279 and 0–191, then lines to each point after it (HPLOT x,y TO x2,y2 …); the last becomes `g.x`, `g.y` |
| `gr.hto(g, x, y, …)` | lines from `g`'s last point to each point (HPLOT TO x,y …) |
| `gr.xplot(g, x, y, x2, y2, …)` | as `gr.hplot`, but each dot inverts the screen's, so drawing the same again removes it. A point where two lines meet is inverted once |
| `gr.hoval(g, x, y, rx, ry)` | an ellipse centred at (x, y), which must be on the screen, with radii `rx` and `ry`, 0–255 (a circle if they are the same, in dots: hi-res dots are a little taller than wide). Dots off the screen aren't drawn. In green, violet, orange or blue it is drawn on the colour cells, about the cell of `x`, with `rx` rounded up to a whole number of cells (pairs of dots). `g.x` and `g.y` stay as they are |
| `gr.xoval(g, x, y, rx, ry)` | as `gr.hoval`, but each dot inverts the screen's, once |
| `gr.draw(g, table, n)`, `gr.draw(g, table, n, x, y)`, `gr.draw(g, table, n, x, y, rot, scale)` | DRAW: shape `n` of a shape table at (x, y), or at `g`'s last point if they are left out (DRAW n, DRAW n AT x,y). The point where the shape ends, after its last move, becomes `g`'s last point, so shapes drawn one after another follow on. The table is Applesoft's (the number of shapes, a byte that isn't used, then each shape's offset from the table's start, 2 bytes, low first; each shape ends with a 0), as a string (`os.readfile(name)`, or built with `\x` escapes) or a memory block. `n` must be 1 to the number of shapes. `rot` 0–63 turns it (16 is a quarter turn clockwise; 0 if none), `scale` 1–255 (0 is 256); to give them, give x and y too (`g.x`, `g.y` for the last point). Left out, they are `g.rot` and `g.scale` if the context has them, so `g.rot = 16` and `g.scale = 2` last from one draw to the next (ROT= and SCALE=), or else 0 and 1. Gives Applesoft's collision count: the dots that were already that colour |
| `gr.xdraw(…)` | XDRAW: the same, but each dot inverts the screen's, so drawing it twice at the same point removes it. Its collision count (Applesoft's) is the dots it turned on |
| `gr.hscrn(g, x, y)` | whether the dot at (x, y) is on: true or false, whatever its colour (on is a dot a white line would light), so a program can test it without drawing |
| `gr.lores()` | lo-res with four rows of text below, the graphics cleared to black (Applesoft's GR: `gr` itself is the package's name) |
| `gr.color(c)` | the lo-res colour, 0–15 (COLOR=) |
| `gr.plot(x, y, x2, y2, …)` | a lo-res block at (x, y), x 0–39 and y 0–47 (rows 40–47 are the text rows, in mixed mode), then lines to each point after it, in any direction, drawn as hi-res lines are (PLOT, and HLIN and VLIN for rows and columns) |
| `gr.oval(x, y, rx, ry)` | a lo-res ellipse, as `gr.hoval` draws them |
| `gr.scrn(x, y)` | the lo-res colour there (SCRN) |
| `gr.mix(b)` | four rows of text below the graphics if `b` is true, graphics on the whole screen if false (anything else is a type error) |

```
let g = gr.page(1)
g.clear()
g.show()
g.hplot(0, 0, 279, 191)              → the same as gr.hplot(g, 0, 0, 279, 191)
g.hcolor = 1
let shapes = os.readfile("SHAPES")
g.xdraw(shapes, 3, 50, 50)           → shape 3 of the table at (50, 50)
g.xdraw(shapes, 3)                   → and again, where that one ended
con.text()
```

Lo-res and text share memory: text typed or printed on the top 20 rows (after
`con.text()`) draws over the lo-res picture, and plotting rows 40–47 over the text.

## The RAM build

The RAM build is Eden and EDEN.SYSTEM together on one ProDOS disk, for a stock
Enhanced //e or //c with 128K, or a IIgs (in its 8-bit mode, as ProDOS 8 programs
run): `make ram` builds it as `build/ram/eden.po`, and `make runram` boots it in MAME
with the stock ROMs. Its EDEN.SYSTEM carries the language,
loads it into the aux language card (where the //e's ROM can't get in the way), and
starts it with the same banner and prompt. It refuses a machine without 128K, or an
unenhanced //e (whose 6502 can't run the 65C02's instructions), and says so.

Everything above, Extended Eden's packages included, works the same, except:

- **More memory.** The heap is in aux memory, 36.25K of it ("Memory"), and the 64K of
  main memory is left for the screen, ProDOS, EDEN.SYSTEM, memory blocks and file
  buffers. So a hi-res page that `gr` draws on, or a file loaded by `os.bload`, takes
  nothing from the heap, and the heap never has to make room for a block, but for a
  double hi-res page's aux half (below).
- **Double hi-res.** `gr.dpage(n)` gives a graphics context for double hi-res page
  `n`, 1 or 2: hi-res page `n`'s memory in both main and aux memory ($2000–$3FFF, or
  $4000–$5FFF). It is `gr.page(n)`'s context, whose `"mem"` is the main memory half,
  with `"aux"` too, a block of the aux memory half (printed as `<8192 aux bytes at
  8192>`). That half is the heap's memory: while
  the context is kept, the heap goes round it, as Extended Eden's heap goes round its
  blocks, moving any objects there out of its way when the page is made, so the heap
  has 8K less. If the page can't be had (a block or another double page has it, or
  there is no room to move the objects), it is a `?memory in use error`;
  `gr.dpage(n, f)` gives `f` instead.

  Given the context, `gr.show` shows double hi-res, on the whole screen (and
  `con.text`, `gr.lores`, `gr.show` of another page and Reset go back), and the hi-res
  functions (`gr.clear`, `gr.hplot`, `gr.hto`, `gr.xplot`, `gr.hoval`, `gr.xoval`,
  `gr.hscrn`, `gr.draw`, `gr.xdraw`) draw on it, 560 dots across: x is 0–559, and y
  0–191. Its colours are 16, `"hcolor"` 0–15, in lo-res's order: 0 black, 1 magenta,
  2 dark blue, 3 purple, 4 dark green, 5 grey, 6 medium blue, 7 light blue, 8 brown,
  9 orange, 10 grey, 11 pink, 12 green, 13 yellow, 14 aqua and 15 white. Each is a
  pattern of 4 dots: the dot at x is on in colour c if bit x mod 4 of c is set (so
  white has all four, and orange, 9, the first and last). Lines and ovals in colours
  1–14 (but for `xplot` and `xoval`) are drawn on the 140 colour cells, x = 4k to
  4k + 3, as hi-res's are on its 2-dot cells: each cell they pass through gets the
  colour's 4 dots, so a line or oval is one cell thick and keeps its colour (`"x"`
  is still the x given). Black, white, `xplot` and `xoval` draw on single dots (white
  and black can draw 560-dot detail), as do shapes, each dot set as the colour's
  pattern has it there; `gr.xdraw` and `gr.draw` count collisions as on hi-res.
  `gr.hscrn` gives one dot. While the picture is shown, text printed goes to the
  text screen, unseen, as with any graphics on the whole screen.
- **Memory blocks** are in main memory, from $2000 up to $89FF, or in page 3's free
  bytes, $0300–$033F. A block outside those is a `?memory in use error`.
- **Open files.** Each open file's 1K buffer is 4 pages of main memory's free pages,
  outside the heap. If no 4 pages are free, opening a file collects garbage (which
  closes the files nothing refers to any more) and tries again.
- **`hw`** reaches main memory, with the ROM switched in, as under Applesoft:
  `hw.peek` and `hw.poke` read and write main memory (and the ROM and I/O at $C000
  up), and `hw.call` runs machine code with main memory and the ROM in, so it can
  call the Monitor and use memory blocks as it would without Eden. The language's own
  memory (the heap, in aux memory, and the language card) isn't reachable.
- **/RAM.** The language takes the aux memory that ProDOS's /RAM disk uses, so
  EDEN.SYSTEM disconnects /RAM when it starts. `os.quit` connects it again, empty.

## What each feature costs

This is the ROM, Eden itself; Extended Eden's packages are in RAM and cost none of it.
The figures were measured from the build (each routine runs from its label to the
next); those marked ~ are features that are part of routines shared with others, and
are estimates.

The ROM has three places for code, and space freed in one only helps code that can go
there:

| Where | Used | Free | What can go there |
|---|---|---|---|
| $D000–$F7FF | 10,222 | 18 | anything |
| The internal $Cxxx ROM | 1,237 | 67 | the collector, and what `MCALL` switches it in for: methods and package functions |
| The Monitor's and the disassembler's free blocks | 497 | 5 | small pieces at fixed addresses, mostly the editor |

Some features can't be cut without cutting the language:

| Part | Bytes |
|---|---|
| The lexer | ~860 |
| Statements (`if`, `for`, blocks, `let`, `return`) | ~690 |
| Expressions | ~820 |
| Values, strings and allocation | 785 |
| Operators, and printing values | ~400 |
| Dicts and variables (globals are a dict) | ~445 |
| Lists and indexing | ~480 |
| Functions and closures | 969 |
| The prompt loop, cold start and errors | ~450 |
| The editor's basics (425 of them in the Monitor's free blocks) | ~494 |
| The collector (in the $Cxxx ROM) | 876 |

These are the parts that could go, with the ROM they would free and what would be lost:

| Feature | Bytes | Where | Without it |
|---|---|---|---|
| Floats (`fp.s`, and conversions) | ~1,353 | $D000 | integers only; `/` would divide whole numbers, and printing and reading integers would need about 80 back |
| Function printing (`listing.s`, `PRFN`) | 658 | $D000 | functions would print as a placeholder, and Ctrl-E couldn't list them |
| Splitting and joining rows, and indenting them (`EJOIN`, `EKRETX`, `EINDENT`) | 378 | $D000 | Return only runs the entry or adds a row; Delete doesn't join rows |
| Methods: the dispatcher and its table | 366 | $D000 | (needed for any method or class) |
| `for (x in c)` | ~180 | $D000 | only the counting `for` |
| `for (x in n)` and `for (x in b, c)` | ~40 | $D000 | `for (let i = 0; i < n; i += 1)`, about five times slower for an empty body |
| Error message text | 162 | $D000 | numbered errors (about 20 to print the number) |
| `con` (`print`, `write`, `input`) | 117 | $D000 | |
| `join` | ~88 | $D000 | `s += x` in a loop, which takes time in proportion to the square of the length |
| Wrapping a full row (`EWRAP`, and `ESPLIT` shared with Return) | ~76 | $D000 | typing in a full row beeps |
| Ctrl-E | 110 | $D000 | no way to edit a function but typing it again |
| Tab, and `}` indenting its row (`ECLOSE`, `EREIND`, and `ECTRL` for the control keys) | 100 | $D000 | rows indented by hand: Delete and Space |
| Packages: the mechanism and argument checks | 97 | $D000 | (needed for any package) |
| `math` (`floor`, `ceil`, `rnd`, `sqrt`) | 242 | 85 in $D000, the rest $Cxxx | |
| `math.rnd` | 87 | 48 in $D000 | |
| `math.sqrt` | 58 | $Cxxx | |
| `to.keys` and `os.new` | 123 | mostly $Cxxx | no way to list a dict's keys, or to list or forget the globals but a cold start |
| `to.str` (with output capture, of any length, rows broken for `to.val`, and `plain`) | ~236 | $D000 | |
| `con.at` (and the range check `hw.pdl` shares) | 80 | $D000 | no HTAB, VTAB or POS but `hw.poke` and `hw.peek` of 36 and 37 (`con.at(x, y)` also sets the row's address) |
| `con.inverse` (with lowercase in `PRCH`, and the resets) | 55 | $D000 | no inverse text |
| `con.get` | 23 | $D000 | `hw.peek(49152)` and `hw.poke(49168, 0)` |
| `hw.pdl` | 21 | $D000 | |
| `con.home` | 15 | $D000 | `hw.call(64600)` |
| `con.text` (and 40 or 80 columns) | 65 | $D000 | `hw.peek(49236)` and `hw.call(64313)`, in 40 columns only |
| The editor in 80 columns (`SLDA` and `SSTA`'s screen access, `ECOL`, and the row width `EMAX`) | ~180 | $D000 | 40 columns only |
| Copying rows on the screen 40 bytes at a time (`ECOPY`) | 30 | $D000 | opening and closing rows 3 to 4 times slower |
| `for` in list and dict literals | 78 | $D000 | `push` in a loop, or setting keys in a loop |
| Classes (`"class"` in `d.f(x)`) | 74 | $D000 | `gr.hplot(g, …)` only; a dict's functions aren't passed the dict |
| `hw` | 71 | $D000 | no way to reach the machine without EDEN.SYSTEM |
| Quoted strings in printing (`PRQSTR`) | 69 | $D000 | strings print raw, ambiguous in lists |
| Bitwise `& \| ^ ~` | ~55 | $D000 | (`<<` and `>>` went, for block scope; multiply or divide by a power of 2) |
| Compound assignment `op=` | ~50 | $D000 | `x = x + 1` |
| Escapes in strings (`\x` is 29 of them) | 45 | $D000 | |
| A key set to null is removed (`DDEL`) | 41 | $D000 | keys can't be removed from a dict |
| Comparing strings with `<` and `>` (`STRCMP`) | 35 | $D000 | only `==` and `!=` on strings |
| Passing over a string statement (`STMTS`) | ~31 | $D000 | a string used as a comment is made on the heap each time it runs |
| `?:` | ~30 | $D000 | `if`/`else` |
| `pop`, `push`, `length`, `indexOf` on lists | 26, 12, 7, 14 | $Cxxx | (a string's `indexOf` is Extended Eden's, in RAM) |
| Ctrl-C (`CHKBRK`, and the checks in loops and calls) | ~24 | $D000 | only Ctrl-Reset to stop a program |
| `to.chr` and `to.code` | 23 | $Cxxx | |
| Negative indexes | ~20 | $D000 | |

Gone already, for room: hex literals (about 120; `\x` escapes stay), `??` (22) and
`<<` and `>>`. Removing a feature also removes its keyword or operator from the lexer, a
few bytes more. A feature that isn't needed without the disk could also move to
EDEN.SYSTEM through a hook in page 3, as a string's `indexOf` did: it would then work
only with the disk.
