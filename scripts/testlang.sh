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
    ALTROM_MAMEDIR=build/lang/mame ALTROM_WAIT=3 ALTROM_AFTER=2 \
    ALTROM_TYPE="$1" scripts/mame.sh -sl6 "" -video none -sound none \
        -nothrottle -autoboot_script scripts/screen.lua 2>/dev/null
}

fail=0

# check NAME TYPED EXPECTED: EXPECTED is the screen between the banner and
# the final prompt.
check() {
    out=$(screen "$2" | sed -n '/^----- screen/,/^-\{18\}$/p' | grep -v '^-----' |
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

check "list methods" '[1,2,3].length()\n[1,2].push(3)\n[].push(1)\n[1,2,3].pop()\n[].pop()\n[1,2,3,4,5].slice(1,-1)\n[1,"a",2.5].indexOf(2.5)\n' \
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
>[].pop()
[].pop()
null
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

check "method errors" '[1,2].foo()\n[1].push()\n5.length()\n"ab".push(1)\n"x".y\n[,]\n' \
'>[1,2].foo()
[1, 2].foo()
?unknown method error
>[1].push()
[1].push()
?argument count error
>5.length()
5.length()
?unknown method error
>"ab".push(1)
"ab".push(1)
?unknown method error
>"x".y
      ^
?syntax error
>[,]
  ^
?syntax error'

P='((((((((((((((((((((((((((((((((((((((((('
Q=')))))))))))))))))))))))))))))))))))))))))'
check "too complex" "${P}1${Q}\n2+2\n" \
'>(((((((((((((((((((((((((((((((((((((((
((1)))))))))))))))))))))))))))))))))))))
))))
                            ^
?too complex error
>2+2
2 + 2
4'

if python3 tools/romsum.py --check build/lang/lang.rom; then
    echo "PASS: checksums"
else
    echo "FAIL: checksums"; fail=1
fi

exit $fail
