; Values: the value stack, the heap, numbers, strings, the operators and
; printing values.

; ---------------------------------------------------------------------------
; The value stack.

; Push R0.
PUSH:           lda     VSP
                sec
                sbc     #3
                sta     VSP
                bcs     @1
                dec     VSP + 1
@1:             cmp     HEAPNX          ; mustn't run into the heap
                lda     VSP + 1
                sbc     HEAPNX + 1
                bcs     @ok
                jmp     MEMERR
@ok:            ldy     #2
@copy:          lda     R0,y
                sta     (VSP),y
                dey
                bpl     @copy
                rts

; Pop into R0.
POP:            jsr     PEEK
                lda     #3
; Drop A bytes from the value stack.
DROP:           clc
                adc     VSP
                sta     VSP
                bcc     @1
                inc     VSP + 1
@1:             rts

; R0 = the value on top of the value stack, or (PEEKY) the one whose last
; byte is Y bytes from the top.
PEEK:           ldy     #2
PEEKY:          ldx     #2
@copy:          lda     (VSP),y
                sta     R0,x
                dey
                dex
                bpl     @copy
                rts

; Copy the register at X to the one at Y.
MOVR:           lda     0,x
                sta     a:0,y
                lda     1,x
                sta     a:1,y
                lda     2,x
                sta     a:2,y
                rts

; ---------------------------------------------------------------------------
; The heap.  Step 1 has no collector: allocation just moves HEAPNX up.

; Allocate A (low), X (high) bytes; their address is in PTR1.
ALLOC:          ldy     HEAPNX
                sty     PTR1
                ldy     HEAPNX + 1
                sty     PTR1 + 1
                clc
                adc     HEAPNX
                sta     HEAPNX
                txa
                adc     HEAPNX + 1
                sta     HEAPNX + 1
                bcs     MEMERR
                lda     VSP             ; mustn't run into the value stack
                cmp     HEAPNX
                lda     VSP + 1
                sbc     HEAPNX + 1
                bcc     MEMERR
                rts
MEMERR:         ldx     #ERRMEM
                jmp     ERROR

; Allocate an object of type A and size T0 (low), T1 (high), with its
; header; it is at PTR1.  Returns the type in A.
ALLOCH:         pha
                lda     T0
                ldx     T1
                jsr     ALLOC
                pla
; Write a heap header at PTR1: type A, size T0 (low), T1 (high).  Keeps A.
SETHDR:         sta     (PTR1)
                pha
                ldy     #1
                lda     T0
                sta     (PTR1),y
                iny
                lda     T1
                sta     (PTR1),y
                pla
                rts

; ---------------------------------------------------------------------------
; Checking types.

; R0 must be a boolean; return its payload (C_FALSE or C_TRUE) in A.
BOOLR0:         lda     R0
                cmp     #TG_CONST
                bne     @bad
                lda     R0 + 1
                cmp     #C_FALSE
                beq     @ok
                cmp     #C_TRUE
                beq     @ok
@bad:           jmp     TYPERR
@ok:            rts

; R0 must be an integer; make it the unsigned 16-bit integer with the
; same low 16 bits.
INTR0:          ldx     #R0
; The same for the register at X.
INTX:           lda     0,x
                beq     @ok
                cmp     #$FF
                bne     @bad
                stz     0,x
@ok:            rts
@bad:           jmp     TYPERR

; C clear if both R0 and R1 are integers.
BOTHINT:        lda     R0
                beq     @r1
                cmp     #$FF
                bne     @no
@r1:            lda     R1
                beq     @yes
                cmp     #$FF
                bne     @no
@yes:           clc
                rts
@no:            sec
                rts

; C clear if the tag in A is a number.
ISNUM:          cmp     #0
                beq     @yes
                cmp     #$FF
                beq     @yes
                cmp     #TG_FLOAT
                beq     @yes
                sec
                rts
@yes:           clc
                rts

; C clear if both R0 and R1 are numbers.
BOTHNUM:        lda     R0
                jsr     ISNUM
                bcs     @no
                lda     R1
                jmp     ISNUM
@no:            rts

; ---------------------------------------------------------------------------
; Numbers.

; R0 holds a 24-bit result; if it is outside the integer range, make it a
; float.
INTCHK:         lda     R0
                beq     @ok
                cmp     #$FF
                beq     @ok
                ldx     #R0
                jsr     INT2FAC
                jmp     FAC2VAL
@ok:            rts

; Load the number in the register at X (R0 or R1) into the FAC.
VAL2FAC:        lda     0,x
                beq     INT2FAC
                cmp     #$FF
                beq     INT2FAC
                cmp     #TG_FLOAT
                bne     @bad
                lda     1,x             ; the float is after the header
                clc
                adc     #HDRLEN
                pha
                lda     2,x
                adc     #0
                tay
                pla
                jmp     MOVFM
@bad:           jmp     TYPERR

; Load the 24-bit integer in the register at X into the FAC.
INT2FAC:        lda     0,x
                sta     FACHO
                lda     2,x
                sta     FACMOH
                lda     1,x
                sta     FACMO
                stz     FACLO
                lda     FACHO           ; C set if positive
                eor     #$FF
                rol     a
                lda     #0
                ldx     #$98            ; the integer is in the top 24 bits
                jmp     FLOATB

; Make the FAC a value in R0: an integer if it is a whole number in the
; integer range, otherwise a new float on the heap.
FAC2VAL:        jsr     FACINT
                bcc     @float
                lda     IV + 2
                sta     R0
                lda     IV
                sta     R0 + 1
                lda     IV + 1
                sta     R0 + 2
                rts
@float:         lda     #HDRLEN + 5
                sta     T0
                stz     T1
                lda     #TG_FLOAT
                jsr     ALLOCH
                sta     R0
                lda     PTR1
                sta     R0 + 1
                clc
                adc     #HDRLEN
                tax
                lda     PTR1 + 1
                sta     R0 + 2
                adc     #0
                tay
                jmp     MOVMF

; C set if the FAC holds a whole number from -65536 to 65535, which is
; then in IV (low, high, top) as a 24-bit integer.  Rounds the FAC.
FACINT:         jsr     ROUND
                stz     FACOV
                lda     FACEXP
                bne     @nonzero
                stz     IV
                stz     IV + 1
                stz     IV + 2
                sec
                rts
@nonzero:       cmp     #$81            ; less than 1?
                bcc     @no
                cmp     #$92            ; 2^17 or more?
                bcs     @no
                sbc     #$80 - 1        ; (C clear) bits before the point
                tax
                ldy     #3
@copy:          lda     FACHO,y
                sta     MANT,y
                dey
                bpl     @copy
                stz     IV
                stz     IV + 1
                stz     IV + 2
@shift:         asl     MANT + 3        ; integer part into IV
                rol     MANT + 2
                rol     MANT + 1
                rol     MANT
                rol     IV
                rol     IV + 1
                rol     IV + 2
                dex
                bne     @shift
                lda     MANT            ; any fraction left?
                ora     MANT + 1
                ora     MANT + 2
                ora     MANT + 3
                bne     @no
                lda     FACSGN
                bmi     @neg
                lda     IV + 2          ; up to 65535
                bne     @no
                sec
                rts
@neg:           lda     IV + 2          ; down to -65536
                beq     @negok
                cmp     #1
                bne     @no
                lda     IV
                ora     IV + 1
                bne     @no
@negok:         sec
                lda     #0
                sbc     IV
                sta     IV
                lda     #0
                sbc     IV + 1
                sta     IV + 1
                lda     #0
                sbc     IV + 2
                sta     IV + 2
                sec
                rts
@no:            clc
                rts

; Do a floating-point operation on R0 and R1: X is 0 (+), 2 (-), 4 (*)
; or 6 (/).  The result goes in R0.
FLOATOP:        phx
                jsr     LEFTRIGHT
                plx
                jsr     @call
                jmp     FAC2VAL
@call:          lda     #<TMPF
                ldy     #>TMPF
                jmp     (FOPTAB,x)
FOPTAB:         .word   FADD, FSUB, FMULT, FDIV

; Left operand (R0) packed in TMPF, right operand (R1) in the FAC.
LEFTRIGHT:      ldx     #R0
                jsr     VAL2FAC
                ldx     #<TMPF
                ldy     #>TMPF
                jsr     MOVMF
                ldx     #R1
                jmp     VAL2FAC

; ---------------------------------------------------------------------------
; Strings.  A view of a string is a pointer and a 16-bit length: SA and
; SAL, or SB and SBL (SB - SA = 4).

; Point SA/SAL (Y = 0) or SB/SBL (Y = 4) at the characters of the string
; in the register at X.  C set if it isn't a string.  X becomes Y.
VIEW:           lda     0,x
                cmp     #TG_STR0
                bcc     @no
                cmp     #TG_CONST
                bcs     @heap
                sbc     #TG_STR0 - 1    ; (C clear) inline: length
                sta     SAL,y
                lda     #0
                sta     SAL + 1,y
                sta     SA + 1,y
                inx                     ; characters are in the register
                txa
                sta     SA,y
                clc
                rts
@heap:          cmp     #TG_STR
                beq     @str
                cmp     #TG_NAME        ; (laid out like a short string)
                beq     @str
                cmp     #TG_LSTR
                bne     @no
@str:           lda     1,x
                sta     PTR2
                lda     2,x
                sta     PTR2 + 1
                lda     0,x
                phy
                plx                     ; X = which view
                ldy     #HDRLEN
                cmp     #TG_LSTR        ; C set: a long string
                lda     (PTR2),y        ; length
                sta     SAL,x
                lda     #0
                bcc     @short
                iny
                lda     (PTR2),y
@short:         sta     SAL + 1,x
                iny                     ; the characters follow
                tya
                clc
                adc     PTR2
                sta     SA,x
                lda     PTR2 + 1
                adc     #0
                sta     SA + 1,x
                clc
                rts
@no:            sec
                rts

; The next character of view X (0 for SA, 4 for SB) in A, moving the view
; on.  C set if there are none left.  Keeps X.
GETCH:          lda     SAL,x
                ora     SAL + 1,x
                sec
                beq     @end
                lda     SAL,x
                bne     @1
                dec     SAL + 1,x
@1:             dec     SAL,x
                lda     (SA,x)
                inc     SA,x
                bne     @2
                inc     SA + 1,x
@2:             clc
@end:           rts

; Copy the rest of view X to PTR2, moving PTR2 on.
COPYV:          jsr     GETCH
                bcs     @done
                sta     (PTR2)
                inc     PTR2
                bne     COPYV
                inc     PTR2 + 1
                bra     COPYV
@done:          rts

; Make a string value in R0 from the view SA.
MKSTR:          stz     SBL
                stz     SBL + 1
; R0 = the strings at SA and SB, one after the other.  The result is built
; in IV or on the heap before R0 is changed, since the views may point
; into R0 and R1.
CONCAT:         lda     SAL
                clc
                adc     SBL
                sta     CNT
                lda     SAL + 1
                adc     SBL + 1
                sta     CNT + 1
                bcs     @long
                bne     @heap
                lda     CNT
                cmp     #3
                bcs     @heap
                adc     #TG_STR0        ; (C clear) inline
                sta     IV
                stz     IV + 1
                stz     IV + 2
                lda     #IV + 1
                sta     PTR2
                stz     PTR2 + 1
                jsr     COPYAB
                ldx     #2
@r0:            lda     IV,x
                sta     R0,x
                dex
                bpl     @r0
                rts
@heap:          jsr     NEWSTR
                jsr     COPYAB
                lda     (PTR1)
                jmp     SETR0
@long:          ldx     #ERRLONG
                jmp     ERROR

COPYAB:         ldx     #0
                jsr     COPYV
                ldx     #SB - SA
                bra     COPYV

; Allocate a heap string of CNT characters (3 or more).  PTR1 is the
; object, and PTR2 is where the characters go.
NEWSTR:         lda     CNT + 1
                bne     @long
                lda     CNT
                clc
                adc     #HDRLEN + 1
                sta     T0
                lda     #0
                adc     #0
                sta     T1
                lda     #TG_STR
                jsr     ALLOCH
                ldy     #HDRLEN
                lda     CNT
                sta     (PTR1),y
                lda     #HDRLEN + 1
                bra     @chars
@mem:           jmp     MEMERR
@long:          lda     CNT
                clc
                adc     #HDRLEN + 2
                sta     T0
                lda     CNT + 1
                adc     #0
                sta     T1
                bcs     @mem
                lda     #TG_LSTR
                jsr     ALLOCH
                ldy     #HDRLEN
                lda     CNT
                sta     (PTR1),y
                iny
                lda     CNT + 1
                sta     (PTR1),y
                lda     #HDRLEN + 2
@chars:         ldx     PTR1
                stx     PTR2
                ldx     PTR1 + 1
                stx     PTR2 + 1
; Add A to PTR2.
ADDP2:          clc
                adc     PTR2
                sta     PTR2
                bcc     @1
                inc     PTR2 + 1
@1:             rts

; Point R0 at the heap object at PTR1, with tag A.
SETR0:          sta     R0
                lda     PTR1
                sta     R0 + 1
                lda     PTR1 + 1
                sta     R0 + 2
                rts

; R0 = the integer A (low), X (high), 0-65535.
SETINT:         stz     R0
                sta     R0 + 1
                stx     R0 + 2
                rts
