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
;   and quotients are rounded too, instead of being truncated.  Sums are
;   still truncated.
; * Overflow is the language's ?overflow error, and a result too small to
;   represent is zero.
;
; The routines work on two numbers in zero page: X1/M1, called the FAC
; here, and X2/M2, the ARG.  They must be in this order, as WSWAP and the
; 6-byte right shift (RTLOG1) index across them.

WSIGN   = $90                           ; sign of a product or quotient
X2      = $91                           ; the ARG: exponent,
M2      = $92                           ; mantissa (3 bytes)
X1      = $95                           ; the FAC: exponent,
M1      = $96                           ; mantissa (3 bytes)
E       = $99                           ; scratch (4 bytes)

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
SH      = $AD
RL      = $AE
RH      = $AF
MK      = $B0
FBUFFR  = $0100                         ; FOUT builds its text here,
DIGBUF  = $0118                         ; and the digits here (7)

; ---------------------------------------------------------------------------
; Wozniak's routines, as published but for the error exit, the names
; (W for those the rest of the language doesn't call directly), RTLOG1 and
; the rounding of products.

; M1 = M1 + M2
WADD:           clc
                ldx     #2
@1:             lda     M1,x
                adc     M2,x
                sta     M1,x
                dex
                bpl     @1
                rts
MD1:            asl     WSIGN           ; absolute values of M1, M2
                jsr     ABSWAP
ABSWAP:         bit     M1
                bpl     ABSWP1
                jsr     FCOMPL
                inc     WSIGN
ABSWP1:         sec
; Swap the FAC and the ARG, leaving a copy of M1 in E.
WSWAP:          ldx     #4
@1:             sty     E - 1,x
                lda     X1 - 1,x
                ldy     X2 - 1,x
                sty     X1 - 1,x
                sta     X2 - 1,x
                dex
                bne     @1
                rts
NORM1:          dec     X1
                asl     M1 + 2
                rol     M1 + 1
                rol     M1
; Normalize the FAC.
NORM:           lda     M1
                asl     a
                eor     M1
                bmi     RTS1
                lda     X1
                bne     NORM1
RTS1:           rts
; FAC = ARG - FAC
WFSUB:          jsr     FCOMPL
SWPALG:         jsr     ALGNSW
; FAC = ARG + FAC
WFADD:          lda     X2
                cmp     X1
                bne     SWPALG
                jsr     WADD
ADDEND:         bvc     NORM
                bvs     RTLOG
ALGNSW:         bcc     WSWAP
; Shift the FAC right (arithmetic), into E.
RTAR:           lda     M1
                asl     a
RTLOG:          inc     X1
                beq     OVFL
RTLOG1:         ror     M1              ; 6 bytes: M1 and E.  (Woz
                ror     M1 + 1          ; simulated ROR, which the first
                ror     M1 + 2          ; 6502s didn't have.)
                ror     E
                ror     E + 1
                ror     E + 2
                rts
OVFL:           ldx     #ERROV
                jmp     ERROR
; FAC = ARG * FAC
WFMUL:          jsr     MD1
                adc     X1
                jsr     MD2
                clc
MUL1:           jsr     RTLOG1
                bcc     MUL2
                jsr     WADD
MUL2:           dey
                bpl     MUL1
                jmp     MNORM           ; (not Woz's: see below)
MDEND:          lsr     WSIGN
NORMX:          bcc     NORM
; FAC = -FAC
FCOMPL:         sec
                ldx     #3
COMPL1:         lda     #0
                sbc     X1,x
                sta     X1,x
                dex
                bne     COMPL1
                beq     ADDEND
; FAC = ARG / FAC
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
                ldx     #$FD
DIV3:           pla
                bcc     DIV4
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
                ldx     #2              ; (not Woz's: round on the next
                sec                     ; bit of the quotient, whether
@rnd:           lda     M2,x            ; the remainder is at least half
                sbc     E,x             ; the divisor)
                dex
                bpl     @rnd
                ror     E
                jmp     MROUND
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

; (Not Woz's: normalize with the low half of the product, in E, and round,
; instead of truncating.)
MNORM:          lda     M1
                asl     a
                eor     M1
                bmi     MROUND
                lda     X1
                beq     MNEND
                dec     X1
                asl     E + 2
                rol     E + 1
                rol     E
                rol     M1 + 2
                rol     M1 + 1
                rol     M1
                bra     MNORM
MROUND:         bit     E
                bpl     MNEND
                inc     M1 + 2
                bne     MNEND
                inc     M1 + 1
                bne     MNEND
                inc     M1
                bpl     MNEND
                lsr     M1              ; ($800000 is $400000, one place up)
                inc     X1
MNEND:           jmp     MDEND


; ---------------------------------------------------------------------------
; The language's entries.

; FAC = ARG / FAC, or a division by zero error.
DIVIDE:         lda     X1
                beq     @dv0
                jmp     WFDIV
@dv0:           ldx     #ERRDV0
                jmp     ERROR

; Load the ARG from the zero page at A (LOADZ), or the FAC (MOVFM) or the
; zero page at X (LOADF) from A (low), Y.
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

ZEROF:          stz     X1
                stz     M1
                stz     M1 + 1
                stz     M1 + 2
                rts

; Shift the FAC right until it is a 24-bit integer in M1 (X1 = $96), with
; the fraction in E (Z set if it is 0).  C set, and the FAC as it was, if it
; is less than 1 or more than 24 bits.
TOINT:          stz     E
                stz     E + 1
                stz     E + 2
                lda     X1
                cmp     #$80
                bcc     @bad
@loop:          lda     X1
                cmp     #$96
                beq     @ok
                bcs     @bad
                jsr     RTAR
                bra     @loop
@ok:            lda     E               ; Z set if there is no fraction
                ora     E + 1
                ora     E + 2
                clc
                rts
@bad:           sec
                rts

; Round the FAC towards zero to a whole number.
TRUNC:          lda     X1
                cmp     #$80
                bcc     ZEROF
                lda     M1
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

; FAC = FAC * 10^A (A from -63 to 63; beyond, overflow or zero).  Only
; multiplies, which round, so that converting to and from decimal is as
; exact as it can be.
SCALE:          ldx     #0
                ora     #0
                bpl     @pos
                eor     #$FF
                inc     a
                ldx     #NEG10 - POW10
@pos:           cmp     #64
                bcs     @big
                sta     SN2
@bit:           lsr     SN2
                bcc     @next
                stx     SIDX
                ldy     #0
@arg:           lda     POW10,x
                sta     X2,y
                inx
                iny
                cpy     #4
                bne     @arg
                jsr     WFMUL
                ldx     SIDX
@next:          inx
                inx
                inx
                inx
                lda     SN2
                bne     @bit
                rts
@big:           txa
                bne     @zero
                jmp     OVFL
@zero:          jmp     ZEROF

; 10^1, 10^2, 10^4, 10^8, 10^16 and 10^32, then 10^-1 to 10^-32.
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
                bcc     @rts
                inc     M1 + 1
                bne     @rts
                inc     M1
@rts:           rts
SHL1:           asl     M1 + 2
                rol     M1 + 1
                rol     M1
                rts

; Read the number in IN at Y (digits, a point, and an exponent: 12,
; 1.5, .5, 1e10, 2.5E-3), with a '-' before it if it is negative, into
; the FAC.  Y is where it ended.
FIN:            jsr     ZEROF
                stz     FD
                stz     DPF
                stz     EXN             ; (a digit has been dropped)
                lda     IN,y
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
@notdp:         sec
                sbc     #'0'
                cmp     #10
                bcs     @exp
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
                dec     FD              ; after the point
                bra     @dig
@full:          lda     EXN             ; no room: round on the first
                bne     @drop           ; digit dropped
                dec     EXN
                cpx     #5
                bcc     @drop
                inc     M1 + 2          ; (M1 is at most 8388599)
                bne     @drop
                inc     M1 + 1
                bne     @drop
                inc     M1
@drop:          lda     DPF
                bne     @dig
                inc     FD              ; before it
                bra     @dig
@exp:           lda     IN,y
                and     #$DF
                cmp     #'E'
                bne     @end
                iny
                stz     EXN
                stz     ESG
                lda     IN,y
                cmp     #'+'
                beq     @esign
                cmp     #'-'
                bne     @edig
                dec     ESG
@esign:         iny
@edig:          lda     IN,y
                sec
                sbc     #'0'
                cmp     #10
                bcs     @eend
                iny
                ldx     EXN
                cpx     #20             ; (more than 199 overflows anyway)
                bcs     @edig
                sta     T0
                txa
                asl     a
                asl     a
                adc     EXN
                asl     a
                adc     T0
                sta     EXN
                bra     @edig
@eend:          lda     EXN
                bit     ESG
                bpl     @eplus
                eor     #$FF
                inc     a
@eplus:         clc
                adc     FD
                sta     FD
@end:           sty     FINY
                lda     #$96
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
DIGITS:         ldx     #0
@pow:           lda     #'0'
                sta     DIGBUF,x
@sub:           sec
                lda     M1 + 2
                sbc     P10L,x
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
P10L:           .byte   $40, $A0, $10, $E8, 100, 10     ; 1000000 to 10
P10M:           .byte   $42, $86, $27, $03, 0, 0
P10H:           .byte   $0F, $01, 0, 0, 0, 0

; Add character A to FBUFFR.  Keeps X.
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
FOUT:           stz     FBI
                lda     X1
                bne     @nz
                lda     #'0'
                jsr     PUTC
                jmp     FOUTEND
@nz:            lda     M1
                bpl     @pos
                lda     #'-'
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
                cpx     #6
                bne     @lz
@int:           lda     #7              ; the rest of the 7 digits
                sta     NK
                jmp     DIGS
; Estimate the power of ten, from the power of two: X1 - $80 times 77/256
; (log10 2 is about 0.301), rounded down.
@gen:           jsr     RESTF
                lda     X1
                sec
                sbc     #$80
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
; Scale to 7 digits (1000000-9999999) and round; try again with the next
; power of ten if it isn't in that range.  Then round that to 6 digits,
; which hides the small errors of truncating arithmetic.
@try:           jsr     RESTF
                lda     #6
                sec
                sbc     FD
                jsr     SCALE
                lda     X1              ; 2^23 to 2^24: make it a 24-bit
                cmp     #$97            ; integer by hand
                bne     @toint
                dec     X1
                asl     M1 + 2
                rol     M1 + 1
                rol     M1
@toint:         jsr     TOINT
                bcs     @up
                bit     E               ; round
                bpl     @round
                inc     M1 + 2
                bne     @round
                inc     M1 + 1
                bne     @round
                inc     M1
@round:         lda     M1 + 2          ; 10,000,000 ($989680) or more?
                cmp     #$80
                lda     M1 + 1
                sbc     #$96
                lda     M1
                sbc     #$98
                bcs     @up
                jsr     BIG6            ; 1,000,000 or more?
                bcs     @fit
                dec     FD
                bra     @try
@up:            inc     FD
                bra     @try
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
@tz:            dex
                lda     DIGBUF,x
                cmp     #'0'
                beq     @tz
                inx
                stx     NK
                lda     FD
                bmi     @neg
                cmp     #6
                bcs     @expo
                ldx     #0              ; 1.5, 120000
@ip:            lda     DIGBUF,x
                jsr     PUTC
                cpx     FD
                inx
                bcc     @ip
                bra     FRAC
@neg:           cmp     #$FC            ; 0.0001 at the least
                bcc     @expo
                lda     #'0'
                jsr     PUTC
                lda     #'.'
                jsr     PUTC
                ldx     FD
@zero:          inx
                beq     @frac0
                lda     #'0'
                jsr     PUTC
                bra     @zero
@frac0:         jmp     DIGS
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
                eor     #$FF
                inc     a
@eplus:         pha
                txa
                jsr     PUTC
                pla
                ldx     #'0'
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
                lda     #'.'
                jsr     PUTC
FRAC1D:         lda     DIGBUF,x        ; (digits X to NK - 1)
                jsr     PUTC
                inx
                cpx     NK
                bcc     FRAC1D
FRTS:           rts
; Digits X to NK - 1, and the end.
DIGS:           jsr     FRAC1D
FOUTEND:        lda     #0
                jsr     PUTC
                lda     #<FBUFFR
                ldy     #>FBUFFR
                rts
