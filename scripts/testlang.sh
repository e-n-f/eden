#!/bin/sh
# Headless tests of Eden's ROM ("make test") in MAME.
#
# Each test boots the ROM with no disk (or, further down, Eden's ProDOS
# disk), types some lines at the prompt and compares the screen below the
# banner with what is expected.  Last, it checks the ROM checksums.
#
# In the typed text, \n is Return; to type a backslash followed by n, use
# \{n}.
set -e
cd "$(dirname "$0")/.."

# EDEN_TESTROMS: the ROM set to run (default build/mame, Eden's ROM; the
# RAM build, make ram, runs on roms/stock, the stock ROMs).  EDEN_TESTDISK:
# the disk the disk tests boot (default build/eden.po).
ROMS=${EDEN_TESTROMS:-build/mame}
# EDEN_TESTBOOT: seconds to let the disk boot before typing (default 10;
# the RAM build's EDEN.SYSTEM is bigger and takes longer).
BOOT=${EDEN_TESTBOOT:-10}
# EDEN_TESTRAM: set when testing the RAM build (make testram), whose heap
# is laid out differently (a few results that show its layout differ).
RAMB=${EDEN_TESTRAM:-}
# The tests of the ROM alone, without EDEN.SYSTEM (or its memory use):
# not for the RAM build, which is always on its disk.
NODISK="string methods|collector, more than 24K|the mark stack overflows|os without a disk|gr without a disk"
# Nor, in the RAM build, whose memory blocks and file buffers are never
# in its heap (which is aux memory), the tests of how the heap makes room
# for them.
# EDEN_MACHINE (scripts/mame.sh): MAME's driver, apple2ee by default; on
# apple2c (the RAM build on a //c) paddle 0 reads 0 with no joystick, and
# the ROM's version byte ($FBC0) and IRQ vector ($FFFF) differ.
# On apple2gs (a IIgs, ROM 3) the IRQ vector differs too; and MAME crashes
# there when the screen goes from graphics back to text with -video none
# (so it gets a video driver that draws nowhere), and its ADB keyboard
# loses a key pressed again within about 0.2 seconds (so keys are slower).
VIDEO="-video none"
case "${EDEN_MACHINE:-apple2ee}" in
apple2c)  PDL0=0; ROMID="0, 200" ;;
apple2gs) PDL0=255; ROMID="224, 192"; VIDEO="-video soft"
          export SDL_VIDEODRIVER=dummy EDEN_KEYTIME=${EDEN_KEYTIME:-0.2} ;;
*)        PDL0=255; ROMID="224, 195" ;;
esac
INHEAP="os.bload moves its own file's buffer|memory blocks in the heap|memory blocks move objects|memory blocks step over blocks"

screen() {
    if [ -n "$RAMB" ]; then             # (the RAM build: only on its disk)
        diskscreen "$@"; return
    fi
    EDEN_MAMEDIR=$ROMS EDEN_WAIT=3 EDEN_AFTER=${2:-2} \
    EDEN_TYPE="$1" scripts/mame.sh -sl6 "" -video none -sound none \
        -nothrottle -autoboot_script scripts/screen.lua 2>/dev/null
}

fail=0

# The same, booting a copy of the language's ProDOS disk (make disk).
DISK=${EDEN_TESTDISK:-build/eden.po}
diskscreen() {
    cp "$DISK" build/test.po
    EDEN_MAMEDIR=$ROMS EDEN_WAIT=$BOOT EDEN_AFTER=${2:-2} \
    EDEN_TYPE="$1" scripts/mame.sh -flop1 build/test.po $VIDEO \
        -sound none -nothrottle -autoboot_script scripts/screen.lua 2>/dev/null
}

# check NAME TYPED EXPECTED [SECONDS]: EXPECTED is the screen between the
# banner and the final prompt, SECONDS (default 2) after the typing ends.
# skipped NAME: say SKIP and succeed if this build doesn't run test NAME.
skipped() {
    if [ -n "$RAMB" ] && printf "%s\n" "$NODISK" | tr '|' '\n' | grep -qxF "$1"; then
        echo "SKIP: $1 (the ROM without a disk)"; return 0
    fi
    if [ -n "$RAMB" ] && printf "%s\n" "$INHEAP" | tr '|' '\n' | grep -qxF "$1"; then
        echo "SKIP: $1 (blocks aren't in the aux heap)"; return 0
    fi
    return 1
}

check() {
    if skipped "$1"; then return; fi
    out=$(${SCREEN:-screen} "$2" "$4" | sed -n '/^----- screen/,/^-\{18\}$/p' | grep -v '^-----' |
          sed -e :a -e '/^\n*$/{$d;N;ba' -e '}')
    got=$(printf "%s\n" "$out" | sed '1,/^EDEN$/d' | sed '$d')
    if [ "$got" = "$3" ]; then
        echo "PASS: $1"
    else
        echo "FAIL: $1"; fail=1
        echo "--- expected"; printf "%s\n" "$3"; echo "--- got"; printf "%s\n" "$out"
    fi
}

# checktail NAME TYPED EXPECTED [SECONDS]: as check, but EXPECTED is only
# the last rows before the final prompt (for graphics, which move the
# text window, so that the banner scrolls away).
checktail() {
    if skipped "$1"; then return; fi
    out=$(${SCREEN:-screen} "$2" "$4" | sed -n '/^----- screen/,/^-\{18\}$/p' | grep -v '^-----' |
          sed -e :a -e '/^\n*$/{$d;N;ba' -e '}')
    n=$(printf "%s\n" "$3" | wc -l)
    got=$(printf "%s\n" "$out" | sed '$d' | tail -n "$n")
    if [ "$got" = "$3" ]; then
        echo "PASS: $1"
    else
        echo "FAIL: $1"; fail=1
        echo "--- expected"; printf "%s\n" "$3"; echo "--- got"; printf "%s\n" "$out"
    fi
}

check "arithmetic" '7/2\n100000\n2*-3\n1e3\n' \
'>7/2
3.5
>100000
100000
>2*-3
-6
>1e3
1000'

# x - x was not always 0 (WFSUB shifted the FAC a place before lining
# the two up, losing a bit), so a float could be unequal to itself.
check "float self-compare" 'let a = 4194305/4194304\n[a == a, a - a, a < a, a > a]\n' \
'>let a = 4194305/4194304
>[a == a, a - a, a < a, a > a]
[true, 0, false, false]'

check "integer range" '65535+1\n65535 + 1 - 1\n-65536\n-65536 - 1\n-(-65536)\n6/2\n1e38*10\n' \
'>65535+1
65536
>65535 + 1 - 1
65535
>-65536
-65536
>-65536 - 1
-65537
>-(-65536)
65536
>6/2
3
>1e38*10
?overflow error'

# Bitwise operators are signed, on the 24-bit two's complement integers
# are kept in (as JavaScript's are on 32 bits): ~5 is -6.  Anything but
# an integer is a type error.
check "bitwise" '255 & 15\n~0\n32768 | 3\n-1 & 255\n6 ^ 3\n[~5, ~-1, -1 | 0, 40000 ^ -1]\n[~65535, 65535 & -1, 2.0 & 3]\n1.5 & 1\n~"a"\n' \
'>255 & 15
15
>~0
-1
>32768 | 3
32771
>-1 & 255
255
>6 ^ 3
5
>[~5, ~-1, -1 | 0, 40000 ^ -1]
[-6, 0, -1, -40001]
>[~65535, 65535 & -1, 2.0 & 3]
[-65536, 65535, 2]
>1.5 & 1
?type error
>~"a"
?type error'

check "comparison and logic" '1<2 && 2<3\n1==1.0\n"a"<"b"\n"ab"=="ab"\n1=="1"\n3>2 ? "yes" : "no"\n!(1>2)\n' \
'>1<2 && 2<3
true
>1==1.0
true
>"a"<"b"
true
>"ab"=="ab"
true
>1=="1"
false
>3>2 ? "yes" : "no"
"yes"
>!(1>2)
true'

check "precedence" '10-4-3\n2+3*4-1\n(2+3)*4\n1|2^3&4\n1<2==true\nfalse ? 1 : true ? 2 : 3\n' \
'>10-4-3
3
>2+3*4-1
13
>(2+3)*4
20
>1|2^3&4
3
>1<2==true
true
>false ? 1 : true ? 2 : 3
2'

check "strings" '"a\tb\{n}\"q\"\\"\n"\x41\x7f\e"\n"\{n}" == "\r"\n"x" < "xy"\n"abd" > "abc"\n"hello" + ", " + "world"\n"" + "x"\n' \
'>"a\tb\n\"q\"\\"
"a\tb\n\"q\"\\"
>"\x41\x7f\e"
"A\x7F\e"
>"\n" == "\r"
true
>"x" < "xy"
true
>"abd" > "abc"
true
>"hello" + ", " + "world"
"hello, world"
>"" + "x"
"x"'

check "errors" '1 && 2\n"a" - 1\n1/0\n(1+2]\n{^X}1 2\n{^X}"abc\n{^X}5 % 2\n{^X}' \
'>1 && 2
?type error
>"a" - 1
?type error
>1/0
?div by zero error
>(1+2]
     ^
?syntax error
>1 2
   ^
?syntax error
>"abc
 ^
?syntax error
>5 % 2
   ^
?syntax error'

check "lists" '[1,2,3]\n[]\n[1,[2,"abc"],3.5,null]\n[1,2,]\n[1,2]==[1,2]\nfalse ? [1,[2,3]] : [4]\n' \
'>[1,2,3]
[1, 2, 3]
>[]
[]
>[1,[2,"abc"],3.5,null]
[1,
  [2, "abc"], 3.5, null
]
>[1,2,]
[1, 2]
>[1,2]==[1,2]
false
>false ? [1,[2,3]] : [4]
[4]'

# A list too long for its row breaks after a ",", where the next item
# won't fit, at the prompt and in con.print alike; one that fits stays
# on its row.
check "long lists" 'let m = [for (let i in 12) i * 1111]
m
con.print(m)
[3.14159, 0.841471, 0.540302, 1.5574]
' \
'>let m = [for (let i in 12) i * 1111]
>m
[0, 1111, 2222, 3333, 4444, 5555, 6666,
  7777, 8888, 9999, 11110, 12221
]
>con.print(m)
[0, 1111, 2222, 3333, 4444, 5555, 6666,
  7777, 8888, 9999, 11110, 12221
]
>[3.14159, 0.841471, 0.540302, 1.5574]
[3.14159, 0.841471, 0.540302, 1.5574]'

check "indexing" '[10,20,30][-1]\n[10,20,30][3]\n"hello"[1]\n"hello"[-1]\n[[1,2],[3,[4,5]]][1][1][0]\n-[5][0]\n[1]["a"]\n' \
'>[10,20,30][-1]
30
>[10,20,30][3]
?bad index error
>"hello"[1]
"e"
>"hello"[-1]
"o"
>[[1,2],[3,[4,5]]][1][1][0]
4
>-[5][0]
-5
>[1]["a"]
?type error'

check "list methods" '[1,2,3].length()\n[1,2].push(3)\n[].push(1)\n[1,2,3].pop()\n[[].pop()]\n[1,"a",[2.5]].join()\n[1,"a",2.5].indexOf(2.5)\n' \
'>[1,2,3].length()
3
>[1,2].push(3)
3
>[].push(1)
1
>[1,2,3].pop()
3
>[[].pop()]
[null]
>[1,"a",[2.5]].join()
"1a[2.5]"
>[1,"a",2.5].indexOf(2.5)
2'

# (A string's indexOf, slice and the rest are EDEN.SYSTEM's: without it,
# no method.)
check "string methods" '"hello".length()\n"banana".indexOf("nan")\n"ab".join()\n"ab".slice(1)\n"ab".toUpperCase()\n"a b".split(" ")\n' \
'>"hello".length()
5
>"banana".indexOf("nan")
?no method error
>"ab".join()
?no method error
>"ab".slice(1)
?no method error
>"ab".toUpperCase()
?no method error
>"a b".split(" ")
?no method error'

check "method errors" '[1,2].foo()\n[1].push()\n(5).length()\n"ab".push(1)\n"x".y\nmath.foo()\ncon.print\n[,]\n{^X}' \
'>[1,2].foo()
?no method error
>[1].push()
?arg count error
>(5).length()
?no method error
>"ab".push(1)
?no method error
>"x".y
?type error
>math.foo()
foo
?unknown name error
>con.print
print
?unknown name error
>[,]
  ^
?syntax error'

check "variables" 'let x = 5\nx = x + 1; x\nx += 10\nlet x = 1\nx\ny\nlet s = "ab"; s += "cd"; s\n' \
'>let x = 5
>x = x + 1; x
6
>x += 10
>let x = 1
?dup name error
>x
16
>y
y
?unknown name error
>let s = "ab"; s += "cd"; s
"abcd"'

# There are no comments: a string on its own does their work.  Running
# from the code (in a function, or a loop's later passes) it isn't even
# made: f(50) uses only the call's environment on the heap, where the
# same loop making the string each pass would use about 1,400 bytes.  At
# the prompt, a string that is the last statement is printed.
check "strings as comments" 'let h = () => {LBRACE}
let p = hw.peek(243) * 256
return p + hw.peek(242) {RBRACE}
let f = (n) => {LBRACE}
"counts to n"
for (let i = 0; i < n; i += 1) {LBRACE}
"a comment in a loop body" {RBRACE}
{RBRACE}
{WAIT}let a = h(); f(50); h() - a < 100
{WAIT}"a note"; 1
"at the prompt it prints"
1 // no
{WAIT}{^X}' \
'>let h = () => {
+  let p = hw.peek(243) * 256
+  return p + hw.peek(242) }
>let f = (n) => {
+  "counts to n"
+  for (let i = 0; i < n; i += 1) {
+    "a comment in a loop body" }
+}
>let a = h(); f(50); h() - a < 100
true
>"a note"; 1
1
>"at the prompt it prints"
"at the prompt it prints"
>1 // no
    ^
?syntax error' 4

check "assignment errors" 'y += 2\n-x = 1\n{^X}x = y = 1\n{^X}let true = 1\n{^X}(x) = 1\n{^X}"ab"[0] = "c"\n' \
'>y += 2
y
?unknown name error
>-x = 1
    ^
?syntax error
>x = y = 1
       ^
?syntax error
>let true = 1
     ^
?syntax error
>(x) = 1
     ^
?syntax error
>"ab"[0] = "c"
?type error'

# At the prompt, outside any function, assigning a name that isn't
# declared makes it a global (SETNEW, RESOLVE); anything else with it
# is still an unknown name, as is assigning it in a function or as
# for's variable.
check "assigning at the prompt makes a global" 'n = 5\nn\nif (true) {LBRACE} w = n + 2 {RBRACE}\nw\nlet g = () => q\nq = 3; g()\nlet h = () => {LBRACE} z = 1 {RBRACE}\nh()\nlet k = () => {LBRACE} n = 9 {RBRACE}\nk(); n\nfor (i in 3) {LBRACE} i {RBRACE}\n' \
'>n = 5
>n
5
>if (true) { w = n + 2 }
>w
7
>let g = () => q
>q = 3; g()
3
>let h = () => { z = 1 }
>h()
z
?unknown name error
>let k = () => { n = 9 }
>k(); n
9
>for (i in 3) { i }
i
?unknown name error' 12

check "dicts" 'let d = {LBRACE}"a": 1, "b c": [2], 7: true,{RBRACE}\nd\n[d.z, d.a + d["a"]]\nd.n = 1; d.n *= 4; d[7] = false; d\nlet e = {LBRACE}"x": d, "y": true ? 2 : 3{RBRACE}\ne.x.n += e.y; d.n\n' \
'>let d = {"a": 1, "b c": [2], 7: true,}
>d
{"a": 1,
  "b c": [2], 7: true
}
>[d.z, d.a + d["a"]]
[null, 2]
>d.n = 1; d.n *= 4; d[7] = false; d
{"a": 1,
  "b c": [2], 7: false, "n": 4
}
>let e = {"x": d, "y": true ? 2 : 3}
>e.x.n += e.y; d.n
6'

check "dict errors" '{LBRACE}"a": 1{RBRACE}\n{^X}[1].x\n{LBRACE}{RBRACE}.f()\n{^X}({LBRACE}{RBRACE}).f()\n' \
'>{"a": 1}
     ^
?syntax error
>[1].x
?type error
>{}.f()
   ^
?syntax error
>({}).f()
f
?unknown name error'

# to.keys(): the globals' names; os.new forgets them all, and the
# rest of its entry, and a function that used a global doesn't come back.
check "globals" 'to.keys()
let a = 1; let b = "x"
let f = () => a
f(); to.keys()
os.new(); 5
a
to.keys()
let a = 2; let f = 3
[a, f, to.keys()]
' \
'>to.keys()
[]
>let a = 1; let b = "x"
>let f = () => a
>f(); to.keys()
["a", "b", "f"]
>os.new(); 5
>a
a
?unknown name error
>to.keys()
[]
>let a = 2; let f = 3
>[a, f, to.keys()]
[2, 3,
  ["a", "f"]
]'

# to.keys(d): a dict's keys, in the order they were added (a removed
# key's place is taken by the last); not a dict is a type error.  The
# loop makes about 75K, so it collects, some of the time while to.keys
# makes its list, and the keys still come out right.
check "to.keys" 'let d = {LBRACE}"x": 1, "y": 2, "z": [3]{RBRACE}
to.keys(d)
d.w = 4; d.x = null; to.keys(d)
to.keys({LBRACE}{RBRACE})
to.keys(d, 1)
to.keys([1, 2])
let k = 0
for (let i = 0; i < 1000; i += 1) {LBRACE}
k = [to.keys(d), to.str(d), i] {RBRACE}
{WAIT9}{WAIT9}{WAIT9}{WAIT9}{WAIT9}{WAIT9}[k[0], k[2]]
' \
'>let d = {"x": 1, "y": 2, "z": [3]}
>to.keys(d)
["x", "y", "z"]
>d.w = 4; d.x = null; to.keys(d)
["w", "y", "z"]
>to.keys({})
[]
>to.keys(d, 1)
?arg count error
>to.keys([1, 2])
?type error
>let k = 0
>for (let i = 0; i < 1000; i += 1) {
+  k = [to.keys(d), to.str(d), i] }
>[k[0], k[2]]
[
  ["w", "y", "z"], 999
]'

# Classes: a missing field's call goes to the dict's "class", with the
# dict first; a class's class is tried next; a package can be a class.
check "classes" 'let k = {LBRACE}"f": (s, x) => s.n + x{RBRACE}
let o = {LBRACE}"n": 5, "class": k{RBRACE}
o.f(3)
o.f = (x) => x; o.f(3)
o.f = null; o.n = 7; o.f(1)
let p = {LBRACE}"n": 1, "class": o{RBRACE}
p.f(1)
p.g()
' \
'>let k = {"f": (s, x) => s.n + x}
>let o = {"n": 5, "class": k}
>o.f(3)
8
>o.f = (x) => x; o.f(3)
3
>o.f = null; o.n = 7; o.f(1)
8
>let p = {"n": 1, "class": o}
>p.f(1)
2
>p.g()
g
?unknown name error'

check "classes, packages" 'let q = {LBRACE}"class": math{RBRACE}
q.sqrt()
q.foo()
({LBRACE}"class": 5{RBRACE}).f()
({LBRACE}"class": {LBRACE}{RBRACE}{RBRACE}).f()
' \
'>let q = {"class": math}
>q.sqrt()
?type error
>q.foo()
foo
?unknown name error
>({"class": 5}).f()
?no method error
>({"class": {}}).f()
f
?unknown name error'

P='(((((((((((((((((((((((((((((((((((((('     # (a row: 38)
check "if and blocks" 'let a = 0; if (true) {LBRACE} a = 1 {RBRACE} a
if (a == 2) {LBRACE} a = 3 {RBRACE} else {LBRACE} a = 4 {RBRACE} a
if (a<0) {LBRACE}{RBRACE} else if (a>3) {LBRACE}a=5{RBRACE}; a
{LBRACE} a += 1; a *= 2 {RBRACE} a
if (a > 1) {LBRACE}\nif (a > 20) {LBRACE} a = 0 {RBRACE} else {LBRACE}\na = 1 {RBRACE} {RBRACE}\na
' \
'>let a = 0; if (true) { a = 1 } a
1
>if (a == 2) { a = 3 } else { a = 4 } a
4
>if (a<0) {} else if (a>3) {a=5}; a
5
>{ a += 1; a *= 2 } a
12
>if (a > 1) {
+  if (a > 20) { a = 0 } else {
+    a = 1 } }
>a
1'

# Block scope at the prompt: a for's let and a block's are the entry's,
# not globals, so the loop can be typed again; a closure keeps its block's.
check "block scope at the prompt" 'let s = 0
for (let i = 0; i < 4; i += 1) {LBRACE}
s += i {RBRACE}
{WAIT}for (let i = 0; i < 4; i += 1) {LBRACE}
s += i {RBRACE}
{WAIT}s
i
{WAIT}{LBRACE} let s = 5; con.print(s) {RBRACE}
{WAIT}s
let f = null
{WAIT}{LBRACE} let z = 7; f = () => z {RBRACE}
{WAIT}f()
' \
'>let s = 0
>for (let i = 0; i < 4; i += 1) {
+  s += i }
>for (let i = 0; i < 4; i += 1) {
+  s += i }
>s
12
>i
i
?unknown name error
>{ let s = 5; con.print(s) }
5
>s
12
>let f = null
>{ let z = 7; f = () => z }
>f()
7'

# Block scope, in a function: for's let and a block's are gone after it,
# an inner let hides an outer one, and a closure keeps its variable.
check "block scope" 'let f = () => {LBRACE}
let r = []
for (let i = 0; i < 3; i += 1) {LBRACE}
let j = i * 2; r.push(j) {RBRACE}
let i = 9; let j = 8
r.push(i + j); return r {RBRACE}
f()
let g = (x) => {LBRACE}
let y = 1
{LBRACE} let y = 2; x += y {RBRACE}
return x + y {RBRACE}
g(10)
' \
'>let f = () => {
+  let r = []
+  for (let i = 0; i < 3; i += 1) {
+    let j = i * 2; r.push(j) }
+  let i = 9; let j = 8
+  r.push(i + j); return r }
>f()
[0, 2, 4, 17]
>let g = (x) => {
+  let y = 1
+  { let y = 2; x += y }
+  return x + y }
>g(10)
13'

check "block scope, closures" 'let h = () => {LBRACE}
let c = 0
{LBRACE} let z = 5; c = () => z {RBRACE}
return c() {RBRACE}
h()
let k = () => {LBRACE} {LBRACE} let z = 0 {RBRACE}
return z {RBRACE}
k()
' \
'>let h = () => {
+  let c = 0
+  { let z = 5; c = () => z }
+  return c() }
>h()
5
>let k = () => { { let z = 0 }
+  return z }
>k()
z
?unknown name error'

# There are no ++ and -- (they were read as += 1 and -= 1, and so
# listed differently from how they were typed): i++ is a syntax error,
# and i--1 is i - -1.
check "no ++ or --, and keys and lets" 'let i = 5; i += 1; i
i++
{WAIT}{^X}i--1
let k = "z"; ({LBRACE}"a": 1, k: 2{RBRACE})
({LBRACE}a: 1{RBRACE})
let x
{^X}' \
'>let i = 5; i += 1; i
6
>i++
   ^
?syntax error
>i--1
7
>let k = "z"; ({"a": 1, k: 2})
{"a": 1, "z": 2}
>({a: 1})
a
?unknown name error
>let x
      ^
?syntax error'

check "for loops" 'let s = 0\nfor (let i = 0; i < 5; i += 1) {LBRACE}\ns += i {RBRACE}\ns
{WAIT}for (;s > 3;) {LBRACE} s -= 4 {RBRACE} s
{WAIT}for (s = 0; ; s += 1) {LBRACE}\nif (s == 7) {LBRACE} break {RBRACE} {RBRACE}\ns
{WAIT}let n = 0\nfor (let k = 0; k < 9; k += 1) {LBRACE}\nif ([0, 3, 6].indexOf(k) >= 0) {LBRACE}\ncontinue {RBRACE}\nn += k {RBRACE}\nn
' \
'>let s = 0
>for (let i = 0; i < 5; i += 1) {
+  s += i }
>s
10
>for (;s > 3;) { s -= 4 } s
2
>for (s = 0; ; s += 1) {
+  if (s == 7) { break } }
>s
7
>let n = 0
>for (let k = 0; k < 9; k += 1) {
+  if ([0, 3, 6].indexOf(k) >= 0) {
+    continue }
+  n += k }
>n
27'

# for in a list literal: the body is an element, perhaps after if/else.
check "for in a list" 'let m = [[1, 2], [3]]
[for (let x in m)\n[for (let y in x) y * 10]]
{WAIT}[for (let c in "abc") c, "d"]
{WAIT}[0, for (let i = 1; i < 4; i += 1) i]
{WAIT}let f = () => [for (let x in m) x]
f
' \
'>let m = [[1, 2], [3]]
>[for (let x in m)
+  [for (let y in x) y * 10]]
[
  [10, 20],
  [30]
]
>[for (let c in "abc") c, "d"]
["a", "b", "c", "d"]
>[0, for (let i = 1; i < 4; i += 1) i]
[0, 1, 2, 3]
>let f = () => [for (let x in m) x]
>f
() => [for (let x in m) x]'

check "for in a list, if and errors" 'let m = [[1, 2], [3]]
[for (let x in [1, 5, 2, 7])\nif (x > 2) x else 0]
{WAIT}[for (let x in m) if (false) x]
{WAIT}[for (let x in [1]) ({LBRACE}"a": x{RBRACE})]
{WAIT}[for (let x in [1]) {LBRACE}"a": x{RBRACE}]
{WAIT}{^X}for (let x in m) x
{^X}' \
'>let m = [[1, 2], [3]]
>[for (let x in [1, 5, 2, 7])
+  if (x > 2) x else 0]
[0, 5, 0, 7]
>[for (let x in m) if (false) x]
[]
>[for (let x in [1]) ({"a": x})]
[
  {"a": 1}
]
>[for (let x in [1]) {"a": x}]
                         ^
?syntax error
>for (let x in m) x
                  ^
?syntax error'

# for in a dict literal: the body is a key and value.
check "for in a dict" 'let d = {LBRACE}for (let k in "ab") k: k{RBRACE}
d
{WAIT}let e = {LBRACE}"z": 0,\nfor (let i = 0; i < 4; i += 1)\nif ((i & 1) == 0) i: [i, -i]{RBRACE}
e
{WAIT}[for (let x in [1, 2])\n({LBRACE}for (let y in [x]) y: x{RBRACE})]
' \
'>let d = {for (let k in "ab") k: k}
>d
{"a": "a", "b": "b"}
>let e = {"z": 0,
+  for (let i = 0; i < 4; i += 1)
+  if ((i & 1) == 0) i: [i, -i]}
>e
{"z": 0,
  0: [0, 0],
  2: [2, -2]
}
>[for (let x in [1, 2])
+  ({for (let y in [x]) y: x})]
[
  {1: 1},
  {2: 2}
]'

check "for in a dict, in a function and errors" 'let g = (l) => {LBRACE}\nreturn {LBRACE}for (let x in l) x: 1{RBRACE} {RBRACE}
g
g(["p"])
{WAIT}let h = {LBRACE}"a": 1, for (let x in [1]) x{RBRACE}
{^X}' \
'>let g = (l) => {
+  return {for (let x in l) x: 1} }
>g
(l) => {
  return {for (let x in l) x: 1}
}
>g(["p"])
{"p": 1}
>let h = {"a": 1, for (let x in [1]) x}
                                      ^
?syntax error'

# for (coll) and for (start, coll): no variable (FOR pushes null in the
# name's place, and FORIN sets nothing).  An assignment, or a boolean,
# isn't a count.
check "for without a name" 'let c = 0\nfor (10) {LBRACE} c += 1 {RBRACE}\nc\n[for (2, 5) "x"]\nfor ("ab") {LBRACE}\nfor (let i in 3) {LBRACE} c += i {RBRACE}{RBRACE}\nc\nfor (9) {LBRACE}\nc += 5; if (c > 20) {LBRACE} break {RBRACE}{RBRACE}\nc\n' \
'>let c = 0
>for (10) { c += 1 }
>c
10
>[for (2, 5) "x"]
["x", "x", "x"]
>for ("ab") {
+  for (let i in 3) { c += i }}
>c
16
>for (9) {
+  c += 5; if (c > 20) { break }}
>c
21' 12

check "for without a name, listed" 'let c = 5\nlet f = () => {LBRACE} for (2) {LBRACE} c = 0 {RBRACE} {RBRACE}\nf\nf(); c\nfor (c = 3) 1\n{^X}for (true) {LBRACE} 1 {RBRACE}\n' \
'>let c = 5
>let f = () => { for (2) { c = 0 } }
>f
() => {
  for (2) {
    c = 0
  }
}
>f(); c
0
>for (c = 3) 1
           ^
?syntax error
>for (true) { 1 }
?type error' 12

check "for in" 'let l = []\nfor (let x in [1, 2, 3]) {LBRACE}\nl.push(x * x) {RBRACE}\nl
{WAIT}let d = {LBRACE}"a": 1, "b": 2{RBRACE}\nfor (let k in d) {LBRACE} l.push(k) {RBRACE}\nl
{WAIT}let x = 0\nfor (x in "hi") {LBRACE} l.push(x) {RBRACE}\nl.length()
{WAIT}for (x in []) {LBRACE} l = 0 {RBRACE} x
' \
'>let l = []
>for (let x in [1, 2, 3]) {
+  l.push(x * x) }
>l
[1, 4, 9]
>let d = {"a": 1, "b": 2}
>for (let k in d) { l.push(k) }
>l
[1, 4, 9, "a", "b"]
>let x = 0
>for (x in "hi") { l.push(x) }
>l.length()
7
>for (x in []) { l = 0 } x
"i"'

# for (x in n) counts from 0 to n - 1; for (x in b, c) starts at b,
# where c is a count, a list, a string or a dict.  A start at or past the end
# (or negative) runs nothing; a start that isn't whole is a type error.
check "for counts and ranges" '[for (let i in 5) i]
[for (let i in 2, 5) i]
let a = [10, 20, 30, 40]
[for (let x in 2, a) x]
[for (let c in 1, "hello") c].join()
[for (let i in -1, 3) i]
[for (let i in 0.5, 3) i]
[for (let i in 5, 3) i]
' \
'>[for (let i in 5) i]
[0, 1, 2, 3, 4]
>[for (let i in 2, 5) i]
[2, 3, 4]
>let a = [10, 20, 30, 40]
>[for (let x in 2, a) x]
[30, 40]
>[for (let c in 1, "hello") c].join()
"ello"
>[for (let i in -1, 3) i]
[]
>[for (let i in 0.5, 3) i]
?type error
>[for (let i in 5, 3) i]
[]'

check "for counts, in a function" 'let n = 0
for (let i in 1000) {LBRACE} n += i {RBRACE}
{WAIT6}n
let f = (l) => [for (let i in 1, l) i]
f
[f(3), f("ab"), f(0)]
let d = {LBRACE}"a": 1, "b": 2, "c": 3{RBRACE}
[for (let k in 1, d) k]
' \
'>let n = 0
>for (let i in 1000) { n += i }
>n
499500
>let f = (l) => [for (let i in 1, l) i]
>f
(l) => [for (let i in 1, l) i]
>[f(3), f("ab"), f(0)]
[
  [1, 2],
  ["b"],
  []
]
>let d = {"a": 1, "b": 2, "c": 3}
>[for (let k in 1, d) k]
["b", "c"]'

# l.join() is to.str of each element, one after another, strings as
# they are (all 8 bits of each character); as long as to.str allows.
check "join" '[].join()
["a", "b"].join()
[1, ["a"], 2.5, null].join()
let l = [for (let i in 300) i]
{WAIT9}let s = l.join()
{WAIT6}[s.length(), s[789]]
let t = "a\x00\x80\xff\x0d\x84b"
[for (let c in t) c].join() == t
[1].join(2)
' \
'>[].join()
""
>["a", "b"].join()
"ab"
>[1, ["a"], 2.5, null].join()
"1[\"a\"]2.5null"
>let l = [for (let i in 300) i]
>let s = l.join()
>[s.length(), s[789]]
[790, "9"]
>let t = "a\x00\x80\xff\x0d\x84b"
>[for (let c in t) c].join() == t
true
>[1].join(2)
?arg count error'

check "nested loops" 'let l = []\nfor (let i = 0; i < 3; i += 1) {LBRACE}\nlet t = i * 2\nfor (let j in [1, 2, 3]) {LBRACE}\nif (j == 2) {LBRACE} continue {RBRACE}\nif (j > i) {LBRACE} break {RBRACE}\nl.push(t + j) {RBRACE} {RBRACE}\nl
{WAIT}t
let i = 0
for (let i = 0; i < 1; i += 1) {LBRACE}{RBRACE}
' \
'>let l = []
>for (let i = 0; i < 3; i += 1) {
+  let t = i * 2
+  for (let j in [1, 2, 3]) {
+    if (j == 2) { continue }
+    if (j > i) { break }
+    l.push(t + j) } }
>l
[3, 5]
>t
t
?unknown name error
>let i = 0
>for (let i = 0; i < 1; i += 1) {}'

check "statement errors" 'break
{^X}for (1 in [1]) {LBRACE}{RBRACE}
{^X}for (let z = 1 in [1]) {LBRACE}{RBRACE}
{^X}for (let x in null) {LBRACE}{RBRACE}
if (1) {LBRACE}{RBRACE}
else {LBRACE}{RBRACE}
{^X}' \
'>break
 ^
?syntax error
>for (1 in [1]) {}
        ^
?syntax error
>for (let z = 1 in [1]) {}
                ^
?syntax error
>for (let x in null) {}
?type error
>if (1) {}
?type error
>else {}
 ^
?syntax error'

check "functions" 'let sq = (x) => x * x; sq(7)
sq
let sum = (l) => {LBRACE}\nlet s = 0\nfor (let x in l) {LBRACE} s += x {RBRACE}\nreturn s {RBRACE}
{WAIT}sum([1, 2, 3]); [sq, sum([])]
let o = {LBRACE}"i": (k) => k + 1{RBRACE}; o.i(4)
let nb = () => {LBRACE} 1 {RBRACE}; [nb()]
' \
'>let sq = (x) => x * x; sq(7)
49
>sq
(x) => x * x
>let sum = (l) => {
+  let s = 0
+  for (let x in l) { s += x }
+  return s }
>sum([1, 2, 3]); [sq, sum([])]
[
  (x) => x * x, 0
]
>let o = {"i": (k) => k + 1}; o.i(4)
5
>let nb = () => { 1 }; [nb()]
[null]'

check "closures and recursion" 'let mk = () => {LBRACE}\nlet n = 0\nreturn () => {LBRACE} n += 1; return n {RBRACE} {RBRACE}
let c = mk(); c(); c(); c()
let add = (a) => (b) => a + b; add(1)
add(2)(3)
let f = (n) => n < 2 ? 1 : n * f(n-1)
f(10)
' \
'>let mk = () => {
+  let n = 0
+  return () => { n += 1; return n } }
>let c = mk(); c(); c(); c()
3
>let add = (a) => (b) => a + b; add(1)
(b) => a + b
>add(2)(3)
5
>let f = (n) => n < 2 ? 1 : n * f(n-1)
>f(10)
3628800'

# me is the function running, whatever it is called: renamed, its name
# set to null, or with none; in a function made inside it, me is that
# one.  It is a local (slot 0), so a parameter can't be called me, and
# outside any function it is an ordinary name.
check "me" 'let f = (n) => n < 2 ? 1 : n * me(n-1)
let g = f; f = null; g(5)
((n) => n < 1 ? 0 : 1 + me(n - 1))(7)
let h = () => me; [h() == h, g == h]
let o = () => () => me; o()()
let p = (a, b, c) => [c, b, a]
p(1, 2, 3)
me
let q = (me) => 1
{^X}' \
'>let f = (n) => n < 2 ? 1 : n * me(n-1)
>let g = f; f = null; g(5)
120
>((n) => n < 1 ? 0 : 1 + me(n - 1))(7)
7
>let h = () => me; [h() == h, g == h]
[true, false]
>let o = () => () => me; o()()
() => me
>let p = (a, b, c) => [c, b, a]
>p(1, 2, 3)
[3, 2, 1]
>me
me
?unknown name error
>let q = (me) => 1
          ^
?dup name error'

# A call runs from a copy of the function's code on the value stack, or
# from one that is running already (FNCOPY): so e and o, which call each
# other, make a copy each, not one a call (which would run out of memory
# long before 600 deep).
check "mutual recursion" 'let o = 0
let e = (n) => n == 0 ? 1 : o(n - 1)
o = (n) => n == 0 ? 0 : e(n - 1)
{WAIT9}[e(10), o(7), e(600)]
' \
'>let o = 0
>let e = (n) => n == 0 ? 1 : o(n - 1)
>o = (n) => n == 0 ? 0 : e(n - 1)
>[e(10), o(7), e(600)]
[1, 1, 1]' 15

# A full heap: a call collects first if the value stack, which it moves
# the 6502 stack to, has little room left (ALLOCH only keeps RESERVE).
checktail "recursion near a full heap" 'let r = (n) => (n == 0 ? 0 :
1 + r(n - 1))
let s = 0
for (let i = 0; i < 150; i += 1) {LBRACE}
let g = [i, i, i, i, i, i]
s += r(20) {RBRACE}
{WAIT9}{WAIT9}{WAIT9}{WAIT9}{WAIT9}{WAIT9}s
' \
'>s
3000' 5

check "scope" 'let z = 1; let g = () => {LBRACE}\nlet z = 2; return z {RBRACE}\ng() + z
let w = () => later
let later = 9; w()
let fs = []\nfor (let i = 0; i < 3; i += 1) {LBRACE}\nfs.push(() => i) {RBRACE}\nfs[0]()
' \
'>let z = 1; let g = () => {
+  let z = 2; return z }
>g() + z
3
>let w = () => later
>let later = 9; w()
9
>let fs = []
>for (let i = 0; i < 3; i += 1) {
+  fs.push(() => i) }
>fs[0]()
3'

check "globals" 'let g = 1; let f = () => g; f()
let h = () => k; let k = 5; h()
k = 6; h()
g = [g]; f()
let c = 0; let inc = () => {LBRACE} c += 1 {RBRACE}\ninc(); inc(); c
' \
'>let g = 1; let f = () => g; f()
1
>let h = () => k; let k = 5; h()
5
>k = 6; h()
6
>g = [g]; f()
[1]
>let c = 0; let inc = () => { c += 1 }
>inc(); inc(); c
2'

check "recursive globals" 'let m = (n) => n > 0 ? n + m(n-1) : 0\nm(4)
m(5)
' \
'>let m = (n) => n > 0 ? n + m(n-1) : 0
>m(4)
10
>m(5)
15'

check "collector" 'let keep = []\nfor (let i = 0; i < 300; i += 1) {LBRACE}\nkeep.push([i]) {RBRACE}\n{WAIT5}keep.length()
let g = 0\nfor (let j = 0; j < 1600; j += 1) {LBRACE}\ng = [j, j] {RBRACE}\n{WAIT30}[g, keep[0], keep[299], keep.length()]
' \
'>let keep = []
>for (let i = 0; i < 300; i += 1) {
+  keep.push([i]) }
>keep.length()
300
>let g = 0
>for (let j = 0; j < 1600; j += 1) {
+  g = [j, j] }
>[g, keep[0], keep[299], keep.length()]
[
  [1599, 1599],
  [0],
  [299], 300
]' 5

check "collector and functions" 'let mk = () => {LBRACE}\nlet n = 0\nreturn () => {LBRACE} n += 1; return n {RBRACE} {RBRACE}\nlet c = mk(); c()
let junk = (k) => {LBRACE}\nlet t = 0\nfor (let q = 0; q < k; q += 1) {LBRACE}\nt = [q, q] {RBRACE}\nreturn t {RBRACE}\nlet deep = (n) => (n == 0 ?\njunk(1600)[0] : 1 + deep(n - 1))\ndeep(20)
{WAIT35}[c(), mk()(), c()]
' \
'>let mk = () => {
+  let n = 0
+  return () => { n += 1; return n } }
>let c = mk(); c()
1
>let junk = (k) => {
+  let t = 0
+  for (let q = 0; q < k; q += 1) {
+    t = [q, q] }
+  return t }
>let deep = (n) => (n == 0 ?
+  junk(1600)[0] : 1 + deep(n - 1))
>deep(20)
1619
>[c(), mk()(), c()]
[2, 1, 3]'

check "collector and strings" 'let s = ""\nfor (let k = 0; k < 1500; k += 1) {LBRACE}\ns = s + "abc"\nif (s.length() > 60) {LBRACE} s = "xy" {RBRACE} {RBRACE}\n{WAIT30}s
' \
'>let s = ""
>for (let k = 0; k < 1500; k += 1) {
+  s = s + "abc"
+  if (s.length() > 60) { s = "xy" } }
>s
"xyabcabcabcabcabcabcabcabcabcabc" +
"abcabcabcabcabcabcabcabcabc"' 5

# A function's code block moves while it runs: collections during h (its
# garbage strings) slide it down past t's dropped list.  Each place
# kept in it (a loop's, the caller's in a frame, an assignment's name on
# the value stack, a for's, a method's name; to.val's in the disk tests) is an offset.
checktail "code moves while it runs" 'let z = "0123456789"
z = z + z + z + z; z = z + z + z
let t = []
for (let i=0; i<300; i+=1) {LBRACE}
t.push([i]) {RBRACE}
{WAIT9}let h = (n) => {LBRACE} let k = []
for (let i=0; i<n; i+=1) {LBRACE}
let j = z + z
k.push("s" + to.str(i)) {RBRACE}
return k {RBRACE}
t = null
let w = 0; w = h(300)[199]
{WAIT9}{WAIT9}w
let c = 0
let f = (n) => {LBRACE}
for (let x in h(n)) {LBRACE} c += 1 {RBRACE} {RBRACE}
f(300); c
{WAIT9}{WAIT9}let q = []; q.push(h(300)[9]); q
{WAIT9}{WAIT9}to.str(h).length()
' \
'>let w = 0; w = h(300)[199]
>w
"s199"
>let c = 0
>let f = (n) => {
+  for (let x in h(n)) { c += 1 } }
>f(300); c
300
>let q = []; q.push(h(300)[9]); q
["s9"]
>to.str(h).length()
119' 30

check "collector, more than 24K" 'let b2 = []\nfor (let j = 0; j < 1000; j += 1) {LBRACE}\nb2.push([j, "str" + "ing"]) {RBRACE}\n{WAIT60}[b2.length(), b2[999], b2[0]]
' \
'>let b2 = []
>for (let j = 0; j < 1000; j += 1) {
+  b2.push([j, "str" + "ing"]) }
>[b2.length(), b2[999], b2[0]]
[1000,
  [999, "string"],
  [0, "string"]
]' 5

check "function errors" 'return 5
{^X}let h = (a) => a; h(1, 2)
5(1)
let d = (a, a) => a
{^X}for (;;) {LBRACE} let q = () => {LBRACE} break {RBRACE} {RBRACE}
{^X}let x = 5; true ? 1 : x
' \
'>return 5
 ^
?syntax error
>let h = (a) => a; h(1, 2)
?arg count error
>5(1)
?type error
>let d = (a, a) => a
             ^
?dup name error
>for (;;) { let q = () => { break } }
                            ^
?syntax error
>let x = 5; true ? 1 : x
1'

check "too complex" "${P}\n{^X}2+2\n" \
'>((((((((((((((((((((((((((((((((((((((
                           ^
?too complex error
>2+2
4'

check "con" 'con.print("a", 1, [2, "b"])\ncon.write("x="); con.print(5)
con.write("? "); let n = con.input()\nbob\ncon.print("hi ", n)
' \
'>con.print("a", 1, [2, "b"])
a1[2, "b"]
>con.write("x="); con.print(5)
x=5
>con.write("? "); let n = con.input()
? bob
>con.print("hi ", n)
hi bob'

check "to and hw" 'to.str([1, "a"]) + "!"
[to.str(12), to.str(-1.5e2)]
[to.chr(65), to.code("A")]
hw.poke(768, 42); hw.peek(768)
con
' \
'>to.str([1, "a"]) + "!"
"[1, \"a\"]!"
>[to.str(12), to.str(-1.5e2)]
["12", "-150"]
>[to.chr(65), to.code("A")]
["A", 65]
>hw.poke(768, 42); hw.peek(768)
42
>con
con'

# to.str(x, true): a string is itself; anything else is as without it.
check "to.str plain" 'to.str("a\"b", true)
to.str("a\"b", false)
to.str([1, "b"], true) + "!"
to.str(12, true)
to.str("a", 1)
to.str(1, true, 2)
let s = "abcdefghij"
{WAIT}for (let i=0; i<5; i+=1) {LBRACE}s += s{RBRACE}
{WAIT}to.str(s, true).length()
{WAIT}to.str(s, true) == s
' \
'>to.str("a\"b", true)
"a\"b"
>to.str("a\"b", false)
"\"a\\\"b\""
>to.str([1, "b"], true) + "!"
"[1, \"b\"]!"
>to.str(12, true)
"12"
>to.str("a", 1)
?type error
>to.str(1, true, 2)
?arg count error
>let s = "abcdefghij"
>for (let i=0; i<5; i+=1) {s += s}
>to.str(s, true).length()
320
>to.str(s, true) == s
true'

# to.str of any length: counted, then written into a string made that
# long (in IN up to 255, else on the heap); 65536 or more is too long,
# found while counting.  Its rows are at most 255 long, as to.val reads
# them: a list's row is broken after a , when its next item won't fit (a
# Return in place of the space), and a string goes on on the next row
# (" +, a Return and ") when it won't: u's strings are in pieces.
check "to.str longer than 255" 'let l = []
for (let i = 0; i < 100; i += 1) {LBRACE}
{WAIT}l.push(i) {RBRACE}
{WAIT6}let t = to.str(l)
{WAIT6}t.length()
[for (let c in 380, t) c].join()
let s = "0123456789"
for (let i = 0; i < 10; i += 1) {LBRACE}
{WAIT}s += s {RBRACE}
{WAIT9}to.str([s, s, s, s, s, s, s])
{WAIT9}{WAIT9}let u = to.str([s, t])
{WAIT9}{WAIT9}{WAIT9}{WAIT9}u.length()
let b = 246
[for (let i in b, b + 6) u[i]].join()
' \
'>let l = []
>for (let i = 0; i < 100; i += 1) {
+  l.push(i) }
>let t = to.str(l)
>t.length()
393
>[for (let c in 380, t) c].join()
" 97, 98, 99\n]"
>let s = "0123456789"
>for (let i = 0; i < 10; i += 1) {
+  s += s }
>to.str([s, s, s, s, s, s, s])
?too long error
>let u = to.str([s, t])
>u.length()
10940
>let b = 246
>[for (let i in b, b + 6) u[i]].join()
"45\" +\n"' 10

# Underflow: a result under 2^-127 (about 5.9e-39) is 0, from reading
# a number, multiplying or dividing; never an exponent of 0 with a
# mantissa left (which printed as garbage).
check "float underflow" '[5e-39, 6e-39, -5e-39, 1e-39]
5e-39 == 0
[1e-38 * 0.5, 1e-38 * 0.6]
1.2e-38 / 2
1.2e-38 - 1.1e-38
' \
'>[5e-39, 6e-39, -5e-39, 1e-39]
[0, 6E-39, 0, 0]
>5e-39 == 0
true
>[1e-38 * 0.5, 1e-38 * 0.6]
[0, 6E-39]
>1.2e-38 / 2
6E-39
>1.2e-38 - 1.1e-38
0'

check "floats" '[1/3, 2/3, 1/7, 0.1+0.2]
[1e10, 1e-5, 0.001,\n1e38, 1e-38, 1e-40]
[123456.7, 3.14159265,\n1.1*1.1, 8388607]
[1000000*10, 2.5e-3, -1.5*4, 1e6/1e3]
1e39
{^X}' \
'>[1/3, 2/3, 1/7, 0.1+0.2]
[0.333333, 0.666667, 0.142857, 0.3]
>[1e10, 1e-5, 0.001,
+  1e38, 1e-38, 1e-40]
[1E+10, 1E-05, 0.001, 1E+38, 1E-38, 0]
>[123456.7, 3.14159265,
+  1.1*1.1, 8388607]
[123457, 3.14159, 1.21, 8.38861E+06]
>[1000000*10, 2.5e-3, -1.5*4, 1e6/1e3]
[1E+07, 0.0025, -6, 1000]
>1e39
 ^
?overflow error' 6

check "dict" 'let d = {LBRACE}"a": 1, "b c": [2], 7: true{RBRACE}
[d.a, d.z, d["b c"], d[7]]
d["b c"] = null; d.z = null; d
d[7] = null; d.a = null; d
' \
'>let d = {"a": 1, "b c": [2], 7: true}
>[d.a, d.z, d["b c"], d[7]]
[1, null,
  [2], true
]
>d["b c"] = null; d.z = null; d
{"a": 1, 7: true}
>d[7] = null; d.a = null; d
{}'

check "dict, removing keys" 'let e = {LBRACE}"x": null, "y": 2, "z": 3{RBRACE}
e
for (let k in e) {LBRACE} e[k] = null {RBRACE}
e
let ks = []
for (let k in e) {LBRACE} ks.push(k) {RBRACE}
for (let k in ks) {LBRACE} e[k] = null {RBRACE}
[e, dict]
' \
'>let e = {"x": null, "y": 2, "z": 3}
>e
{"y": 2, "z": 3}
>for (let k in e) { e[k] = null }
>e
{"z": 3}
>let ks = []
>for (let k in e) { ks.push(k) }
>for (let k in ks) { e[k] = null }
>[e, dict]
dict
?unknown name error'

# Blocks that are skipped while code runs are passed over at once, by the
# length after their T_BLOCK (BLOCK, SKIPQ); and removing a dict key moves
# the last key into its place.
checktail "skipped blocks" 'let g = (n) => {LBRACE}
if (n > 0) {LBRACE} if (n > 5) {LBRACE}
return "big" {RBRACE} else {LBRACE}
return "small" {RBRACE} {RBRACE} else {LBRACE}
let h = () => {LBRACE} return 1 {RBRACE}
return "neg" {RBRACE} {RBRACE}
[g(9), g(2), g(-1)]
g
let f = {LBRACE}"a": 1, "b": 2, "c": 3{RBRACE}
f.a = null; f
' \
'>[g(9), g(2), g(-1)]
["big", "small", "neg"]
>g
(n) => {
  if (n > 0) {
    if (n > 5) {
      return "big"
    } else {
      return "small"
    }
  } else {
    let h = () => {
      return 1
    }
    return "neg"
  }
}
>let f = {"a": 1, "b": 2, "c": 3}
>f.a = null; f
{"c": 3, "b": 2}'

check "math" '[math.floor(2.5), math.ceil(2.5),\nmath.floor(-2.5), math.ceil(-2.5)]
[math.floor(-70000.5),\nmath.floor(-1e10), math.sqrt(16),\nmath.sqrt(2)]
let r = math.rnd()\n[r >= 0 && r < 1, math.rnd(1),\nmath.rnd(6) < 6]
let q = math.rnd(-5)\n[q >= -5 && q < 0, math.rnd(0),\nmath.rnd(-1)]
math.sqrt(-1)
' \
'>[math.floor(2.5), math.ceil(2.5),
+  math.floor(-2.5), math.ceil(-2.5)]
[2, 3, -3, -2]
>[math.floor(-70000.5),
+  math.floor(-1e10), math.sqrt(16),
+  math.sqrt(2)]
[-70001, -1E+10, 4, 1.41421]
>let r = math.rnd()
>[r >= 0 && r < 1, math.rnd(1),
+  math.rnd(6) < 6]
[true, 0, true]
>let q = math.rnd(-5)
>[q >= -5 && q < 0, math.rnd(0),
+  math.rnd(-1)]
[true, 0, -1]
>math.sqrt(-1)
?bad quantity error'

# && and || with a dict literal on the right: NEEDB once took the carry
# NEXT left, and skipped the right side.
check "&& and || before a dict" '[true && {LBRACE}"k": false{RBRACE}.k,\nfalse || {LBRACE}"k": true{RBRACE}.k]
[true || {LBRACE}"k": 1{RBRACE}.k,\nfalse && {LBRACE}"k": 1{RBRACE}.k]
' \
'>[true && {"k": false}.k,
+  false || {"k": true}.k]
[false, true]
>[true || {"k": 1}.k,
+  false && {"k": 1}.k]
[true, false]'

# -1.0 is a whole number (TOINT once took it for less than 1), and big
# exponents overflow or give 0 rather than wrapping round (FIN).
check "-1.0 and exponents" '[0.5 - 1.5 == -1, 1/3 - 4/3]
[1e-150, 0e99, 1e0000005, 1e38]
1e150
{WAIT}{^X}1e1000
{WAIT}{^X}' \
'>[0.5 - 1.5 == -1, 1/3 - 4/3]
[true, -1]
>[1e-150, 0e99, 1e0000005, 1e38]
[0, 0, 100000, 1E+38]
>1e150
 ^
?overflow error
>1e1000
 ^
?overflow error'

# More than the mark stack's 1,792 objects waiting to be looked at: the
# collector walks the heap again for them (WALK once used the last
# collection's bounds, and freed what they led to).  to.keys makes a
# list with room for exactly its one value; 1,850 literals [i], with
# room for 4, don't fit.
W9='{WAIT9}{WAIT9}{WAIT9}{WAIT9}{WAIT9}{WAIT9}{WAIT9}{WAIT9}{WAIT9}{WAIT9}'
check "the mark stack overflows" "let l = []
for (let i = 0; i < 1850; i += 1) {LBRACE}
l.push(to.keys({LBRACE}i: 0{RBRACE}))
{RBRACE}
$W9$W9${W9}for (let j = 0; j < 3000; j += 1) {LBRACE}
[j] {RBRACE}
$W9$W9${W9}let s = 0
for (let x in l) {LBRACE} s += x[0] {RBRACE}
$W9${W9}[s, l[1849], l[5]]
" \
'>let l = []
>for (let i = 0; i < 1850; i += 1) {
+  l.push(to.keys({i: 0}))
+}
>for (let j = 0; j < 3000; j += 1) {
+  [j] }
>let s = 0
>for (let x in l) { s += x[0] }
>[s, l[1849], l[5]]
[1710325,
  [1849],
  [5]
]'

checktail "multi-line" 'let sum = (l) => {LBRACE}
"adds up l"
let s = 0
for (let x in l) {LBRACE} s += x {RBRACE}
return s
{DEL}{DEL}{RBRACE}
sum([1, 2,
3])
sum
' \
'>sum([1, 2,
+    3])
6
>sum
(l) => {
  "adds up l"
  let s = 0
  for (let x in l) {
    s += x
  }
  return s
}'

check "multi-line dict" 'let d = {LBRACE}
"a": [1,
2]
{DEL}{DEL}{RBRACE}
d
' \
'>let d = {
+  "a": [1,
+    2]
+}
>d
{
  "a": [1, 2]
}'

# The editor: an error edits the entry again, at the error; arrows, DEL
# and typing; Ctrl-X; let with no value.
# Function listings: a row for each statement of a block, indented two
# spaces for each bracket open (here a call's ( too); an empty block
# stays "{ }"; a block's } is followed as an operand is ("}, 3").
check "function listing" 'let k = () => m(() => {LBRACE}
{WAIT}1; 2 {RBRACE}, 3)
{WAIT}k
let e = (x) => {LBRACE}{RBRACE}
e
' \
'>let k = () => m(() => {
+    1; 2 }, 3)
>k
() => m(() => {
    1
    2
  }, 3)
>let e = (x) => {}
>e
(x) => { }'

# No space at the end of a row: a keyword just before a block's }, which
# is on the next row.
check "function listing, keywords before }" 'let f = () => {LBRACE}
for (;;) {LBRACE} break {RBRACE}
return {RBRACE}
to.str(f).length()
f
' \
'>let f = () => {
+  for (;;) { break }
+  return }
>to.str(f).length()
45
>f
() => {
  for (;;) {
    break
  }
  return
}'

# An if's or for's ) is followed by a space, and what comes after it
# starts an expression: "-1", not "- 1", and "[", not an index.  A
# function in a list or dict is indented inside it, and a list or dict
# that takes more than one row ends with its ] or } on a row of its own.
# A [ inside a header is an index, as before.
check "function listing, headers" 'let f = () => [for (let i in 3)
[for (let j in 2) -1]]
f
let g = (l) => [for (let x in l)
if (x > 0) -x]
g
g([1, -2, 3])
let h = (n) => (n) - 1; h
' \
'>let f = () => [for (let i in 3)
+  [for (let j in 2) -1]]
>f
() => [for (let i in 3) [for (let j in
      2) -1]]
>let g = (l) => [for (let x in l)
+  if (x > 0) -x]
>g
(l) => [for (let x in l) if (x > 0) -x]
>g([1, -2, 3])
[-1, -3]
>let h = (n) => (n) - 1; h
(n) => (n) - 1'

check "function listing, nesting" 'let d = [(a) => {LBRACE}
return a {RBRACE}, 3]
d
let k = () => {LBRACE}
if (d[1] == 3) {LBRACE} d[1] = 4 {RBRACE}{RBRACE}
k
' \
'>let d = [(a) => {
+    return a }, 3]
>d
[
  (a) => {
    return a
  }, 3
]
>let k = () => {
+  if (d[1] == 3) { d[1] = 4 }}
>k
() => {
  if (d[1] == 3) {
    d[1] = 4
  }
}'

# Ctrl-E reads a dict's } on its own row back as a space.
check "function listing, in a dict" 'let c = [{LBRACE}"w": (s) => {LBRACE}
return 1 {RBRACE}, "v": 2{RBRACE}]
c{^E}{WAIT1}{RET}{WAIT1}c
c[0].w(0)
' \
'>let c = [{"w": (s) => {
+      return 1 }, "v": 2}]
>c = [
+  {
+    "w": (s) => {
+      return 1
+    }, "v": 2
+  }
+]
>c
[
  {
    "w": (s) => {
      return 1
    }, "v": 2
  }
]
>c[0].w(0)
1'

check "editor" 'let f = (x) => {LBRACE}
return x +* 2
{DEL}{RIGHT}{RIGHT}{RIGHT}
{DEL}{DEL}{RBRACE}
f(5)
let g = [
10, 30]{LEFT}{LEFT}{LEFT}20, {RIGHT}{RIGHT}{RIGHT}
g
let h = [
1,
3]{UP}{LEFT}{LEFT}{RIGHT}{RIGHT}{DEL}, 2,{DOWN}
h
let k = [
1{^X}let i = null
i == null
' \
'>let f = (x) => {
+  return x * 2
+}
>f(5)
10
>let g = [
+  10, 20, 30]
>g
[10, 20, 30]
>let h = [
+  1, 2,
+  3]
>h
[1, 2, 3]
>let k = [
+  1
>let i = null
>i == null
true'

check "editor, one row" '
2 3{LEFT}{LEFT}+{RIGHT}{RIGHT}
1 +* 2{LEFT}{LEFT}{LEFT}{DEL}{RIGHT}{RIGHT}{RIGHT}
' \
'>
>2+ 3
5
>1 * 2
2'

check "editor, new rows" 'let f = (x) => {LBRACE}
let y = x
return y{UP}{RIGHT}
y += 1{DOWN}{RIGHT}{RIGHT} {RBRACE}
f(1)
' \
'>let f = (x) => {
+  let y = x
+  y += 1
+  return y }
>f(1)
2'

# Return splits a row, indenting for the brackets open before it;
# Delete at the start of a row joins it to the row above.
check "editor, split and join" 'let g = (a) => {LBRACE} if (a) {LBRACE} return 1 {RBRACE} {RBRACE}{LEFT}
{UP}{RIGHT}{RIGHT}{RIGHT}{RIGHT}{RIGHT}{RIGHT}{RIGHT}{RIGHT}{RIGHT}{RIGHT}{RIGHT}{RIGHT}{RIGHT}{RIGHT}{RIGHT}{RIGHT}{RIGHT}{RIGHT}{RIGHT}{RIGHT}{RIGHT}{RIGHT}{RIGHT}{RIGHT}{RIGHT}{RIGHT}{RIGHT}{RIGHT}{RIGHT}{RIGHT}{RIGHT}{RIGHT}{RIGHT}{RIGHT}{RIGHT}{RIGHT}{RIGHT}{RIGHT}{RIGHT}{LEFT}{LEFT}{LEFT}
{UP}{RIGHT}{RIGHT}{RIGHT}{RIGHT}{RIGHT}{RIGHT}{RIGHT}{RIGHT}{RIGHT}{RIGHT}{RIGHT}{RIGHT}{RIGHT}{RIGHT}{RIGHT}{RIGHT}{RIGHT}{RIGHT}{RIGHT}{RIGHT}{RIGHT}{RIGHT}{RIGHT}{RIGHT}{RIGHT}{RIGHT}{RIGHT}{RIGHT}{RIGHT}{RIGHT}{RIGHT}{RIGHT}{RIGHT}{RIGHT}{RIGHT}{RIGHT}{RIGHT}{RIGHT}{RIGHT}{LEFT}{LEFT}{LEFT}{LEFT}{LEFT}{LEFT}{LEFT}{LEFT}{LEFT}{LEFT}{LEFT}{LEFT}
{UP}{RIGHT}{RIGHT}{RIGHT}{RIGHT}{RIGHT}{RIGHT}{RIGHT}{RIGHT}{RIGHT}{RIGHT}{RIGHT}{RIGHT}{RIGHT}{RIGHT}{RIGHT}{RIGHT}{RIGHT}{RIGHT}{RIGHT}{RIGHT}{RIGHT}{RIGHT}{RIGHT}{RIGHT}{RIGHT}{RIGHT}{RIGHT}{RIGHT}{RIGHT}{RIGHT}{RIGHT}{RIGHT}{RIGHT}{RIGHT}{RIGHT}{RIGHT}{RIGHT}{RIGHT}{RIGHT}{LEFT}{LEFT}{LEFT}{LEFT}{LEFT}{LEFT}{LEFT}{LEFT}{LEFT}{LEFT}{LEFT}{LEFT}{LEFT}{LEFT}{LEFT}{LEFT}{LEFT}{LEFT}{LEFT}{LEFT}{LEFT}
{UP}{RIGHT}{RIGHT}{RIGHT}{RIGHT}{RIGHT}{RIGHT}{RIGHT}{RIGHT}{RIGHT}{RIGHT}{RIGHT}{RIGHT}{RIGHT}{RIGHT}{RIGHT}{RIGHT}{RIGHT}{RIGHT}{RIGHT}{RIGHT}{RIGHT}{RIGHT}{RIGHT}{RIGHT}{RIGHT}{RIGHT}{RIGHT}{RIGHT}{RIGHT}{RIGHT}{RIGHT}{RIGHT}{RIGHT}{RIGHT}{RIGHT}{RIGHT}{RIGHT}{RIGHT}{RIGHT}{DOWN}{DOWN}{DOWN}{DOWN}{DOWN}\ng(true)\n[10,\n20,\n\n30{LEFT}{LEFT}{LEFT}{LEFT}{LEFT}{DEL}{DEL}{LEFT}{LEFT}{LEFT}{LEFT}{LEFT}{LEFT}{LEFT}{LEFT}{LEFT}{LEFT}{DEL}{RIGHT}{RIGHT}{RIGHT}{RIGHT}{RIGHT}{RIGHT}]\n' \
'>let g = (a) => {
+  if (a) {
+    return 1
+  }
+}
>g(true)
1
>[10, 20, 30]
[10, 20, 30]'

# At most 38 characters in a row; brackets in strings don't count for
# the indent; a join that doesn't fit beeps.
check "editor, limits" '"xxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxx{DEL}"\n[1, "(",\n2]{UP}{RIGHT}{RIGHT}{RIGHT}{RIGHT}{RIGHT}{RIGHT}{RIGHT}{RIGHT}{RIGHT}{RIGHT}{RIGHT}{RIGHT}{RIGHT}{RIGHT}{RIGHT}{RIGHT}{RIGHT}{RIGHT}{RIGHT}{RIGHT}\n5,{DOWN}{RIGHT}{RIGHT}{RIGHT}{RIGHT}{RIGHT}{RIGHT}{RIGHT}{RIGHT}{RIGHT}{RIGHT}{RIGHT}{RIGHT}{RIGHT}{RIGHT}{RIGHT}{RIGHT}{RIGHT}{RIGHT}{RIGHT}{RIGHT}\n["aaaaaaaaaaaaaaaaaaaaaaaaaaaaaa",\n"bbbbbb"{LEFT}{LEFT}{LEFT}{LEFT}{LEFT}{LEFT}{LEFT}{LEFT}{LEFT}{LEFT}{DEL}{RIGHT}{RIGHT}{RIGHT}{RIGHT}{RIGHT}{RIGHT}{RIGHT}{RIGHT}{RIGHT}{RIGHT}]\n' \
'>"xxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxx"
"xxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxx"
>[1, "(",
+  5,
+  2]
[1, "(", 5, 2]
>["aaaaaaaaaaaaaaaaaaaaaaaaaaaaaa",
+  "bbbbbb"]
["aaaaaaaaaaaaaaaaaaaaaaaaaaaaaa",
  "bbbbbb"
]'

# Up arrow on an entry's first row beeps and stays (there is no recall).
check "editor, up arrow" '[1,\n2]\n{UP}7\nx{UP}{DEL}8\n' \
'>[1,
+  2]
[1, 2]
>7
7
>8
8'

# Tab indents the cursor's row as Return would have; a } typed with only
# spaces before it does too (one level less), but not one after text.
check "editor, tab and }" 'let f = (x) => {LBRACE}
if (x > 1) {LBRACE}
return 1
}
}{WAIT}
f(2)
let g = [1,
      2,{TAB}{DOWN}
3]
g
let d = {LBRACE}
"a": 1 }{DEL}
}
   d{TAB}{DOWN}
' \
'>let f = (x) => {
+  if (x > 1) {
+    return 1
+  }
+}
>f(2)
1
>let g = [1,
+  2,
+  3]
>g
[1, 2, 3]
>let d = {
+  "a": 1
+}
>d
{"a": 1}'

# (The list m is broken into rows, after a "," where the next item won't
# fit, and Return runs it back as the same list.  The first rows scroll
# off.)
checktail "editor, ctrl-e" 'let g = (x) => {LBRACE}
if (x > 255) {LBRACE}
return {LBRACE}"a": x > 9 ? 1 : -2{RBRACE}
{RBRACE} else {LBRACE}
return [x, -1, "a long string"] {RBRACE} {RBRACE}
g{^E}{WAIT1}{UP}{UP}{RIGHT}{RIGHT}{RIGHT}{RIGHT}{RIGHT}{RIGHT}{RIGHT}{RIGHT}{RIGHT}{RIGHT}{RIGHT}{RIGHT}{RIGHT}{RIGHT}{RIGHT}{RIGHT}{RIGHT}{RIGHT}{RIGHT}{RIGHT}{RIGHT}{RIGHT}{RIGHT}{RIGHT}{RIGHT}{RIGHT}{RIGHT}{RIGHT}{RIGHT}{RIGHT}{RIGHT}{RIGHT}{RIGHT}, 0{DOWN}{DOWN}{DOWN}{RET}{WAIT1}[g(1), g(256).a]
let l = [1, "two", 3]
l{^E}{WAIT1}{LEFT}, 4{RIGHT}{RET}{WAIT1}l
let m = [1111111, 2222222, 3333333,\n4444444, 5555555, 6666666]
m{^E}{WAIT1}{RET}{WAIT1}m[5]\n' \
'+  } else {
+    return [x, -1, "a long string", 0]
+  }
+}
>[g(1), g(256).a]
[
  [1, -1, "a long string", 0], 1
]
>let l = [1, "two", 3]
>l = [1, "two", 3, 4]
>l
[1, "two", 3, 4]
>let m = [1111111, 2222222, 3333333,
+  4444444, 5555555, 6666666]
>m = [1111111, 2222222, 3333333,
+  4444444, 5555555, 6666666
+]
>m[5]
6666666'

check "editor, ctrl-e limits" 'let d = {LBRACE}"f": (x) => x + 1{RBRACE}
let g = (a) =>{^E} a
[1, 2{^E}]
q r{^E}{^X}d.f{^E}{WAIT1}{RET}{WAIT1}d.f(1)
[1, 2,\n3]{LEFT}{LEFT}{LEFT}{DOWN}{RET}' \
'>let d = {"f": (x) => x + 1}
>let g = (a) => a
>[1, 2]
[1, 2]
>q r
>d.f = (x) => x + 1
>d.f(1)
2
>[1, 2,
+  3]
[1, 2, 3]'

# Ctrl-E on a long string: it is edited as pieces joined by +, on rows
# that fit on the screen, and Return gives back the same string.
check "editor, ctrl-e of a long string" 'let s = "0123456789\x01"
s = s + s + s + s
let t = s
s{^E}{WAIT}\n{WAIT}s == t
' \
'>let s = "0123456789\x01"
>s = s + s + s + s
>let t = s
>s = "0123456789\x010123456789\x01" +
+"0123456789\x010123456789\x01"
>s == t
true'

# Ctrl-E on a dict with a long list in it, and on a list of lists:
# their rows break after a "," where the next item won't fit (in a dict,
# a key and its value), indented, and Return runs them back as they were.
checktail "editor, ctrl-e of long lists and dicts" 'let m = [for (let i in 12) i * 1111]
{WAIT}let d = {LBRACE}"aaaa": 11111{RBRACE}
{WAIT}d.cccc = m
{WAIT}d{^E}{WAIT}{RET}{WAIT}d.cccc[11]
{WAIT}let n = [m, m]
{WAIT}n{^E}{WAIT}{RET}{WAIT}n[1][11]
' \
'>d.cccc = m
>d = {"aaaa": 11111,
+  "cccc": [0, 1111, 2222, 3333, 4444,
+    5555, 6666, 7777, 8888, 9999,
+    11110, 12221
+  ]
+}
>d.cccc[11]
12221
>let n = [m, m]
>n = [
+  [0, 1111, 2222, 3333, 4444, 5555,
+    6666, 7777, 8888, 9999, 11110,
+    12221
+  ],
+  [0, 1111, 2222, 3333, 4444, 5555,
+    6666, 7777, 8888, 9999, 11110,
+    12221
+  ]
+]
>n[1][11]
12221' 4

# Entries longer than the screen: rows off it are kept above the heap.
# A 32-row block; scrolling up to its first row to edit it, and back
# down; a syntax error above the screen, which scrolls back to it; and
# Ctrl-E on a function longer than the screen, run again.
checktail "editor, long entries" 'let s = 0\n{WAIT}{LBRACE} s += 100\n{WAIT}s += 1\n{WAIT}s += 2\n{WAIT}s += 3\n{WAIT}s += 4\n{WAIT}s += 5\n{WAIT}s += 6\n{WAIT}s += 7\n{WAIT}s += 8\n{WAIT}s += 9\n{WAIT}s += 10\n{WAIT}s += 11\n{WAIT}s += 12\n{WAIT}s += 13\n{WAIT}s += 14\n{WAIT}s += 15\n{WAIT}s += 16\n{WAIT}s += 17\n{WAIT}s += 18\n{WAIT}s += 19\n{WAIT}s += 20\n{WAIT}s += 21\n{WAIT}s += 22\n{WAIT}s += 23\n{WAIT}s += 24\n{WAIT}s += 25\n{WAIT}s += 26\n{WAIT}s += 27\n{WAIT}s += 28\n{WAIT}s += 29\n{WAIT}s += 30\n{WAIT}{RBRACE}\n{WAIT9}s\n{WAIT}' \
'+}
>s
565' 4

checktail "editor, long entries, scrolling" 'let s = 0\n{WAIT}{LBRACE} s += 100\n{WAIT}s += 1\n{WAIT}s += 2\n{WAIT}s += 3\n{WAIT}s += 4\n{WAIT}s += 5\n{WAIT}s += 6\n{WAIT}s += 7\n{WAIT}s += 8\n{WAIT}s += 9\n{WAIT}s += 10\n{WAIT}s += 11\n{WAIT}s += 12\n{WAIT}s += 13\n{WAIT}s += 14\n{WAIT}s += 15\n{WAIT}s += 16\n{WAIT}s += 17\n{WAIT}s += 18\n{WAIT}s += 19\n{WAIT}s += 20\n{WAIT}s += 21\n{WAIT}s += 22\n{WAIT}s += 23\n{WAIT}s += 24\n{WAIT}s += 25\n{WAIT}s += 26\n{WAIT}s += 27\n{WAIT}s += 28\n{WAIT}s += 29\n{WAIT}s += 30\n{WAIT}{UP}{WAIT}{UP}{WAIT}{UP}{WAIT}{UP}{WAIT}{UP}{WAIT}{UP}{WAIT}{UP}{WAIT}{UP}{WAIT}{UP}{WAIT}{UP}{WAIT}{UP}{WAIT}{UP}{WAIT}{UP}{WAIT}{UP}{WAIT}{UP}{WAIT}{UP}{WAIT}{UP}{WAIT}{UP}{WAIT}{UP}{WAIT}{UP}{WAIT}{UP}{WAIT}{UP}{WAIT}{UP}{WAIT}{UP}{WAIT}{UP}{WAIT}{UP}{WAIT}{UP}{WAIT}{UP}{WAIT}{UP}{WAIT}{UP}{WAIT}{UP}{WAIT}s = 1; {WAIT}{DOWN}{WAIT}{DOWN}{WAIT}{DOWN}{WAIT}{DOWN}{WAIT}{DOWN}{WAIT}{DOWN}{WAIT}{DOWN}{WAIT}{DOWN}{WAIT}{DOWN}{WAIT}{DOWN}{WAIT}{DOWN}{WAIT}{DOWN}{WAIT}{DOWN}{WAIT}{DOWN}{WAIT}{DOWN}{WAIT}{DOWN}{WAIT}{DOWN}{WAIT}{DOWN}{WAIT}{DOWN}{WAIT}{DOWN}{WAIT}{DOWN}{WAIT}{DOWN}{WAIT}{DOWN}{WAIT}{DOWN}{WAIT}{DOWN}{WAIT}{DOWN}{WAIT}{DOWN}{WAIT}{DOWN}{WAIT}{DOWN}{WAIT}{DOWN}{WAIT}{DOWN}{WAIT}{DOWN}{WAIT}{RBRACE}\n{WAIT9}s\n{WAIT}' \
'+}
>s
566' 4

checktail "editor, long entries, an error above" 'let s = 0\n{WAIT}{LBRACE} s += 100\n{WAIT}s += 1\n{WAIT}s += 2\n{WAIT}s += 3\n{WAIT}s += 4\n{WAIT}s += 5\n{WAIT}s += 6\n{WAIT}s += 7\n{WAIT}s += 8\n{WAIT}s += 9\n{WAIT}s += 10\n{WAIT}s += 11\n{WAIT}s += 12\n{WAIT}s += 13\n{WAIT}s += 14\n{WAIT}s += 15\n{WAIT}s += 16\n{WAIT}s += 17\n{WAIT}s += 18\n{WAIT}s += 19\n{WAIT}s += 20\n{WAIT}s += 21\n{WAIT}s += 22\n{WAIT}s += 23\n{WAIT}s += 24\n{WAIT}s += 25\n{WAIT}s += 26\n{WAIT}s += 27\n{WAIT}s += 28\n{WAIT}s += 29\n{WAIT}s += 30\n{WAIT}{UP}{WAIT}{UP}{WAIT}{UP}{WAIT}{UP}{WAIT}{UP}{WAIT}{UP}{WAIT}{UP}{WAIT}{UP}{WAIT}{UP}{WAIT}{UP}{WAIT}{UP}{WAIT}{UP}{WAIT}{UP}{WAIT}{UP}{WAIT}{UP}{WAIT}{UP}{WAIT}{UP}{WAIT}{UP}{WAIT}{UP}{WAIT}{UP}{WAIT}{UP}{WAIT}{UP}{WAIT}{UP}{WAIT}{UP}{WAIT}{UP}{WAIT}{UP}{WAIT}{UP}{WAIT}{UP}{WAIT}{UP}{WAIT}{UP}{WAIT}{UP}{WAIT}){WAIT}{DOWN}{WAIT}{DOWN}{WAIT}{DOWN}{WAIT}{DOWN}{WAIT}{DOWN}{WAIT}{DOWN}{WAIT}{DOWN}{WAIT}{DOWN}{WAIT}{DOWN}{WAIT}{DOWN}{WAIT}{DOWN}{WAIT}{DOWN}{WAIT}{DOWN}{WAIT}{DOWN}{WAIT}{DOWN}{WAIT}{DOWN}{WAIT}{DOWN}{WAIT}{DOWN}{WAIT}{DOWN}{WAIT}{DOWN}{WAIT}{DOWN}{WAIT}{DOWN}{WAIT}{DOWN}{WAIT}{DOWN}{WAIT}{DOWN}{WAIT}{DOWN}{WAIT}{DOWN}{WAIT}{DOWN}{WAIT}{DOWN}{WAIT}{DOWN}{WAIT}{DOWN}{WAIT}{DOWN}{WAIT}{RBRACE}\n{WAIT9}{RIGHT}{DEL}{WAIT}{DOWN}{WAIT}{DOWN}{WAIT}{DOWN}{WAIT}{DOWN}{WAIT}{DOWN}{WAIT}{DOWN}{WAIT}{DOWN}{WAIT}{DOWN}{WAIT}{DOWN}{WAIT}{DOWN}{WAIT}{DOWN}{WAIT}{DOWN}{WAIT}{DOWN}{WAIT}{DOWN}{WAIT}{DOWN}{WAIT}{DOWN}{WAIT}{DOWN}{WAIT}{DOWN}{WAIT}{DOWN}{WAIT}{DOWN}{WAIT}{DOWN}{WAIT}{DOWN}{WAIT}{DOWN}{WAIT}{DOWN}{WAIT}{DOWN}{WAIT}{DOWN}{WAIT}{DOWN}{WAIT}{DOWN}{WAIT}{DOWN}{WAIT}{DOWN}{WAIT}{DOWN}{WAIT}{DOWN}{WAIT}\n{WAIT9}s\n{WAIT}' \
'+}
>s
565' 4

checktail "editor, long entries, ctrl-e" 'let f = () => {LBRACE}\n{WAIT}let s = 0\n{WAIT}s += 1000 + 2000 + 1\n{WAIT}s += 1000 + 2000 + 2\n{WAIT}s += 1000 + 2000 + 3\n{WAIT}s += 1000 + 2000 + 4\n{WAIT}s += 1000 + 2000 + 5\n{WAIT}s += 1000 + 2000 + 6\n{WAIT}s += 1000 + 2000 + 7\n{WAIT}s += 1000 + 2000 + 8\n{WAIT}s += 1000 + 2000 + 9\n{WAIT}s += 1000 + 2000 + 10\n{WAIT}s += 1000 + 2000 + 11\n{WAIT}s += 1000 + 2000 + 12\n{WAIT}s += 1000 + 2000 + 13\n{WAIT}s += 1000 + 2000 + 14\n{WAIT}s += 1000 + 2000 + 15\n{WAIT}s += 1000 + 2000 + 16\n{WAIT}s += 1000 + 2000 + 17\n{WAIT}s += 1000 + 2000 + 18\n{WAIT}s += 1000 + 2000 + 19\n{WAIT}s += 1000 + 2000 + 20\n{WAIT}s += 1000 + 2000 + 21\n{WAIT}s += 1000 + 2000 + 22\n{WAIT}s += 1000 + 2000 + 23\n{WAIT}s += 1000 + 2000 + 24\n{WAIT}s += 1000 + 2000 + 25\n{WAIT}s += 1000 + 2000 + 26\n{WAIT}s += 1000 + 2000 + 27\n{WAIT}s += 1000 + 2000 + 28\n{WAIT}s += 1000 + 2000 + 29\n{WAIT}s += 1000 + 2000 + 30\n{WAIT}s += 1000 + 2000 + 31\n{WAIT}s += 1000 + 2000 + 32\n{WAIT}s += 1000 + 2000 + 33\n{WAIT}s += 1000 + 2000 + 34\n{WAIT}s += 1000 + 2000 + 35\n{WAIT}s += 1000 + 2000 + 36\n{WAIT}s += 1000 + 2000 + 37\n{WAIT}s += 1000 + 2000 + 38\n{WAIT}s += 1000 + 2000 + 39\n{WAIT}s += 1000 + 2000 + 40\n{WAIT}return s\n{WAIT}{RBRACE}\n{WAIT9}f{^E}{WAIT9}{UP}{WAIT}{UP}{WAIT}{UP}{WAIT}{UP}{WAIT}{UP}{WAIT}{UP}{WAIT}{UP}{WAIT}{UP}{WAIT}{UP}{WAIT}{UP}{WAIT}{UP}{WAIT}{UP}{WAIT}{UP}{WAIT}{UP}{WAIT}{UP}{WAIT}{UP}{WAIT}{UP}{WAIT}{UP}{WAIT}{UP}{WAIT}{UP}{WAIT}{UP}{WAIT}{UP}{WAIT}{UP}{WAIT}{UP}{WAIT}{UP}{WAIT}{UP}{WAIT}{UP}{WAIT}{UP}{WAIT}{UP}{WAIT}{UP}{WAIT}{UP}{WAIT}{UP}{WAIT}{UP}{WAIT}{UP}{WAIT}{UP}{WAIT}{UP}{WAIT}{UP}{WAIT}{UP}{WAIT}{UP}{WAIT}{UP}{WAIT}{UP}{WAIT}{UP}{WAIT}{UP}{WAIT}{UP}{WAIT}{UP}{WAIT}{DOWN}{WAIT}{DOWN}{WAIT}{DOWN}{WAIT}{DOWN}{WAIT}{DOWN}{WAIT}{DOWN}{WAIT}{DOWN}{WAIT}{DOWN}{WAIT}{DOWN}{WAIT}{DOWN}{WAIT}{DOWN}{WAIT}{DOWN}{WAIT}{DOWN}{WAIT}{DOWN}{WAIT}{DOWN}{WAIT}{DOWN}{WAIT}{DOWN}{WAIT}{DOWN}{WAIT}{DOWN}{WAIT}{DOWN}{WAIT}{DOWN}{WAIT}{DOWN}{WAIT}{DOWN}{WAIT}{DOWN}{WAIT}{DOWN}{WAIT}{DOWN}{WAIT}{DOWN}{WAIT}{DOWN}{WAIT}{DOWN}{WAIT}{DOWN}{WAIT}{DOWN}{WAIT}{DOWN}{WAIT}{DOWN}{WAIT}{DOWN}{WAIT}{DOWN}{WAIT}{DOWN}{WAIT}{DOWN}{WAIT}{DOWN}{WAIT}{DOWN}{WAIT}{DOWN}{WAIT}{DOWN}{WAIT}{DOWN}{WAIT}{DOWN}{WAIT}{DOWN}{WAIT}{DOWN}{WAIT}{DOWN}{WAIT}\n{WAIT9}f()\n{WAIT}' \
'>f()
120820' 4

# Return in the middle of a full screen: the rows below move down (the
# last goes below the screen), and the cursor's row stays where it is.
# (Then Up, onto the empty row: the flashing cursor shows as a space, so
# on the s of s += 16 the screen would read "+   += 16" half the time.)
checktail "editor, long entries, splitting" 'let s = 0\n{WAIT}{LBRACE} s += 100\n{WAIT}s += 1\n{WAIT}s += 2\n{WAIT}s += 3\n{WAIT}s += 4\n{WAIT}s += 5\n{WAIT}s += 6\n{WAIT}s += 7\n{WAIT}s += 8\n{WAIT}s += 9\n{WAIT}s += 10\n{WAIT}s += 11\n{WAIT}s += 12\n{WAIT}s += 13\n{WAIT}s += 14\n{WAIT}s += 15\n{WAIT}s += 16\n{WAIT}s += 17\n{WAIT}s += 18\n{WAIT}s += 19\n{WAIT}s += 20\n{WAIT}s += 21\n{WAIT}s += 22\n{WAIT}s += 23\n{WAIT}s += 24\n{WAIT}s += 25\n{WAIT}{UP}{WAIT}{UP}{WAIT}{UP}{WAIT}{UP}{WAIT}{UP}{WAIT}{UP}{WAIT}{UP}{WAIT}{UP}{WAIT}{UP}{WAIT}{UP}{WAIT}{LEFT}{LEFT}\n{WAIT}{UP}{WAIT}' \
'+  s += 4
+  s += 5
+  s += 6
+  s += 7
+  s += 8
+  s += 9
+  s += 10
+  s += 11
+  s += 12
+  s += 13
+  s += 14
+  s += 15
+
+  s += 16
+  s += 17
+  s += 18
+  s += 19
+  s += 20
+  s += 21
+  s += 22
+  s += 23
+  s += 24' 3

# The editor keeps an entry's rows off the screen in the heap's free
# memory, and nothing collects while they are kept.  Here the heap is
# full to the top (out of memory, on a small list) and then all garbage
# (k = null): the prompt collects before the next entry, so its second
# row has room.
checktail "editor, room after out of memory" 'let k = null
for (let i = 0; i < 9999; i += 1) {LBRACE} k = [k] {RBRACE}
{WAIT9}{WAIT9}{WAIT9}k = null
{WAIT9}{WAIT9}[11111, 22222, 33333, 44444, 55555, 66666, 77777]
{WAIT9}1 + 2
' \
'>k = null
>[11111, 22222, 33333, 44444, 55555,
+  66666, 77777]
[11111, 22222, 33333, 44444, 55555,
  66666, 77777
]
>1 + 2
3' 4

check "package errors" 'let con = 1
{^X}to.foo(1)
to.int(1)
math.floor("a")
to.chr(256)
to.code("")
con.input(1)
' \
'>let con = 1
     ^
?syntax error
>to.foo(1)
foo
?unknown name error
>to.int(1)
int
?unknown name error
>math.floor("a")
?type error
>to.chr(256)
?bad quantity error
>to.code("")
?bad quantity error
>con.input(1)
?arg count error'

# Ctrl-C stops a running program: a loop (checked on each pass) and a
# recursion (checked on each call).  What the program did stays done.
check "Ctrl-C" 'let n = 0
for (;;) {LBRACE} n += 1 {RBRACE}
{WAIT}{WAIT}{^C}{WAIT}n > 100
let f = (k) => {LBRACE}
if (k < 2) {LBRACE} return k {RBRACE}
return f(k - 1) + f(k - 2) {RBRACE}
{WAIT}f(30)
{WAIT}{WAIT}{^C}{WAIT}1 + 1
' \
'>let n = 0
>for (;;) { n += 1 }
?break error
>n > 100
true
>let f = (k) => {
+  if (k < 2) { return k }
+  return f(k - 1) + f(k - 2) }
>f(30)
?break error
>1 + 1
2' 4

# con.at moves the cursor (both checked before it moves); con.at()
# gives [x, y].  con.get gives one key without a Return (the q, then an
# empty entry for the Return typed after it); Ctrl-C at con.get stops
# the program (and the Return after it is an empty entry too).  hw.pdl(0) with no paddles reads 255.
check "cursor, keys and paddles" 'con.at(5);con.write("x");con.at()
con.at(40,0)
con.at(0,24)
con.at(-1)
con.print(to.code(con.get()))
q
con.get()
{^C}
[hw.pdl(0), hw.pdl(3) < 256]
hw.pdl(4)
' \
'>con.at(5);con.write("x");con.at()
     x[6, 3]
>con.at(40,0)
?bad quantity error
>con.at(0,24)
?bad quantity error
>con.at(-1)
?bad quantity error
>con.print(to.code(con.get()))
113
>
>con.get()
?break error
>
>[hw.pdl(0), hw.pdl(3) < 256]
['"$PDL0"', true]
>hw.pdl(4)
?bad quantity error'

# con.inverse: inverse uppercase is $00-$3F, and lowercase $60-$7F in
# the alternate character set, which it switches on (bit 7 of $C01E).
# It lasts until the prompt (the Q after it is normal, $D1), and an
# error message is normal text.
# con.home clears the screen.
checktail "inverse and home" 'let c=con
let s="Ab1"
c.home();c.inverse(true);c.write(s)
let p=(a)=>hw.peek(a)
[p(1024),p(1025),p(1026),p(49182)>127]
c.write("Q");p(p(40)+256*p(41))
c.inverse(true);c.at(99)
c.inverse(1)
' \
'Ab1
>let p=(a)=>hw.peek(a)
>[p(1024),p(1025),p(1026),p(49182)>127]
[1, 98, 49, true]
>c.write("Q");p(p(40)+256*p(41))
Q209
>c.inverse(true);c.at(99)
?bad quantity error
>c.inverse(1)
?type error'

# Typing in a full row wraps it after its last , ; ( [ or { outside a
# string, indented as Return would, the cursor moving with the text after
# the break, or staying before it.
check "editor, wrapping full rows" '[1111, 2222, 3333, 4444, 5555, 666666]{LEFT}{LEFT}{LEFT}7{DOWN}
[1111, 2222, 3333, 4444, 5555, 666666]{LEFT}{LEFT}{LEFT}{LEFT}{LEFT}{LEFT}{LEFT}{LEFT}{LEFT}{LEFT}{LEFT}{LEFT}{LEFT}{LEFT}{LEFT}{LEFT}{LEFT}{LEFT}{LEFT}{LEFT}{LEFT}{LEFT}{LEFT}{LEFT}{LEFT}{LEFT}{LEFT}{LEFT}9{DOWN}{DOWN}
con.print("abc,def,ghi,jkl,mno,pqr,stu,vwx,yz")
)
let s=0; s+=1111; s+=2222; s+=3333; s+=4444
s
let p=[hw.peek(5000),hw.peek(5001),hw.peek(5002),11111]
p.length()
' \
'>[1111, 2222, 3333, 4444, 5555,
+  6666766]
[1111, 2222, 3333, 4444, 5555, 6666766]
>[1111, 22292, 3333, 4444, 5555,
+  666666]
[1111, 22292, 3333, 4444, 5555, 666666]
>con.print(
+  "abc,def,ghi,jkl,mno,pqr,stu,vwx,yz"
+  )
abc,def,ghi,jkl,mno,pqr,stu,vwx,yz
>let s=0; s+=1111; s+=2222; s+=3333;
+s+=4444
>s
11110
>let p=[hw.peek(5000),hw.peek(5001),
+  hw.peek(5002),11111]
>p.length()
4'

# An operator followed by a space is a place to wrap too; one without
# (2e+1, x*2) isn't, so a number's exponent stays whole.
check "editor, wrapping after operators" '1 + 2 + 3 + 4 + 5 + 6 + 7 + 8 + 9 + 10 + 11 + 12
let f = (x) => x * 1e+2 + x * 1e+2 + x*2e+1
f(1)
' \
'>1 + 2 + 3 + 4 + 5 + 6 + 7 + 8 + 9 +
+10 + 11 + 12
78
>let f = (x) => x * 1e+2 + x * 1e+2 +
+x*2e+1
>f(1)
220'

# A , ; ( [ or { in column 38 has nothing after it to move, so a full
# row is wrapped at the one before it.
check "editor, wrapping at column 38" '[1111, 2222, 3333, 4444, 5555, 666666,{LEFT}{LEFT}{LEFT}7{RIGHT}{RIGHT}{RIGHT}8]
' \
'>[1111, 2222, 3333, 4444, 5555,
+  6666766,8]
[1111, 2222, 3333, 4444, 5555, 6666766,
  8
]'

# A space typed into column 38, the row's last, is kept: the next
# character wraps the row rather than taking its place (return q became
# returnq), though the space looks the same as the row's padding.
check "editor, a space in column 38" 'fzzzzzzz = (x) => {LBRACE} let q = x; return q + 1 {RBRACE}
fzzzzzzz(1)
' \
'>fzzzzzzz = (x) => { let q = x;
+  return q + 1 }
>fzzzzzzz(1)
2'

# con.text: graphics off (49232 is TXTCLR; 49178 reads bit 7 set for
# text), and the cursor on the bottom row (so [0, 23] is printed there,
# away from its entry).
checktail "con.text" 'hw.poke(49232,0)
con.text();con.at()
hw.peek(49178)>127
' \
'[0, 23]
>hw.peek(49178)>127
true'

# 80 columns (con.text(80)): the editor's rows are 80 wide, Ctrl-E's
# listing and printing break rows at 80, con.at reaches column 79, and a
# syntax error's ^ is under its place, to fix.
checktail "80 columns" 'con.text(80)
[1111, 2222, 3333, 4444, 5555, 6666, 7777, 8888, 9999, 1111, 2222, 3333, 4444, 5555, 6666, 7777]
let g = (x) => {LBRACE} if (x > 255) {LBRACE} return "a much longer string than forty columns" {RBRACE} {RBRACE}
g{^E}{WAIT1}{UP}{UP}{RIGHT}{RIGHT}{RIGHT}{RIGHT}{RIGHT}{RIGHT}{RIGHT}{RIGHT}{RIGHT}{RIGHT}{RIGHT}{RIGHT}{RIGHT}{RIGHT}{RIGHT}{RIGHT}{RIGHT}{RIGHT}{RIGHT}{RIGHT}{RIGHT}{RIGHT}{RIGHT}{RIGHT}{RIGHT}{RIGHT}{RIGHT}{RIGHT}{RIGHT}{RIGHT}{RIGHT}{RIGHT}{RIGHT}{RIGHT}{RIGHT}{RIGHT}{RIGHT}{RIGHT}{RIGHT}{RIGHT}{RIGHT}{RIGHT}{RIGHT}{RIGHT}{RIGHT}{DEL}{DEL}{DEL}{DEL}{DEL}{DEL}{DEL}{DEL}{DEL}{DEL}{DEL}{DEL}{DEL}{DEL}{DEL}{DEL}{DEL}{DEL}{DEL}{DEL}{DEL}{DEL}{DOWN}{DOWN}{DOWN}{RET}{WAIT1}con.at(79,17);con.write("ab");con.at()
[g(256), con.text(60)]
[g(256), [1, 2,, 3]]
{WAIT}{DEL}{DOWN}
' \
'  5555, 6666, 7777
]
>let g = (x) => { if (x > 255) {
+    return "a much longer string than forty columns" } }
>g = (x) => {
+  if (x > 255) {
+    return "a much longelumns"
+  }
+}
>con.at(79,17);con.write("ab");con.at()




                                                                               a
b[1, 18]
>[g(256), con.text(60)]
?bad quantity error
>[g(256), [1, 2, 3]]
["a much longelumns",
  [1, 2, 3]
]'

# con.text() keeps the width con.text(w) set last (con.text(40) clears
# the screen).
checktail "con.text(w)" 'con.text(80)
hw.poke(49232,0)
con.text();con.at(79);x=con.at()
con.text(40)
hw.poke(49232,0)
con.text();[x, hw.peek(49183) > 127]
' \
'[
  [79, 23], false
]'

check "os without a disk" '[os, con]
os.readfile("x")
' \
'>[os, con]
[os, con]
>os.readfile("x")
readfile
?unknown name error'

check "gr without a disk" '[gr, os]
gr.page(1)
gr.lores()
' \
'>[gr, os]
[gr, os]
>gr.page(1)
page
?unknown name error
>gr.lores()
lores
?unknown name error'

if [ -f "$DISK" ]; then
SCREEN=diskscreen
# Lo-res (EDEN.SYSTEM's lores.s): a row, a column, a diagonal with no block at its
# corners and one up and to the left, across the column (floats
# floored, as by math.floor), gr.mix (49179 reads bit 7 set for mixed), and range,
# type and argument errors.
checktail "gr lo-res" 'let s=(x,y)=>gr.scrn(30+x,30+y)
let f=(y)=>[for (let x in 10) s(x,y)]
let j=(y)=>f(y).join()
let g=()=>[for (let y in 4) j(y)]
gr.lores()
gr.color(9.7)
gr.plot(30,37,5,37)
gr.plot(39,3,39,39)
let p=[gr.scrn(5,37)]
p.push(gr.scrn(39,3))
p.push(gr.scrn(4,37))
gr.plot(0,0,9,3)
p.push(gr.scrn(1,0))
p.push(gr.scrn(2,0))
gr.color(5)
gr.plot(39.5,33,30,30)
let r=g()
{WAIT6}gr.mix(false)
p.push(hw.peek(49179)>127)
gr.mix(true)
p.push(hw.peek(49179)>127)
con.text()
p
r
gr.plot(40,0)
gr.plot(0,-1)
gr.plot(1,2,3)
gr.scrn("a",0)
gr.color(16)
gr.mix(1)
' \
'>p
[9, 9, 0, 9, 0, false, true]
>r
["5500000009", "0055500009",
  "0000055509", "0000000055"
]
>gr.plot(40,0)
?bad quantity error
>gr.plot(0,-1)
?bad quantity error
>gr.plot(1,2,3)
?arg count error
>gr.scrn("a",0)
?type error
>gr.color(16)
?bad quantity error
>gr.mix(1)
?type error' 3

# Code blocks move at any collection, even one while their code runs:
# gr.page collects, and g's list was before f's code.
check "code blocks move" 'let g = [1, 2, 3, 4, 5, 6, 7, 8, 9]
let f = (n) => {LBRACE}
gr.page(1)
return () => n * 2 {RBRACE}
g = null
{WAIT6}let h = f(4)
{WAIT6}[h(), f(5)(), f(6)()]
{WAIT9}let t = () => to.val("(x) => x * 3")
[t()(5), t()(f(7)())]
' \
'>let g = [1, 2, 3, 4, 5, 6, 7, 8, 9]
>let f = (n) => {
+  gr.page(1)
+  return () => n * 2 }
>g = null
>let h = f(4)
>[h(), f(5)(), f(6)()]
[8, 10, 12]
>let t = () => to.val("(x) => x * 3")
>[t()(5), t()(f(7)())]
[15, 42]' 6

# to.val is EDEN.SYSTEM's.
check "to.val numbers" '[to.val("12"), to.val("-1.5e2")]
' \
'>[to.val("12"), to.val("-1.5e2")]
[12, -150]'

# What to.str writes, to.val reads back, long rows broken after a , as
# they are (the lexer reads rows of up to 255).
check "to.val of a long to.str" 'let l = []
{WAIT}for (let i = 0; i < 300; i += 1) {LBRACE}
{WAIT}l.push(i * 7) {RBRACE}
{WAIT9}let t = to.str(l)
{WAIT9}[t.length(), t.indexOf("\{n}")]
{WAIT}let m = to.val(t)
{WAIT9}[m.length(), m[299], m[150]]
{WAIT}let d = {LBRACE}"l": l, "s": "a, b"{RBRACE}
{WAIT}let e = to.val(to.str(d))
{WAIT9}[e.l[299], e.s, to.str([1, 2])]
' \
'>let l = []
>for (let i = 0; i < 300; i += 1) {
+  l.push(i * 7) }
>let t = to.str(l)
>[t.length(), t.indexOf("\n")]
[1653, 253]
>let m = to.val(t)
>[m.length(), m[299], m[150]]
[300, 2093, 1050]
>let d = {"l": l, "s": "a, b"}
>let e = to.val(to.str(d))
>[e.l[299], e.s, to.str([1, 2])]
[2093, "a, b", "[1, 2]"]' 6

# Rows break after a , where the next item won't fit in 255, and a
# string goes on on the next row (" +) where it won't: here the second
# string, at 248.
check "to.str rows of long items" 'let s = "0123456789"
{WAIT}s = s + s + s
{WAIT}s += s
{WAIT}s += s
{WAIT}let t = to.str([s, s, s])
{WAIT6}[t.length(), t.indexOf("\{n}")]
{WAIT}to.val(t)[2] == s
' \
'>let s = "0123456789"
>s = s + s + s
>s += s
>s += s
>let t = to.str([s, s, s])
>[t.length(), t.indexOf("\n")]
[375, 248]
>to.val(t)[2] == s
true' 6

# A string longer than a row (300 characters, printed as 700: \x01 and
# \") reads back, in pieces of rows of 244, and so does a key.
check "to.str of a long string" 'let s = ""
{WAIT}for (let i in 100) {LBRACE} s += "a\x01\"" {RBRACE}
{WAIT9}let t = to.str([1, s])
{WAIT9}let u = to.val(t)
{WAIT9}[u[1] == s, t.length()]
{WAIT}t.indexOf("\{n}")
{WAIT9}let d = {LBRACE}s: 1, "s": s{RBRACE}
{WAIT9}let e = to.val(to.str(d))
{WAIT9}[e[s], e.s == s]
' \
'>let s = ""
>for (let i in 100) { s += "a\x01\"" }
>let t = to.str([1, s])
>let u = to.val(t)
>[u[1] == s, t.length()]
[true, 722]
>t.indexOf("\n")
251
>let d = {s: 1, "s": s}
>let e = to.val(to.str(d))
>[e[s], e.s == s]
[1, true]' 9

check "to.val" 'con.print(to.str("ab"), to.str(1))
to.val("[1, 2 + 3]")
let d = {LBRACE}"a": [1], "f": (n) => n * 2}
let e = to.val(to.str(d))
[e.a, e.f(21)]
let r = to.chr(13)
to.val("{LBRACE}" + r + "7: [1," + r + "2]}")
let g = (s) => to.val(s) + 1
g("2")
to.val("to.val(\"[3]\")")
' \
'>con.print(to.str("ab"), to.str(1))
"ab"1
>to.val("[1, 2 + 3]")
[1, 5]
>let d = {"a": [1], "f": (n) => n * 2}
>let e = to.val(to.str(d))
>[e.a, e.f(21)]
[
  [1], 42
]
>let r = to.chr(13)
>to.val("{" + r + "7: [1," + r + "2]}")
{
  7: [1, 2]
}
>let g = (s) => to.val(s) + 1
>g("2")
3
>to.val("to.val(\"[3]\")")
[3]'

# A let in to.val's code (here a comprehension's for) has its own
# locals, not the caller's (f's q), and an assignment in it (in a
# function) doesn't stop the prompt printing the value.
check "to.val, lets and assignments" 'let s = "[for (let i in 3) i]"
[to.val(s), 4]
let f = (n) => {LBRACE}
let q = 7
return [q, to.val(s), n] {RBRACE}
f(9)
let k = 0
for (let j in 200) {LBRACE}
k = to.val(s) {RBRACE}
{WAIT9}[to.val("() => {LBRACE} k = 1 {RBRACE}") == k, 5]
k
' \
'>let s = "[for (let i in 3) i]"
>[to.val(s), 4]
[
  [0, 1, 2], 4
]
>let f = (n) => {
+  let q = 7
+  return [q, to.val(s), n] }
>f(9)
[7,
  [0, 1, 2], 9
]
>let k = 0
>for (let j in 200) {
+  k = to.val(s) }
>[to.val("() => { k = 1 }") == k, 5]
[false, 5]
>k
[0, 1, 2]' 12

check "to.val limits" 'let n = 0
for (let i = 0; i < 300; i += 1) {LBRACE}
n += to.val("1") {RBRACE}
{WAIT9}n
to.val("[1] 2")
to.val("x = 1")
to.val(5)
' \
'>let n = 0
>for (let i = 0; i < 300; i += 1) {
+  n += to.val("1") }
>n
300
>to.val("[1] 2")
?syntax error
>to.val("x = 1")
?syntax error
>to.val(5)
?type error' 20

# to.val's code goes in the heap, not the entry's 2K code buffer: a
# function of 400 rows (4K of text, 6K of code) reads back and runs.
# So does one from a nested to.val, whose code goes after its caller's.
check "to.val, long code" 'let a = 0; let r = to.chr(13)
let q = "a = a + 12" + r
let w = [for (let i in 400) q]
{WAIT9}w[0] = "() => {LBRACE}" + r + q
w.push("{RBRACE}"); let t = w.join()
{WAIT9}w = 0; let g = to.val(t)
{WAIT9}g(); [t.length(), a]
{WAIT9}a = 0; to.val("to.val(t)")()
{WAIT9}a
' \
'>let a = 0; let r = to.chr(13)
>let q = "a = a + 12" + r
>let w = [for (let i in 400) q]
>w[0] = "() => {" + r + q
>w.push("}"); let t = w.join()
>w = 0; let g = to.val(t)
>g(); [t.length(), a]
[4409, 4800]
>a = 0; to.val("to.val(t)")()
>a
4800'

# to.val parses and runs with the 6502 stack moved to the value stack,
# as a call runs (a frame), so it nests as deeply wherever it is called
# from: a deeply nested program loads from deep in blocks and loops, and
# a list as deep as one at the prompt reads back from there.
check "to.val from deep in a program" 'let s = ""
for (let i in 15) {LBRACE} s += "[" {RBRACE}
s += "7"
for (let i in 15) {LBRACE} s += "]" {RBRACE}
let dig = (v) => {LBRACE}
for (let j in 15) {LBRACE} v = v[0] {RBRACE}
return v {RBRACE}
let r = (f) => {LBRACE}
for (let x in [1]) {LBRACE} if (x > 0) {LBRACE}
if (x > 0) {LBRACE} if (x > 0) {LBRACE}
let v = dig(to.val(s))
let b = os.load(f).class
return [v, b != null]
{RBRACE}{RBRACE}{RBRACE}{RBRACE}{RBRACE}
{WAIT9}r("BEAGLESORT")
{WAIT9}[1, 2]
' \
'>let s = ""
>for (let i in 15) { s += "[" }
>s += "7"
>for (let i in 15) { s += "]" }
>let dig = (v) => {
+  for (let j in 15) { v = v[0] }
+  return v }
>let r = (f) => {
+  for (let x in [1]) { if (x > 0) {
+      if (x > 0) { if (x > 0) {
+          let v = dig(to.val(s))
+          let b = os.load(f).class
+          return [v, b != null]
+        }}}}}
>r("BEAGLESORT")
[7, true]
>[1, 2]
[1, 2]' 20

# The collector moves the caller's code block and environment in
# to.val's frame, and the caller goes on with them; an error in to.val
# drops the frame, as any error drops the stacks; a to.val in to.val, or
# in a function that to.val made, has a frame of its own.
checktail "to.val frames" 'let s = "[for (let i in 300) "
s += "[i, to.str(i)]]"
let f = (k) => {LBRACE} let a = [k, "x"]
let v = to.val(s)
return [a, v.length(), v[299][1]] {RBRACE}
for (let i in 5) {LBRACE} f(i) {RBRACE}
{WAIT9}{WAIT9}{WAIT9}f(7)
{WAIT9}let e = () => {LBRACE} if (true) {LBRACE}
return to.val("1 +") {RBRACE} {RBRACE}
{WAIT9}e()
{WAIT6}to.val("[2, [3]]")
{WAIT6}let q = "to.val(to.str(x) + \"1\")"
{WAIT6}let h = to.val("(x) => " + q)
{WAIT6}h(41)
' \
'>f(7)
[
  [7, "x"], 300, "299"
]
>let e = () => { if (true) {
+    return to.val("1 +") } }
>e()
?syntax error
>to.val("[2, [3]]")
[2,
  [3]
]
>let q = "to.val(to.str(x) + \"1\")"
>let h = to.val("(x) => " + q)
>h(41)
411' 30

checktail "code moves while it runs, to.val" 'let z = "0123456789"
z = z + z + z + z; z = z + z + z
let t = []
for (let i=0; i<300; i+=1) {LBRACE}
t.push([i]) {RBRACE}
{WAIT9}let h = (n) => {LBRACE} let k = []
for (let i=0; i<n; i+=1) {LBRACE}
let j = z + z
k.push("s" + to.str(i)) {RBRACE}
return k {RBRACE}
t = null
let w = 0; w = h(300)[199]
{WAIT9}{WAIT9}w
let c = 0
let f = (n) => {LBRACE}
for (let x in h(n)) {LBRACE} c += 1 {RBRACE} {RBRACE}
f(300); c
{WAIT9}{WAIT9}let v = () => to.val("h(300)[7]")
v()
{WAIT9}{WAIT9}let q = []; q.push(h(300)[9]); q
{WAIT9}{WAIT9}to.str(h).length()
' \
'>let w = 0; w = h(300)[199]
>w
"s199"
>let c = 0
>let f = (n) => {
+  for (let x in h(n)) { c += 1 } }
>f(300); c
300
>let v = () => to.val("h(300)[7]")
>v()
"s7"
>let q = []; q.push(h(300)[9]); q
["s9"]
>to.str(h).length()
119' 30

check "string indexOf" '"banana".indexOf("nan")
"ab".indexOf("x")
"ab".indexOf("")
"ab".indexOf(1)
' \
'>"banana".indexOf("nan")
2
>"ab".indexOf("x")
-1
>"ab".indexOf("")
0
>"ab".indexOf(1)
?type error'

check "os files" 'os.prefix()
{WAIT6}let c = os.cat()
{WAIT6}[c[0], c[1]]
{WAIT6}os.writefile("HI", "hello\{n}")
{WAIT9}os.readfile("hi")
{WAIT6}os.readfile("nope", null)
{WAIT6}os.error()
os.delete("hi")
{WAIT9}[os.cat().indexOf("HI"), os.error()]
' \
'>os.prefix()
"/EDEN/"
>let c = os.cat()
>[c[0], c[1]]
["PRODOS", "EDEN.SYSTEM"]
>os.writefile("HI", "hello\n")
true
>os.readfile("hi")
"hello\n"
>os.readfile("nope", null)
>os.error()
70
>os.delete("hi")
true
>[os.cat().indexOf("HI"), os.error()]
[-1, 0]' 6

# A failure is an error, unless the call has a fallback, one more
# argument, which it gives in place of the error.
check "os errors and fallbacks" 'os.load("NOPE")
{WAIT6}os.load("NOPE", 5)
{WAIT6}os.delete("NOPE", false)
{WAIT6}os.readfile("/X/Y")
{WAIT6}let f = () => os.readfile("A", "-")
f()
{WAIT6}con.write("ab"); os.cat(1, 2)
' \
'>os.load("NOPE")
?file not found error
>os.load("NOPE", 5)
5
>os.delete("NOPE", false)
false
>os.readfile("/X/Y")
?volume not found error
>let f = () => os.readfile("A", "-")
>f()
"-"
>con.write("ab"); os.cat(1, 2)
ab
?arg count error' 6

check "os save and load" 'let x = {LBRACE}"a": [1, "x,y"]}
x.f = (n) => n * 2
os.save("D", x)
{WAIT9}let d = os.load("D")
{WAIT6}[d.a, d.f(4)]
let l = []
for (let i = 0; i < 100; i += 1) {LBRACE}
l.push(i * 1000) {RBRACE}
{WAIT9}os.save("L", l)
{WAIT9}{WAIT9}let m = os.load("L")
{WAIT9}[m.length(), m[99]]
' \
'>let x = {"a": [1, "x,y"]}
>x.f = (n) => n * 2
>os.save("D", x)
true
>let d = os.load("D")
>[d.a, d.f(4)]
[
  [1, "x,y"], 8
]
>let l = []
>for (let i = 0; i < 100; i += 1) {
+  l.push(i * 1000) }
>os.save("L", l)
true
>let m = os.load("L")
>[m.length(), m[99]]
[100, 99000]' 6

# os.save breaks rows as to.str does, so that they load back: here after
# the second item, which ends at 251 (all three on one row would be
# 281 long).
check "os save of long items" 'let s = "0123456789"
s = s + s + s
s = s + s + s
{WAIT}os.save("S", [s, s, s])
{WAIT9}let m = os.load("S")
{WAIT6}[m.length(), m[2] == s]
{WAIT6}os.readfile("S").indexOf("\{n}")
' \
'>let s = "0123456789"
>s = s + s + s
>s = s + s + s
>os.save("S", [s, s, s])
true
>let m = os.load("S")
>[m.length(), m[2] == s]
[3, true]
>os.readfile("S").indexOf("\n")
251' 6

# A string that won't fit on its row goes on on the next (" +), as with
# to.str: here a row of 98 and a string printed as
# 700 characters, as XTYPER's cursor shapes were after os.save.
check "os save of a long string" 'let s = ""
{WAIT}for (let i in 100) {LBRACE} s += "a\x01\"" {RBRACE}
{WAIT9}let r = "0123456789"
{WAIT}r = r + r + r + r + r + r + r + r + r
{WAIT}os.save("S", [r, s])
{WAIT9}{WAIT6}os.load("S")[1] == s
{WAIT9}os.readfile("S").indexOf("\{n}")
' \
'>let s = ""
>for (let i in 100) { s += "a\x01\"" }
>let r = "0123456789"
>r = r + r + r + r + r + r + r + r + r
>os.save("S", [r, s])
true
>os.load("S")[1] == s
true
>os.readfile("S").indexOf("\n")
251' 6

# A statement of 400 characters, with no ", ", in a function: os.save
# breaks its row after an operator, as the lister does on the screen (a
# Return after one reads back as a space), so the file loads back.
check "os save of a long statement" 'let s = "1111111"
{WAIT}let p = " +\{n}1111111"
{WAIT}for (let i in 40) {LBRACE} s += p {RBRACE}
{WAIT9}let a = "() => {LBRACE} return "
{WAIT}let f = to.val(a + s + "{RBRACE}")
{WAIT9}{WAIT9}os.save("F", f)
{WAIT9}{WAIT9}os.load("F")() == f()
{WAIT9}{WAIT9}' \
'>let s = "1111111"
>let p = " +\n1111111"
>for (let i in 40) { s += p }
>let a = "() => { return "
>let f = to.val(a + s + "}")
>os.save("F", f)
true
>os.load("F")() == f()
true' 8

# The same statement through to.str: its rows break as on the screen
# (here at 7, after "{", and at 257, after an operator), so to.val reads
# it back.
check "to.str of a long statement" 'let s = "1111111"
{WAIT}let p = " +\{n}1111111"
{WAIT}for (let i in 40) {LBRACE} s += p {RBRACE}
{WAIT9}let a = "() => {LBRACE} return "
{WAIT}let f = to.val(a + s + "{RBRACE}")
{WAIT9}{WAIT9}let t = to.str(f)
{WAIT9}[t.length(), t[257]]
{WAIT9}to.val(t)() == f()
{WAIT9}{WAIT9}' \
'>let s = "1111111"
>let p = " +\n1111111"
>for (let i in 40) { s += p }
>let a = "() => { return "
>let f = to.val(a + s + "}")
>let t = to.str(f)
>[t.length(), t[257]]
[429, "\n"]
>to.val(t)() == f()
true' 8

# A function with no ", " for 255 characters: os.save breaks its rows
# as the lister does, as to.val reads at most 255 characters a row.
checktail "os save of a long function" 'let f = () => {LBRACE}
let x = 0
x += 1; x += 1; x += 1; x += 1
x += 1; x += 1; x += 1; x += 1
x += 1; x += 1; x += 1; x += 1
x += 1; x += 1; x += 1; x += 1
x += 1; x += 1; x += 1; x += 1
x += 1; x += 1; x += 1; x += 1
x += 1; x += 1; x += 1; x += 1
x += 1; x += 1; x += 1; x += 1
x += 1; x += 1; x += 1; x += 1
return x {RBRACE}
{WAIT}os.save("F", f)
{WAIT9}let g = os.load("F")
{WAIT6}[g(), os.readfile("F").length()]
' \
'>[g(), os.readfile("F").length()]
[36, 357]' 8

# Eden code on the disk (disk/*.eden).
check "qsort from the disk" 'let qsort = os.load("QSORT")
{WAIT9}let a = [5, 3, 9, 1, 7, 3, 2]
qsort(a, 0, a.length()); a
{WAIT9}let w = ["pear", "fig", "apple"]
qsort(w, 0, 3); w
' \
'>let qsort = os.load("QSORT")
>let a = [5, 3, 9, 1, 7, 3, 2]
>qsort(a, 0, a.length()); a
[1, 2, 3, 3, 5, 7, 9]
>let w = ["pear", "fig", "apple"]
>qsort(w, 0, 3); w
["apple", "fig", "pear"]' 8

# QSORT calls itself as me, so it works under any name.
check "QSORT under another name" 'let sort = os.load("QSORT")
{WAIT9}let a = [5, 3, 9, 1, 7]
sort(a, 0, 5); a
' \
'>let sort = os.load("QSORT")
>let a = [5, 3, 9, 1, 7]
>sort(a, 0, 5); a
[1, 3, 5, 7, 9]' 8

# After a disk call, sorts that fill the heap: ProDOS's zero page once
# held the hi-res heap region's next free byte, and the second sort or so
# wrote over memory.
check "many sorts after a disk call" 'let qsort = os.load("QSORT")
{WAIT9}let b = 0
for (let r = 0; r < 4; r += 1) {LBRACE}
let v = []
for (let i = 0; i < 100; i += 1) {LBRACE}
v.push((i * 37) & 127) {RBRACE}
qsort(v, 0, 100)
for (let i = 1; i < 100; i += 1) {LBRACE}
if (v[i] < v[i - 1]) {LBRACE} b += 1 {RBRACE} {RBRACE}
con.write(r, ":", b, " ") {RBRACE}
' \
'>let qsort = os.load("QSORT")
>let b = 0
>for (let r = 0; r < 4; r += 1) {
+  let v = []
+  for (let i = 0; i < 100; i += 1) {
+    v.push((i * 37) & 127) }
+  qsort(v, 0, 100)
+  for (let i = 1; i < 100; i += 1) {
+    if (v[i] < v[i - 1]) { b += 1 } }
+  con.write(r, ":", b, " ") }
0:0 1:0 2:0 3:0' 200

check "math.mod from the disk" 'let m = math
[m.mod(7, 3), m.mod(-7, 3)]
[m.mod(7, -3), m.mod(5.5, 2)]
[m.mod(-7.5, 2), m.mod(1e6, 7)]
m.mod(5, 0)
' \
'>let m = math
>[m.mod(7, 3), m.mod(-7, 3)]
[1, 2]
>[m.mod(7, -3), m.mod(5.5, 2)]
[-2, 1.5]
>[m.mod(-7.5, 2), m.mod(1e6, 7)]
[0.5, 1]
>m.mod(5, 0)
?div by zero error' 6

# A whole y of -65536 (|y| was once worked out in 16 bits, as 0).
check "math.pow of -65536" 'let m = math
[m.pow(1, -65536), m.pow(-1, -65536)]
[m.pow(-1, -65535), m.pow(2, -3)]
' \
'>let m = math
>[m.pow(1, -65536), m.pow(-1, -65536)]
[1, 1]
>[m.pow(-1, -65535), m.pow(2, -3)]
[-1, 0.125]' 6

# os.write of a 1- or 2-character string (whose view once pointed into a
# register that fetching the path then overwrote).
# Whole files are os.readfile and os.writefile; os.read and os.write
# take a slot or a handle, so a path is a type error.
check "os.read of a path" 'os.read("T1")
os.write("T1", "x")
' \
'>os.read("T1")
?type error
>os.write("T1", "x")
?type error' 4

check "os.write short strings" 'os.writefile("T1", "ab")
{WAIT6}os.readfile("T1")
{WAIT6}os.writefile("T2", "x")
{WAIT6}os.readfile("T2")
{WAIT6}os.writefile("T2", 5)
{WAIT6}os.readfile("T2")
' \
'>os.writefile("T1", "ab")
true
>os.readfile("T1")
"ab"
>os.writefile("T2", "x")
true
>os.readfile("T2")
"x"
>os.writefile("T2", 5)
?type error
>os.readfile("T2")
"x"' 6

# Adding to a file's end with a handle (as os.append did); slot 0, the
# keyboard and screen: os.write prints, os.gets reads a line (as
# con.input) and os.read n keys (as con.get, not shown).
checktail "appending, and slot 0" 'os.writefile("T3", "ab")
{WAIT6}let a = os.open("T3")
{WAIT6}a.lseek(0, 2)
{WAIT6}[a.write("cd"), a.close()]
{WAIT6}os.readfile("T3")
{WAIT6}os.write(0, "x: ")
{WAIT}let s = os.gets(0)
{WAIT}typed
{WAIT}let k = os.read(0, 2)
{WAIT}hI{WAIT}[s, k]
' \
'>os.writefile("T3", "ab")
true
>let a = os.open("T3")
>a.lseek(0, 2)
2
>[a.write("cd"), a.close()]
[true, true]
>os.readfile("T3")
"abcd"
>os.write(0, "x: ")
x: true
>let s = os.gets(0)
typed
>let k = os.read(0, 2)
>[s, k]
["typed", "hI"]' 6

# os.write of a memory block's bytes, as a text file's contents.
check "os.write of a block" 'os.writefile("T4", "xyz")
{WAIT6}let b = os.bload("T4", 768)
{WAIT6}os.writefile("T5", b)
{WAIT6}os.readfile("T5")
' \
'>os.writefile("T4", "xyz")
true
>let b = os.bload("T4", 768)
>os.writefile("T5", b)
true
>os.readfile("T5")
"xyz"' 6

# File handles: os.creat makes the file, then writes, the mark (lseek
# from the start, the mark and the end), lines (null at the end), reads
# of n bytes and of the rest, closing (twice), and a closed handle, with
# a fallback and without.
checktail "file handles" 'let f = os.creat("T6")
{WAIT6}f.write("hello\rworld\rlast")
{WAIT6}[f, f.lseek(0, 1), f.lseek(0, 0)]
{WAIT6}[f.gets(), f.gets(), f.gets()]
{WAIT6}f.gets()
{WAIT6}[f.lseek(-4, 2), f.read(2)]
{WAIT6}[f.read(), f.read()]
{WAIT6}f.lseek(1, 2)
{WAIT6}[f.close(), f, f.close()]
{WAIT6}[f.read(1, 0), os.error()]
{WAIT6}f.gets()
' \
'>let f = os.creat("T6")
>f.write("hello\rworld\rlast")
true
>[f, f.lseek(0, 1), f.lseek(0, 0)]
[<file 1>, 16, 0]
>[f.gets(), f.gets(), f.gets()]
["hello", "world", "last"]
>f.gets()
>[f.lseek(-4, 2), f.read(2)]
[12, "la"]
>[f.read(), f.read()]
["st", ""]
>f.lseek(1, 2)
?position out of range error
>[f.close(), f, f.close()]
[true, <file closed>, true]
>[f.read(1, 0), os.error()]
[0, 67]
>f.gets()
?file not open error' 6

# os.open of a file that isn't there, and of one that is; os.read and
# os.write take a handle too.  A handle's memory is ProDOS's, so it isn't
# a block to os.length (or os.addr, os.bsave, os.bload_into).
checktail "file handles opened" 'os.writefile("T8", "hello")
{WAIT6}os.open("NONE")
{WAIT6}let g = os.open("T8")
{WAIT6}[os.write(g, "J"), os.read(g, 3)]
{WAIT6}[g.lseek(0, 0), g.read()]
{WAIT6}g.length()
' \
'>os.open("NONE")
?file not found error
>let g = os.open("T8")
>[os.write(g, "J"), os.read(g, 3)]
[true, "ell"]
>[g.lseek(0, 0), g.read()]
[0, "Jello"]
>g.length()
?type error' 6

# File handles the program no longer keeps have their files closed by
# the collector: 12 files opened in turn (ProDOS has room for 8), each
# collected when the next is made.  A file can't be opened twice (file
# open, 80).  Places past 64K are floats.
checktail "file handles closed by the collector" 'os.writefile("T7", "ab")
{WAIT6}let s = ""
{WAIT}for (let i = 0; i < 12; i += 1) {LBRACE}
{WAIT}s += os.open("T7").read(1)
{WAIT}{RBRACE}
{WAIT9}{WAIT9}{WAIT9}{WAIT9}{WAIT9}{WAIT9}s
{WAIT}let h = os.open("T7")
{WAIT6}[os.open("T7", 0), os.error()]
{WAIT6}h.lseek(70000, 1)
{WAIT6}[h.lseek(-1, 2), h.read()]
' \
'>let s = ""
>for (let i = 0; i < 12; i += 1) {
+  s += os.open("T7").read(1)
+}
>s
"aaaaaaaaaaaa"
>let h = os.open("T7")
>[os.open("T7", 0), os.error()]
[0, 80]
>h.lseek(70000, 1)
?position out of range error
>[h.lseek(-1, 2), h.read()]
[1, "b"]' 6

# The collector closes a dropped handle's file in its first pass.  For a
# file that was written, CLOSE writes it out, and ProDOS's driver call
# puts its command and unit in $42-$43, which is GF, where the next live
# object goes: GF must be kept across the call, or the objects after the
# handle are given the wrong places (a type error, and k lost).
checktail "dropped written handle, collected" 'let w = os.creat("T1")
{WAIT6}w.write("hello")
{WAIT6}w = null
let k = []
for (let i = 0; i < 150; i += 1) {LBRACE}
{WAIT}k.push([i, "abc" + to.str(i)]) {RBRACE}
{WAIT9}let s = "0123456789"
for (let i = 0; i < 6; i += 1) {LBRACE}
{WAIT}s += s {RBRACE}
{WAIT}for (let i = 0; i < 60; i += 1) {LBRACE}
{WAIT}let x = s + s {RBRACE}
{WAIT9}{WAIT9}{WAIT9}{WAIT9}let t = os.readfile("T1")
{WAIT6}[k[0], k[149], k.length(), t]
' \
'>let t = os.readfile("T1")
>[k[0], k[149], k.length(), t]
[
  [0, "abc0"],
  [149, "abc149"], 150, "hello"
]' 20

# A close that fails (the disk taken out, so the last of the file can't
# be written) leaves ProDOS with the file open, and its buffer in use:
# so the handle stays open too, and can be closed once the disk is back.
checktail "closing with the disk out" 'let h = os.creat("T1")
{WAIT6}h.write("abc")
{WAIT6}{EJECT}{WAIT6}let c = h.close(0)
{WAIT6}[c, os.error(), h]
{WAIT6}{INSERT}{WAIT6}[h.close(), h]
{WAIT6}let t = os.readfile("T1")
{WAIT6}t
' \
'>[c, os.error(), h]
[0, 40, <file 1>]
>[h.close(), h]
[true, <file closed>]
>let t = os.readfile("T1")
>t
"abc"' 6

# The same for a dropped handle: when the collector can't close its file,
# it keeps the handle and its buffer for a later collection, so that the
# buffer's pages (still ProDOS's) don't go to the heap, nor another
# file's buffer onto them (ProDOS would refuse to move it there, and go
# on using the old one, which the list k is then put over).
checktail "a dropped handle the collector can't close" 'let s = "0123456789"
for (let i = 0; i < 6; i += 1) {LBRACE}
{WAIT}s += s {RBRACE}
{WAIT6}let h = os.creat("T1")
{WAIT6}h.write("abc")
{WAIT6}let g = os.open("PRODOS")
{WAIT6}let a = g.read(300)
{WAIT6}h = null
{EJECT}{WAIT6}for (let i = 0; i < 60; i += 1) {LBRACE}
{WAIT}let x = s + s {RBRACE}
{WAIT9}{WAIT9}{WAIT9}{INSERT}{WAIT6}for (let i = 0; i < 60; i += 1) {LBRACE}
{WAIT}let x = s + s {RBRACE}
{WAIT9}{WAIT9}{WAIT9}let k = []
for (let i = 0; i < 600; i += 1) {LBRACE}
{WAIT}k.push(-1) {RBRACE}
{WAIT9}g.lseek(0, 0)
{WAIT6}let b = g.read(300)
{WAIT6}let t = os.readfile("T1")
{WAIT6}[a == b, k[599], t]
' \
'>[a == b, k[599], t]
[true, -1, "abc"]' 12

# A file's buffer is in the heap, after its handle, and moves with it:
# the collector and making a block tell ProDOS where (SET_BUF).  Here
# collections move two open files down, past the garbage before them,
# while one is read and the other written.
checktail "file buffers move with the heap" 'let s = "0123456789"
for (let i = 0; i < 6; i += 1) {LBRACE}
{WAIT}s += s {RBRACE}
{WAIT}let g = []
for (let i = 0; i < 200; i += 1) {LBRACE}
{WAIT}g.push([i]) {RBRACE}
{WAIT6}os.writefile("T9", s)
{WAIT9}{WAIT9}let h = os.open("T9")
{WAIT6}let w = os.creat("T8")
{WAIT6}let a = h.read(100)
{WAIT6}w.write(a)
{WAIT6}g = null
for (let i = 0; i < 60; i += 1) {LBRACE}
{WAIT}let x = s + s {RBRACE}
{WAIT9}{WAIT9}let b = h.read(600)
{WAIT6}w.write(b)
{WAIT6}w.close()
{WAIT6}let t = os.readfile("T8")
{WAIT6}[a + b == s, t == s]
' \
'>[a + b == s, t == s]
[true, true]' 10

# Making a block over a file's buffer moves the handle and the buffer up
# past it (a handle that moves goes $500 up at least, so that ProDOS
# copies the buffer to a place clear of the old one).  The first handle
# is the heap's first object, with its buffer in hi-res page 1; then
# both are in page 2's way.
checktail "file buffers out of a new block's way" 'let h = os.open("PRODOS")
{WAIT6}let a = h.read(300)
{WAIT6}let c = h.read(300)
{WAIT6}h.lseek(300, 0)
{WAIT6}let p = gr.page(1)
{WAIT9}let b = h.read(300)
{WAIT6}h.lseek(0, 0)
{WAIT6}[a == h.read(300), b == c]
{WAIT6}h.lseek(300, 0)
{WAIT6}let w = os.creat("T7")
{WAIT6}w.write(a)
{WAIT6}let q = gr.page(2)
{WAIT9}w.write(b)
{WAIT6}w.close()
{WAIT6}os.readfile("T7") == a + b
{WAIT6}let d = [for (let i in 4) c[i]]
{WAIT6}d.join() == h.read(4)
' \
'>[a == h.read(300), b == c]
[true, true]
>h.lseek(300, 0)
300
>let w = os.creat("T7")
>w.write(a)
true
>let q = gr.page(2)
>w.write(b)
true
>w.close()
true
>os.readfile("T7") == a + b
true
>let d = [for (let i in 4) c[i]]
>d.join() == h.read(4)
true' 10

# A handle that is no longer kept still holds its file open until a
# collection: os.open and os.creat collect and try again when ProDOS
# says the file is open already, or that too many are.
checktail "opening files dropped handles hold" 'os.open("PRODOS")
{WAIT6}os.open("PRODOS")
{WAIT6}for (let i = 0; i < 9; i += 1) {LBRACE}
{WAIT}os.writefile("F" + to.str(i), "x") {RBRACE}
{WAIT9}{WAIT9}{WAIT9}{WAIT9}{WAIT9}{WAIT9}for (let i = 0; i < 9; i += 1) {LBRACE}
{WAIT}os.open("F" + to.str(i)) {RBRACE}
{WAIT9}{WAIT9}{WAIT9}{WAIT9}{WAIT9}{WAIT9}let k = []
for (let i = 0; i < 9; i += 1) {LBRACE}
{WAIT}k.push(os.open("F" + to.str(i), 0)) {RBRACE}
{WAIT9}{WAIT9}{WAIT9}{WAIT9}{WAIT9}{WAIT9}[k[8], os.error(), k[3].read()]
' \
'>os.open("PRODOS")
<file 1>
>os.open("PRODOS")
<file 1>
>for (let i = 0; i < 9; i += 1) {
+  os.writefile("F" + to.str(i), "x") }
>for (let i = 0; i < 9; i += 1) {
+  os.open("F" + to.str(i)) }
>let k = []
>for (let i = 0; i < 9; i += 1) {
+  k.push(os.open("F" + to.str(i),
+      0)) }
>[k[8], os.error(), k[3].read()]
[0, 66, "x"]' 12

# os.new is the ROM's, in EDEN.SYSTEM's os too; con.clear is gone.
check "os.new with EDEN.SYSTEM" 'let a = 1\nos.new(); 5\nto.keys()\ncon.clear()\n' \
'>let a = 1
>os.new(); 5
>to.keys()
[]
>con.clear()
clear
?unknown name error'

# The functions that open a file and close it in one call have its
# buffer in the heap too, kept while the call runs: os.readfile and
# os.cat, again and again, collect in the middle of some calls.  (c is
# 20 times the number of files, whatever is on the disk.)
checktail "one-shot files' buffers in the heap" 'let b = "0123456789"
for (let i = 0; i < 8; i += 1) {LBRACE}
b = b + b {RBRACE}
{WAIT6}os.writefile("BIG", b)
{WAIT9}let ok = true
let c = 0
for (let i = 0; i < 20; i += 1) {LBRACE}
let x = os.readfile("BIG")
ok = ok && x == b
c += os.cat().length() {RBRACE}
{WAIT9}{WAIT9}{WAIT9}{WAIT9}{WAIT9}{WAIT9}{WAIT9}{WAIT9}{WAIT9}{WAIT9}[ok, c / os.cat().length()]
' \
'>[ok, c / os.cat().length()]
[true, 20]' 8

# os.bload at $2000, over the heap's objects: they move up out of its
# way, the call's own file (its handle and buffer) with them.  (The page
# is cleared first: it holds what EDEN.SYSTEM's loader left there, which
# changes with every build.)
checktail "os.bload moves its own file's buffer" 'let g = gr.page(1)
{WAIT6}gr.clear(g)
{WAIT}gr.hoval(g, 140, 96, 100, 60)
{WAIT}let s1 = 0
for (let i = 0; i < 8192; i += 16) {LBRACE}
s1 += hw.peek(8192 + i) {RBRACE}
{WAIT9}os.bsave(g.mem, "P")
{WAIT9}{WAIT9}g = null
let k = []
for (let i = 0; i < 300; i += 1) {LBRACE}
k.push([i, "s" + to.str(i)]) {RBRACE}
{WAIT9}{WAIT9}hw.peek(243)
let t = os.bload("p", 8192)
{WAIT9}{WAIT9}{WAIT9}hw.peek(243)
let s2 = 0
for (let i = 0; i < 8192; i += 16) {LBRACE}
s2 += hw.peek(8192 + i) {RBRACE}
{WAIT9}[s1==s2, s1, k[299][1], hw.peek(134)]
os.open("P").read(2).length()
{WAIT6}' \
'>hw.peek(243)
124
>let t = os.bload("p", 8192)
>hw.peek(243)
111
>let s2 = 0
>for (let i = 0; i < 8192; i += 16) {
+  s2 += hw.peek(8192 + i) }
>[s1==s2, s1, k[299][1], hw.peek(134)]
[true, 258, "s299", 64]
>os.open("P").read(2).length()
2' 6

# math's functions from the disk, and the ROM's still there.
check "math from the disk" 'let m = math
[m.pi(),m.sin(1),m.cos(1),m.tan(1)]
[m.sin(-2),m.atn(1),m.atn(-1e6)]
[m.log(10),m.log(0.001),m.exp(-1)]
[m.exp(88),m.exp(-100),m.pow(2,10)]
[m.pow(2,-2),m.pow(-3,3),m.pow(2,0.5)]
[m.sqrt(2),m.floor(-2.5),m.abs(-3)]
m.log(0)
m.exp(89)
m.pow(-2,0.5)
' \
'>let m = math
>[m.pi(),m.sin(1),m.cos(1),m.tan(1)]
[3.14159, 0.841471, 0.540302, 1.55741]
>[m.sin(-2),m.atn(1),m.atn(-1e6)]
[-0.909298, 0.785398, -1.5708]
>[m.log(10),m.log(0.001),m.exp(-1)]
[2.30259, -6.90776, 0.367879]
>[m.exp(88),m.exp(-100),m.pow(2,10)]
[1.65164E+38, 0, 1024]
>[m.pow(2,-2),m.pow(-3,3),m.pow(2,0.5)]
[0.25, -27, 1.41421]
>[m.sqrt(2),m.floor(-2.5),m.abs(-3)]
[1.41421, -3, 3]
>m.log(0)
?bad quantity error
>m.exp(89)
?overflow error
>m.pow(-2,0.5)
?bad quantity error' 3

# Colour cells: a steep green line from an even x lights the odd dot of
# each cell (none of its dots on the 280-dot walk), a violet dot at an
# odd x lights the even one, though g.x keeps the x given, and white is
# on the dots as before.  A violet line from 0 to 279 lights all 140
# cells' even dots: bytes of $55 and $2A (the first, second and last).
checktail "gr colour cells" 'let g=gr.page(1)
gr.clear(g)
g.hcolor=1
g.hplot(100,0,102,30)
let a=[hw.peek(8206)]
gr.clear(g)
g.hcolor=2
g.hplot(101,0)
a.push(hw.peek(8206))
a.push(g.x)
gr.clear(g)
g.hcolor=3
g.hplot(101,0)
a.push(hw.peek(8206))
gr.clear(g)
g.hcolor=2
g.hplot(0,0,279,0)
a.push(hw.peek(8192)+hw.peek(8193)+hw.peek(8231))
a
' \
'>a
[8, 4, 101, 8, 169]'

# gr: a centred line, with diagonal steps, and the same drawn back; xplot
# inverting it (its start once) and back; an ellipse, and xoval
# taking it off (its top once); clearing to a colour; xdraw's
# collision counts (as Applesoft's) for a shape from a table; lo-res
# lines (a row, a column, and a diagonal with no block at its corners),
# an ellipse, and scrn; range, type and argument errors.
checktail "gr" 'let g=gr.page(1)
gr.show(g)
gr.clear(g)
gr.hplot(g,0,0,10,1)
let p=[hw.peek(8192),hw.peek(9216)]
gr.hto(g,0,0)
p.push(hw.peek(8192))
gr.xplot(g,0,0,10,1)
let q=[hw.peek(8192),hw.peek(9216)]
gr.xplot(g,0,0,10,1)
q.push(hw.peek(8192))
q.push(hw.peek(9216))
gr.hoval(g,140,96,100,50)
{WAIT}q.push(hw.peek(14996))
gr.xoval(g,140,96,100,50)
{WAIT}q.push(hw.peek(14996))
gr.clear(g,1)
p.push(hw.peek(8193))
let s="\x01\x00\x04\x00"
s+="\x12\x3F\x07\x00"
p.push(gr.xdraw(g,s,1,100,50))
p.push(gr.xdraw(g,s,1,100,50))
gr.lores()
gr.color(9)
gr.plot(30,37,5,37)
gr.plot(39,3,39,39)
p.push(gr.scrn(5,37))
p.push(gr.scrn(39,3))
p.push(gr.scrn(4,37))
gr.plot(0,0,9,3)
p.push(gr.scrn(1,0))
p.push(gr.scrn(2,0))
gr.oval(20,20,3,2)
{WAIT}let z=[gr.scrn(23,20),gr.scrn(17,20)]
z.push(gr.scrn(20,18))
z.push(gr.scrn(20,20))
z.push(gr.scrn(22,18))
con.text()
p
q
z
gr.plot(40,0)
gr.plot(1,2,3)
gr.hplot(g,0,0,1)
gr.xdraw(g,s,2,0,0)
gr.hplot(5,0,0)
gr.hplot(g,279.9,191)
g.hcolor=8
gr.hplot(g,0,0)
' \
'>p
[31, 96, 63, 85, 2, 1, 9, 9, 0, 9, 0]
>q
[32, 0, 63, 96, 127, 0]
>z
[9, 9, 9, 0, 0]
>gr.plot(40,0)
?bad quantity error
>gr.plot(1,2,3)
?arg count error
>gr.hplot(g,0,0,1)
?arg count error
>gr.xdraw(g,s,2,0,0)
?bad quantity error
>gr.hplot(5,0,0)
?type error
>gr.hplot(g,279.9,191)
>g.hcolor=8
>gr.hplot(g,0,0)
?bad quantity error' 3

# Memory blocks: a page is the heap's until gr.page takes it, and again
# once it isn't kept; os.bsave writes a block as a binary file, which
# os.bload reads back to the same address (if it is free), to another,
# and os.read reads it as a string; os.bload_into reads into a block
# there is.  A block in page 3 too, from a text file.
check "memory blocks" 'let g=gr.page(2)
gr.clear(g)
gr.hplot(g,0,0)
hw.peek(16384)
gr.page(2, 0)
os.bsave(g.mem, "PIC")
{WAIT9}{WAIT9}gr.clear(g)
os.bload_into(g.mem, "pic")
{WAIT9}hw.peek(16384)
os.bload("pic")
{WAIT9}os.bload("pic", 8192)
{WAIT9}os.readfile("pic").length()
' \
'>let g=gr.page(2)
>gr.clear(g)
>gr.hplot(g,0,0)
>hw.peek(16384)
1
>gr.page(2, 0)
0
>os.bsave(g.mem, "PIC")
true
>gr.clear(g)
>os.bload_into(g.mem, "pic")
true
>hw.peek(16384)
1
>os.bload("pic")
?memory in use error
>os.bload("pic", 8192)
<8192 bytes at 8192>
>os.readfile("pic").length()
8192' 6

check "memory blocks in page 3" 'os.writefile("T", "abc")
{WAIT9}let c = os.bload("T", 768)
{WAIT9}hw.peek(770)
c.bsave("T")
{WAIT9}os.bload("T", true, 1)
{WAIT9}c = null
os.bload("T")
{WAIT9}os.bload("T", 830)
{WAIT9}os.bload_into(c, "T")
os.bload("qsort")
{WAIT9}os.bload("T", null)
' \
'>os.writefile("T", "abc")
true
>let c = os.bload("T", 768)
>hw.peek(770)
99
>c.bsave("T")
true
>os.bload("T", true, 1)
1
>c = null
>os.bload("T")
<3 bytes at 768>
>os.bload("T", 830)
?memory in use error
>os.bload_into(c, "T")
?type error
>os.bload("qsort")
?wrong file type error
>os.bload("T", null)
?type error' 6

# The ROM's $D000-$FFFF, for hw.peek and hw.call, in the RAM build too:
# the enhanced //e's ID byte at $FBC0 ($E0; a //c's is 0), the IRQ
# vector's high byte ($C3; a //c's $C8, a IIgs's $C0), and the Monitor's
# CROUT (a Return).
check "hw and the ROM" 'let p = (a) => hw.peek(a)
[p(64448), p(65535)]
hw.call(64910)
1
' \
'>let p = (a) => hw.peek(a)
>[p(64448), p(65535)]
['"$ROMID"']
>hw.call(64910)

>1
1'

# Ctrl-C stops printing: a list, item by item (ten copies of a 200-item
# list), and a long string, character by character.
checktail "Ctrl-C while printing a list" 'let a = []
for (let i in 200) {LBRACE} a.push(i) {RBRACE}
{WAIT6}[for (let i in 10) a]
{WAIT}{WAIT}{^C}{WAIT}a.length()
' \
'?break error
>a.length()
200'
checktail "Ctrl-C while printing a string" 'let s = "ab"
for (let i in 12) {LBRACE} s += s {RBRACE}
{WAIT}{WAIT}s
{WAIT}{WAIT}{^C}{WAIT}s.length()
' \
'?break error
>s.length()
8192'

# hw.sleep: a fraction, 0, Ctrl-C stopping a long one, and errors.
# (Its timing, 10 seconds in 9.983, is checked by hand.)
check "hw.sleep" 'hw.sleep(0.05)
hw.sleep(0)
hw.sleep(30)
{WAIT}{^C}{WAIT}hw.sleep(-1)
hw.sleep("a")
hw.sleep(1000)
' \
'>hw.sleep(0.05)
>hw.sleep(0)
>hw.sleep(30)
?break error
>hw.sleep(-1)
?bad quantity error
>hw.sleep("a")
?type error
>hw.sleep(1000)
?type error'

# hw.beep: short ones, Ctrl-C stopping a long one, and errors.  (Its
# pitch and length, within 0.15% and 2 ms from 55 Hz to 7040 Hz, are
# checked by hand, in a recording MAME's -wavwrite makes.)
check "hw.beep" 'hw.beep(1000, 0.05); hw.beep(9000, 0)
hw.beep(20, 0.1); hw.beep(440, 0.001)
hw.beep(100, 60)
{WAIT}{^C}{WAIT}hw.beep(0, 1)
hw.beep(9500, 1)
hw.beep(440, -1)
hw.beep(1, 100000000)
hw.beep("a", 1)
' \
'>hw.beep(1000, 0.05); hw.beep(9000, 0)
>hw.beep(20, 0.1); hw.beep(440, 0.001)
>hw.beep(100, 60)
?break error
>hw.beep(0, 1)
?bad quantity error
>hw.beep(9500, 1)
?bad quantity error
>hw.beep(440, -1)
?bad quantity error
>hw.beep(1, 100000000)
?bad quantity error
>hw.beep("a", 1)
?type error'

# b.copy: a string into a block, from and n, a copy within the block both
# ways round (the second over more than two pages, backwards), and the
# bounds (an error writes nothing).
check "memory block copy" 'let b = os.bload("GARAMOND", 24576)
{WAIT9}let s = (o, n) => [for (let i in o, o + n) hw.peek(b.addr() + i)]
b.copy(0, "ABCDEFGH"); b.copy(2, b, 0, 4); b.copy(6, "xyz", 1); s(0, 8)
b.copy(0, b, 3, 3); s(0, 8)
b.copy(300, "LONGER STRING".repeat(40)); b.copy(301, b, 300, 520)
to.str(s(299, 4)) + to.str(s(818, 4))
b.copy(b.length() - 1, "ab")
b.copy(-1, "ab")
s(0, 8)
' \
'>let b = os.bload("GARAMOND", 24576)
>let s = (o, n) => [for (let i in o,
+    o + n) hw.peek(b.addr() + i)]
>b.copy(0, "ABCDEFGH"); b.copy(2, b,
+  0, 4); b.copy(6, "xyz", 1); s(0, 8)
[65, 66, 65, 66, 67, 68, 121, 122]
>b.copy(0, b, 3, 3); s(0, 8)
[66, 67, 68, 66, 67, 68, 121, 122]
>b.copy(300, "LONGER STRING".repeat(
+    40)); b.copy(301, b, 300, 520)
>to.str(s(299, 4)) + to.str(s(818, 4))
"[150, 76, 76, 79][73, 78, 71, 9]"
>b.copy(b.length() - 1, "ab")
?bad quantity error
>b.copy(-1, "ab")
?bad quantity error
>s(0, 8)
[66, 67, 68, 66, 67, 68, 121, 122]'

# b.copy of a whole hi-res page into the other.
check "memory block copy, a page" 'let p1 = gr.page(1)
{WAIT9}let p2 = gr.page(2)
{WAIT9}gr.clear(p1); gr.hplot(p1, 0, 0, 279, 191); gr.clear(p2)
{WAIT9}p2.mem.copy(0, p1.mem)
{WAIT}let n = 0; let same = true
for (let i = 0; i < 8192; i += 64) {LBRACE} let v = hw.peek(16384 + i); same = same && v == hw.peek(8192 + i); if (v != 0) {LBRACE} n += 1 {RBRACE} {RBRACE}
{WAIT9}[same, n]
' \
'>let p1 = gr.page(1)
>let p2 = gr.page(2)
>gr.clear(p1); gr.hplot(p1, 0, 0, 279,
+  191); gr.clear(p2)
>p2.mem.copy(0, p1.mem)
>let n = 0; let same = true
>for (let i = 0; i < 8192; i += 64) {
+  let v = hw.peek(16384 + i); same =
+  same && v == hw.peek(8192 + i);
+  if (v != 0) { n += 1 } }
>[same, n]
[true, 10]'

# hw.button: Open-Apple, held during a loop that reads both buttons, is
# button 0 alone; Solid-Apple is button 1.  (The loop takes the key typed
# with it, so that the prompt doesn't.)  None is down after.
check "hw.button" 'let seen = [false, false]
for (200) {LBRACE} seen = [seen[0] || hw.button(0), seen[1] || hw.button(1)]; con.get(0) {RBRACE}
{OA-X}{WAIT9}{WAIT9}[seen, hw.button(0), hw.button(1), hw.button(2)]
seen = [false, false]
for (200) {LBRACE} seen = [seen[0] || hw.button(0), seen[1] || hw.button(1)]; con.get(0) {RBRACE}
{SA-X}{WAIT9}{WAIT9}seen
hw.button(3)
hw.button(0.5)
' \
'>let seen = [false, false]
>for (200) { seen = [seen[0] ||
+    hw.button(0), seen[1] ||
+    hw.button(1)]; con.get(0) }
>[seen, hw.button(0), hw.button(1),
+  hw.button(2)]
[
  [true, false], false, false, false
]
>seen = [false, false]
>for (200) { seen = [seen[0] ||
+    hw.button(0), seen[1] ||
+    hw.button(1)]; con.get(0) }
>seen
[false, true]
>hw.button(3)
?bad quantity error
>hw.button(0.5)
?type error'

# con.get(t): no key in time is null, a key typed in time is given,
# con.get(0) only looks, Ctrl-C stops a wait, and errors.
check "con.get with a timeout" 'con.get(0) == null
con.get(0.3) == null
{WAIT}{WAIT}let t=con.get(30)
{WAIT}x{WAIT}t
con.get(30)
{WAIT}{^C}{WAIT}con.get(-1)
con.get("a")
' \
'>con.get(0) == null
true
>con.get(0.3) == null
true
>let t=con.get(30)
>t
"x"
>con.get(30)
?break error
>con.get(-1)
?bad quantity error
>con.get("a")
?type error'

# Extended Eden's string methods: case, repeat and pad, inline
# (0-2 characters) and heap results, and errors.
check "string methods, extended" 'let s = "Hello, World"
[s.toUpperCase(), s.toLowerCase(), "".toUpperCase(), "{`@[".toLowerCase()]
["ab".repeat(3), "x".repeat(0), "".repeat(9), s.repeat(30).length()]
["7".padStart(3, "0"), "7".padEnd(3), "abc".padStart(8, "12"), "abcd".padStart(2), "a".padEnd(4, "")]
' \
'>let s = "Hello, World"
>[s.toUpperCase(), s.toLowerCase(),
+  "".toUpperCase(),
+  "{`@[".toLowerCase()]
["HELLO, WORLD", "hello, world", "",
  "{`@["
]
>["ab".repeat(3), "x".repeat(0),
+  "".repeat(9), s.repeat(30).length()]
["ababab", "", "", 360]
>["7".padStart(3, "0"), "7".padEnd(3),
+  "abc".padStart(8, "12"),
+  "abcd".padStart(2), "a".padEnd(4,
+    "")]
["007", "7  ", "12121abc", "abcd", "a"]'

# slice: from, from and to, from the end, e before b, all, past the ends.
check "string slice" 'let s = "Hello, World"
[s.slice(7), s.slice(0, 5), s.slice(-5), s.slice(-5, -2), s.slice(3, 1), s.slice(), s.slice(-99, 2)]
' \
'>let s = "Hello, World"
>[s.slice(7), s.slice(0, 5), s.slice(
+    -5), s.slice(-5, -2), s.slice(3,
+    1), s.slice(), s.slice(-99, 2)]
["World", "Hello", "World", "Wor", "",
  "Hello, World", "He"
]'

# s.split: empty pieces, "" as either, a 2-character (inline) s and t,
# and a long s split many times, so that the collector runs while the
# list is being built.
check "string split" '["a,b,,c".split(","), "".split(","), "".split(""), "abc".split(""), "ab".split("ab")]
let s = "ab cd ".repeat(100) + "end"
let n = 0
for (20) {LBRACE} n += s.split(" ").length() {RBRACE}
{WAIT9}{WAIT9}{WAIT9}{WAIT9}{WAIT9}let l = s.split(" ")
{WAIT9}[n, l.length(), l[0], l[1], l[199], l[200]]
"a".split(1)
' \
'>["a,b,,c".split(","), "".split(","),
+  "".split(""), "abc".split(""),
+  "ab".split("ab")]
[
  ["a", "b", "", "c"],
  [""],
  [],
  ["a", "b", "c"],
  ["", ""]
]
>let s = "ab cd ".repeat(100) + "end"
>let n = 0
>for (20) { n += s.split(" ").length(
+  ) }
>let l = s.split(" ")
>[n, l.length(), l[0], l[1], l[199],
+  l[200]]
[4020, 201, "ab", "cd", "cd", "end"]
>"a".split(1)
?type error'

check "string method errors" '"ab".repeat(40000)
"ab".repeat(-1)
"ab".slice("a")
"a".padEnd(3, 1)
[1].slice(1)
' \
'>"ab".repeat(40000)
?too long error
>"ab".repeat(-1)
?bad quantity error
>"ab".slice("a")
?type error
>"a".padEnd(3, 1)
?type error
>[1].slice(1)
?no method error'

# gr.hscrn: dots on and off, in white and in green (on only at odd x),
# the screen's last dot, and one off the screen.
check "gr.hscrn" 'let g=gr.page(1)
{WAIT9}gr.clear(g); gr.hplot(g, 10, 20, 279, 191)
[g.hscrn(10, 20), g.hscrn(11, 20), g.hscrn(10, 21), g.hscrn(279, 191)]
g.hcolor = 1; g.hplot(10, 30); g.hplot(11, 30)
[g.hscrn(10, 30), g.hscrn(11, 30)]
gr.hscrn(g, 280, 0)
' \
'>let g=gr.page(1)
>gr.clear(g); gr.hplot(g, 10, 20, 279,
+  191)
>[g.hscrn(10, 20), g.hscrn(11, 20),
+  g.hscrn(10, 21), g.hscrn(279, 191)]
[true, false, false, true]
>g.hcolor = 1; g.hplot(10, 30);
+g.hplot(11, 30)
>[g.hscrn(10, 30), g.hscrn(11, 30)]
[false, true]
>gr.hscrn(g, 280, 0)
?bad quantity error'

# con.clreol: the row cleared from the cursor on.
check "con.clreol" 'con.write("abcdefgh"); con.at(3); con.clreol(); con.print("|")
' \
'>con.write("abcdefgh"); con.at(3);
+con.clreol(); con.print("|")
abc|'

# con.clreop: the screen cleared from the cursor on (the rest of its
# row, and the rows below).
check "con.clreop" 'con.print("abcdef"); con.print("ghijkl"); con.print("mnopqr"); con.at(3, con.at()[1] - 2); con.clreop(); con.print("|")
' \
'>con.print("abcdef"); con.print(
+  "ghijkl"); con.print("mnopqr");
+con.at(3, con.at()[1] - 2);
+con.clreop(); con.print("|")
abcdef
ghi|'

# Each context has its own last point, as g.x and g.y, where gr.hto
# starts; g.f(args) is gr.f(g, args) (its class); b.addr() (a block's
# methods are os's) and os.length.
check "graphics contexts" 'let g=gr.page(1)
{WAIT6}let h=gr.page(2)
{WAIT6}gr.clear(g)
gr.hplot(g,10,20)
h.hplot(100,50)
[g.x, g.y, h.x, h.y]
g.clear()
g.hto(10,21)
[hw.peek(12545), g.x, g.y]
[h.mem.addr(), os.length(h.mem)]
os.addr(5)
h.x=300
gr.hto(h,0,0)
' \
'>let g=gr.page(1)
>let h=gr.page(2)
>gr.clear(g)
>gr.hplot(g,10,20)
>h.hplot(100,50)
>[g.x, g.y, h.x, h.y]
[10, 20, 100, 50]
>g.clear()
>g.hto(10,21)
>[hw.peek(12545), g.x, g.y]
[8, 10, 21]
>[h.mem.addr(), os.length(h.mem)]
[16384, 8192]
>os.addr(5)
?type error
>h.x=300
>gr.hto(h,0,0)
?bad quantity error' 6

# A shape ends where its last vector leaves the pen, which becomes the
# context's last point; with no x and y, it is drawn there (moves of 2
# down, then 2 right, across rows, bytes and the screen's edges).
check "shapes at the last point" 'let g=gr.page(1)
{WAIT6}let d="\x02\x00\x06\x00\x08\x00"
d+="\x12\x00\x09\x00"
let f=(x,y,n)=>{LBRACE}gr.draw(g,d,n,x,y)
{WAIT}return to.str(g.x)+","+to.str(g.y){RBRACE}
[f(6,7,1),f(6,63,2),f(13,189,1)]
[f(275,127,2),f(278,0,2),f(0,190,1)]
gr.hplot(g,20,30)
gr.draw(g,d,2)
gr.xdraw(g,d,1)
[g.x,g.y]
gr.draw(g,d,1,5)
' \
'>let g=gr.page(1)
>let d="\x02\x00\x06\x00\x08\x00"
>d+="\x12\x00\x09\x00"
>let f=(x,y,n)=>{gr.draw(g,d,n,x,y)
+  return to.str(g.x)+","+to.str(g.y)}
>[f(6,7,1),f(6,63,2),f(13,189,1)]
["6,9", "8,63", "13,191"]
>[f(275,127,2),f(278,0,2),f(0,190,1)]
["277,127", "0,0", "0,0"]
>gr.hplot(g,20,30)
>gr.draw(g,d,2)
0
>gr.xdraw(g,d,1)
0
>[g.x,g.y]
[22, 32]
>gr.draw(g,d,1,5)
?arg count error' 6

# A string table of any length (in the RAM build, only the shape drawn
# is copied to main memory): shape 2 of 4K, past 4K into it, draws as
# the same shape in a short table, and gives the same count.
check "a long table of shapes" 'let g=gr.page(1)
{WAIT6}gr.clear(g)
{WAIT6}let t="\x12\x3F\x20\x64\x2D"
t+="\x15\x36\x1E\x07\x00"
let p="xxxxxxxx"
for (let i=0;i<9;i+=1) {LBRACE}p+=p{RBRACE}
{WAIT6}let s="\x02\x00\x06\x00\x08\x10"
s+="\x2D\x00"+p+t
{WAIT6}let u="\x01\x00\x04\x00"+t
{WAIT6}let x=(s,n)=>gr.xdraw(g,s,n,9,50)
{WAIT6}let f=(s,n)=>[x(s,n),g.x,g.y,x(s,n)]
{WAIT6}[s.length(),f(s,2),f(u,1)]
{WAIT6}gr.xdraw(g,s,3)
' \
'>let g=gr.page(1)
>gr.clear(g)
>let t="\x12\x3F\x20\x64\x2D"
>t+="\x15\x36\x1E\x07\x00"
>let p="xxxxxxxx"
>for (let i=0;i<9;i+=1) {p+=p}
>let s="\x02\x00\x06\x00\x08\x10"
>s+="\x2D\x00"+p+t
>let u="\x01\x00\x04\x00"+t
>let x=(s,n)=>gr.xdraw(g,s,n,9,50)
>let f=(s,n)=>[x(s,n),g.x,g.y,x(s,n)]
>[s.length(),f(s,2),f(u,1)]
[4114,
  [12, 9, 52, 0],
  [12, 9, 52, 0]
]
>gr.xdraw(g,s,3)
?bad quantity error' 6

# g.rot and g.scale are used when draw isn't given rot and scale (as
# ROT= and SCALE= are kept); given, the arguments win.  os.read and
# os.write take a slot, 0 to 7 but 3, in place of a path, and os.read
# of a slot at most 255 characters.
check "draw's rot and scale, and slots" 'let g=gr.page(1)
{WAIT6}let d="\x02\x00\x06\x00\x08\x00"
d+="\x12\x00\x09\x00"
gr.draw(g,d,1,50,50);[g.x,g.y]
g.rot=16;g.scale=2
gr.draw(g,d,1,50,50);[g.x,g.y]
gr.draw(g,d,1,50,50,0,1);[g.x,g.y]
g.scale=300
gr.draw(g,d,1,50,50)
os.write(3,"x")
os.read(0,300)
os.write(8,"x")
' \
'>let g=gr.page(1)
>let d="\x02\x00\x06\x00\x08\x00"
>d+="\x12\x00\x09\x00"
>gr.draw(g,d,1,50,50);[g.x,g.y]
[50, 52]
>g.rot=16;g.scale=2
>gr.draw(g,d,1,50,50);[g.x,g.y]
[46, 50]
>gr.draw(g,d,1,50,50,0,1);[g.x,g.y]
[50, 52]
>g.scale=300
>gr.draw(g,d,1,50,50)
?bad quantity error
>os.write(3,"x")
?bad quantity error
>os.read(0,300)
?bad quantity error
>os.write(8,"x")
?bad quantity error' 6

# Two blocks can't share a page.
# Memory blocks in the heap's memory: the heap goes round them.  p(133)
# is HEAPLIM (the page before the next block above the heap's end),
# p(134) VSFLR (the page after the highest block), p(243) the heap's end
# page.  The heap steps over the block at $5000 when it is full below it;
# a block over objects moves them up past it (gr.page(2) after the
# others are given up).  The first gr.page(2), $4000-$5FFF, overlaps the
# block at $5000, which is memory in use.  (After the loop of j's the
# heap ends just past that block, at page 114: where it ends depends on
# where the collections fall, and so on the heap's size.)
checktail "memory blocks in the heap" 'let p = (a) => hw.peek(a)
let g = gr.page(1)
{WAIT9}os.bsave(g.mem, "PIC")
{WAIT9}{WAIT9}let t = os.bload("pic", 20480)
{WAIT9}[p(133), p(134), p(243)]
let k = []
for (let i = 0; i < 200; i += 1) {LBRACE}
k.push([i, "t" + to.str(i)]) {RBRACE}
{WAIT9}{WAIT9}[k[199][1], p(243)]
gr.page(2)
{WAIT9}k = [for (let x in 150, k) x]
{WAIT6}let j = 0
for (let i = 0; i < 400; i += 1) {LBRACE}
j = [i, i, i, i, i] {RBRACE}
{WAIT9}{WAIT9}{WAIT9}[k[49][1], p(243), k.length()]
{WAIT9}g = null; t = null
let h = gr.page(2)
{WAIT9}[p(133), p(134), p(243), k[0][1]]
' \
'>[p(133), p(134), p(243)]
[79, 112, 69]
>let k = []
>for (let i = 0; i < 200; i += 1) {
+  k.push([i, "t" + to.str(i)]) }
>[k[199][1], p(243)]
["t199", 136]
>gr.page(2)
?memory in use error
>k = [for (let x in 150, k) x]
>let j = 0
>for (let i = 0; i < 400; i += 1) {
+  j = [i, i, i, i, i] }
>[k[49][1], p(243), k.length()]
["t199", 114, 50]
>g = null; t = null
>let h = gr.page(2)
>[p(133), p(134), p(243), k[0][1]]
[63, 96, 39, "t150"]' 6

# Objects in the way of a block move up past it, and everything that
# points to them with them: lists, strings, closures and their code.
check "memory blocks move objects" 'let k = []
for (let i = 0; i < 300; i += 1) {LBRACE}
k.push([i, "s" + to.str(i)]) {RBRACE}
{WAIT9}let f = (x) => x[0]
let g = gr.page(1)
{WAIT9}let s = 0
for (let x in k) {LBRACE} s += f(x) {RBRACE}
{WAIT9}[s, k[299][1], hw.peek(134)]
' \
'>let k = []
>for (let i = 0; i < 300; i += 1) {
+  k.push([i, "s" + to.str(i)]) }
>let f = (x) => x[0]
>let g = gr.page(1)
>let s = 0
>for (let x in k) { s += f(x) }
>[s, k[299][1], hw.peek(134)]
[44850, "s299", 64]' 6

# Objects in the way move round another block (here at $4000) too, and
# a move that doesn't fit leaves everything where it was.
check "memory blocks step over blocks" 'let g = gr.page(1)
{WAIT9}os.bsave(g.mem, "PIC")
{WAIT9}{WAIT9}g = null
let t = os.bload("pic", 16384)
{WAIT9}let k = []
for (let i = 0; i < 520; i += 1) {LBRACE}
k.push([i, "s" + to.str(i)]) {RBRACE}
{WAIT9}{WAIT9}{WAIT9}gr.page(1)
{WAIT9}k = [for (let x in 200, k) x]
{WAIT9}let f = (x) => x[0]
{WAIT9}g = gr.page(1)
{WAIT9}{WAIT9}let s = 0
for (let x in k) {LBRACE} s += f(x) {RBRACE}
{WAIT9}{WAIT9}[s, k[319][1], hw.peek(134)]
' \
'>let g = gr.page(1)
>os.bsave(g.mem, "PIC")
true
>g = null
>let t = os.bload("pic", 16384)
>let k = []
>for (let i = 0; i < 520; i += 1) {
+  k.push([i, "s" + to.str(i)]) }
>gr.page(1)
?memory in use error
>k = [for (let x in 200, k) x]
>let f = (x) => x[0]
>g = gr.page(1)
>let s = 0
>for (let x in k) { s += f(x) }
>[s, k[319][1], hw.peek(134)]
[115040, "s519", 96]' 6

check "memory blocks share no page" 'os.writefile("T", "abc")
{WAIT9}let h=gr.page(1)
{WAIT6}os.bload("T", 8300)
{WAIT9}h = null
let d = os.bload("T", 8300)
{WAIT9}gr.page(1)
{WAIT6}[d, gr.page(2).mem]
' \
'>os.writefile("T", "abc")
true
>let h=gr.page(1)
>os.bload("T", 8300)
?memory in use error
>h = null
>let d = os.bload("T", 8300)
>gr.page(1)
?memory in use error
>[d, gr.page(2).mem]
[<3 bytes at 8300>,
  <8192 bytes at 16384>
]' 6

# os.write to a slot, through a card's own firmware: a Super Serial Card
# in slot 2 (its ROM from scripts/fetch-support-roms.sh), with a null
# modem whose other end is a file.  The card gets the characters with
# bit 7 set, as PR#2 sends them, and echoes them on the screen (in
# capitals, as its firmware does); the screen is the editor's again
# after.
if [ "${EDEN_MACHINE:-apple2ee}" != apple2ee ]; then
    echo "SKIP: os.write to a slot (only on the //e)"
elif [ -f roms/apple2ee/341-0065-a.bin ]; then
sscscreen() {
    cp "$DISK" build/test.po
    rm -f build/ssc.out
    EDEN_MAMEDIR=$ROMS EDEN_WAIT=$BOOT EDEN_AFTER=${2:-2} \
    EDEN_TYPE="$1" scripts/mame.sh -flop1 build/test.po -sl2 ssc \
        -sl2:ssc:rs232 null_modem -bitb build/ssc.out -video none \
        -sound none -nothrottle -autoboot_script scripts/screen.lua 2>/dev/null
}
SCREEN=sscscreen
check "os.write to a slot" 'os.write(2,"Hi, 2\{n}")
con.print("back")
' \
'>os.write(2,"Hi, 2\n")
HI, 2
true
>con.print("back")
back' 4
got=$(od -An -tx1 build/ssc.out | tr -s ' \n' ' ')
if [ "$got" = " c8 e9 ac a0 b2 8d " ]; then
    echo "PASS: what the slot got"
else
    echo "FAIL: what the slot got: $got"; fail=1
fi
else
    echo "SKIP: os.write to a slot (no Super Serial Card ROM: scripts/fetch-support-roms.sh)"
fi
SCREEN=screen
else
    echo "SKIP: os on a disk ($DISK not built: make disk)"
fi

# gr.dpage (the RAM build's): a double hi-res page, whose aux half the
# heap goes round.  k's objects, in the way of page 1, move past it, and
# lists made after step over both (VSFLR, 134, is $60, past page 2); a
# page in use can't be had again; and once both contexts are given up,
# page 1 can be had again, and page 2's memory is the heap's again
# (VSFLR $40).
if [ -n "$RAMB" ]; then
check "gr.dpage" 'let k = [for (let i in 0, 300) [i, "s" + to.str(i)]]
{WAIT9}let d = gr.dpage(1)
{WAIT9}{WAIT9}let e = gr.dpage(2)
{WAIT9}{WAIT9}[e.aux, gr.dpage(1, 0), gr.page(2, 1)]
{WAIT9}{WAIT9}let g = (m) => {LBRACE} for (m) {LBRACE} let j = [for (let i in 0, 99) i] {RBRACE} {RBRACE}
g(3)
{WAIT9}{WAIT9}[k[299], hw.peek(134)]
d = null; e = null
{WAIT9}[gr.dpage(1).aux, hw.peek(134), k[7]]
' \
'>let k = [for (let i in 0, 300) [i,
+    "s" + to.str(i)]]
>let d = gr.dpage(1)
>let e = gr.dpage(2)
>[e.aux, gr.dpage(1, 0), gr.page(2, 1)]
[<8192 aux bytes at 16384>, 0, 1]
>let g = (m) => { for (m) { let j = [
+      for (let i in 0, 99) i] } }
>g(3)
>[k[299], hw.peek(134)]
[
  [299, "s299"], 96
]
>d = null; e = null
>[gr.dpage(1).aux, hw.peek(134), k[7]]
[<8192 aux bytes at 8192>, 64,
  [7, "s7"]
]' 20
fi

# Double hi-res on a gr.dpage context (RAM build only): colour 3's
# pattern over a cleared page (dots 0, 1, 28 on, 2 and 559 off; main
# memory's bytes at $2000 and $2001, byte columns 1 and 3), a colour line
# and oval on 4-dot cells (orange 9 the cell's dots 0 and 3, green 12
# dots 2 and 3), xplot on single dots at the right edge, a shape (three
# dots turned on), and gr.show switching 80-column video on (and 80STORE
# kept off), con.text off.
if [ -n "$RAMB" ]; then
checktail "double hi-res" 'let d = gr.dpage(1)
{WAIT9}{WAIT9}gr.clear(d, 3); let s = (x, y) => gr.hscrn(d, x, y) ? 1 : 0
{WAIT6}let a = [s(0,9), s(1,9), s(2,9), s(28,9), s(559,9), hw.peek(8192), hw.peek(8193)]
{WAIT6}gr.clear(d); d.hcolor = 9; gr.hplot(d, 100, 20, 103, 60)
{WAIT6}d.hcolor = 12; gr.hoval(d, 280, 96, 100, 50); gr.xplot(d, 557, 3, 559, 3)
{WAIT9}let b = [s(100,40), s(101,40), s(103,40), s(104,40), s(181,96), s(182,96), s(383,96), s(384,96), s(282,46), s(556,3), s(557,3)]
{WAIT6}d.hcolor = 15; let u = "\x01\x00\x04\x00"
{WAIT6}u += "\x12\x3F\x07\x00"
{WAIT6}gr.show(d); let v = [hw.peek(49183) > 127, hw.peek(49176) > 127]; con.text()
{WAIT6}[a, b, gr.xdraw(d,u,1,9,50), s(8,52), s(7,52), v, hw.peek(49183) > 127]
' \
'[
  [1, 1, 0, 1, 0, 102, 25],
  [1, 0, 1, 0, 0, 1, 1, 0, 1, 0, 1], 3,
  1, 1,
  [true, false], false
]' 30
fi

# The RAM build's os.quit puts /RAM back (the language had its aux
# memory): ProDOS's launcher (Bitsy Bye) can read the RAM disk's name
# after Tab, and starts EDEN.SYSTEM again, which quits as well again.
if [ -n "$RAMB" ]; then
    got=$(diskscreen 'os.quit()\n{WAIT9}{RET}{WAIT9}{WAIT9}1 + 2\n{WAIT}os.quit()\n{WAIT9}{TAB}{WAIT9}' 3 |
          grep -c '^S3,D2:/RAM$' || true)
    if [ "$got" = 1 ]; then
        echo "PASS: os.quit puts /RAM back"
    else
        echo "FAIL: os.quit puts /RAM back"; fail=1
    fi
fi

if [ -n "$RAMB" ]; then
    echo "SKIP: checksums (the RAM build changes no ROM)"
elif python3 tools/romsum.py --check build/eden.rom; then
    echo "PASS: checksums"
else
    echo "FAIL: checksums"; fail=1
fi

exit $fail
