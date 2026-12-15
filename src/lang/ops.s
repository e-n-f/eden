; The binary operators (left operand in R0, right in R1, result in R0),
; and printing values.

; ---------------------------------------------------------------------------
; Arithmetic.

OPADD:          jsr     BOTHINT
                bcs     @notint
                clc
                lda     R0 + 1
                adc     R1 + 1
                sta     R0 + 1
                lda     R0 + 2
                adc     R1 + 2
                sta     R0 + 2
                lda     R0
                adc     R1
                sta     R0
                jmp     INTCHK
@notint:        ldx     #R0             ; two strings?
                ldy     #0
                jsr     VIEW
                bcs     @num
                ldx     #R1
                ldy     #SB - SA
                jsr     VIEW
                bcs     @num
                jmp     CONCAT
@num:           ldx     #0
                bra     NUMOP

OPSUB:          jsr     BOTHINT
                bcs     @notint
                sec
                lda     R0 + 1
                sbc     R1 + 1
                sta     R0 + 1
                lda     R0 + 2
                sbc     R1 + 2
                sta     R0 + 2
                lda     R0
                sbc     R1
                sta     R0
                jmp     INTCHK
@notint:        ldx     #2
                bra     NUMOP

OPMUL:          ldx     #4
                bra     NUMOP
OPDIV:          ldx     #6

; A floating-point operation (X as for FLOATOP), if both are numbers.
NUMOP:          phx
                jsr     BOTHNUM
                plx
                bcs     @bad
                jmp     FLOATOP
@bad:           jmp     TYPERR

; a % b: the remainder has the sign of a, as in JavaScript.
OPMOD:          jsr     BOTHINT
                bcc     @int
                jsr     BOTHNUM
                bcs     @bad
                ; floats: a - b * trunc(a / b)
                ldx     #R1
                jsr     VAL2FAC
                ldx     #<TMPF2
                ldy     #>TMPF2
                jsr     MOVMF           ; b
                jsr     LEFTRIGHT       ; a in TMPF, b in the FAC
                lda     #<TMPF
                ldy     #>TMPF
                jsr     FDIV            ; a / b
                lda     FACSGN          ; truncate towards zero
                pha
                stz     FACSGN
                jsr     INT
                pla
                sta     FACSGN
                lda     #<TMPF2
                ldy     #>TMPF2
                jsr     FMULT           ; b * trunc(a / b)
                lda     #<TMPF
                ldy     #>TMPF
                jsr     FSUB            ; a - that
                jmp     FAC2VAL
@bad:           jmp     TYPERR
@int:           lda     R1 + 1
                ora     R1 + 2
                ora     R1              ; (-65536 has a zero low part)
                bne     @nonzero
                ldx     #ERRDV0
                jmp     ERROR
@nonzero:       lda     R0              ; sign of the result
                pha
                ldx     #R0
                jsr     ABS24
                ldx     #R1
                jsr     ABS24
                stz     IV              ; remainder
                stz     IV + 1
                stz     IV + 2
                ldx     #24
@bit:           asl     R0 + 1          ; next bit of a into the remainder
                rol     R0 + 2
                rol     R0
                rol     IV
                rol     IV + 1
                rol     IV + 2
                lda     IV              ; remainder >= b?
                cmp     R1 + 1
                lda     IV + 1
                sbc     R1 + 2
                lda     IV + 2
                sbc     R1
                bcc     @next
                lda     IV              ; subtract b
                sbc     R1 + 1
                sta     IV
                lda     IV + 1
                sbc     R1 + 2
                sta     IV + 1
                lda     IV + 2
                sbc     R1
                sta     IV + 2
@next:          dex
                bne     @bit
                lda     IV
                sta     R0 + 1
                lda     IV + 1
                sta     R0 + 2
                stz     R0
                pla
                bpl     @done
                ldx     #R0
                jmp     NEG24
@done:          rts

; Make the 24-bit integer in the register at X its absolute value.
ABS24:          lda     0,x
                bpl     N24RTS
; Negate the 24-bit integer in the register at X.
NEG24:          sec
                lda     #0
                sbc     1,x
                sta     1,x
                lda     #0
                sbc     2,x
                sta     2,x
                lda     #0
                sbc     0,x
                sta     0,x
N24RTS:         rts

; ---------------------------------------------------------------------------
; Bitwise operators: on the low 16 bits of integers, giving 0-65535.

BITARGS:        jsr     INTR0
                ldx     #2
@copy:          lda     R0,x            ; check R1 using INTR0 on R0
                pha
                lda     R1,x
                sta     R0,x
                dex
                bpl     @copy
                jsr     INTR0
                ldx     #0
@back:          lda     R0,x
                sta     R1,x
                pla
                sta     R0,x
                inx
                cpx     #3
                bne     @back
                rts

OPBAND:         jsr     BITARGS
                lda     R0 + 1
                and     R1 + 1
                sta     R0 + 1
                lda     R0 + 2
                and     R1 + 2
                sta     R0 + 2
                rts

OPBOR:          jsr     BITARGS
                lda     R0 + 1
                ora     R1 + 1
                sta     R0 + 1
                lda     R0 + 2
                ora     R1 + 2
                sta     R0 + 2
                rts

OPBXOR:         jsr     BITARGS
                lda     R0 + 1
                eor     R1 + 1
                sta     R0 + 1
                lda     R0 + 2
                eor     R1 + 2
                sta     R0 + 2
                rts

; Shift counts of 16 or more give 0.
OPSHL:          jsr     SHCOUNT
                beq     @done
@loop:          asl     R0 + 1
                rol     R0 + 2
                dex
                bne     @loop
@done:          rts

OPSHR:          jsr     SHCOUNT
                beq     @done
@loop:          lsr     R0 + 2
                ror     R0 + 1
                dex
                bne     @loop
@done:          rts

; The shift count in X (Z set if 0).
SHCOUNT:        jsr     BITARGS
                lda     R1 + 2
                bne     @zero
                ldx     R1 + 1
                cpx     #16
                bcs     @zero
                cpx     #0
                rts
@zero:          stz     R0 + 1
                stz     R0 + 2
                ldx     #0
                rts

; ---------------------------------------------------------------------------
; Comparison.

; Compare R0 with R1 for <, >, <= and >=.  A is $FF if R0 < R1, 0 if they
; are equal, 1 if R0 > R1.  Both must be numbers, or both strings.
COMPARE:        jsr     BOTHINT
                bcs     @notint
                sec                     ; R0 - R1 can't overflow 24 bits
                lda     R0 + 1
                sbc     R1 + 1
                sta     T0
                lda     R0 + 2
                sbc     R1 + 2
                ora     T0
                sta     T0
                lda     R0
                sbc     R1
                bmi     @less
                ora     T0
                beq     @done
                lda     #1
@done:          rts
@less:          lda     #$FF
                rts
@notint:        jsr     BOTHNUM
                bcs     @strings
                jsr     LEFTRIGHT       ; floats
                lda     #<TMPF
                ldy     #>TMPF
                jsr     FCOMP           ; 1 if left < right, $FF if >
                eor     #$FF
                inc     a
                rts
@strings:       ldx     #R0
                ldy     #0
                jsr     VIEW
                bcs     @bad
                ldx     #R1
                ldy     #SB - SA
                jsr     VIEW
                bcs     @bad
                jmp     STRCMP
@bad:           jmp     TYPERR

; Compare the strings at SA and SB, giving A as for COMPARE.  Uses up
; the views.
STRCMP:         ldx     #0
                jsr     GETCH
                bcs     @aend
                sta     T0
                ldx     #SB - SA
                jsr     GETCH
                bcs     @more           ; b ended first: a > b
                cmp     T0
                beq     STRCMP
                bcs     @less           ; b's character is higher
@more:          lda     #1
                rts
@aend:          ldx     #SB - SA
                jsr     GETCH
                lda     #0
                bcs     @done           ; both ended: equal
@less:          lda     #$FF
@done:          rts

; Z set if R0 equals R1 for == and !=.  Numbers and strings compare by
; value.  Anything else is equal only to itself.  Values of different
; types are never equal; an integer and a float never are either, since
; numbers are canonical.
EQUAL:          lda     R0
                cmp     #TG_FLOAT
                bne     @notfloat
                cmp     R1
                bne     @done
                jsr     COMPARE
                cmp     #0
                rts
@notfloat:      ldx     #R0
                ldy     #0
                jsr     VIEW
                bcs     @same
                ldx     #R1
                ldy     #SB - SA
                jsr     VIEW
                bcs     @differ
                jsr     STRCMP
                cmp     #0
                rts
@same:          lda     R0
                cmp     R1
                bne     @done
                lda     R0 + 1
                cmp     R1 + 1
                bne     @done
                lda     R0 + 2
                cmp     R1 + 2
@done:          rts
@differ:        lda     #1              ; Z clear
                rts

OPEQ:           jsr     EQUAL
                beq     TRUE
FALSE:          lda     #C_FALSE
                jmp     ECONST
TRUE:           lda     #C_TRUE
                jmp     ECONST

OPNE:           jsr     EQUAL
                beq     FALSE
                bra     TRUE

OPLT:           jsr     COMPARE
                cmp     #$FF
                beq     TRUE
                bra     FALSE

OPGT:           jsr     COMPARE
                cmp     #1
                beq     TRUE
                bra     FALSE

OPLE:           jsr     COMPARE
                cmp     #1
                beq     FALSE
                bra     TRUE

OPGE:           jsr     COMPARE
                cmp     #$FF
                beq     FALSE
                bra     TRUE

; ---------------------------------------------------------------------------
; Printing values.

; Print R0 as it would be typed.
PRVAL:          tsx                     ; lists in lists
                cpx     #$50
                bcs     @room
                jmp     CPXERR
@room:          lda     R0
                jsr     ISNUM
                bcs     @notnum
                ldx     #R0
                jsr     VAL2FAC
                jsr     FOUT
                jmp     STROUT
@notnum:        ldx     #R0
                ldy     #0
                jsr     VIEW
                bcs     @notstr
                jmp     PRQSTR
@notstr:        lda     R0
                cmp     #TG_CONST
                bne     @other
                lda     R0 + 1
                beq     @null
                cmp     #C_FALSE
                beq     @false
                jmp     LTRUE
@false:         jmp     LFALSE
@null:          jmp     LNULL
@other:         cmp     #TG_LIST
                beq     PRLIST
                cmp     #TG_DICT
                beq     PRLIST
                lda     #'?'            ; (nothing else exists yet)
                jmp     PRCH

; Print the list or dict in R0: [a, b, …] or {k: v, …}.
PRLIST:         jsr     LISTINFO
                lda     #'['
                ldx     R0
                cpx     #TG_LIST
                beq     @open
                lda     #'{'
@open:          pha                     ; ('[' + 2 is ']', '{' + 2 is '}')
                jsr     PRCH
                stz     IDX
                stz     IDX + 1
@item:          lda     IDX             ; IDX < length?
                ldy     #L_LEN + 1
                cmp     (OBJ),y
                lda     IDX + 1
                iny
                sbc     (OBJ),y
                bcs     @end
                lda     IDX
                ora     IDX + 1
                beq     @first
                pla
                pha
                cmp     #'{'
                bne     @comma
                lda     IDX             ; a dict: key: value, …
                lsr     a
                bcc     @comma
                lda     #':'
                jsr     PRCH
                lda     #' '
                jsr     PRCH
                bra     @first
@comma:         jsr     COMMA
@first:         jsr     GETELEM
                lda     OBJ             ; the item may be a list too
                pha
                lda     OBJ + 1
                pha
                lda     IDX
                pha
                lda     IDX + 1
                pha
                jsr     PRVAL
                pla
                sta     IDX + 1
                pla
                sta     IDX
                pla
                sta     OBJ + 1
                pla
                sta     OBJ
                inc     IDX
                bne     @item
                inc     IDX + 1
                bra     @item
@end:           pla
                inc     a
                inc     a
                jmp     PRCH

; Print the SAL characters at SA in quotes, with escapes.
PRQSTR:         lda     #'"'
                jsr     PRCH
@loop:          ldx     #0
                jsr     GETCH
                bcs     @end
                ldx     #ESCEND - ESCTAB - 2
@esc:           cmp     ESCTAB + 1,x
                beq     @escape
                dex
                dex
                bpl     @esc
                cmp     #' '
                bcc     @hex
                cmp     #$7F
                bcs     @hex
                jsr     PRCH
                bra     @loop
@escape:        cpx     #2              ; \r is printed as \n
                beq     @loop0
                lda     #'\'
                jsr     PRCH
                lda     ESCTAB,x
                jsr     PRCH
                bra     @loop
@loop0:         ldx     #0
                bra     @escape
@hex:           pha
                lda     #'\'
                jsr     PRCH
                lda     #'x'
                jsr     PRCH
                pla
                jsr     PRBYTE
                bra     @loop
@end:           lda     #'"'
                jmp     PRCH
