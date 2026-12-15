#!/bin/sh
# Headless tests of the new language's ROM ("make testlang") in MAME.
#
# Each test boots the ROM with no disk, types some lines at the prompt and
# compares the screen below the banner with what is expected.  Last, it
# runs the built-in self-test.  The prompt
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

# The built-in self-test checks the ROM checksums.
if ALTROM_MAMEDIR=build/lang/mame scripts/mame.sh -sl6 "" -video none \
    -sound none -nothrottle -autoboot_script scripts/selftest.lua 2>/dev/null |
    grep -q 'System OK'; then
    echo "PASS: self-test"
else
    echo "FAIL: self-test"; fail=1
fi

exit $fail
