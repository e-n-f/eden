; Floating point: Steve Wozniak's routines from "Floating Point Routines
; for the 6502" by Roy Rankin and Steve Wozniak (Dr. Dobb's Journal,
; August 1976), which were also listed in the 1978 Apple II Reference
; Manual (the "Red Book", not the later typeset manual).  Around them are
; the decimal input and output and the conversions the language needs,
; which are new.
;
; A number is 4 bytes: an exponent (2^(X - $80)) and a 24-bit two's
; complement mantissa, high byte first, from 1.0 to 2.0 (or -1.0 to -2.0)
; with the point after bit 6 of the high byte.  Zero has a zero exponent
; and mantissa.  That is 6 to 7 significant digits, from about 1E-38 to
; 1E+38; FOUT prints 6.  Changes from Woz's code:
;
; * The 6-byte right shift (RTLOG1) uses the 65C02's ROR on memory.
; * Products are normalized with their low half and rounded (MNORM),
;   and quotients are rounded too, instead of being truncated.  So are
;   sums, with the bits lined up out of the smaller number (WFADD).
;   Each is the exact result rounded (RNDE): sums and products half to
;   even, quotients half up.
; * A quotient under 1 gets one more bit (WFDIV), and WFSUB doesn't
;   shift the FAC before lining the two up (Woz's SWPALG), which lost a
;   bit: x - x was not always 0.
; * Overflow is the language's ?overflow error, and a result too small to
;   represent is zero.
;
; The routines work on two numbers in zero page: X1/M1, called the FAC
; here, and X2/M2, the ARG.  (Woz's code kept them, E and the sign in
; this order because its right shift indexed from M1 across E; RTLOG1
; now names its six bytes, so what matters is that each number is its
; exponent and then its mantissa, 4 bytes, as WSWAP, FCOMPL, LOADF and
; MOVMF index them, and that E has 4 bytes.)
;
; ---------------------------------------------------------------------------
; The format in detail.
;
;       +0  X   the exponent, biased by $80: the number is the mantissa
;               times 2^(X - $80).  0 means the number is 0.
;       +1  M   the mantissa, 3 bytes, high first: a 24-bit two's
;               complement number m, taken as m / 2^22, so bit 7 of the
;               high byte is the sign and the point is after bit 6.
;
; A number is normalized when bits 7 and 6 of M differ: the mantissa is
; then 1.0 up to 2.0, or -2.0 up to -1.0 (not including -1.0, which is
; -2.0 with the exponent one less).  For example:
;
;       1.0     $80 $40 $00 $00         10      $83 $50 $00 $00
;       -1.0    $7F $80 $00 $00         0.1     $7C $66 $66 $66
;
; A 24-bit integer in M with X = $96 ($80 + 22) is that integer, which is
; how integers go in and out (INT2FAC, TOINT).
;
; The arithmetic is Woz's: FAC = ARG op FAC, so the left operand goes in
; the ARG and the right in the FAC (FLOATOP, value.s).  Floats are kept
; in this 4-byte form in heap objects (TG_FLOAT: the header and the 4
; bytes), in the code after N_FLOAT, and in TOKF, TMPF and TMPF2.
;
; The decimal side: FIN reads a number from IN (for the lexer), and FOUT
; writes the FAC as text; both work through SCALE, which multiplies by
; powers of ten from a table.  Errors go to ERROR (main.s): ERROV and
; ERRDV0.

WSIGN   = $90                           ; sign of a product or quotient
X2      = $91                           ; the ARG: exponent,
M2      = $92                           ; mantissa (3 bytes)
X1      = $95                           ; the FAC: exponent,
M1      = $96                           ; mantissa (3 bytes)
E       = $99                           ; scratch (4 bytes)
                                        ; (a multiplier or divisor, the
                                        ; low half of a product, the bits
                                        ; shifted out of M1)

; The decimal conversions' own.
FD      = $9D                           ; a power of ten
DPF     = $9E                           ; FIN: after the point
FBI     = $9F                           ; FOUT: where the next character goes
EXN     = $9F                           ; FIN: a digit was dropped; the
                                        ; exponent's size (FBI's byte, as
                                        ; FIN and FOUT never overlap)
SN2     = $A1                           ; SCALE: what is left of the power
NK      = $A3                           ; FOUT: the significant digits
ESG     = $A4                           ; FIN: the exponent's sign
FSAVE   = $A6                           ; a saved FAC (4 bytes)
RL      = $AC                           ; FOUT: X1 times 77, its low byte
SDV     = $AD                           ; SCALE: 4 to multiply, 6 to divide
FBUFFR  = $0100                         ; FOUT builds its text here,
DIGBUF  = $0119                         ; and the digits here (7, and
                                        ; one more before them)
                                        ; (at the bottom of the 6502
                                        ; stack's page, which never gets
                                        ; that deep: STKCHK)

; ---------------------------------------------------------------------------
; Wozniak's routines, as published but for the error exit, the names
; (W for those the rest of the language doesn't call directly), RTLOG1 and
; the rounding.
;
; Several of them fall into one another, so their order matters: MD1 into
; ABSWAP into WSWAP; WFSUB into WFADD into RNDE into ADDEND; INT2FAC
; (not Woz's) into NORM into NORME; RTAR into RTLOG into RTLOG1; TRUNC
; (not Woz's) into MDEND into NORMX into FCOMPL, which goes back to
; ADDEND; WFMUL into MNORM into MROUND; and, below, SCALE into ZEROF.

; M1 = M1 + M2
; (The mantissas only.  C and V are those of the high byte's addition:
; V set means the sum doesn't fit, for ADDEND.)
WADD:           clc
                ldx     #2
@1:             lda     M1,x
                adc     M2,x
                sta     M1,x
                dex
                bpl     @1
                rts
; For multiplying and dividing: make the FAC and the ARG positive, with
; WSIGN's low bit set if just one of them was negative (the sign of the
; result).  Returns with E a copy of M1 (the multiplier or divisor), and
; with A = X2 and C set, so that WFMUL's ADC X1 gives X1 + X2 + 1 and
; WFDIV's SBC X1 gives X2 - X1, each with a ninth bit in C, for MD2.
MD1:            asl     WSIGN           ; absolute values of M1, M2
                jsr     ABSWAP          ; (the FAC's, then swap: the
                                        ; ARG's, falling in, then swap
                                        ; back)
; Make the FAC positive (counting a negation in WSIGN's low bit), then
; swap the FAC and the ARG.  C set.
ABSWAP:         bit     M1
                bpl     ABSWP1
                jsr     FCOMPL
                inc     WSIGN
ABSWP1:         sec
; Swap the FAC and the ARG, leaving a copy of M1 in E.
; (E to E + 2 get the new M1, which was M2, and E + 3 whatever Y was.
; A ends as the new X2, and X as 0.)
; HOT: 3% of the time in (i * 7) / 3.  Measure before making it slower
; (docs/implementation.md, "Speed").
WSWAP:          ldx     #4
@1:             sty     E - 1,x
                lda     X1 - 1,x
                ldy     X2 - 1,x
                sty     X1 - 1,x
                sta     X2 - 1,x
                dex
                bne     @1
                rts
; FAC = ARG - FAC, as ARG + -FAC.
WFSUB:          jsr     FCOMPL
; FAC = ARG + FAC
; (Not Woz's: rounded.)  The number with the smaller exponent is made the
; FAC (WSWAP), and shifted right (RTAR) until the exponents are the
; same, the bits it loses going into E, cleared first.  Then the
; mantissas are added: M1 and E are then the exact sum, as the ARG has
; no bits below M2.  That is normalized with E (NORME), after a shift
; right if it overflowed (which leaves it normalized, so that NORME
; changes nothing then), and rounded on E (RNDE).
WFADD:          lda     X2
                cmp     X1
                bcs     @low            ; (the FAC's is the smaller)
                jsr     WSWAP
@low:           stz     E
                stz     E + 1
                stz     E + 2
@line:          lda     X2
                cmp     X1
                beq     @add
                jsr     RTAR
                bra     @line
@add:           jsr     WADD
                bvc     @norm
                jsr     RTLOG           ; (C, from WADD: the true sign)
@norm:          jsr     NORME
; Round M1 on E, the bits below it, half to even: up if E is more than
; half, or just half and M1 is odd.  Adding the 1 can overflow (from
; $7FFFFF) or leave a negative number unnormalized ($BFFFFF to $C00000):
; ADDEND puts either right.
RNDE:           asl     E               ; (E's top bit, the half, to C)
                bcc     RTS1
                lda     E               ; more than half?
                ora     E + 1
                ora     E + 2
                bne     @up             ; (C still set)
                lda     M1 + 2          ; just half: odd?
                lsr     a
                bcc     RTS1
@up:            ldx     #2              ; M1 + C, which is 1
@1:             lda     M1,x
                adc     #0
                sta     M1,x
                dex
                bpl     @1
; After adding or negating: if it overflowed (V), shift M1 right with the
; carry, the true sign, coming in at the top; otherwise normalize.
ADDEND:         bvc     NORM
                bvs     RTLOG
; Load the integer in the register at X into the FAC.
; (Any 24-bit value: tag, low, high, the tag being bits 23-16.  INTCHK,
; value.s, uses that for an integer result that is out of range.)
; When the tag only repeats the sign of the high byte, as it does for
; anything from -32768 to 32767, high and low go in a byte up, with X1 =
; $8E, so that NORM has 8 fewer places to shift.  (The tag plus that
; sign, from ASL, is 0 just then: $00 + 0 or $FF + 1.)  They are put
; there first, and moved down a byte under the tag if it is needed.
; (On the way to NORM, which is hot: a sum that comes out whole becomes
; an integer and is converted back for the next float addition, every
; integer operand of / comes through here, and so does every integer
; printed.  Here, between ADDEND and NORM, to fall into NORM.)  Keeps X
; and Y.
INT2FAC:        lda     #$8E            ; a byte up: M1 = high, low, 0
                sta     X1
                lda     2,x
                sta     M1
                asl     a               ; (high's sign to C)
                lda     1,x
                sta     M1 + 1
                stz     M1 + 2
                lda     0,x
                adc     #0
                beq     NORM
                lda     M1 + 1          ; the whole 24 bits: M1 = tag,
                sta     M1 + 2          ; high, low
                lda     M1
                sta     M1 + 1
                lda     0,x
                sta     M1
                lda     #$96
                sta     X1
; Normalize the FAC: shift it left until bits 7 and 6 of M1 differ (ASL
; puts bit 6 in bit 7, and EOR compares them), or until the exponent is
; 0: then the number is too small (or was 0), and it is 0, with M1
; cleared too (an exponent of 0 means 0 everywhere, so a mantissa left
; with it would print and compare as garbage: 5e-39 did).  Returns with
; C the sign, bit 7 of M1.
; NORM shifts zeros in.  NORME shifts in E, the bits below M1 (a sum's
; or a product's), as a 6-byte number; NORM is it with E cleared first.
NORM:           stz     E
                stz     E + 1
                stz     E + 2
; HOT: 12% of the time in dividing integers ((i * 7) / 3; 11% in
; math.floor(i / 2), 3% in to.str of integers), normalizing integers as
; floats and the results.  Measure before making it slower
; (docs/implementation.md, "Speed").
NORME:          lda     M1
                asl     a
                eor     M1
                bmi     NORMED
                lda     X1
                beq     NZERO
                dec     X1
                asl     E + 2
                rol     E + 1
                rol     E
                rol     M1 + 2
                rol     M1 + 1
                rol     M1
                bra     NORME
NORMED:         lda     X1              ; (once, at the end: C is the
                bne     RTS1            ; sign, still)
; FAC = 0, for TRUNC.  (X1 is 0 already when NORMED comes here.)
ZFAC:           stz     X1
NZERO:          stz     M1              ; exponent 0: 0 (positive)
                stz     M1 + 1
                stz     M1 + 2
                clc
RTS1:           rts
; Round the FAC towards zero to a whole number.
; Under 1 in size is 0; otherwise the number is made positive, its
; fraction shifted out (TOINT), and the rest normalized with the sign put
; back, as a product's is (MDEND, with WSIGN's low bit set if it was
; negative).  (2^23 and more are whole already: TOINT leaves them.  -1.0
; counts as under 1, so it gives 0, not -1.0: SINCOS, src/system/math.s,
; counts on that.  -1.0 is never a value, as FACINT makes it -1.)
; (It is here, before MDEND, to fall into it.)
; (ABSWAP makes it positive and swaps it into the ARG, and WSWAP swaps
; it back, so the ARG is kept.)
TRUNC:          lda     X1              ; (under $80: under 1)
                bpl     ZFAC
                stz     WSIGN
                jsr     ABSWAP
                jsr     WSWAP
                jsr     TOINT
                                        ; (on into MDEND)
; The sign of a product or quotient: negate it if WSIGN's low bit is set
; (NORMX: if C is), otherwise normalize it.
MDEND:          lsr     WSIGN
NORMX:          bcc     NORM
; FAC = -FAC
; (0 - M1, from the low byte up, with X1 + 3 to X1 + 1 being M1's bytes
; from the low one; then ADDEND, as negating -2.0 overflows.  RTAR,
; RTLOG and RTLOG1 come after FCOMPL, and DIVIDE and OVFL after MD3, so
; that ADDEND is in FCOMPL's reach and NORMX in MD2's.)
FCOMPL:         sec
                ldx     #3
COMPL1:         lda     #0
                sbc     X1,x
                sta     X1,x
                dex
                bne     COMPL1
                bra     ADDEND
; Shift the FAC right (arithmetic), into E.
; (C = the sign, from bit 7 of M1, comes in at the top.)
; HOT: 1.7% of the time in float additions.  Measure before making it
; slower (docs/implementation.md, "Speed").
RTAR:           lda     M1
                asl     a
; Shift right with C coming in, and one more in the exponent: an
; overflow error if it was already $FF.
; HOT: 2% of the time in float additions.  Measure before making it
; slower (docs/implementation.md, "Speed").
RTLOG:          inc     X1
                beq     OVFL
; Shift M1 and E right one place, as a 6-byte number: C goes in at the
; top of M1, and the bottom bit of E + 2 comes out in C.
; HOT: 5% of the time in float additions (13% before TOINT shifted a
; byte at a time).  Measure before making it slower
; (docs/implementation.md, "Speed").
RTLOG1:         ror     M1              ; 6 bytes: M1 and E.  (Woz
                ror     M1 + 1          ; simulated ROR, which the first
                ror     M1 + 2          ; 6502s didn't have.)
                ror     E
                ror     E + 1
                ror     E + 2
                rts
; FAC = ARG / FAC
; Long division, restoring, 24 times (not Woz's 23): the dividend (and
; then what is left of it) is in M2, the divisor, |FAC|'s mantissa, in
; E, and the quotient builds up from the right in M1.  Each time, try
; M2 - E; if it didn't borrow (C set), it becomes M2.  C, the quotient's
; next bit, goes into M1, and M2 is doubled; a carry out of M2 can only
; be from a divisor that wasn't normalized: overflow.  Y
; counts from 23 down to 0.  The 24th bit is for rounding: it is shifted
; out of M1 into the top of E at the end, for RNDE.  (E's other bits,
; from the divisor, are never all 0, so a half rounds up.)
WFDIV:          jsr     MD1
                sbc     X1
                jsr     MD2
; HOT: 5% of the time in dividing integers ((i * 7) / 3; 5% in
; math.floor(i / 2)).  Measure before making it slower
; (docs/implementation.md, "Speed").
DIV1:           sec                     ; (not Woz's: M2 - E kept in A,
                lda     M2 + 2          ; X and on the stack, instead of
                sbc     E + 2           ; all on the stack, for speed)
                pha
                lda     M2 + 1
                sbc     E + 1
                tax
                lda     M2
                sbc     E
                bcc     DIV3            ; (borrowed: M2 stays)
                sta     M2
                stx     M2 + 1
                pla
                sta     M2 + 2
; HOT: DIV3, 6% of the time in dividing integers ((i * 7) / 3; 6% in
; math.floor(i / 2)).  Measure before making it slower
; (docs/implementation.md, "Speed").
                .byte   $24             ; (skip the PLA: BIT of a zero
DIV3:           pla                     ; page byte, which keeps C)
                rol     M1 + 2
                rol     M1 + 1
                rol     M1
                asl     M2 + 2
                rol     M2 + 1
                rol     M2
                bcs     OVFL
                dey
                bpl     DIV1
                bit     M1              ; (not Woz's: a quotient under 1
                bmi     @rnd            ; has 0 for its first bit, so it
                lda     X1              ; gets one bit more, and one less
                beq     @rnd            ; in the exponent)
                dec     X1
                iny
                bra     DIV1
@rnd:           lsr     M1              ; (the rounding bit to E)
                ror     M1 + 1
                ror     M1 + 2
                ror     E
                bra     MROUND
; For multiplying and dividing, after MD1 and the exponents' sum or
; difference (A, with a ninth bit in C): clear M1 (X is 0 after MD1) for
; the result, and set X1 to the result's exponent, with the bias put
; right (EOR #$80), and Y = 23, the count.
; With C clear, an A under $80 is too small: underflow, and the result is
; 0 (PLA PLA drops MD2's return, so NORM, at NORMX, finishes WFMUL or
; WFDIV, bringing X1 down to 0).  With C set, an A of $80 or more is too
; big: overflow (OVCHK).
MD2:            stx     M1 + 2
                stx     M1 + 1
                stx     M1
                bcs     OVCHK
                bmi     MD3
                pla                     ; underflow: zero
                pla
                bcc     NORMX
OVCHK:          bmi     OVFL            ; (C set)
MD3:            eor     #$80
                sta     X1
                ldy     #$17
                rts
; (Not Woz's: FAC = ARG / FAC, or a division by zero error.)
DIVIDE:         lda     X1
                bne     WFDIV
                ldx     #ERRDV0
                .byte   $2C             ; (skip the LDX)
; ?overflow error.  (Woz's code had a BRK here.)
OVFL:           ldx     #ERROV
                jmp     ERROR
; FAC = ARG * FAC
; Shift and add, 24 times: the product builds up in M1 (MD2 clears it),
; and the multiplier, |FAC|'s mantissa, is in E.  Each RTLOG1 shifts the
; product and the multiplier right together, so the multiplier's next
; bit comes out in C, and the product's low bits go into E as the
; multiplier's leave it; when the bit is 1, the multiplicand, |ARG|'s mantissa, is added.  Y counts from 23
; down to 0.  The 48-bit product is then in M1 (high) and E (low).
; HOT: 3% of the time in (i * 7) / 3.  Measure before making it slower
; (docs/implementation.md, "Speed").
WFMUL:          jsr     MD1
                adc     X1
                jsr     MD2
@zero:          lsr     E               ; (not Woz's: while the product
                ror     E + 1           ; is 0, only the multiplier needs
                ror     E + 2           ; shifting: a whole number's
                bcs     MUL3            ; mantissa ends in 0s)
                dey
                bpl     @zero
                bra     MNORM
MUL1:           jsr     RTLOG1
                bcc     MUL2
MUL3:           jsr     WADD
MUL2:           dey
                bpl     MUL1
; (Not Woz's: normalize with the low half of the product, in E, and
; round, instead of truncating.  WFDIV comes in at MROUND.)
MNORM:          jsr     NORME
MROUND:         jsr     RNDE
                jmp     MDEND

; ---------------------------------------------------------------------------
; The language's entries.

; FAC = FAC * 10^A (A from -63 to 63; beyond, overflow, or zero if A is
; negative or the FAC is 0).
; A is a signed byte.  For each bit of its size, lowest first, the FAC
; is multiplied by that power of ten from POW10 (X stepping 4 bytes at a
; time), or divided by it if A is negative: each step is one rounding,
; and 10^1 to 10^8 are exact.  Clobbers the ARG, X and Y.  (Here, away
; from the other decimal routines below, to fall into ZEROF and be in
; reach of OVFL.)
; SDV is the operation, as an index into FOPTAB (value.s): 4 for WFMUL
; or 6 for DIVIDE (which, as the power of ten is never 0, goes on to
; WFDIV).
SCALE:          ldx     #4              ; multiply,
                tay                     ; (Y = A, for its sign at @big)
                bpl     @pos
                eor     #$FF            ; (A = -A)
                inc     a
                ldx     #6              ; or divide
@pos:           stx     SDV
                cmp     #64
                bcs     @big
                sta     SN2
                ldx     #0
@bit:           lsr     SN2
                bcc     @next
                phx                     ; (WFMUL clobbers X)
                jsr     WSWAP           ; ARG = the number (keeps C)
                pla                     ; FAC = the power of ten, at
                pha                     ; POW10 + X (C is set: the + 1)
                adc     #<(POW10 - 1)
                ldy     #>POW10
                jsr     MOVFM
                ldx     SDV             ; FAC = ARG * or / FAC
                jsr     FOPJMP
                plx
@next:          inx                     ; the next power
                inx
                inx
                inx
                lda     SN2
                bne     @bit
                rts
@big:           lda     X1              ; 0 stays 0 (0e99 is 0)
                beq     ZEROF
                tya                     ; 10^64 or more: overflow; 10^-64
                bpl     OVFL            ; or less: 0 (on into ZEROF)

; FAC = 0.  Clobbers X.
ZEROF:          ldx     #EXN - X1       ; (and E, FD, DPF and EXN, for
@z:             stz     X1,x            ; FIN)
                dex
                bpl     @z
                rts

; Load the FAC from FSAVE (RESTF), the ARG from the zero page at A
; (LOADZ), or the FAC (MOVFM) or the zero page at X (LOADF) from A (low),
; Y.
; 4 bytes, through INDEX.  Clobbers X and Y.  (Each $2C makes the next
; LDX the operand of a BIT of $91A2 or $95A2, a harmless read.)
                .assert X1 < $C0 && X2 < $C0, error, "BIT of I/O"
RESTF:          lda     #FSAVE
                ldx     #X1
                .byte   $2C             ; (skip the LDX #X2)
LOADZ:          ldx     #X2
                ldy     #0
                .byte   $2C             ; (skip the LDX #X1)
MOVFM:          ldx     #X1
; HOT: 3% of the time in float additions.  Measure before making it
; slower (docs/implementation.md, "Speed").
LOADF:          sta     INDEX
                sty     INDEX + 1
                ldy     #0
@1:             lda     (INDEX),y
                sta     0,x
                inx
                iny
                cpy     #4
                bne     @1
                rts

; Shift the FAC right until it is a 24-bit integer in M1 (X1 = $96), with
; the fraction in E (Z set if it is 0).  C set, and the FAC as it was, if it
; is less than 1/2 in size or more than 24 bits.  0 is left as it is,
; whole (M1 0, but X1 0 rather than $96).
; (The shifts are arithmetic, so a negative number comes out rounded
; down, with the fraction it lost in E.  X1 = $7F is from 1/2 up to 1 in
; size: the only whole number there is -1.0 ($7F $800000), which comes
; out as -1; the others come out as 0 or -1 with a fraction.)
; (SVTOINT: the same, saving the FAC in FSAVE first, for RESTF.)
; HOT: TOINT, 6% of the time in float additions (x += 1.5), with RTLOG1
; 5% more.  (Before the byte step, 6% with RTLOG1 12%.)  Measure before
; making it slower (docs/implementation.md, "Speed").
SVTOINT:        jsr     SAVEF
TOINT:          stz     E
                stz     E + 1
                stz     E + 2
                lda     X1
                beq     @ok             ; (0 is whole)
                cmp     #$7F
                bcc     @bad
@loop:          lda     X1
                cmp     #$96
                beq     @ok
                bcs     @bad            ; (only at first: X1 only goes up
                cmp     #$8F            ; to $96)
                bcs     @bit
                adc     #8              ; 8 places or more: a byte at a
                sta     X1              ; time, M1 and E right by a byte
                ldx     #5
@byte:          lda     M1 - 1,x
                sta     M1,x
                dex
                bne     @byte
                and     #$80            ; (A is M1: its sign fills M1,
                bpl     @fill           ; 0 or $FF)
                lda     #$FF
@fill:          sta     M1
                bra     @loop
@bit:           jsr     RTAR
                bra     @loop
@ok:            lda     E               ; Z set if there is no fraction
                ora     E + 1
                ora     E + 2
                clc
                rts
@bad:           sec
                rts

; C set if the FAC holds a whole number from -65536 to 65535, which is
; then in IV as an integer value.  Otherwise the FAC is left as it was.
; (As an integer, M1's high byte is bits 23-16, which must be 0 or $FF to
; be in range: it is the value's tag.  IV is then tag, low, high.  Uses
; E and FSAVE.)
FACINT:         lda     X1              ; (for speed: most floats have a
                cmp     #$8F            ; fraction in M1's low byte, under
                bcs     @try            ; 2^15 with any bit of it set)
                lda     M1 + 2
                bne     @frac
@try:           jsr     SVTOINT
                bcs     @no
                bne     @no             ; (a fraction)
                lda     M1
                beq     @ok
                cmp     #$FF
                bne     @no
@ok:            sta     IV              ; (A = M1)
                lda     M1 + 2
                sta     IV + 1
                lda     M1 + 1
                sta     IV + 2
                sec
                rts
@no:            jsr     RESTF
@frac:          clc
                rts

; Store the FAC in FSAVE (SAVEF), in the zero page at X (MOVMFZ), or at
; X (low), Y.
; 4 bytes, through INDEX.  Clobbers A and Y.  (Here, after FACINT, where
; MOVMF's loop doesn't cross a page: after LOADF it did, which costs a
; cycle each time round; check with the listing after moving it.)
SAVEF:          ldx     #FSAVE
MOVMFZ:         ldy     #0
; HOT: 2% of the time in float additions.  Measure before making it
; slower (docs/implementation.md, "Speed").
MOVMF:          stx     INDEX
                sty     INDEX + 1
                ldy     #3
@1:             lda     X1,y
                sta     (INDEX),y
                dey
                bpl     @1
                rts

; ---------------------------------------------------------------------------
; Decimal.

; 10^1, 10^2, 10^4, 10^8, 10^16 and 10^32, in one page (SCALE).
; (In the 4-byte format: exponent, then mantissa.  10^16 and 10^32 are
; rounded to 24 bits.)
POW10:          .byte   $83, $50, $00, $00
                .byte   $86, $64, $00, $00
                .byte   $8D, $4E, $20, $00
                .byte   $9A, $5F, $5E, $10
                .byte   $B5, $47, $0D, $E5
                .byte   $EA, $4E, $E2, $D7
                .assert >POW10 = >(POW10 + 23), error, "POW10"

; M1 = M1 * 10 + A
; (M1 as a 24-bit integer: x 2, x 4, + itself (from M2) for x 5, x 2,
; then + A, carrying up.  No check for overflow.  Clobbers M2 and X.)
MUL10:          pha
                ldx     #2
@1:             lda     M1,x
                sta     M2,x
                dex
                bpl     @1
                jsr     SHL1
                jsr     SHL1
                jsr     WADD
                jsr     SHL1
                pla
; M1 = M1 + A (ADDM1), or M1 + A + C (ADDM1C).
ADDM1:          clc
ADDM1C:         adc     M1 + 2
                sta     M1 + 2
                bcc     INCRTS
; ADDM1's carry: add 1 to M1's upper two bytes.
INCM1H:         inc     M1 + 1
                bne     INCRTS
                inc     M1
INCRTS:         rts
; M1 = M1 * 2 (a 24-bit shift left).
SHL1:           asl     M1 + 2
                rol     M1 + 1
                rol     M1
                rts

; Read the number in IN at Y (digits, a point, and an exponent: 12,
; 1.5, .5, 1e10, 2.5E-3) into the FAC.  Y is where it ended.
; (Only the lexer calls it, at a digit or a point before one: a '-' is
; the parser's, so the number is never negative.)
;
; The digits are read into M1 as a whole number, while there is room for
; one more (M1 under 838,860, so that M1 * 10 + 9 is under 2^23); the
; first digit that doesn't fit rounds it (+ 1 if it is 5 or more), and
; any others are dropped.  FD counts the power of ten it must be
; multiplied by: down one for each digit kept after the point, up one for
; each digit dropped before it, and then plus the exponent.  At the end
; M1 is made a float (X1 = $96, NORM) and multiplied by 10^FD (SCALE);
; but if FD is 0, M1 is left as the integer, with X1 = $96 and not
; normalized.  The lexer (NUMBER) then has FACINT take it as an integer
; at once, with no shifting, or normalizes it if it isn't one.
;
; FD is a signed byte.  Counting digits, it stops at -128 and 127 rather
; than wrapping round (130 zeros after the point were an overflow, and
; 140 before it 0); only with an exponent as well that brings it back
; into range is a number that long read wrong.  An exponent of three digits or more is out of
; range whatever the digits (SCALE overflows from 10^64 and gives 0 from
; 10^-64), so it counts as 99, and adding it to FD stops at -128 or 127
; rather than wrapping round: 1e150 is an overflow and 1e-150 is 0.
FIN:            jsr     ZEROF           ; (FD, DPF and EXN too)
@dig:           lda     IN,y
                cmp     #'.'
                bne     @notdp
                lda     DPF             ; (a second point ends it, at
                bne     @exp            ; @exp as it isn't an E)
                inc     DPF
                iny
                bra     @dig
@notdp:         eor     #'0'            ; (a digit's value, as ISDIGIT)
                cmp     #10             ; (not a digit: the end of the
                bcs     @exp            ; digits; an exponent next?)
                iny
                tax                     ; room for another digit: is
                lda     M1 + 2          ; M1 under 838860 ($0CCCCC)?
                cmp     #$CC
                lda     M1 + 1
                sbc     #$CC
                lda     M1
                sbc     #$0C
                bcs     @full
                txa
                jsr     MUL10
                lda     #0              ; (after the point: FD - 1)
                bra     @count
@full:          lda     EXN             ; no room: round on the first
                bne     @drop           ; digit dropped
                dec     EXN
                cpx     #5              ; (C set: 5 or more, up one)
                lda     #0              ; (M1 is at most 8388599)
                jsr     ADDM1C
@drop:          lda     #1              ; (before the point: FD + 1)
@count:         sec                     ; FD += A - DPF, but not past
                sbc     DPF             ; -128 or 127 (V)
                beq     @dig
                clc
                adc     FD
                bvs     @dig
                sta     FD
                bra     @dig
@exp:           lda     IN,y
                and     #$DF            ; (e as E)
                cmp     #'E'
                bne     @end
                iny
                stz     EXN             ; EXN = the exponent's size,
                stz     ESG             ; ESG = $FF if it is negative
                lda     IN,y
                cmp     #'+'
                beq     @esign
                cmp     #'-'
                bne     @edig
                dec     ESG
@esign:         iny
@edig:          lda     IN,y
                eor     #'0'
                cmp     #10
                bcs     @eend
                iny
                sta     T0              ; EXN = EXN * 10 + the digit
                lda     #99             ; (a third digit: out of range
                ldx     EXN             ; anyway, and as far as SCALE is
                cpx     #10             ; concerned as good as 100 or
                bcs     @eset           ; more: 99)
                txa
                asl     a
                asl     a
                adc     EXN
                asl     a
                adc     T0
@eset:          sta     EXN
                bra     @edig
@eend:          lda     ESG             ; FD += the exponent: FD + (EXN
                lsr     a               ; EOR ESG) + C, C the sign, is
                lda     EXN             ; FD - EXN if ESG is $FF
                eor     ESG
                adc     FD
                bvc     @fd             ; (out of a signed byte's range:
                lda     ESG             ; as far as it goes, the way the
                eor     #$7F            ; exponent goes: $7F, or $80)
@fd:            sta     FD
@end:           phy
                lda     #$96            ; M1 as a float
                sta     X1
                ldx     FD              ; (10^0: left as the integer)
                beq     @int
                jsr     NORM
                txa
                jsr     SCALE
@int:           ply
                rts

; The 8 digits of the 24-bit integer in M1 (unsigned, under 10^8) to
; DIGBUF - 1 to DIGBUF + 6, the highest first, as numbers 0 to 9 (PUTD
; prints one).
; (For each of M1's 24 bits, highest first, the digits are doubled with
; the bit coming in at the lowest: a digit that gets to 10 or more has
; 10 taken off and carries 1 into the next.  CMP #10 sets C just when it
; does, and SBC #10 leaves it set.  Clobbers M1, A, X, Y.)
; (M1's leading zero bits are shifted out first, without doubling: a
; small number such as an integer pays only for the bits it has.)
; HOT: 14% of the time in to.str of integers (6% in con.print of them;
; 28% and 15% before the leading zeros were skipped).  Measure before
; making it slower (docs/implementation.md, "Speed").
DIGITS:         ldx     #7
@z:             stz     DIGBUF - 1,x
                dex
                bpl     @z
                ldy     #24
@lz:            bit     M1              ; a leading zero bit: no doubling
                bmi     @bit
                asl     M1 + 2
                rol     M1 + 1
                rol     M1
                dey
                bne     @lz
                rts                     ; (M1 was 0)
@bit:           asl     M1 + 2
                rol     M1 + 1
                rol     M1
                ldx     #7              ; (from the lowest digit)
@dig:           lda     DIGBUF - 1,x
                rol     a
                cmp     #10
                bcc     @put
                sbc     #10
@put:           sta     DIGBUF - 1,x
                dex
                bpl     @dig
                dey
                bne     @bit
                rts

; Add character A to FBUFFR (PUTD: digit A, PUTCDOT: '.', PUTC0: '0').
; Keeps X, and A (the character).
; (Clobbers Y.  Each $2C makes the next 2 bytes the operand of a harmless
; BIT.)
PUTD:           ora     #'0'
                .byte   $2C             ; (skip the LDA)
PUTCDOT:        lda     #'.'
                .byte   $2C             ; (skip the LDA)
PUTC0:          lda     #'0'
PUTC:           ldy     FBI
                sta     FBUFFR,y
                inc     FBI
                rts

; The FAC as text, in FBUFFR, ending with a zero: A (low) and Y point to
; it.  Whole numbers under 2^23 (8,388,608) are written out; other numbers
; get 6 significant digits, as 0.0001 to 999999, or as 1.5E+20.
; (The FAC is lost, and the ARG may be.)
;
; For the 6 digits: FD, the power of ten of the first digit, is first
; estimated from the exponent, never too big and at most one too small;
; the number is scaled by 10^(5 - FD) and made a whole number, which then
; has 6 digits, or 7 if FD was one too small.  Either way it is made 7
; digits and rounded to 6, once, and trailing zeros left off (NK is how
; many are left).  (The estimate that can only be off one way, and the
; one rounding at the end, are from Russ Cox's "Floating-Point Printing
; and Parsing Can Be Simple And Fast", research.swtch.com/fp.)  Then, by
; FD:
;
;       0 to 5          digits, the point after digit FD: 1.5, 120000
;       -1 to -4        "0.", -FD - 1 zeros, digits: 0.0015
;       otherwise       d.ddddd, 'E', the sign, 2 digits: 1.5E+20, 1E-05
FOUT:           stz     FBI
                lda     M1              ; (0 is a whole number, below)
                bpl     @pos
                lda     #'-'            ; '-', then the size
                jsr     PUTC
                jsr     FCOMPL
@pos:           jsr     SVTOINT         ; a whole number?
                bcs     @gen
                bne     @gen
                jsr     DIGITS
                ldx     #0              ; without leading zeros
@lz:            lda     DIGBUF,x
                bne     @int
                inx
                cpx     #6              ; (but at least the last digit)
                bne     @lz
@int:           jmp     DIGS7           ; the rest of the 7 digits
; Estimate the power of ten, from the power of two: X1 - $81 times
; 77/256 (log10 2 is about 0.301), rounded down.  That is the exponent
; times 77/256, less 77/256: 77/256 alone is a little small, so for a few
; exponents (+-103, +-113, +-123) it would be one too small or, when the
; exponent is negative, one too big; less 77/256 it is never too big.
; With it, the FAC times 10^(5 - FD) is from 293,873 to 6,646,140, for
; any exponent: 6 or 7 digits, and under 2^23, with room to spare for
; SCALE's small errors.
; (X1 times 77, 8 bits by 8 into A, the high byte, and RL, shifting
; right; then less $81 times 77, $26CD.  The high byte of that is the
; product / 256, rounded down even when it is negative.)
@gen:           jsr     RESTF
                lda     X1
                sta     RL
                lda     #0
                ldx     #8
                lsr     RL              ; (the first bit of X1 to C)
@mul:           bcc     @no
                clc
                adc     #77
@no:            ror     a
                ror     RL
                dex
                bne     @mul
                tax
                lda     RL              ; (C: whether the low byte
                cmp     #$CD            ; borrows)
                txa
                sbc     #$26
                sta     FD
; Scale to 6 or 7 digits and take the whole number, its fraction in E.
; With 7, FD was one too small.  With 6, it is made 7: times 10, plus 5
; if the fraction is 1/2 or more, so that rounding the 7 digits to 6
; rounds it as E's top bit says.  (The 7 are not rounded before that, so
; there is only the one rounding.)
                lda     #5
                sec
                sbc     FD
                jsr     SCALE
                jsr     TOINT
                lda     M1 + 2          ; 1,000,000 ($0F4240) or more?
                cmp     #$40
                lda     M1 + 1
                sbc     #$42
                lda     M1
                sbc     #$0F
                bcc     @six7
                inc     FD              ; 7 digits
                bra     @fit
@six7:          lda     #0              ; 6 digits: the 7th, 0 or 5
                bit     E
                bpl     @x10
                lda     #5
@x10:           jsr     MUL10
@fit:           lda     #5              ; round the 7 digits to 6: add 5,
                jsr     ADDM1           ; and the 7th is left off
                jsr     DIGITS
                lda     DIGBUF - 1      ; 9999995 and up: 10000000, a 1
                beq     @six            ; and 0s, one place up
                sta     DIGBUF
                inc     FD
@six:
                ldx     #6              ; the significant digits
@tz:            dex                     ; (NK: 6, less the trailing
                lda     DIGBUF,x        ; zeros)
                beq     @tz
                inx
                stx     NK
                lda     FD
                bmi     @neg
                cmp     #6
                bcc     @ip0
@expo:          lda     DIGBUF          ; 1.5E+20
                jsr     PUTD
                ldx     #1
                jsr     FRAC1
                dec     FBI             ; (over FRAC1's zero)
                lda     #'E'
                jsr     PUTC
                ldx     #'+'
                lda     FD
                bpl     @eplus
                ldx     #'-'
                eor     #$FF            ; (A = -FD)
                inc     a
@eplus:         sta     M1 + 2          ; (DIGITS left M1 0)
                txa
                jsr     PUTC
                jsr     DIGITS          ; its 2 digits, the last of 8
                ldx     #5
                bra     DIGS7
@neg:           cmp     #$FC            ; 0.0001 at the least
                bcc     @expo
                jsr     PUTC0
                jsr     PUTCDOT
                ldx     FD
@zero:          inx                     ; -FD - 1 zeros
                beq     DIGS            ; (X = 0: all NK digits)
                jsr     PUTC0
                bra     @zero
@ip0:           ldx     #0              ; 1.5, 120000
@ip:            lda     DIGBUF,x        ; digits 0 to FD
                jsr     PUTD
                cpx     FD
                inx
                bcc     @ip

; FOUT's ending: '.' and digits X to NK - 1, if there are any (FRAC1:
; @ip falls in, and @expo calls it, taking back the zero it ends with),
; or digits X to NK - 1 (DIGS; DIGS7: X to 6); and the end.
FRAC1:          cpx     NK
                bcs     FOUTEND
                jsr     PUTCDOT
                bra     DIGS
DIGS7:          lda     #7
                sta     NK
DIGS:           lda     DIGBUF,x
                jsr     PUTD
                inx
                cpx     NK
                bcc     DIGS
; The zero at the end, and A (low), Y = FBUFFR.  (PUTC keeps A, and
; the zero is FBUFFR's low byte.)
                .assert <FBUFFR = 0, error, "FOUTEND"
FOUTEND:        lda     #0
                jsr     PUTC
                ldy     #>FBUFFR
                rts
