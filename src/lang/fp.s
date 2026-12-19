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
SN2     = $A1                           ; SCALE: what is left of the power,
SIDX    = $A2                           ; and where it is in POW10
NK      = $A3                           ; FOUT: the significant digits
ESG     = $A4                           ; FIN: the exponent's sign,
EXN     = $A5                           ; and its size
FSAVE   = $A6                           ; a saved FAC (4 bytes)
FSN     = $AA                           ; FIN: '-' for a negative number
FINY    = $AB                           ; FIN: where the number ended
SL      = $AC                           ; FOUT: estimating the power of ten
SH      = $AD                           ; (SL, SH: the power of two;
RL      = $AE                           ; RL, RH: it times 77;
RH      = $AF
MK      = $B0                           ; MK: what is left of the 77)
FBUFFR  = $0100                         ; FOUT builds its text here,
DIGBUF  = $0118                         ; and the digits here (7)
                                        ; (at the bottom of the 6502
                                        ; stack's page, which never gets
                                        ; that deep: STKCHK)

; ---------------------------------------------------------------------------
; Wozniak's routines, as published but for the error exit, the names
; (W for those the rest of the language doesn't call directly), RTLOG1 and
; the rounding.
;
; Several of them fall into one another, so their order matters: MD1 into
; ABSWAP into WSWAP; WFSUB into WFADD; RNDE into ADDEND; NORM1 into
; NORM; RTAR into RTLOG into RTLOG1; MDEND into NORMX into FCOMPL, which
; goes back to ADDEND.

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
; no bits below M2.  That is normalized with E (NORME), or shifted right
; if it overflowed, and rounded on E (RNDE).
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
                bvs     @ovf
                jsr     NORME
                bra     RNDE
@ovf:           jsr     RTLOG           ; (C, from WADD: the true sign)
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
; One step of NORM: shift M1 left, one less in the exponent.
NORM1:          dec     X1
                asl     M1 + 2
                rol     M1 + 1
                rol     M1
; Normalize the FAC.
; Shift it left until bits 7 and 6 of M1 differ (ASL puts bit 6 in bit 7,
; and EOR compares them), or until the exponent is 0: a mantissa of 0
; ends as 0 with X1 0.  Returns with C the sign, bit 7 of M1 (which
; matters to WFSUB: see there).
NORM:           lda     M1
                asl     a
                eor     M1
                bmi     RTS1
                lda     X1
                bne     NORM1
RTS1:           rts
; Shift the FAC right (arithmetic), into E.
; (C = the sign, from bit 7 of M1, comes in at the top.)
RTAR:           lda     M1
                asl     a
; Shift right with C coming in, and one more in the exponent: an
; overflow error if it was already $FF.
RTLOG:          inc     X1
                beq     OVFL
; Shift M1 and E right one place, as a 6-byte number: C goes in at the
; top of M1, and the bottom bit of E + 2 comes out in C.
RTLOG1:         ror     M1              ; 6 bytes: M1 and E.  (Woz
                ror     M1 + 1          ; simulated ROR, which the first
                ror     M1 + 2          ; 6502s didn't have.)
                ror     E
                ror     E + 1
                ror     E + 2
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
; bit comes out in C (the first, after a CLC, from E + 2), and the
; product's low bits go into E as the multiplier's leave it; when the bit
; is 1, the multiplicand, |ARG|'s mantissa, is added.  Y counts from 23
; down to 0.  The 48-bit product is then in M1 (high) and E (low).
WFMUL:          jsr     MD1
                adc     X1
                jsr     MD2
                clc
MUL1:           jsr     RTLOG1
                bcc     MUL2
                jsr     WADD
MUL2:           dey
                bpl     MUL1
                bra     MNORM           ; (not Woz's: see below)
; The sign of a product or quotient: negate it if WSIGN's low bit is set
; (NORMX: if C is), otherwise normalize it.
MDEND:          lsr     WSIGN
NORMX:          bcc     NORM
; FAC = -FAC
; (0 - M1, from the low byte up, with X1 + 3 to X1 + 1 being M1's bytes
; from the low one; then ADDEND, as negating -2.0 overflows.)
FCOMPL:         sec
                ldx     #3
COMPL1:         lda     #0
                sbc     X1,x
                sta     X1,x
                dex
                bne     COMPL1
                beq     ADDEND
; FAC = ARG / FAC
; Long division, restoring, 23 times: the dividend (and then what is left
; of it) is in M2, the divisor, |FAC|'s mantissa, in E, and the quotient
; builds up from the right in M1.  Each time, try M2 - E (the difference
; on the 6502 stack); if it didn't borrow (C set), it becomes M2.  C, the
; quotient's next bit, goes into M1, and M2 is doubled; a carry out of
; M2 can only be from a divisor that wasn't normalized: overflow.  Y
; counts from 23 down to 1.
WFDIV:          jsr     MD1
                sbc     X1
                jsr     MD2
DIV1:           sec
                ldx     #2
DIV2:           lda     M2,x
                sbc     E,x
                pha
                dex
                bpl     DIV2
                ldx     #$FD            ; (M2 + 3 + X: M2, M2 + 1, M2 + 2,
DIV3:           pla                     ; in the order they come off the
                bcc     DIV4            ; stack)
                sta     M2 + 3,x
DIV4:           inx
                bne     DIV3
                rol     M1 + 2
                rol     M1 + 1
                rol     M1
                asl     M2 + 2
                rol     M2 + 1
                rol     M2
                bcs     OVFL
                dey
                bne     DIV1
                bit     M1              ; (not Woz's: a quotient under 1
                bvs     @rnd0           ; has 0 for its first bit, so it
                lda     X1              ; gets one bit more, and one less
                beq     @rnd0           ; in the exponent)
                dec     X1
                iny
                bra     DIV1
@rnd0:          ldx     #2              ; (not Woz's: round on the next
                sec                     ; bit of the quotient, whether
@rnd:           lda     M2,x            ; the remainder is at least half
                sbc     E,x             ; the divisor)
                dex
                bpl     @rnd
                ror     E               ; (that bit to the top of E, for
                bra     MROUND          ; RNDE; E's other bits, from the
                                        ; divisor, are never all 0, so
                                        ; a half rounds up)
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
MD3:            eor     #$80
                sta     X1
                ldy     #$17
                rts
OVCHK:          bpl     MD3
                jmp     OVFL

; (Not Woz's: normalize with the low half of the product, in E, and
; round, instead of truncating.  WFDIV comes in at MROUND.)
MNORM:          jsr     NORME
MROUND:         jsr     RNDE
                jmp     MDEND
; Normalize M1 and E together, as a 6-byte number, so that E's bits come
; in instead of zeros (or until X1 is 0).
NORME:          lda     M1
                asl     a
                eor     M1
                bmi     @rts
                lda     X1
                beq     @rts
                dec     X1
                asl     E + 2
                rol     E + 1
                rol     E
                rol     M1 + 2
                rol     M1 + 1
                rol     M1
                bra     NORME
@rts:           rts


; ---------------------------------------------------------------------------
; The language's entries.

; Load the ARG from the zero page at A (LOADZ), or the FAC (MOVFM) or the
; zero page at X (LOADF) from A (low), Y.
; 4 bytes, through INDEX.  Clobbers X and Y.  (The $2C makes LDX #X1 the
; operand of a BIT of $95A2, a harmless read.)
                .assert X1 < $C0, error, "BIT of I/O" ; (the $2C)
LOADZ:          ldy     #0
                ldx     #X2
                .byte   $2C             ; (skip the LDX)
MOVFM:          ldx     #X1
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

; Store the FAC in the zero page at X (MOVMFZ), or at X (low), Y.
; 4 bytes, through INDEX.  Clobbers A and Y.
MOVMFZ:         ldy     #0
MOVMF:          stx     INDEX
                sty     INDEX + 1
                ldy     #3
@1:             lda     X1,y
                sta     (INDEX),y
                dey
                bpl     @1
                rts

; The FAC to and from FSAVE.
SAVEF:          ldx     #FSAVE
                bra     MOVMFZ
RESTF:          lda     #FSAVE
                ldy     #0
                bra     MOVFM

; FAC = 0.
ZEROF:          stz     X1
                stz     M1
                stz     M1 + 1
                stz     M1 + 2
                rts

; Shift the FAC right until it is a 24-bit integer in M1 (X1 = $96), with
; the fraction in E (Z set if it is 0).  C set, and the FAC as it was, if it
; is less than 1/2 in size or more than 24 bits.
; (The shifts are arithmetic, so a negative number comes out rounded
; down, with the fraction it lost in E.  X1 = $7F is from 1/2 up to 1 in
; size: the only whole number there is -1.0 ($7F $800000), which comes
; out as -1; the others come out as 0 or -1 with a fraction.)
TOINT:          stz     E
                stz     E + 1
                stz     E + 2
                lda     X1
                cmp     #$7F
                bcc     @bad
@loop:          lda     X1
                cmp     #$96
                beq     @ok
                bcs     @bad            ; (only at first: X1 only goes up
                jsr     RTAR            ; to $96)
                bra     @loop
@ok:            lda     E               ; Z set if there is no fraction
                ora     E + 1
                ora     E + 2
                clc
                rts
@bad:           sec
                rts

; Round the FAC towards zero to a whole number.
; Under 1 in size is 0; otherwise the number is made positive, its
; fraction shifted out (TOINT) and the rest normalized, and the sign put
; back.  (2^23 and more are whole already: TOINT leaves them.  -1.0
; counts as under 1, so it gives 0, not -1.0: SINCOS, src/system/math.s,
; counts on that.  -1.0 is never a value, as FACINT makes it -1.)
TRUNC:          lda     X1
                cmp     #$80
                bcc     ZEROF
                lda     M1              ; (the sign, kept on the stack)
                php
                bpl     @pos
                jsr     FCOMPL
@pos:           jsr     TOINT
                jsr     NORM
                plp
                bpl     @rts
                jmp     FCOMPL
@rts:           rts

; C set if the FAC holds a whole number from -65536 to 65535, which is
; then in IV as an integer value.  Otherwise the FAC is left as it was.
; (As an integer, M1's high byte is bits 23-16, which must be 0 or $FF to
; be in range: it is the value's tag.  IV is then tag, low, high.  Uses
; E and FSAVE.)
FACINT:         jsr     SAVEF
                lda     X1              ; zero?
                beq     @ok
                jsr     TOINT
                bcs     @no
                bne     @no             ; (a fraction)
                lda     M1
                beq     @ok
                cmp     #$FF
                bne     @no
@ok:            lda     M1
                sta     IV
                lda     M1 + 2
                sta     IV + 1
                lda     M1 + 1
                sta     IV + 2
                sec
                rts
@no:            jsr     RESTF
                clc
                rts

; Load the integer in the register at X into the FAC.
; (Any 24-bit value: tag, low, high, the tag being bits 23-16.  INTCHK,
; value.s, uses that for an integer result that is out of range.)
INT2FAC:        lda     0,x
                sta     M1
                lda     2,x
                sta     M1 + 1
                lda     1,x
                sta     M1 + 2
                lda     #$96
                sta     X1
                jmp     NORM

; ---------------------------------------------------------------------------
; Decimal.

; FAC = FAC * 10^A (A from -63 to 63; beyond, overflow, or zero if A is
; negative or the FAC is 0).  Only multiplies, which round, so that
; converting to and from decimal is as
; exact as it can be.
; A is a signed byte.  For each bit of its size, lowest first, the FAC
; is multiplied by that power of ten from POW10 (X stepping 4 bytes at a
; time), or by its inverse from NEG10 if A is negative.  Clobbers the
; ARG, X and Y.
SCALE:          ldx     #0
                ora     #0
                bpl     @pos
                eor     #$FF            ; (A = -A)
                inc     a
                ldx     #NEG10 - POW10
@pos:           cmp     #64
                bcs     @big
                sta     SN2
@bit:           lsr     SN2
                bcc     @next
                stx     SIDX            ; (WFMUL clobbers X)
                ldy     #0
@arg:           lda     POW10,x         ; ARG = the power of ten
                sta     X2,y
                inx
                iny
                cpy     #4
                bne     @arg
                jsr     WFMUL
                ldx     SIDX
@next:          inx                     ; the next power
                inx
                inx
                inx
                lda     SN2
                bne     @bit
                rts
@big:           ldy     X1              ; 0 stays 0 (0e99 is 0)
                beq     @zero
                txa                     ; 10^64 or more: overflow; 10^-64
                bne     @zero           ; or less: 0
                jmp     OVFL
@zero:          jmp     ZEROF

; 10^1, 10^2, 10^4, 10^8, 10^16 and 10^32, then 10^-1 to 10^-32.
; (In the 4-byte format: exponent, then mantissa.  The inverses are
; rounded to 24 bits.)
POW10:          .byte   $83, $50, $00, $00
                .byte   $86, $64, $00, $00
                .byte   $8D, $4E, $20, $00
                .byte   $9A, $5F, $5E, $10
                .byte   $B5, $47, $0D, $E5
                .byte   $EA, $4E, $E2, $D7
NEG10:          .byte   $7C, $66, $66, $66
                .byte   $79, $51, $EB, $85
                .byte   $72, $68, $DB, $8C
                .byte   $65, $55, $E6, $3C
                .byte   $4A, $73, $4A, $CA
                .byte   $15, $67, $D8, $8F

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
                clc
                adc     M1 + 2
                sta     M1 + 2
                bcs     INCM1H
                rts
; Add 1 to M1 (INCM1), or to its upper two bytes (INCM1H).
; (M1 as a 24-bit number.)
INCM1:          inc     M1 + 2
                bne     INCRTS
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
; 1.5, .5, 1e10, 2.5E-3), with a '-' before it if it is negative, into
; the FAC.  Y is where it ended.
; (The lexer calls it only at a digit, or a point before one, so it never
; has a '-'.)
;
; The digits are read into M1 as a whole number, while there is room for
; one more (M1 under 838,860, so that M1 * 10 + 9 is under 2^23); the
; first digit that doesn't fit rounds it (INCM1 if it is 5 or more), and
; any others are dropped.  FD counts the power of ten it must be
; multiplied by: down one for each digit kept after the point, up one for
; each digit dropped before it, and then plus the exponent.  At the end
; M1 is made a float (X1 = $96, NORM), multiplied by 10^FD (SCALE), and
; negated if there was a '-'.
;
; FD is a signed byte.  Counting digits, it stops at -128 and 127 rather
; than wrapping round (130 zeros after the point were an overflow, and
; 140 before it 0); only with an exponent as well that brings it back
; into range is a number that long read wrong.  An exponent of three digits or more is out of
; range whatever the digits (SCALE overflows from 10^64 and gives 0 from
; 10^-64), so it counts as 99, and adding it to FD stops at -128 or 127
; rather than wrapping round: 1e150 is an overflow and 1e-150 is 0.
FIN:            jsr     ZEROF
                stz     FD
                stz     DPF
                stz     EXN             ; (a digit has been dropped)
                lda     IN,y            ; (EXN nonzero: one has been)
                sta     FSN
                cmp     #'-'
                bne     @dig
                iny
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
                lda     DPF
                beq     @dig
                dec     FD              ; after the point (down to -128)
                bmi     @dig
                inc     FD
                bra     @dig
@full:          lda     EXN             ; no room: round on the first
                bne     @drop           ; digit dropped
                dec     EXN
                cpx     #5
                bcc     @drop
                jsr     INCM1           ; (M1 is at most 8388599)
@drop:          lda     DPF             ; (after the point: nothing to
                bne     @dig            ; count)
                inc     FD              ; before it (up to 127)
                bpl     @dig
                dec     FD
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
                ldx     EXN
                cpx     #10             ; a third digit: out of range
                bcs     @ebig           ; anyway
                sta     T0              ; EXN = EXN * 10 + the digit
                txa
                asl     a
                asl     a
                adc     EXN
                asl     a
                adc     T0
@eset:          sta     EXN
                bra     @edig
@ebig:          lda     #99             ; (as far as SCALE is concerned,
                bra     @eset           ; as good as 100 or more)
@eend:          lda     EXN             ; FD += the exponent
                bit     ESG
                bpl     @eplus
                eor     #$FF
                inc     a
@eplus:         clc
                adc     FD
                bvc     @fd             ; (out of a signed byte's range:
                lda     #$7F            ; as far as it goes, the way the
                bit     ESG             ; exponent goes)
                bpl     @fd
                lda     #$80
@fd:            sta     FD
@end:           sty     FINY
                lda     #$96            ; M1 as a float
                sta     X1
                jsr     NORM
                lda     FD
                jsr     SCALE
                lda     FSN
                cmp     #'-'
                bne     @plus
                jsr     FCOMPL
@plus:          ldy     FINY
                rts

; The 7 digits of the 24-bit integer in M1 (less than 10,000,000) to
; DIGBUF.
; (As ASCII digits, the highest first: for each power of ten from
; 1,000,000 down to 10, count how many times it can be taken from M1;
; what is left is the last digit.  Clobbers M1, A, X, Y.)
DIGITS:         ldx     #0
@pow:           lda     #'0'
                sta     DIGBUF,x
@sub:           sec                     ; M1 - the power (24 bits, kept
                lda     M1 + 2          ; on the stack and in Y and A
                sbc     P10L,x          ; until it is known not to borrow)
                pha
                lda     M1 + 1
                sbc     P10M,x
                tay
                lda     M1
                sbc     P10H,x
                bcc     @next
                sta     M1
                sty     M1 + 1
                pla
                sta     M1 + 2
                inc     DIGBUF,x
                bra     @sub
@next:          pla
                inx
                cpx     #6
                bne     @pow
                lda     M1 + 2
                ora     #'0'
                sta     DIGBUF,x
                rts
; The powers of ten for DIGITS, 24 bits: the low, middle and high bytes.
P10L:           .byte   $40, $A0, $10, $E8, 100, 10     ; 1000000 to 10
P10M:           .byte   $42, $86, $27, $03, 0, 0
P10H:           .byte   $0F, $01, 0, 0, 0, 0

; Add character A to FBUFFR (PUTCDOT: '.', PUTC0: '0').  Keeps X.
; (Clobbers Y.  The $2C makes LDA #'0' the operand of a harmless BIT.)
PUTCDOT:        lda     #'.'
                .byte   $2C             ; (skip the LDA)
PUTC0:          lda     #'0'
PUTC:           ldy     FBI
                sta     FBUFFR,y
                inc     FBI
                rts

; C set if M1 (a 24-bit integer) is 1,000,000 or more.
BIG6:           lda     M1 + 2
                cmp     #$40
                lda     M1 + 1
                sbc     #$42
                lda     M1
                sbc     #$0F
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
                lda     X1
                bne     @nz
                jsr     PUTC0           ; "0"
                jmp     FOUTEND
@nz:            lda     M1
                bpl     @pos
                lda     #'-'            ; '-', then the size
                jsr     PUTC
                jsr     FCOMPL
@pos:           jsr     SAVEF
                jsr     TOINT           ; a whole number?
                bcs     @gen
                bne     @gen
                jsr     DIGITS
                ldx     #0              ; without leading zeros
@lz:            lda     DIGBUF,x
                cmp     #'0'
                bne     @int
                inx
                cpx     #6              ; (but at least the last digit)
                bne     @lz
@int:           lda     #7              ; the rest of the 7 digits
                sta     NK
                jmp     DIGS
; Estimate the power of ten, from the power of two: X1 - $81 times
; 77/256 (log10 2 is about 0.301), rounded down.  That is the exponent
; times 77/256, less 77/256: 77/256 alone is a little small, so for a few
; exponents (+-103, +-113, +-123) it would be one too small or, when the
; exponent is negative, one too big; less 77/256 it is never too big.
; With it, the FAC times 10^(5 - FD) is from 293,873 to 6,646,140, for
; any exponent: 6 or 7 digits, and under 2^23, with room to spare for
; SCALE's small errors.
; (A 16-bit signed shift-and-add multiply, SL, SH by MK = 77, into RL,
; RH; RH is the product / 256, rounded down even when it is negative.)
@gen:           jsr     RESTF
                lda     X1
                sec
                sbc     #$81
                sta     SL
                ldx     #0
                bcs     @ext            ; (positive)
                dex
@ext:           stx     SH
                stz     RL
                stz     RH
                lda     #77
                sta     MK
@mul:           lsr     MK
                bcc     @shift
                clc
                lda     RL
                adc     SL
                sta     RL
                lda     RH
                adc     SH
                sta     RH
@shift:         asl     SL
                rol     SH
                lda     MK
                bne     @mul
                lda     RH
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
                jsr     BIG6            ; 1,000,000 or more?
                bcc     @six7
                inc     FD              ; 7 digits
                bra     @fit
@six7:          lda     #0              ; 6 digits: the 7th, 0 or 5
                bit     E
                bpl     @x10
                lda     #5
@x10:           jsr     MUL10
@fit:           jsr     DIGITS
                lda     DIGBUF + 6      ; round the 7 digits to 6
                cmp     #'5'
                bcc     @six
                ldx     #5
@carry:         inc     DIGBUF,x
                lda     DIGBUF,x
                cmp     #'9' + 1
                bne     @six
                lda     #'0'
                sta     DIGBUF,x
                dex
                bpl     @carry
                lda     #'1'            ; 9999995 and up: 100000
                sta     DIGBUF
                inc     FD
@six:
                ldx     #6              ; the significant digits
@tz:            dex                     ; (NK: 6, less the trailing
                lda     DIGBUF,x        ; zeros)
                cmp     #'0'
                beq     @tz
                inx
                stx     NK
                lda     FD
                bmi     @neg
                cmp     #6
                bcs     @expo
                ldx     #0              ; 1.5, 120000
@ip:            lda     DIGBUF,x        ; digits 0 to FD
                jsr     PUTC
                cpx     FD
                inx
                bcc     @ip
                bra     FRAC
@neg:           cmp     #$FC            ; 0.0001 at the least
                bcc     @expo
                jsr     PUTC0
                jsr     PUTCDOT
                ldx     FD
@zero:          inx                     ; -FD - 1 zeros
                beq     @frac0
                jsr     PUTC0
                bra     @zero
@frac0:         bra     DIGS            ; (X = 0: all NK digits)
@expo:          lda     DIGBUF          ; 1.5E+20
                jsr     PUTC
                ldx     #1
                jsr     FRAC1
                lda     #'E'
                jsr     PUTC
                lda     FD
                ldx     #'+'
                bit     FD
                bpl     @eplus
                ldx     #'-'
                eor     #$FF            ; (A = -FD)
                inc     a
@eplus:         pha
                txa
                jsr     PUTC
                pla
                ldx     #'0'            ; X = the tens digit
@tens:          cmp     #10
                bcc     @units
                sbc     #10
                inx
                bra     @tens
@units:         pha
                txa
                jsr     PUTC
                pla
                ora     #'0'
                jsr     PUTC
                bra     FOUTEND

; FOUT's ending: '.' and digits X to NK - 1, if there are any.
FRAC:           jsr     FRAC1
                bra     FOUTEND
FRAC1:          cpx     NK
                bcs     FRTS
                jsr     PUTCDOT
FRAC1D:         lda     DIGBUF,x        ; (digits X to NK - 1)
                jsr     PUTC
                inx
                cpx     NK
                bcc     FRAC1D
FRTS:           rts
; Digits X to NK - 1, and the end.
DIGS:           jsr     FRAC1D
; The zero at the end, and A (low), Y = FBUFFR.
FOUTEND:        lda     #0
                jsr     PUTC
                lda     #<FBUFFR
                ldy     #>FBUFFR
                rts
