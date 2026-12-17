; EDEN.SYSTEM's math: the ROM's functions and sin, cos, tan, atn, log,
; exp, pow and pi (docs/reference.md, "math").
;
; The ROM's math table is replaced by this one, which lists the ROM's
; handlers too.  The functions work on the FAC and ARG of Woz's floating
; point (src/lang/fp.s), 24-bit mantissas: each reduces its argument to a
; small range and evaluates a polynomial there, fitted (least squares,
; relative error) by tools/mathcoef.py, which also writes the constants
; below.  The fits are within about 5e-8 of the true function, below
; the floats' own precision (6e-8); the arithmetic's rounding adds a little.

X2      = $91                           ; the ARG: exponent, mantissa
X1      = $95                           ; the FAC: exponent,
M1      = $96                           ; mantissa (3 bytes)

MATHTAB2:       .byte   3, "abs", 1, 1
                .word   MABS
                .byte   5, "floor", 1, 1
                .word   MFLOOR
                .byte   4, "ceil", 1, 1
                .word   MCEIL
                .byte   3, "rnd", 0, 1
                .word   MRND
                .byte   4, "sqrt", 1, 1
                .word   MSQRT
                .byte   3, "sin", 1, 1
                .word   MSIN
                .byte   3, "cos", 1, 1
                .word   MCOS
                .byte   3, "tan", 1, 1
                .word   MTAN
                .byte   3, "atn", 1, 1
                .word   MATN
                .byte   3, "log", 1, 1
                .word   MLOG
                .byte   3, "exp", 1, 1
                .word   MEXP
                .byte   3, "pow", 2, 2
                .word   MPOW
                .byte   2, "pi", 0, 0
                .word   MPI
                .byte   3, "mod", 2, 2
                .word   MMOD
                .byte   0

; ---------------------------------------------------------------------------
; Helpers.  A (low), Y (high) point at a float.

ARGAY:          ldx     #X2             ; ARG = (A,Y)
                jmp     LOADF
FADDAY:         jsr     ARGAY           ; FAC = (A,Y) + FAC
                jmp     WFADD
FSUBAY:         jsr     ARGAY           ; FAC = (A,Y) - FAC
                jmp     WFSUB
FMULAY:         jsr     ARGAY           ; FAC = (A,Y) * FAC
                jmp     WFMUL
FDIVAY:         jsr     ARGAY           ; FAC = (A,Y) / FAC
                jmp     DIVIDE
STFX:           ldx     #<FX            ; FX = FAC
                ldy     #>FX
                jmp     MOVMF
STFT:           ldx     #<FT            ; FT = FAC
                ldy     #>FT
                jmp     MOVMF
LDFX:           lda     #<FX            ; FAC = FX
                ldy     #>FX
                jmp     MOVFM

; FAC = x P(x^2), x the FAC, P's X coefficients at (A,Y), highest first.
ODDPOLY:        pha
                phy
                phx
                jsr     STFX
                lda     #<FX
                ldy     #>FX
                jsr     FMULAY          ; x^2
                plx
                ply
                pla
                jsr     POLY
                lda     #<FX
                ldy     #>FX
                jmp     FMULAY
; FAC = P(w), w the FAC, P's X coefficients at (A,Y), highest first.
POLY:           sta     PP
                sty     PP + 1
                stx     PN
                ldx     #<FW
                ldy     #>FW
                jsr     MOVMF
                jsr     @next           ; FAC = the first
                jsr     MOVFM
@loop:          dec     PN
                beq     @rts
                lda     #<FW
                ldy     #>FW
                jsr     FMULAY
                jsr     @next
                jsr     FADDAY
                bra     @loop
@next:          lda     PP              ; A, Y = the next, PP past it
                ldy     PP + 1
                pha
                clc
                adc     #4
                sta     PP
                bcc     @1
                inc     PP + 1
@1:             pla
@rts:           rts

; Signed byte A to the FAC.
BYTEFAC:        sta     IV + 1
                and     #$80
                beq     @1
                lda     #$FF
@1:             sta     IV
                sta     IV + 2
                ldx     #IV
                jmp     INT2FAC

MFCERR:         jmp     FCERR

; ---------------------------------------------------------------------------
; The functions.

; math.pi()
MPI:            lda     #<PI
                ldy     #>PI
                jsr     MOVFM
                jmp     FAC2VAL

; math.sin(x), math.cos(x) (sin(x + pi/2)) and math.tan(x)
MCOS:           sec
                .byte   $24             ; (bit: skip the clc)
MSIN:           clc
                jsr     SINCOS
                jmp     FAC2VAL
MTAN:           sec                     ; cos
                jsr     SINCOS
                lda     X1
                beq     MFCERR          ; (cos is 0)
                ldx     #<FC
                ldy     #>FC
                jsr     MOVMF
                clc                     ; sin / cos
                jsr     SINCOS
                lda     #<FC
                ldy     #>FC
                jsr     ARGAY           ; (ARG / FAC: swap them)
                jsr     WSWAP
                jsr     DIVIDE
                jmp     FAC2VAL
; FAC = sin of the first argument, or cos if C is set.  x / (2 pi) is
; reduced to u, from -1/4 to 1/4, by whole turns and sin(1/2 - u) = sin u.
SINCOS:         php
                jsr     NUMARG
                lda     #<INV2PI
                ldy     #>INV2PI
                jsr     FMULAY          ; t = x / (2 pi)
                plp
                bcc     @sin
                lda     #<QUARTER
                ldy     #>QUARTER
                jsr     FADDAY
@sin:           jsr     STFT
                jsr     TRUNC
                lda     #<FT
                ldy     #>FT
                jsr     FSUBAY          ; the fraction, -1 to 1
                lda     X1
                cmp     #$7F            ; |f| >= 1/2: a turn less
                bcc     @half
                lda     #<MONE
                ldy     #>MONE
                bit     M1
                bpl     @turn
                lda     #<ONE
                ldy     #>ONE
@turn:          jsr     FADDAY
@half:          lda     X1              ; |u| >= 1/4: 1/2 - u, or -1/2 - u
                cmp     #$7E
                bcc     @poly
                lda     #<HALF
                ldy     #>HALF
                bit     M1
                bpl     @fold
                lda     #<MHALF
                ldy     #>MHALF
@fold:          jsr     FSUBAY
@poly:          lda     #<SINC
                ldy     #>SINC
                ldx     #NSINC
                jmp     ODDPOLY

; math.abs(x).  (Not in the ROM, for room.)
MABS:           jsr     NUMARG
                lda     M1
                bpl     @rts
                jmp     NEGR0
@rts:           rts

; math.atn(x): the angle whose tangent is x, -pi/2 to pi/2.  With
; |x| > 1, pi/2 - atn(1/|x|); then with |x| > tan(pi/12),
; pi/6 + atn((x sqrt 3 - 1) / (x + sqrt 3)).
MATN:           jsr     NUMARG
                lda     M1
                sta     ASIGN
                bpl     @pos
                jsr     FCOMPL
@pos:           stz     AINV
                lda     X1
                cmp     #$80
                bcc     @small
                dec     AINV            ; 1 / x
                lda     #<ONE
                ldy     #>ONE
                jsr     FDIVAY
@small:         stz     AOFS
                ldx     #0              ; above tan(pi/12)?
@cmp:           lda     X1,x
                cmp     T15,x
                bne     @ne
                inx
                cpx     #4
                bne     @cmp
@ne:            bcc     @poly
                dec     AOFS
                jsr     STFX
                lda     #<SQRT3
                ldy     #>SQRT3
                jsr     FMULAY
                lda     #<MONE
                ldy     #>MONE
                jsr     FADDAY          ; x sqrt 3 - 1
                jsr     STFT
                jsr     LDFX
                lda     #<SQRT3
                ldy     #>SQRT3
                jsr     FADDAY          ; x + sqrt 3
                lda     #<FT
                ldy     #>FT
                jsr     FDIVAY
@poly:          lda     #<ATNC
                ldy     #>ATNC
                ldx     #NATNC
                jsr     ODDPOLY
                bit     AOFS
                bpl     @inv
                lda     #<PI6
                ldy     #>PI6
                jsr     FADDAY
@inv:           bit     AINV
                bpl     @sign
                lda     #<PI2
                ldy     #>PI2
                jsr     FSUBAY
@sign:          bit     ASIGN
                bpl     @done
                jsr     FCOMPL
@done:          jmp     FAC2VAL

; math.log(x): the natural logarithm; x must be more than 0.
MLOG:           jsr     NUMARG
                jsr     LOGF
                jmp     FAC2VAL
LFCERR:         jmp     FCERR

; FAC = ln FAC.  x = m 2^e, m from 1/sqrt 2 to sqrt 2, so ln x = e ln 2 +
; ln m, and ln m = ln((1 + z) / (1 - z)) with z = (m - 1) / (m + 1).
LOGF:           lda     M1
                bmi     LFCERR
                lda     X1
                beq     LFCERR
                sec
                sbc     #$80
                sta     MEXPN
                lda     #$80            ; m, 1 to 2
                sta     X1
                ldx     #0              ; above sqrt 2: m / 2
@cmp:           lda     X1,x
                cmp     SQRT2,x
                bne     @ne
                inx
                cpx     #4
                bne     @cmp
@ne:            bcc     @z
                dec     X1
                inc     MEXPN
@z:             jsr     STFX
                lda     #<MONE
                ldy     #>MONE
                jsr     FADDAY          ; m - 1
                jsr     STFT
                jsr     LDFX
                lda     #<ONE
                ldy     #>ONE
                jsr     FADDAY          ; m + 1
                lda     #<FT
                ldy     #>FT
                jsr     FDIVAY          ; z
                lda     #<LOGC
                ldy     #>LOGC
                ldx     #NLOGC
                jsr     ODDPOLY
                jsr     STFT
                lda     MEXPN
                jsr     BYTEFAC
                lda     #<LN2
                ldy     #>LN2
                jsr     FMULAY
                lda     #<FT
                ldy     #>FT
                jmp     FADDAY

; math.exp(x): e to the x.
MEXP:           jsr     NUMARG
                jsr     EXPF
                jmp     FAC2VAL
; FAC = e^FAC = 2^t, t = FAC log2 e: 2^f, f the fraction of t, from 0 to
; 1, with the whole part of t added to the exponent.  (Not with TRUNC and
; FACINT: FACINT takes -1, whose exponent is $7F, as a fraction.)
EXPF:           lda     #<LOG2E
                ldy     #>LOG2E
                jsr     FMULAY
                lda     M1              ; |t|, and t's sign
                sta     ASIGN
                bpl     @pos
                jsr     FCOMPL
@pos:           lda     X1              ; |t| >= 128: too big, or 0
                cmp     #$87
                bcs     @range
                jsr     STFT
                stz     MEXPN           ; n = the whole part of |t|
                lda     X1
                cmp     #$80
                bcc     @frac
                jsr     TOINT
                lda     M1 + 2
                sta     MEXPN
@frac:          lda     MEXPN           ; f = |t| - n, 0 to 1
                jsr     BYTEFAC
                lda     #<FT
                ldy     #>FT
                jsr     FSUBAY
                bit     ASIGN           ; t < 0: -n, or -n - 1 and 1 - f
                bpl     @poly
                lda     MEXPN
                eor     #$FF
                sta     MEXPN
                lda     X1
                beq     @whole
                lda     #<ONE
                ldy     #>ONE
                jsr     FSUBAY
                bra     @poly
@whole:         inc     MEXPN
@poly:          lda     #<EXPC
                ldy     #>EXPC
                ldx     #NEXPC
                jsr     POLY
                lda     MEXPN            ; the exponent + n
                bpl     @up
                clc
                adc     X1
                bcc     @zero
                beq     @zero
                sta     X1
                rts
@up:            clc
                adc     X1
                bcs     @ovfl
                sta     X1
                rts
@range:         bit     ASIGN
                bpl     @ovfl
@zero:          jmp     ZEROF
@ovfl:          jmp     OVFL

MFCERR2:        jmp     FCERR

; math.mod(a, b): a - b * floor(a / b), the remainder with b's sign (as
; Python's %), which the language's % (taken out for room) wasn't: it had
; a's.  A b of 0 is a division by zero error (DIVIDE).
MMOD:           jsr     NUMARG          ; FX = a
                jsr     STFX
                lda     #1              ; FT = b
                jsr     GETARG
                ldx     #R1
                jsr     VAL2FAC
                jsr     STFT
                lda     #<FX            ; a / b
                ldy     #>FX
                jsr     FDIVAY
                jsr     FAC2VAL
                sta     SETCXROM        ; (FLOOR is in the $Cxxx ROM)
                jsr     FLOOR
                sta     CLRCXROM
                ldx     #R0
                jsr     VAL2FAC
                lda     #<FT            ; b * floor(a / b)
                ldy     #>FT
                jsr     FMULAY
                lda     #<FX            ; a - that
                ldy     #>FX
                jsr     FSUBAY
                jmp     FAC2VAL

; math.pow(x, y): x to the y.  A whole y (an integer) multiplies, so the
; result is exact when it can be; otherwise exp(y ln x), with x > 0.
MPOW:           lda     #1
                jsr     GETARG          ; R1 = y
                lda     R1
                beq     @int
                cmp     #$FF
                beq     @int
                jsr     NUMARG          ; x
                lda     X1
                bne     @log
                lda     #1              ; 0 to a positive y is 0
                jsr     GETARG
                ldx     #R1
                jsr     VAL2FAC
                lda     M1
                bmi     MFCERR2
                jsr     ZEROF
                jmp     FAC2VAL
@log:           jsr     LOGF
                jsr     STFT
                lda     #1
                jsr     GETARG
                ldx     #R1
                jsr     VAL2FAC
                lda     #<FT
                ldy     #>FT
                jsr     FMULAY
                jsr     EXPF
                jmp     FAC2VAL
@int:           lda     R1              ; |y|, and its sign
                sta     ASIGN
                bpl     @abs
                sec
                lda     #0
                sbc     R1 + 1
                sta     R1 + 1
                lda     #0
                sbc     R1 + 2
                sta     R1 + 2
@abs:           lda     R1 + 1
                sta     PN
                lda     R1 + 2
                sta     PN + 1
                jsr     NUMARG          ; FX = x
                jsr     STFX
                lda     #<ONE           ; FT = 1
                ldy     #>ONE
                jsr     MOVFM
                jsr     STFT
@bit:           lsr     PN + 1          ; for each bit of |y|, from the
                ror     PN              ; lowest: FT *= FX if it is set,
                bcc     @sq             ; then FX *= FX if there are more
                lda     #<FX
                ldy     #>FX
                jsr     MOVFM
                lda     #<FT
                ldy     #>FT
                jsr     FMULAY
                jsr     STFT
@sq:            lda     PN
                ora     PN + 1
                beq     @done
                jsr     LDFX
                lda     #<FX
                ldy     #>FX
                jsr     FMULAY
                jsr     STFX
                bra     @bit
@done:          lda     #<FT
                ldy     #>FT
                jsr     MOVFM
                bit     ASIGN           ; a negative y: 1 / x^|y|
                bpl     @val
                lda     #<ONE
                ldy     #>ONE
                jsr     FDIVAY
@val:           jmp     FAC2VAL

; ---------------------------------------------------------------------------
; Constants and polynomials, from tools/mathcoef.py: exponent, then the
; mantissa, high byte first, as fp.s keeps them.

; sin(2 pi u) = u P(u^2), |u| <= 1/4
SINC:
                .byte   $85, $4F, $6B, $88   ; 39.71002466
                .byte   $86, $B3, $6C, $D5   ; -76.57488087
                .byte   $86, $51, $9A, $2C   ; 81.60222692
                .byte   $85, $AD, $51, $10   ; -41.34167743
                .byte   $82, $64, $87, $ED   ; 6.283185274
; atan(x) = x P(x^2), |x| <= tan(pi/12)
ATNC:
                .byte   $7C, $62, $98, $23   ; 0.09628347429
                .byte   $7D, $B7, $51, $BA   ; -0.1419546098
                .byte   $7D, $66, $63, $69   ; 0.1999771934
                .byte   $7E, $AA, $AA, $AE   ; -0.3333331302
                .byte   $80, $40, $00, $00   ; 0.9999999997
; ln((1+z)/(1-z)) = z P(z^2), |z| <= 3 - 2 sqrt(2)
LOGC:
                .byte   $7E, $4C, $9B, $61   ; 0.2992458819
                .byte   $7E, $66, $55, $EA   ; 0.3997484309
                .byte   $7F, $55, $55, $62   ; 0.666668154
                .byte   $81, $40, $00, $00   ; 1.999999999
; 2^f, 0 <= f < 1
EXPC:
                .byte   $70, $5A, $22, $7F   ; 2.148980077e-05
                .byte   $73, $4B, $43, $79   ; 0.0001435538545
                .byte   $76, $57, $F6, $C1   ; 0.001342222294
                .byte   $79, $4E, $C2, $1D   ; 0.00961404427
                .byte   $7B, $71, $AC, $AB   ; 0.05550511765
                .byte   $7D, $7A, $FE, $F4   ; 0.2402263861
                .byte   $7F, $58, $B9, $0C   ; 0.693147186
                .byte   $80, $40, $00, $00   ; 1
ONE:            .byte   $80, $40, $00, $00   ; 1
MONE:           .byte   $7F, $80, $00, $00   ; -1
HALF:           .byte   $7F, $40, $00, $00   ; 0.5
MHALF:          .byte   $7E, $80, $00, $00   ; -0.5
QUARTER:        .byte   $7E, $40, $00, $00   ; 0.25
INV2PI:         .byte   $7D, $51, $7C, $C2   ; 0.1591549431
LOG2E:          .byte   $80, $5C, $55, $1E   ; 1.442695041
LN2:            .byte   $7F, $58, $B9, $0C   ; 0.6931471806
SQRT3:          .byte   $80, $6E, $D9, $EC   ; 1.732050808
PI6:            .byte   $7F, $43, $05, $49   ; 0.5235987756
PI2:            .byte   $80, $64, $87, $ED   ; 1.570796327
PI:             .byte   $81, $64, $87, $ED   ; 3.141592654
T15:            .byte   $7E, $44, $98, $51   ; 0.2679491924
SQRT2:          .byte   $80, $5A, $82, $7A   ; 1.414213562
NSINC           = (ATNC - SINC) / 4
NATNC           = (LOGC - ATNC) / 4
NLOGC           = (EXPC - LOGC) / 4
NEXPC           = (ONE - EXPC) / 4

FX:             .res    4               ; x
FT:             .res    4               ; scratch
FW:             .res    4               ; POLY's variable
FC:             .res    4               ; tan: cos x
PP:             .word   0               ; POLY: the next coefficient,
PN:             .word   0               ; and how many are left (pow: |y|)
MEXPN:           .byte   0               ; log's exponent, exp's whole part
ASIGN:          .byte   0               ; atn: x's sign (pow: y's),
AINV:           .byte   0               ; whether |x| > 1,
AOFS:           .byte   0               ; and whether it is above tan(pi/12)
