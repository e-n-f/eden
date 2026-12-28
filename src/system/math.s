; EDEN.SYSTEM's math: the ROM's functions and sin, cos, tan, atn, log,
; exp, pow and pi (docs/reference.md, "math").
; (And abs and mod, which the ROM's math left out for room.)
;
; The ROM's math table is replaced by this one, which lists the ROM's
; handlers too.  The functions work on the FAC and ARG of Woz's floating
; point (src/lang/fp.s), 24-bit mantissas: each reduces its argument to a
; small range and evaluates a polynomial there, fitted (least squares,
; relative error) by tools/mathcoef.py, which also writes the constants
; below.  The fits are within about 5e-8 of the true function, below
; the floats' own precision (6e-8); the arithmetic's rounding adds a little.
; (sin, cos and tan, atn, log, exp and pow do; abs, mod and pi need no
; polynomial.)
;
; This file is included in system.s's resident part.  Each function is a
; package handler (system.s): the first argument comes with NUMARG (R0
; and the FAC; a type error if it isn't a number), the result goes to R0
; with FAC2VAL (an integer if it is a whole number from -65536 to 65535,
; or else a new float on the heap).  floor, ceil, rnd and sqrt are the
; ROM's handlers, in the internal $Cxxx ROM, which MCALL switches in for
; them; the handlers here are in RAM, so one that calls FLOOR (mod) switches
; it in itself.
;
; A float is 4 bytes: an exponent with $80 added (0: the number is 0),
; then a 24-bit two's complement mantissa, high byte first, from 1 to 2
; (or -1 to -2) with the binary point after its second bit: the value is
; mantissa / 2^22 * 2^(exponent - $80).  So 1 is $80 $40 $00 $00, and -1
; is $7F $80 $00 $00.  For two positive floats, comparing the 4 bytes in
; order compares the numbers (MATN, LOGF do).

X2      = $91                           ; the ARG: exponent, mantissa
X1      = $95                           ; the FAC: exponent,
M1      = $96                           ; mantissa (3 bytes)
FE      = $99                           ; below M1: TOINT's fraction
                                        ; (fp.s's E; hw.beep)

; ---------------------------------------------------------------------------
; The floats: constants and polynomials, from tools/mathcoef.py (exponent,
; then the mantissa, high byte first, as fp.s keeps them), and the scratch
; floats.  They are all in one page, FPAGE, the resident part's first
; (system.s includes this file first): the helpers below take only a
; float's low byte, in A (or X), and supply the page themselves.
.ifdef RAMBUILD
FPAGE   = >FLOATS                       ; (the first page of MIRROR)
.else
FPAGE   = >RUN
.endif
; Each polynomial's coefficients are highest power first, as POLY takes
; them; its length (NSINC, ...) is worked out from where the next starts.

        MIRROR_ON "MIRFLT"              ; (the language reads these: in
                                        ; MIRROR's first page)
.ifdef RAMBUILD
                .assert * = FWIN, error, "FWIN"
                jmp     DFWIN           ; (FWIN and FWOUT, MIRLO up, for
                jmp     DFWOUT          ; the language's FWMAIN: dhgr.s)
.endif
; sin(2 pi u) = u P(u^2), |u| <= 1/4
FLOATS:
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
LN2:            .byte   $7F, $58, $B9, $0C   ; 0.693147186 (ln 2)
ONE:            .byte   $80, $40, $00, $00   ; 1
MONE:           .byte   $7F, $80, $00, $00   ; -1
HALF:           .byte   $7F, $40, $00, $00   ; 0.5
MHALF:          .byte   $7E, $80, $00, $00   ; -0.5
QUARTER:        .byte   $7E, $40, $00, $00   ; 0.25
INV2PI:         .byte   $7D, $51, $7C, $C2   ; 0.1591549431
LOG2E:          .byte   $80, $5C, $55, $1E   ; 1.442695041
SQRT3:          .byte   $80, $6E, $D9, $EC   ; 1.732050808
PI6:            .byte   $7F, $43, $05, $49   ; 0.5235987756
PI2:            .byte   $80, $64, $87, $ED   ; 1.570796327
PI:             .byte   $81, $64, $87, $ED   ; 3.141592654
T15:            .byte   $7E, $44, $98, $51   ; 0.2679491924
SQRT2:          .byte   $80, $5A, $82, $7A   ; 1.414213562
HUNDRED:        .byte   $86, $64, $00, $00   ; 100 (hw.sleep)
BEEPK:          .byte   $90, $63, $A8, $1C   ; 102048.4 (hw.beep: the //e's
                                             ; clock / 10)
BEEPC:          .byte   $83, $B1, $99, $9A   ; -9.8 (hw.beep)
MFOUR5:         .byte   $7F, $99, $99, $9A   ; -0.8 (hw.beep)
NSINC           = (ATNC - SINC) / 4
NATNC           = (LOGC - ATNC) / 4
NLOGC           = (EXPC - LOGC) / 4
NEXPC           = (ONE - EXPC) / 4 + 1  ; (1 is ONE)

; Scratch floats.
FX:             .res    4               ; x
FT:             .res    4               ; scratch
FW:             .res    4               ; POLY's variable
FC:             .res    4               ; tan: sin x
                .assert >FLOATS = FPAGE && >(* - 1) = FPAGE, error, "FPAGE"

; gr's keys, for gr.page's context and GCTX (gr.s): a length, then the
; characters, as a name is in the code.  All in one page, NPAGE (GFIELD,
; GSET), HDRLEN bytes after its start or more: here, after the floats,
; where code growing elsewhere can't move them across a page.
NMEM:           .byte   3, "mem"
NHCOLOR:        .byte   6, "hcolor"
NX:             .byte   1, "x"
NY:             .byte   1, "y"
NROT:           .byte   3, "rot"
NSCALE:         .byte   5, "scale"
.ifdef RAMBUILD
NAUX:           .byte   3, "aux"        ; (gr.dpage's)
.endif
NPAGE           = >(NMEM - HDRLEN)
                .assert >(* - 1) = NPAGE, error, "NPAGE"
        MIRROR_OFF

; math's table, as the ROM's package tables are (pkgs.s): name length,
; name, fewest and most arguments, handler.  MFLOOR, MCEIL, MRND and MSQRT
; are the ROM's.
        MIRROR_ON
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
                .byte   0               ; (the end of the table)
        MIRROR_OFF

; ---------------------------------------------------------------------------
; Helpers.  A is the low byte of a float in FPAGE (above).
; (fp.s's operations take the ARG and the FAC: WFADD is ARG + FAC, WFSUB
; ARG - FAC, WFMUL ARG * FAC, DIVIDE ARG / FAC.  These load the ARG from
; memory first, so the float at A is the left operand.  MOVMF stores
; the FAC at X (low), Y; MOVFM loads it from A (low), Y.)

ARGA:           ldy     #FPAGE          ; ARG = A
                ldx     #X2
                jmp     LOADF
FADDA:          jsr     ARGA            ; FAC = A + FAC
                jmp     WFADD
FSUBA:          jsr     ARGA            ; FAC = A - FAC
                jmp     WFSUB
FDIVA:          jsr     ARGA            ; FAC = A / FAC
                jmp     DIVIDE          ; (FAC 0: a division by zero error)
STFT:           ldx     #<FT            ; FT = FAC
                .byte   $2C             ; (skip the LDX: a BIT of
                .assert <FX < $C0, error, "BIT of I/O" ; $xxA2, not I/O)
STFX:           ldx     #<FX            ; FX = FAC
STFA:           ldy     #FPAGE          ; (STFA: X = FAC)
                jmp     MOVMF
LDFX:           lda     #<FX            ; FAC = FX
LDFA:           ldy     #FPAGE          ; (LDFA: FAC = A)
                jmp     MOVFM
ARG1FAC:        lda     #1              ; FAC = argument 1 (in R1; a type
                jsr     GETARG          ; error if it isn't a number)
                ldx     #R1
                jmp     VAL2FAC

; FAC = (FAC - 1) / (FX + A), for atn and log.  Uses FT.
RATIO:          pha
                lda     #<MONE
                jsr     FADDA           ; FAC - 1
                jsr     STFT
                jsr     LDFX
                pla
                jsr     FADDA           ; FX + A
                lda     #<FT
                bra     FDIVA           ; FT / that

; FAC = P(w), w the FAC, P's X coefficients from A, highest first.
; By Horner's rule: FAC = c(0), then FAC = FAC w + c(i) for each next one.
; FW is w; PP walks the coefficients (4 bytes each), and PN counts them.
POLY:           sta     PP
                stx     PN
                ldx     #<FW
                jsr     STFA            ; FW = w
                jsr     @next           ; FAC = the first
                jsr     LDFA
@loop:          dec     PN
                beq     @rts            ; (no more)
                lda     #<FW
                jsr     FMULA           ; FAC w
                jsr     @next
                jsr     FADDA           ; + the next
                bra     @loop
@next:          lda     PP              ; A = the next, PP past it
                pha
                clc
                adc     #4
                sta     PP
                pla
@rts:           rts

; FAC = x P(x^2), x the FAC, P's X coefficients from A, highest first.
; (For the odd functions: sin, atan, and log's ln((1+z)/(1-z)).)  FX
; becomes x, so callers can't keep anything there.
ODDPOLY:        pha
                phx
                jsr     STFX            ; FX = x
                jsr     FMULFX          ; x^2
                plx
                pla
                jsr     POLY            ; P(x^2)
FMULFX:         lda     #<FX            ; x P(x^2)
                                        ; (FMULFX: FAC = FX * FAC)
FMULA:          jsr     ARGA            ; FAC = A * FAC
                jmp     WFMUL

; Signed byte A to the FAC.
; (Made an integer value in IV, tag and high byte $00 or $FF as A's sign,
; then converted by INT2FAC.)
BYTEFAC:        sta     IV + 1
                and     #$80
                beq     @1
                lda     #$FF
@1:             sta     IV
                sta     IV + 2
                ldx     #IV
                jmp     INT2FAC

; |FAC|, with ASIGN's bit 7 the FAC's sign (FABS); then (FNEG) -FAC if
; ASIGN's bit 7 is set.
FABS:           lda     M1
                sta     ASIGN
FNEG:           bit     ASIGN
                bpl     @rts
                jmp     FCOMPL
@rts:           rts

; R0 = floor(R0), the ROM's FLOOR, which is in the internal $Cxxx ROM:
; MCALL doesn't switch that in for a handler in RAM, so it is switched
; in around it.  X = R0, for INTX or VAL2FAC.
FLOORR0:        sta     SETCXROM
                jsr     FLOOR
                sta     CLRCXROM
                ldx     #R0
                rts

MFCERR:         jmp     FCERR           ; ("illegal quantity", for branches)

; ---------------------------------------------------------------------------
; The functions.

; math.pi()
MPI:            lda     #<PI
                jsr     LDFA
MVAL:           jmp     FAC2VAL         ; (MVAL: for branches)

; math.sin(x), math.cos(x) (sin(x + pi/2)) and math.tan(x)
; (MCOS enters with C set, MSIN with C clear: the $24 makes the CLC the
; operand of a BIT, which leaves C alone.)
MCOS:           sec
                .byte   $24             ; (bit: skip the clc)
MSIN:           clc
                jsr     SINCOS
                bra     MVAL
; tan x = sin x / cos x; an x whose cos comes out as exactly 0 is an
; illegal quantity error.
MTAN:           clc                     ; sin
                jsr     SINCOS
                ldx     #<FC
                jsr     STFA            ; FC = sin x
                sec                     ; cos
                jsr     SINCOS
                lda     X1
                beq     MFCERR          ; (cos is 0)
                lda     #<FC            ; sin / cos
                jsr     FDIVA
                bra     MVAL
; FAC = sin of the first argument, or cos if C is set.  x / (2 pi) is
; reduced to u, from -1/4 to 1/4, by whole turns and sin(1/2 - u) = sin u.
; (Then sin x = sin(2 pi u) = u P(u^2), with SINC.)  The test for 1/2 or
; more is the exponent: $7F or more is at least 1/2 for a positive
; fraction, and more than 1/2 for a negative one (-1/2 itself is $7E
; $80 00 00); -1/2 then becomes 0 at the next step, and right, as
; sin(-pi) is 0.  Uses FT.
SINCOS:         php
                jsr     NUMARG          ; FAC = x
                lda     #<INV2PI
                jsr     FMULA           ; t = x / (2 pi)
                plp
                bcc     @sin
                lda     #<QUARTER       ; cos: t + 1/4
                jsr     FADDA
@sin:           jsr     STFT            ; FT = t
                jsr     TRUNC           ; FAC = its whole part
                lda     #<FT
                jsr     FSUBA           ; the fraction, -1 to 1
                lda     X1
                cmp     #$7F            ; |f| >= 1/2: a turn less
                bcc     @half
                lda     #<MONE          ; (f - 1, or for a negative f,
                bit     M1              ; f + 1)
                bpl     @turn
                lda     #<ONE
@turn:          jsr     FADDA           ; u, -1/2 to 1/2
@half:          lda     X1              ; |u| >= 1/4: 1/2 - u, or -1/2 - u
                cmp     #$7E
                bcc     @poly
                lda     #<HALF
                bit     M1
                bpl     @fold
                lda     #<MHALF
@fold:          jsr     FSUBA
@poly:          lda     #<SINC          ; FAC = sin(2 pi u)
                ldx     #NSINC
                jmp     ODDPOLY

; math.abs(x).  (Not in the ROM, for room.)
; x itself if it isn't negative (the sign is the FAC's, as NUMARG loads
; it), else -x (NEGR0, the language's unary minus).
MABS:           jsr     NUMARG
                lda     M1
                bpl     @rts
                jmp     NEGR0
@rts:           rts

; math.atn(x): the angle whose tangent is x, -pi/2 to pi/2.  With
; |x| > 1, pi/2 - atn(1/|x|); then with |x| > tan(pi/12),
; pi/6 + atn((x sqrt 3 - 1) / (x + sqrt 3)).
; (That leaves an x from 0 to tan(pi/12), for ATNC; and atn(-x) is
; -atn(x).  ASIGN, AINV and AOFS remember the three steps, to undo them.
; |x| = 1 counts as more than 1: atn(1) is pi/2 - atn(1).)
MATN:           jsr     NUMARG
                jsr     FABS            ; |x| (ASIGN's bit 7: x < 0)
                stz     AINV
                lda     X1
                cmp     #$80            ; (exponent $80 or more: >= 1)
                bcc     @small
                dec     AINV            ; 1 / x
                lda     #<ONE
                jsr     FDIVA
@small:         stz     AOFS
                ldx     #0              ; above tan(pi/12)?
@cmp:           lda     X1,x            ; (the 4 bytes, as both are
                cmp     T15,x           ; positive)
                bne     @ne
                inx
                cpx     #4
                bne     @cmp
@ne:            bcc     @poly           ; (below it)
                dec     AOFS
                jsr     STFX            ; FX = x
                lda     #<SQRT3
                jsr     FMULA
                lda     #<SQRT3         ; (x sqrt 3 - 1) / (x + sqrt 3)
                jsr     RATIO
@poly:          lda     #<ATNC
                ldx     #NATNC
                jsr     ODDPOLY         ; atn
                bit     AOFS
                bpl     @inv
                lda     #<PI6           ; + pi/6
                jsr     FADDA
@inv:           bit     AINV
                bpl     @sign
                lda     #<PI2           ; pi/2 - it
                jsr     FSUBA
@sign:          jsr     FNEG            ; - it, for a negative x
                bra     MVAL2

; math.log(x): the natural logarithm; x must be more than 0.
MLOG:           jsr     NUMARG
                jsr     LOGF
MVAL2:          jmp     FAC2VAL         ; (MVAL2: for branches)
LFCERR:         jmp     FCERR           ; (for branches)

; FAC = ln FAC.  x = m 2^e, m from 1/sqrt 2 to sqrt 2, so ln x = e ln 2 +
; ln m, and ln m = ln((1 + z) / (1 - z)) with z = (m - 1) / (m + 1).
; An x of 0 or less is an illegal quantity error.  MEXPN is e.  Uses FX
; and FT.
LOGF:           lda     M1
                bmi     LFCERR          ; (x < 0)
                lda     X1
                beq     LFCERR          ; (x = 0)
                sec
                sbc     #$80
                sta     MEXPN           ; e, for m from 1 to 2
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
                dec     X1              ; (m / 2, and e + 1)
                inc     MEXPN
@z:             jsr     STFX            ; FX = m
                lda     #<ONE           ; z = (m - 1) / (m + 1)
                jsr     RATIO
                lda     #<LOGC
                ldx     #NLOGC
                jsr     ODDPOLY         ; ln m
                jsr     STFT
                lda     MEXPN
                jsr     BYTEFAC
                lda     #<LN2
                jsr     FMULA           ; e ln 2
                lda     #<FT
                jmp     FADDA           ; + ln m

; math.exp(x): e to the x.
MEXP:           jsr     NUMARG
                jsr     EXPF
                bra     MVAL2
; FAC = e^FAC = 2^t, t = FAC log2 e: 2^f, f the fraction of t, from 0 to
; 1, with the whole part of t added to the exponent.  (Not with TRUNC and
; FACINT: FACINT takes -1, whose exponent is $7F, as a fraction.)
; Works on |t|, with n its whole part (MEXPN) and f the rest; for a
; negative t, 2^t = 2^(-n - 1) 2^(1 - f) (or 2^-n if f is 0), so f stays
; from 0 to 1.  |t| of 128 or more, or a result whose exponent doesn't
; fit, is an overflow error if t is positive, and 0 if it is negative.
; Uses FT.
EXPF:           lda     #<LOG2E
                jsr     FMULA           ; t
                jsr     FABS            ; |t|, and t's sign
                lda     X1              ; |t| >= 128: too big, or 0
                cmp     #$87
                bcs     @range
                jsr     STFT            ; FT = |t|
                lda     #0              ; n = the whole part of |t|
                ldx     X1
                cpx     #$80
                bcc     @frac           ; (|t| < 1: n = 0)
                jsr     TOINT           ; (M1 + 2: the integer's low
                lda     M1 + 2          ; byte, all of it below 128)
@frac:          sta     MEXPN           ; f = |t| - n, 0 to 1
                jsr     BYTEFAC
                lda     #<FT
                jsr     FSUBA
                bit     ASIGN           ; t < 0: -n, or -n - 1 and 1 - f
                bpl     @poly
                lda     MEXPN
                eor     #$FF            ; (-n - 1)
                sta     MEXPN
                lda     X1
                beq     @whole          ; (f is 0)
                lda     #<ONE
                jsr     FSUBA           ; 1 - f
                bra     @poly
@whole:         inc     MEXPN           ; (-n)
@poly:          lda     #<EXPC          ; 2^f, 1 to 2
                ldx     #NEXPC
                jsr     POLY
                lda     MEXPN            ; the exponent + n
                bpl     @up
                clc                     ; (a negative n: no carry out is
                adc     X1              ; below the smallest float, and
                bcc     @zero           ; an exponent of 0 is 0 too)
                beq     @zero
                sta     X1
                rts
@up:            clc
                adc     X1
                bcs     @ovfl           ; (past the largest float)
                sta     X1
                rts
@range:         bit     ASIGN
                bpl     @ovfl
@zero:          jmp     ZEROF           ; (FAC = 0)
@ovfl:          jmp     OVFL            ; (an overflow error)

MFCERR2:        jmp     FCERR           ; (for branches)

; math.mod(a, b): a - b * floor(a / b), the remainder with b's sign (as
; Python's %), which the language's % (taken out for room) wasn't: it had
; a's.  A b of 0 is a division by zero error (DIVIDE).
; (floor is the ROM's FLOOR, on the value a / b: FLOORR0.)  Uses FX
; and FT.
MMOD:           jsr     NUMARG          ; FX = a
                jsr     STFX
                jsr     ARG1FAC         ; FT = b
                jsr     STFT
                lda     #<FX            ; a / b
                jsr     FDIVA
                jsr     FAC2VAL         ; (R0 = it, for FLOOR)
                jsr     FLOORR0
                jsr     VAL2FAC
                lda     #<FT            ; b * floor(a / b)
                jsr     FMULA
                lda     #<FX            ; a - that
                jsr     FSUBA
                jmp     FAC2VAL

; math.pow(x, y): x to the y.  A whole y (an integer) multiplies, so the
; result is exact when it can be; otherwise exp(y ln x), with x > 0.
; (A whole y is any y that is an integer value, tag $00 or $FF: a float
; is never a whole number in the integer range, as FAC2VAL makes those
; integers.  A float y with x = 0 gives 0 if y > 0, and is an illegal
; quantity error if y < 0; with x < 0 it is an illegal quantity error,
; from LOGF.  A whole y works by squaring: x^|y| from the bits of |y|,
; then 1 / that for a negative y, so 0 to a negative whole y is a
; division by zero error.  |y| is worked out in 24 bits, the tag being
; the top byte, as y = -65536 has 65536 for its size.)
MPOW:           lda     #1
                jsr     GETARG          ; R1 = y
                lda     R1              ; (an integer's tag: $00 or $FF,
                inc     a               ; which this makes 1 or 0)
                cmp     #2
                bcc     @int
                jsr     NUMARG          ; x
                lda     X1
                bne     @log            ; (x isn't 0)
                jsr     ARG1FAC         ; 0 to a positive y is 0
                lda     M1
                bmi     MFCERR2         ; (y < 0)
                rts                     ; (R0 is x, 0, from NUMARG: a
                                        ; float is never 0)
@log:           jsr     LOGF            ; ln x (x > 0)
                jsr     STFT
                jsr     ARG1FAC         ; y
                lda     #<FT
                jsr     FMULA           ; y ln x
                jsr     EXPF
                bra     @val
@int:           lda     R1 + 1          ; PN = y (3 bytes, the tag
                sta     PN              ; the top one)
                lda     R1 + 2
                sta     PN + 1
                lda     R1
                sta     PN + 2
                sta     ASIGN           ; (y's sign)
                bpl     @abs
                sec                     ; (negative: PN = 0 - y, in 24
                ldx     #<-3            ; bits: the top byte becomes 1
@neg:           lda     #0              ; for -65536, and 0 for the rest;
                sbc     PN - <-3,x      ; X from -3 to -1, as PN + 3 -
                sta     PN - <-3,x      ; 256 + X is PN to PN + 2)
                inx
                bne     @neg
@abs:           jsr     NUMARG          ; FX = x
                jsr     STFX
                lda     #<ONE           ; FT = 1
                jsr     LDFA
                jsr     STFT
@bit:           lsr     PN + 2          ; for each bit of |y|, from the
                ror     PN + 1          ; lowest: FT *= FX if it is set,
                ror     PN
                bcc     @sq             ; then FX *= FX if there are more
                jsr     LDFX
                lda     #<FT
                jsr     FMULA
                jsr     STFT
@sq:            lda     PN
                ora     PN + 1
                ora     PN + 2
                beq     @done           ; (no more bits)
                jsr     LDFX
                jsr     FMULFX
                jsr     STFX
                bra     @bit
@done:          lda     #<FT
                jsr     LDFA
                bit     ASIGN           ; a negative y: 1 / x^|y|
                bpl     @val
                lda     #<ONE
                jsr     FDIVA
@val:           jmp     FAC2VAL


; Scratch bytes.
PP:             .byte   0               ; POLY: the next coefficient (low),
PN:             .res    3               ; and how many are left (pow: |y|,
                                        ; 3 bytes)
MEXPN:           .byte   0               ; log's exponent, exp's whole part
ASIGN:          .byte   0               ; atn: x's sign (pow: y's; exp: t's),
AINV:           .byte   0               ; whether |x| > 1,
AOFS:           .byte   0               ; and whether it is above tan(pi/12)
