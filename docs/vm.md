# The VM

A compact 16-bit virtual machine, in the spirit of Woz's Sweet 16, for the
parts of the interpreter where code size matters more than speed.

**Status: tried and taken out.** It worked, and the lister and some of
the list code used it, but it cost more ROM than it saved (see
"Measurements" below). Storing code as tokens instead of a parse tree
(`docs/programs.md`) then made the lister much smaller, which left even
less for the VM to save. The code is in commit 1345370 (`src/lang/vm.s`,
with assembler macros for writing VM code in `src/lang/vmmac.s`). This
note describes it as it was.

## Registers

Sweet 16 kept its 16 registers at $00–$1F, where they collided with
Applesoft, DOS and other programs, and the registers were separate from
the program's own variables, so values had to be copied in and out. It
also spent three registers on the VM itself (program counter, status and
stack pointer) and saved and restored the 6502 registers on every entry.

Here instead:

* **The registers are the interpreter's own variables.** 16 words at
  `REGS` ($D0–$EF), which the 6502 code uses by name and VM code by
  number:

  | # | Name | Use |
  |---|------|-----|
  | 0 | `ACC` | the VM's accumulator |
  | 1 | `CODEP` | reading code |
  | 2 | `CODEW` | writing code (the parser) |
  | 3, 4 | `PTR1`, `PTR2` | scratch pointers |
  | 5–8 | `SA`, `SAL`, `SB`, `SBL` | string views |
  | 9 | `LEN` | length of a list or string |
  | 10 | `IDX` | an index |
  | 11 | `OBJ` | the list being worked on |
  | 12 | `CNT` | a count |
  | 13 | `START` | start of a slice |
  | 14 | `DST` | a new list's block |
  | 15 | — | free ($EC, which was `TOKV`) |

  VM code and 6502 code share all of them, so nothing is copied when
  control passes from one to the other.
* **The VM's own state is outside the registers**, in the part of zero
  page that the floating-point code and the Monitor don't use: the
  program counter `VPC` ($0E), a scratch pointer `VP` ($10), and two
  flag bytes, `VZ` and `VC` ($0B, $0C).
* **VM subroutine return addresses go on the 6502 stack**, which is
  already checked for depth.
* **Nothing is saved or restored.** 6502 code runs VM code with
  `JSR VM` followed by the VM code, which ends with `RTN`; the 6502 code
  goes on after that, with A, X, Y and the flags undefined. `VM` keeps
  the outer program counter on the 6502 stack, so 6502 code called from
  VM code can run VM code itself. The interpreter doesn't use
  interrupts.

## Operations

`Rn` is register `n`. Ops marked Z set the zero flag (from the result,
or "equal" for a comparison); ops marked C also set the carry.

| Code | Operation | | Bytes |
|------|-----------|---|-------|
| `1n` | `SET Rn, word`: Rn = word | | 3 |
| `2n` | `LD Rn`: ACC = Rn | Z | 1 |
| `3n` | `ST Rn`: Rn = ACC | | 1 |
| `4n` | `LDB @Rn`: ACC = byte at Rn; Rn += 1 | Z | 1 |
| `5n` | `STB @Rn`: byte at Rn = ACC; Rn += 1 | | 1 |
| `6n` | `LDW @Rn`: ACC = word at Rn; Rn += 2 | Z | 1 |
| `7n` | `STW @Rn`: word at Rn = ACC; Rn += 2 | | 1 |
| `8n` | `LDO Rn, off`: ACC = word at Rn + off | Z | 2 |
| `9n` | `STO Rn, off`: word at Rn + off = ACC | | 2 |
| `An` | `ADD Rn`: ACC += Rn | ZC | 1 |
| `Bn` | `SUB Rn`: ACC -= Rn (C set if no borrow) | ZC | 1 |
| `Cn` | `CPR Rn`: compare ACC with Rn, as `SUB` | ZC | 1 |
| `Dn` | `INR Rn`: Rn += 1 | Z | 1 |
| `En` | `DCR Rn`: Rn -= 1 | Z | 1 |
| `Fn` | `CALL n`: call 6502 routine n of `VCALLS` | ZC | 1 |
| `00` | `RTN`: go on in 6502 code after this byte | | 1 |
| `01`–`05` | `BR`, `BNC`, `BC`, `BZ`, `BNZ` offset | | 2 |
| `06` | `BS addr`: call VM subroutine | | 3 |
| `07` | `RS`: return from it | | 1 |
| `08` | `NAT addr`: call a 6502 routine | ZC | 3 |
| `09` | `LDI byte`: ACC = byte | Z | 2 |
| `0A` | `CPI byte`: compare ACC's low byte with byte | ZC | 2 |
| `0B`, `0C` | `PHA`, `PLA`: ACC to and from the 6502 stack | Z | 1 |
| `0D`, `0E` | `LDZ zp`, `STZ zp`: a zero-page byte | Z | 2 |
| `0F` | `PRC char`: print a character | | 2 |

A called 6502 routine gets ACC in A (low) and X (high), and returns ACC's
new low byte in A (the high byte becomes 0) and the carry in C. It can
read and change any register directly.

A jump through a table is `LDW` of the entry (holding the address minus
1), `PHA`, `RS`.

## Measurements

| | 6502 | VM | Saved |
|---|---|---|---|
| The lister: mostly calls and printing characters | about 277 | about 220 | about 20% |
| Making, growing and slicing lists: 16-bit pointer arithmetic | about 426 | about 256 | about 40% |
| The VM itself (interpreter, call table) | | 534 | |

So far the VM costs about 360 bytes more than it saves. To break even
it would need about 1.3–2.5K more converted code, and the remaining
candidates in step 1 and 2 code (the parser, the lexer, method
dispatch, startup and errors) are mostly calls and byte comparisons,
where the VM saves least.

Speed: fetching and dispatching an operation takes about 70 cycles, and
a typical operation about 100 in all (`LD` is 103), against 6–20 for the
6502 instructions it replaces, so VM code runs about 5–10 times slower.
The dispatch could be made faster at some cost in size.
