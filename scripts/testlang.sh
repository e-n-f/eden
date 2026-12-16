#!/bin/sh
# Headless tests of the new language's ROM ("make testlang") in MAME.
#
# Each test boots the ROM with no disk, types some lines at the prompt and
# compares the screen below the banner with what is expected.  Last, it
# checks the ROM checksums.  The prompt
# lists each line back before printing its value (step 1).
#
# In the typed text, \n is Return; to type a backslash followed by n, use
# \{n}.
set -e
cd "$(dirname "$0")/.."

screen() {
    ALTROM_MAMEDIR=build/lang/mame ALTROM_WAIT=3 ALTROM_AFTER=${2:-2} \
    ALTROM_TYPE="$1" scripts/mame.sh -sl6 "" -video none -sound none \
        -nothrottle -autoboot_script scripts/screen.lua 2>/dev/null
}

fail=0

# check NAME TYPED EXPECTED [SECONDS]: EXPECTED is the screen between the
# banner and the final prompt, SECONDS (default 2) after the typing ends.
check() {
    out=$(screen "$2" "$4" | sed -n '/^----- screen/,/^-\{18\}$/p' | grep -v '^-----' |
          sed -e :a -e '/^\n*$/{$d;N;ba' -e '}')
    got=$(printf "%s\n" "$out" | sed '1,/^NEW LANGUAGE/d' | sed '$d')
    if [ "$got" = "$3" ]; then
        echo "PASS: $1"
    else
        echo "FAIL: $1"; fail=1
        echo "--- expected"; printf "%s\n" "$3"; echo "--- got"; printf "%s\n" "$out"
    fi
}

check "arithmetic" '7/2\n-5%3\n5.5%2\n-7.5%2\n100000\n2*-3\n1e3\n' \
'>7/2
7 / 2
3.5
>-5%3
-5 % 3
-2
>5.5%2
5.5 % 2
1.5
>-7.5%2
-7.5 % 2
-1.5
>100000
100000
100000
>2*-3
2 * -3
-6
>1e3
1000
1000'

check "integer range" '65535+1\n65535 + 1 - 1\n-65536\n-65536 - 1\n-(-65536)\n6/2\n1e38*10\n' \
'>65535+1
65535 + 1
65536
>65535 + 1 - 1
65535 + 1 - 1
65535
>-65536
-65536
-65536
>-65536 - 1
-65536 - 1
-65537
>-(-65536)
-(-65536)
65536
>6/2
6 / 2
3
>1e38*10
1E+38 * 10
?overflow error'

check "bitwise" '$C000\n$ff & 15\n~0\n1<<4\n$8000>>15\n-1 & 255\n1 << 16\n' \
'>$C000
$C000
49152
>$ff & 15
$FF & 15
15
>~0
~0
65535
>1<<4
1 << 4
16
>$8000>>15
$8000 >> 15
1
>-1 & 255
-1 & 255
255
>1 << 16
1 << 16
0'

check "comparison and logic" '1<2 && 2<3\n1==1.0\n"a"<"b"\n"ab"=="ab"\n1=="1"\n3>2 ? "yes" : "no"\n!(1>2)\n' \
'>1<2 && 2<3
1 < 2 && 2 < 3
true
>1==1.0
1 == 1
true
>"a"<"b"
"a" < "b"
true
>"ab"=="ab"
"ab" == "ab"
true
>1=="1"
1 == "1"
false
>3>2 ? "yes" : "no"
3 > 2 ? "yes" : "no"
"yes"
>!(1>2)
!(1 > 2)
true'

check "precedence" '10-4-3\n2+3*4-1\n(2+3)*4\n1|2^3&4\n1<2==true\nfalse ? 1 : true ? 2 : 3\nnull ?? null ?? 7\n' \
'>10-4-3
10 - 4 - 3
3
>2+3*4-1
2 + 3 * 4 - 1
13
>(2+3)*4
(2 + 3) * 4
20
>1|2^3&4
1 | 2 ^ 3 & 4
3
>1<2==true
1 < 2 == true
true
>false ? 1 : true ? 2 : 3
false ? 1 : true ? 2 : 3
2
>null ?? null ?? 7
null ?? null ?? 7
7'

check "strings" '"a\tb\{n}\"q\"\\"\n"\x41\x7f\e"\n"\{n}" == "\r"\n"x" < "xy"\n"abd" > "abc"\n"hello" + ", " + "world"\n"" + "x"\n' \
'>"a\tb\n\"q\"\\"
"a\tb\n\"q\"\\"
"a\tb\n\"q\"\\"
>"\x41\x7f\e"
"A\x7F\e"
"A\x7F\e"
>"\n" == "\r"
"\n" == "\n"
true
>"x" < "xy"
"x" < "xy"
true
>"abd" > "abc"
"abd" > "abc"
true
>"hello" + ", " + "world"
"hello" + ", " + "world"
"hello, world"
>"" + "x"
"" + "x"
"x"'

check "errors" '1 && 2\n"a" - 1\n1/0\n(1+2\n1 2\n"abc\n5 % 0\n' \
'>1 && 2
1 && 2
?type error
>"a" - 1
"a" - 1
?type error
>1/0
1 / 0
?division by zero error
>(1+2
     ^
?syntax error
>1 2
   ^
?syntax error
>"abc
 ^
?syntax error
>5 % 0
5 % 0
?division by zero error'

check "lists" '[1,2,3]\n[]\n[1,[2,"abc"],3.5,null]\n[1,2,]\n[1,2]==[1,2]\nfalse ? [1,[2,3]] : [4]\n' \
'>[1,2,3]
[1, 2, 3]
[1, 2, 3]
>[]
[]
[]
>[1,[2,"abc"],3.5,null]
[1, [2, "abc"], 3.5, null]
[1, [2, "abc"], 3.5, null]
>[1,2,]
[1, 2,]
[1, 2]
>[1,2]==[1,2]
[1, 2] == [1, 2]
false
>false ? [1,[2,3]] : [4]
false ? [1, [2, 3]] : [4]
[4]'

check "indexing" '[10,20,30][-1]\n[10,20,30][3]\n"hello"[1]\n"hello"[-1]\n[[1,2],[3,[4,5]]][1][1][0]\n-[5][0]\n[1]["a"]\n' \
'>[10,20,30][-1]
[10, 20, 30][-1]
30
>[10,20,30][3]
[10, 20, 30][3]
?bad index error
>"hello"[1]
"hello"[1]
"e"
>"hello"[-1]
"hello"[-1]
"o"
>[[1,2],[3,[4,5]]][1][1][0]
[[1, 2], [3, [4, 5]]][1][1][0]
4
>-[5][0]
-[5][0]
-5
>[1]["a"]
[1]["a"]
?type error'

check "list methods" '[1,2,3].length()\n[1,2].push(3)\n[].push(1)\n[1,2,3].pop()\n[[].pop()]\n[1,2,3,4,5].slice(1,-1)\n[1,"a",2.5].indexOf(2.5)\n' \
'>[1,2,3].length()
[1, 2, 3].length()
3
>[1,2].push(3)
[1, 2].push(3)
3
>[].push(1)
[].push(1)
1
>[1,2,3].pop()
[1, 2, 3].pop()
3
>[[].pop()]
[[].pop()]
[null]
>[1,2,3,4,5].slice(1,-1)
[1, 2, 3, 4, 5].slice(1, -1)
[2, 3, 4]
>[1,"a",2.5].indexOf(2.5)
[1, "a", 2.5].indexOf(2.5)
2'

check "string methods" '"hello".length()\n"hello".slice(1,3)\n"hello".slice(-3)\n"hi".slice(5)\n"banana".indexOf("nan")\n"ab".indexOf("x")\n[1,2,3].slice(1).indexOf(3)\n' \
'>"hello".length()
"hello".length()
5
>"hello".slice(1,3)
"hello".slice(1, 3)
"el"
>"hello".slice(-3)
"hello".slice(-3)
"llo"
>"hi".slice(5)
"hi".slice(5)
""
>"banana".indexOf("nan")
"banana".indexOf("nan")
2
>"ab".indexOf("x")
"ab".indexOf("x")
-1
>[1,2,3].slice(1).indexOf(3)
[1, 2, 3].slice(1).indexOf(3)
1'

check "method errors" '[1,2].foo()\n[1].push()\n(5).length()\n"ab".push(1)\n"x".y\n[,]\n' \
'>[1,2].foo()
[1, 2].foo()
?unknown method error
>[1].push()
[1].push()
?argument count error
>(5).length()
(5).length()
?unknown method error
>"ab".push(1)
"ab".push(1)
?unknown method error
>"x".y
"x".y
?type error
>[,]
  ^
?syntax error'

check "variables" 'let x = 5\nx = x + 1; x\nx += 10\nlet x = 1\nx\ny\nlet s = "ab"; s += "cd"; s // ok\n' \
'>let x = 5
let x = 5
>x = x + 1; x
x = x + 1; x
6
>x += 10
x += 10
>let x = 1
let x = 1
?duplicate name error
>x
x
16
>y
y
?undefined name error
>let s = "ab"; s += "cd"; s // ok
let s = "ab"; s += "cd"; s // ok
"abcd"'

check "assignment errors" 'y = 2\n-x = 1\nx = y = 1\nlet true = 1\n(x) = 1\n"ab"[0] = "c"\n' \
'>y = 2
y = 2
?undefined name error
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
"ab"[0] = "c"
?type error'

check "dicts" 'let d = {LBRACE}a: 1, "b c": [2], 7: true,{RBRACE}\nd\n(d.z ?? 10) + d.a + d["a"]\nd.n = 1; d.n <<= 2; d[7] = false; d\nlet e = {LBRACE}x: d, y: true ? 2 : 3{RBRACE}; e.x.n += e.y; d.n\n' \
'>let d = {a: 1, "b c": [2], 7: true,}
let d = {a: 1, "b c": [2], 7: true,}
>d
d
{"a": 1, "b c": [2], 7: true}
>(d.z ?? 10) + d.a + d["a"]
(d.z ?? 10) + d.a + d["a"]
12
>d.n = 1; d.n <<= 2; d[7] = false; d
d.n = 1; d.n <<= 2; d[7] = false; d
{"a": 1, "b c": [2], 7: false, "n": 4}
>let e = {x: d, y: true ? 2 : 3}; e.x.n
+= e.y; d.n
let e = {x: d, y: true ? 2 : 3}; e.x.n +
= e.y; d.n
6'

check "dict errors" '{LBRACE}a: 1{RBRACE}\n[1].x\n{LBRACE}{RBRACE}.f()\n({LBRACE}{RBRACE}).f()\n' \
'>{a: 1}
   ^
?syntax error
>[1].x
[1].x
?type error
>{}.f()
   ^
?syntax error
>({}).f()
({}).f()
?type error'

P='((((((((((((((((((((((((((((((((((((((((('
Q=')))))))))))))))))))))))))))))))))))))))))'
check "if and blocks" 'let a = 0; if (true) {LBRACE} a = 1 {RBRACE} a
if (a == 2) {LBRACE} a = 3 {RBRACE} else {LBRACE} a = 4 {RBRACE} a
if (a<0) {LBRACE}{RBRACE} else if (a>3) {LBRACE}a=5{RBRACE}; a
{LBRACE} a += 1; a *= 2 {RBRACE} a
if (a > 1) {LBRACE} if (a > 20) {LBRACE} a = 0 {RBRACE} else {LBRACE} a = 1 {RBRACE} {RBRACE} a
' \
'>let a = 0; if (true) { a = 1 } a
let a = 0; if (true) { a = 1 } a
1
>if (a == 2) { a = 3 } else { a = 4 } a
if (a == 2) { a = 3 } else { a = 4 } a
4
>if (a<0) {} else if (a>3) {a=5}; a
if (a < 0) { } else if (a > 3) { a = 5 }
; a
5
>{ a += 1; a *= 2 } a
{ a += 1; a *= 2 } a
12
>if (a > 1) { if (a > 20) { a = 0 } else
 { a = 1 } } a
if (a > 1) { if (a > 20) { a = 0 } else
{ a = 1 } } a
1'

check "for loops" 'let s = 0; for (let i = 0; i < 5; i += 1) {LBRACE} s += i {RBRACE} s
{WAIT}for (;s > 3;) {LBRACE} s -= 4 {RBRACE} s
{WAIT}for (s = 0; ; s += 1) {LBRACE} if (s == 7) {LBRACE} break {RBRACE} {RBRACE} s
{WAIT}let n = 0; for (let k = 0; k < 9; k += 1) {LBRACE} if (k % 3 == 0) {LBRACE} continue {RBRACE} n += k {RBRACE} n
' \
'>let s = 0; for (let i = 0; i < 5; i +=
1) { s += i } s
let s = 0; for (let i = 0; i < 5; i += 1
) { s += i } s
10
>for (;s > 3;) { s -= 4 } s
for (; s > 3;) { s -= 4 } s
2
>for (s = 0; ; s += 1) { if (s == 7) { b
reak } } s
for (s = 0;; s += 1) { if (s == 7) { bre
ak } } s
7
>let n = 0; for (let k = 0; k < 9; k +=
1) { if (k % 3 == 0) { continue } n += k
 } n
let n = 0; for (let k = 0; k < 9; k += 1
) { if (k % 3 == 0) { continue } n += k
} n
27'

check "for in" 'let l = []; for (let x in [1, 2, 3]) {LBRACE} l.push(x * x) {RBRACE} l
{WAIT}let d = {LBRACE}a: 1, b: 2{RBRACE}; for (let k in d) {LBRACE} l.push(k) {RBRACE} l
{WAIT}for (x in "hi") {LBRACE} l.push(x) {RBRACE}; l.length()
{WAIT}for (x in []) {LBRACE} l = 0 {RBRACE} x
' \
'>let l = []; for (let x in [1, 2, 3]) {
l.push(x * x) } l
let l = []; for (let x in [1, 2, 3]) { l
.push(x * x) } l
[1, 4, 9]
>let d = {a: 1, b: 2}; for (let k in d)
{ l.push(k) } l
let d = {a: 1, b: 2}; for (let k in d) {
 l.push(k) } l
[1, 4, 9, "a", "b"]
>for (x in "hi") { l.push(x) }; l.length
()
for (x in "hi") { l.push(x) }; l.length(
)
7
>for (x in []) { l = 0 } x
for (x in []) { l = 0 } x
"i"'

check "nested loops" 'let l = []; for (let i = 0; i < 3; i += 1) {LBRACE} let t = i * 2; for (let j in [1, 2, 3]) {LBRACE} if (j == 2) {LBRACE} continue {RBRACE} if (j > i) {LBRACE} break {RBRACE} l.push(t + j) {RBRACE} {RBRACE}; l
{WAIT}t
for (let i = 0; i < 1; i += 1) {LBRACE}{RBRACE}
' \
'>let l = []; for (let i = 0; i < 3; i +=
 1) { let t = i * 2; for (let j in [1, 2
, 3]) { if (j == 2) { continue } if (j >
 i) { break } l.push(t + j) } }; l
let l = []; for (let i = 0; i < 3; i +=
1) { let t = i * 2; for (let j in [1, 2,
 3]) { if (j == 2) { continue } if (j >
i) { break } l.push(t + j) } }; l
[3, 5]
>t
t
4
>for (let i = 0; i < 1; i += 1) {}
for (let i = 0; i < 1; i += 1) { }
?duplicate name error'

check "statement errors" 'break
for (1 in [1]) {LBRACE}{RBRACE}
for (let z = 1 in [1]) {LBRACE}{RBRACE}
for (x in 5) {LBRACE}{RBRACE}
if (1) {LBRACE}{RBRACE}
else {LBRACE}{RBRACE}
' \
'>break
 ^
?syntax error
>for (1 in [1]) {}
        ^
?syntax error
>for (let z = 1 in [1]) {}
                ^
?syntax error
>for (x in 5) {}
for (x in 5) { }
?type error
>if (1) {}
if (1) { }
?type error
>else {}
 ^
?syntax error'

check "functions" 'let sq = (x) => x * x; sq(7)
sq
let sum = (l) => {LBRACE} let s = 0; for (let x in l) {LBRACE} s += x {RBRACE} return s {RBRACE}
{WAIT}sum([1, 2, 3]); [sq, sum([])]
let o = {LBRACE}inc: (k) => k + 1{RBRACE}; o.inc(4)
let nb = () => {LBRACE} 1 {RBRACE}; [nb()]
' \
'>let sq = (x) => x * x; sq(7)
let sq = (x) => x * x; sq(7)
49
>sq
sq
(x) => x * x
>let sum = (l) => { let s = 0; for (let
x in l) { s += x } return s }
let sum = (l) => { let s = 0; for (let x
 in l) { s += x } return s }
>sum([1, 2, 3]); [sq, sum([])]
sum([1, 2, 3]); [sq, sum([])]
[(x) => x * x, 0]
>let o = {inc: (k) => k + 1}; o.inc(4)
let o = {inc: (k) => k + 1}; o.inc(4)
5
>let nb = () => { 1 }; [nb()]
let nb = () => { 1 }; [nb()]
[null]'

check "closures and recursion" 'let mk = () => {LBRACE} let n = 0; return () => {LBRACE} n += 1; return n {RBRACE} {RBRACE}
let c = mk(); c(); c(); c()
let add = (a) => (b) => a + b; add(1)
add(2)(3)
let f = (n) => n < 2 ? 1 : n * f(n-1)
f(10)
' \
'>let mk = () => { let n = 0; return () =
> { n += 1; return n } }
let mk = () => { let n = 0; return () =>
 { n += 1; return n } }
>let c = mk(); c(); c(); c()
let c = mk(); c(); c(); c()
3
>let add = (a) => (b) => a + b; add(1)
let add = (a) => (b) => a + b; add(1)
(b) => a + b
>add(2)(3)
add(2)(3)
5
>let f = (n) => n < 2 ? 1 : n * f(n-1)
let f = (n) => n < 2 ? 1 : n * f(n - 1)
>f(10)
f(10)
3628800'

check "scope" 'let z = 1; let g = () => {LBRACE} let z = 2; return z {RBRACE}; g() + z
let w = () => later; let later = 9; w()
let fs = []; for (let i = 0; i < 3; i += 1) {LBRACE} fs.push(() => i) {RBRACE} fs[0]()
' \
'>let z = 1; let g = () => { let z = 2; r
eturn z }; g() + z
let z = 1; let g = () => { let z = 2; re
turn z }; g() + z
3
>let w = () => later; let later = 9; w()

let w = () => later; let later = 9; w()
9
>let fs = []; for (let i = 0; i < 3; i +
= 1) { fs.push(() => i) } fs[0]()
let fs = []; for (let i = 0; i < 3; i +=
 1) { fs.push(() => i) } fs[0]()
3'

check "globals" 'let g = 1; let f = () => g; f()
let h = () => k; let k = 5; h()
k = 6; h()
g = [g]; f()
let c = 0; let inc = () => {LBRACE} c += 1 {RBRACE}; inc(); inc(); c
' \
'>let g = 1; let f = () => g; f()
let g = 1; let f = () => g; f()
1
>let h = () => k; let k = 5; h()
let h = () => k; let k = 5; h()
5
>k = 6; h()
k = 6; h()
6
>g = [g]; f()
g = [g]; f()
[1]
>let c = 0; let inc = () => { c += 1 };
inc(); inc(); c
let c = 0; let inc = () => { c += 1 }; i
nc(); inc(); c
2'

check "recursive globals" 'let m = (n) => n > 0 ? n + m(n - 1) : 0; m(4)
m(5)
' \
'>let m = (n) => n > 0 ? n + m(n - 1) : 0
; m(4)
let m = (n) => n > 0 ? n + m(n - 1) : 0;
 m(4)
10
>m(5)
m(5)
15'

check "collector" 'let keep = []; for (let i = 0; i < 300; i += 1) {LBRACE} keep.push([i]) {RBRACE} keep.length()
{WAIT}{WAIT}{WAIT}{WAIT}{WAIT}{WAIT}{WAIT}{WAIT}{WAIT}{WAIT}let g = 0; for (let j = 0; j < 1600; j += 1) {LBRACE} g = [j, j] {RBRACE} [g, keep[0], keep[299], keep.length()]
' \
'>let keep = []; for (let i = 0; i < 300;
 i += 1) { keep.push([i]) } keep.length(
)
let keep = []; for (let i = 0; i < 300;
i += 1) { keep.push([i]) } keep.length()

300
>let g = 0; for (let j = 0; j < 1600; j
+= 1) { g = [j, j] } [g, keep[0], keep[2
99], keep.length()]
let g = 0; for (let j = 0; j < 1600; j +
= 1) { g = [j, j] } [g, keep[0], keep[29
9], keep.length()]
[[1599, 1599], [0], [299], 300]' 60

check "collector and functions" 'let mk = () => {LBRACE} let n = 0; return () => {LBRACE} n += 1; return n {RBRACE} {RBRACE}; let c = mk(); c()
let junk = (k) => {LBRACE} let t = 0; for (let q = 0; q < k; q += 1) {LBRACE} t = [q, q] {RBRACE} return t {RBRACE}; let deep = (n) => n == 0 ? junk(1600)[0] : 1 + deep(n - 1); deep(20)
{WAIT}{WAIT}{WAIT}{WAIT}{WAIT}{WAIT}{WAIT}{WAIT}{WAIT}{WAIT}{WAIT}{WAIT}{WAIT}{WAIT}{WAIT}{WAIT}{WAIT}{WAIT}{WAIT}{WAIT}{WAIT}{WAIT}{WAIT}{WAIT}{WAIT}{WAIT}{WAIT}{WAIT}{WAIT}{WAIT}{WAIT}{WAIT}{WAIT}{WAIT}{WAIT}{WAIT}{WAIT}{WAIT}{WAIT}{WAIT}{WAIT}{WAIT}{WAIT}{WAIT}{WAIT}{WAIT}{WAIT}{WAIT}{WAIT}{WAIT}{WAIT}{WAIT}{WAIT}{WAIT}{WAIT}{WAIT}{WAIT}{WAIT}{WAIT}{WAIT}{WAIT}{WAIT}{WAIT}{WAIT}{WAIT}{WAIT}{WAIT}{WAIT}{WAIT}{WAIT}[c(), mk()(), c()]
' \
'>let mk = () => { let n = 0; return () =
> { n += 1; return n } }; let c = mk();
c()
let mk = () => { let n = 0; return () =>
 { n += 1; return n } }; let c = mk(); c
()
1
>let junk = (k) => { let t = 0; for (let
 q = 0; q < k; q += 1) { t = [q, q] } re
turn t }; let deep = (n) => n == 0 ? jun
k(1600)[0] : 1 + deep(n - 1); deep(20)
let junk = (k) => { let t = 0; for (let
q = 0; q < k; q += 1) { t = [q, q] } ret
urn t }; let deep = (n) => n == 0 ? junk
(1600)[0] : 1 + deep(n - 1); deep(20)
1619
>[c(), mk()(), c()]
[c(), mk()(), c()]
[2, 1, 3]'

check "collector and strings" 'let s = ""; for (let k = 0; k < 1500; k += 1) {LBRACE} s = s + "abc"; if (s.length() > 60) {LBRACE} s = "xy" {RBRACE} {RBRACE} s
' \
'>let s = ""; for (let k = 0; k < 1500; k
 += 1) { s = s + "abc"; if (s.length() >
 60) { s = "xy" } } s
let s = ""; for (let k = 0; k < 1500; k
+= 1) { s = s + "abc"; if (s.length() >
60) { s = "xy" } } s
"xyabcabcabcabcabcabcabcabcabcabcabcabca
bcabcabcabcabcabcabc"' 60

check "collector, more than 24K" 'let b2 = []; for (let j = 0; j < 1000; j += 1) {LBRACE} b2.push([j, "str" + "ing"]) {RBRACE} [b2.length(), b2[999], b2[0]]
' \
'>let b2 = []; for (let j = 0; j < 1000;
j += 1) { b2.push([j, "str" + "ing"]) }
[b2.length(), b2[999], b2[0]]
let b2 = []; for (let j = 0; j < 1000; j
 += 1) { b2.push([j, "str" + "ing"]) } [
b2.length(), b2[999], b2[0]]
[1000, [999, "string"], [0, "string"]]' 60

check "function errors" 'return 5
let h = (a) => a; h(1, 2)
5(1)
let d = (a, a) => a
for (;;) {LBRACE} let q = () => {LBRACE} break {RBRACE} {RBRACE}
let x = 5; true ? 1 : x
' \
'>return 5
 ^
?syntax error
>let h = (a) => a; h(1, 2)
let h = (a) => a; h(1, 2)
?argument count error
>5(1)
5(1)
?type error
>let d = (a, a) => a
             ^
?duplicate name error
>for (;;) { let q = () => { break } }
                            ^
?syntax error
>let x = 5; true ? 1 : x
let x = 5; true ? 1 : x
1'

check "too complex" "${P}1${Q}\n2+2\n" \
'>(((((((((((((((((((((((((((((((((((((((
((1)))))))))))))))))))))))))))))))))))))
))))
                        ^
?too complex error
>2+2
2 + 2
4'

check "con" 'con.print("a", 1, [2, "b"]); con.write("x="); con.print(5)
let n = con.input("name? "); con.print("hi ", n)
bob
' \
'>con.print("a", 1, [2, "b"]); con.write(
"x="); con.print(5)
con.print("a", 1, [2, "b"]); con.write("
x="); con.print(5)
a1[2, "b"]
x=5
>let n = con.input("name? "); con.print(
"hi ", n)
let n = con.input("name? "); con.print("
hi ", n)
name? bob
hi bob'

check "to and hw" 'to.str([1, "a"]) + "!"
[to.num("12"), to.num("-1.5e2"), to.num("x"), to.num("")]
[to.int(3.7), to.int(-3.7), to.chr(65), to.code("A")]
hw.poke(768, 42); hw.peek(768)
con
' \
'>to.str([1, "a"]) + "!"
to.str([1, "a"]) + "!"
"[1, \"a\"]!"
>[to.num("12"), to.num("-1.5e2"), to.num
("x"), to.num("")]
[to.num("12"), to.num("-1.5e2"), to.num(
"x"), to.num("")]
[12, -150, null, null]
>[to.int(3.7), to.int(-3.7), to.chr(65),
 to.code("A")]
[to.int(3.7), to.int(-3.7), to.chr(65),
to.code("A")]
[3, -3, "A", 65]
>hw.poke(768, 42); hw.peek(768)
hw.poke(768, 42); hw.peek(768)
42
>con
con
con'

check "floats" '[1/3, 2/3, 1/7, 0.1+0.2]
[1e10, 1e-5, 0.001, 1e38, 1e-38, 1e-40]
[123456.7, 3.14159265, 1.1*1.1, 8388607]
[1000000*10, 2.5e-3, -1.5*4, 1e6/1e3]
1e39
' \
'>[1/3, 2/3, 1/7, 0.1+0.2]
[1 / 3, 2 / 3, 1 / 7, 0.1 + 0.2]
[0.333333, 0.666667, 0.142857, 0.3]
>[1e10, 1e-5, 0.001, 1e38, 1e-38, 1e-40]

[1E+10, 1E-05, 0.001, 1E+38, 1E-38, 0]
[1E+10, 1E-05, 0.001, 1E+38, 1E-38, 0]
>[123456.7, 3.14159265, 1.1*1.1, 8388607
]
[123457, 3.14159, 1.1 * 1.1, 8388600]
[123457, 3.14159, 1.21, 8388600]
>[1000000*10, 2.5e-3, -1.5*4, 1e6/1e3]
[1000000 * 10, 0.0025, -1.5 * 4, 1000000
 / 1000]
[1E+07, 0.0025, -6, 1000]
>1e39
 ^
?overflow error' 6

check "dict" 'let d = {LBRACE}a: 1, "b c": [2], 7: true{RBRACE}
[dict.keys(d), dict.count(d), dict.has(d, "a"), dict.has(d, 8)]
[dict.remove(d, "b c"), dict.remove(d, "z"), d, dict.count(d)]
[dict.keys({LBRACE}{RBRACE}), dict, dict.remove(d, 7), dict.remove(d, "a"), d]
dict.keys([1])
' \
'>let d = {a: 1, "b c": [2], 7: true}
let d = {a: 1, "b c": [2], 7: true}
>[dict.keys(d), dict.count(d), dict.has(
d, "a"), dict.has(d, 8)]
[dict.keys(d), dict.count(d), dict.has(d
, "a"), dict.has(d, 8)]
[["a", "b c", 7], 3, true, false]
>[dict.remove(d, "b c"), dict.remove(d,
"z"), d, dict.count(d)]
[dict.remove(d, "b c"), dict.remove(d, "
z"), d, dict.count(d)]
[[2], null, {"a": 1, 7: true}, 2]
>[dict.keys({}), dict, dict.remove(d, 7)
, dict.remove(d, "a"), d]
[dict.keys({}), dict, dict.remove(d, 7),
 dict.remove(d, "a"), d]
[[], dict, true, 1, {}]
>dict.keys([1])
dict.keys([1])
?type error'

check "math" '[math.abs(-5), math.abs(-2.5), math.floor(-2.5), math.ceil(-2.5)]
[math.floor(-70000.5), math.floor(-1e10), math.sqrt(16), math.sqrt(2)]
let r = math.rnd(); [r >= 0 && r < 1, math.rnd(1), math.rnd(6) < 6]
math.sqrt(-1)
' \
'>[math.abs(-5), math.abs(-2.5), math.flo
or(-2.5), math.ceil(-2.5)]
[math.abs(-5), math.abs(-2.5), math.floo
r(-2.5), math.ceil(-2.5)]
[5, 2.5, -3, -2]
>[math.floor(-70000.5), math.floor(-1e10
), math.sqrt(16), math.sqrt(2)]
[math.floor(-70000.5), math.floor(-1E+10
), math.sqrt(16), math.sqrt(2)]
[-70001, -1E+10, 4, 1.41421]
>let r = math.rnd(); [r >= 0 && r < 1, m
ath.rnd(1), math.rnd(6) < 6]
let r = math.rnd(); [r >= 0 && r < 1, ma
th.rnd(1), math.rnd(6) < 6]
[true, 0, true]
>math.sqrt(-1)
math.sqrt(-1)
?illegal quantity error'

check "package errors" 'let con = 1
to.foo(1)
to.int("a")
to.chr(256)
to.code("")
con.input(1, 2)
' \
'>let con = 1
     ^
?syntax error
>to.foo(1)
to.foo(1)
?unknown method error
>to.int("a")
to.int("a")
?type error
>to.chr(256)
to.chr(256)
?illegal quantity error
>to.code("")
to.code("")
?illegal quantity error
>con.input(1, 2)
con.input(1, 2)
?argument count error'

if python3 tools/romsum.py --check build/lang/lang.rom; then
    echo "PASS: checksums"
else
    echo "FAIL: checksums"; fail=1
fi

exit $fail
