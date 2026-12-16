; The binary operators (left operand in R0, right in R1, result in R0),
; and printing values.

; ---------------------------------------------------------------------------
; Arithmetic.

OPADD:          jsr     BOTHINT
                bcs     ADDSTR
ADDINT:         clc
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
ADDSTR:         jsr     VIEW2           ; two strings?
                bcs     @num
                jmp     CONCAT
@num:           ldx     #0
                bra     NUMOP

OPSUB:          jsr     BOTHINT
                bcs     @notint
                ldx     #R1             ; a + -b (in 24 bits, -b fits)
                jsr     NEG24
                bra     ADDINT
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

; a % b: a - b * trunc(a / b), so the remainder has the sign of a, as in
; JavaScript.  Integers go this way too: the division gives an exact
; quotient when there is one.
OPMOD:          jsr     BOTHNUM
                bcs     @bad
                jsr     LEFTRIGHT       ; a in the ARG and TMPF, b in the FAC
                ldx     #TMPF2
                jsr     MOVMFZ          ; b
                jsr     DIVIDE          ; a / b
                jsr     TRUNC
                lda     #TMPF2
                jsr     LOADZ
                jsr     WFMUL           ; b * trunc(a / b)
                lda     #TMPF
                jsr     LOADZ
                jsr     WFSUB           ; a - that
                jmp     FAC2VAL
@bad:           jmp     TYPERR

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
                rts

; ---------------------------------------------------------------------------
; Bitwise operators: on the low 16 bits of integers, giving 0-65535.

BITARGS:        jsr     INTR0
                ldx     #R1
                jmp     INTX

OPBAND:         jsr     BITARGS
                ldx     #1
@loop:          lda     R0 + 1,x
                and     R1 + 1,x
                sta     R0 + 1,x
                dex
                bpl     @loop
                rts

OPBOR:          jsr     BITARGS
                ldx     #1
@loop:          lda     R0 + 1,x
                ora     R1 + 1,x
                sta     R0 + 1,x
                dex
                bpl     @loop
                rts

OPBXOR:         jsr     BITARGS
                ldx     #1
@loop:          lda     R0 + 1,x
                eor     R1 + 1,x
                sta     R0 + 1,x
                dex
                bpl     @loop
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
                txa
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
                jsr     WFSUB           ; left - right
                lda     X1
                beq     @done           ; (A = 0)
                lda     M1
                bmi     @less
                lda     #1
                rts
@strings:       jsr     VIEW2
                bcc     STRCMP
                jmp     TYPERR

; SA = the string R0 and SB = the string R1.  C set if either isn't one.
VIEW2:          ldx     #R0
                ldy     #0
                jsr     VIEW
                bcs     @rts
                ldx     #R1
                ldy     #SB - SA
                jmp     VIEW
@rts:           rts

; Compare the strings at SA and SB, giving A as for COMPARE.  Uses up
; the views.
STRCMP:         jsr     GETCH0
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
; (COMPARE and STRCMP set Z from A.)  A string is only ever equal to
; another string, so if R0 is one and R1 isn't, their tags differ.
EQUAL:          lda     R0
                cmp     #TG_FLOAT
                bne     @notfloat
                cmp     R1
                bne     @done
                jmp     COMPARE
@notfloat:      jsr     VIEW2
                bcc     STRCMP
@same:          lda     R0
                cmp     R1
                bne     @done
                lda     R0 + 1
                cmp     R1 + 1
                bne     @done
                lda     R0 + 2
                cmp     R1 + 2
@done:          rts

OPEQ:           jsr     EQUAL
                beq     TRUE
FALSE:          lda     #C_FALSE
                .byte   $2C             ; (skip the LDA)
TRUE:           lda     #C_TRUE
                jmp     ECONST

OPNE:           jsr     EQUAL
                beq     FALSE
                bra     TRUE

; <, >, <= and >=: a bit for each result of COMPARE that makes them true
; (1: less, 2: equal, 4: greater).
OPLT:           lda     #1
                .byte   $2C             ; (each skips the next LDA)
OPGT:           lda     #4
                .byte   $2C
OPLE:           lda     #3
                .byte   $2C
OPGE:           lda     #6
                pha
                jsr     COMPARE         ; $FF, 0 or 1
                tax
                inx
                pla
@bit:           lsr     a               ; shift out bit X
                dex
                bpl     @bit
                bcs     TRUE
                bra     FALSE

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
                lda     R0 + 1          ; as its keyword
                eor     #N_NULL ^ C_NULL
                jmp     PRKW
@other:         cmp     #TG_LIST
                beq     PRLIST
                cmp     #TG_DICT
                beq     PRLIST
                jmp     PRFN            ; a function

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
                jsr     PRCHSP
                bra     @first
@comma:         jsr     COMMA
@first:         jsr     GETELEM
                .assert OBJ = IDX + 2, error, "PRLIST saves IDX and OBJ as 4 bytes"
                ldx     #3              ; the item may be a list too:
@save:          lda     IDX,x           ; save IDX and OBJ
                pha
                dex
                bpl     @save
                jsr     PRVAL
                ldx     #$FC
@rest:          pla
                sta     IDX + 4,x       ; (wraps in zero page)
                inx
                bne     @rest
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
@loop:          jsr     GETCH0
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
