; Values: the value stack, the heap, numbers, strings, the operators and
; printing values.

; ---------------------------------------------------------------------------
; The value stack.

; Push R0.
PUSH:           lda     #3
                jsr     VALLOC
                ldy     #2
@copy:          lda     R0,y
                sta     (VSP),y
                dey
                bpl     @copy
                rts

; Make room for A bytes on the value stack.  Keeps X.
VALLOC:         eor     #$FF            ; VSP - A
                sec
                adc     VSP
                sta     VSP
                bcs     @1
                dec     VSP + 1
@1:             cmp     HEAPNX          ; mustn't run into the heap
                lda     VSP + 1
                sbc     HEAPNX + 1
                bcc     MEMERR
                rts
MEMERR:         ldx     #ERRMEM
                jmp     ERROR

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

; R0 = the value under the NARGS values on top of the value stack.
PEEKN:          jsr     NARGY
                bra     PEEKY
; A and Y = where that value's last byte is, 3 * NARGS + 2, with C clear.
; (NARGS is small: no carry from the ASL or the ADCs.)
NARGY:          lda     NARGS
                asl     a
                adc     NARGS
                adc     #2
                tay
                rts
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

; Copy a register to R0 (ENVTOR0, IVTOR0, R2TOR0, R1TOR0), or the register
; at X to the one at Y (MOVR).
; (Each $2C reads an address $xxA2, where xx is the next register: not
; the I/O page.)
                .assert IV < $C0 && R2 < $C0 && R1 < $C0, error, "BIT of I/O"
ENVTOR0:        ldx     #ENV
                .byte   $2C             ; (each skips the next LDX)
IVTOR0:         ldx     #IV
                .byte   $2C
R2TOR0:         ldx     #R2
                .byte   $2C
R1TOR0:         ldx     #R1
                ldy     #R0
MOVR:           lda     0,x
                sta     a:0,y
                lda     1,x
                sta     a:1,y
                lda     2,x
                sta     a:2,y
                rts

; ---------------------------------------------------------------------------
; The heap: allocation moves HEAPNX up, or HEAPNX2 in the hi-res region
; when the main one is full, and when neither has room, the collector
; (gc.s) runs.  Anything that can allocate can move objects: see
; "Rules for the interpreter" in docs/values.md.

RESERVE         = $100                  ; kept free for the value stack

; Allocate an object of type A and size T0 (low), T1 (high), with its
; header and the rest zero (so its values are integers); it is at PTR1.
; Returns the type in A.  Keeps T0-T3 and PTR2 (which mustn't point into
; anything that can move: see gc.s).
ALLOCH:         pha
                jsr     @try
                bcc     @fits
                lda     #1              ; collect, with code blocks staying
                jsr     COLLECT
                jsr     @try
                bcs     MEMERR
@fits:          phx
                jsr     @here
                lda     #0
                tay
                ldx     T1              ; whole pages
                beq     @part
@page:          sta     (PTR1),y
                iny
                bne     @page
                inc     PTR1 + 1
                dex
                bne     @page
@part:          ldy     T0
                beq     @zeroed
@byte:          dey
                sta     (PTR1),y
                bne     @byte
@zeroed:        plx
                jsr     @here
                clc
                lda     T0
                adc     0,x
                sta     0,x
                lda     T1
                adc     1,x
                sta     1,x
                pla
                bra     SETHDR
@here:          lda     0,x             ; PTR1 = where it goes
                sta     PTR1
                lda     1,x
                sta     PTR1 + 1
                rts
@try:           jsr     FITS            ; C clear if it fits, with X the
                bcs     @hires          ; region's next free byte
                ldx     #HEAPNX
                rts
@hires:         lda     HEAPNX2         ; (it must end by HEAPLO)
                clc
                adc     T0
                tax
                lda     HEAPNX2 + 1
                adc     T1
                bcs     @rts
                cpx     #1
                sbc     #>HEAPLO
                ldx     #HEAPNX2
@rts:           rts
; C clear if T0, T1 more bytes fit in the heap, leaving RESERVE for the
; value stack.
FITS:           lda     HEAPNX
                clc
                adc     T0
                tax
                lda     HEAPNX + 1
                adc     T1
                bcs     @rts
                adc     #>RESERVE
                bcs     @rts
                cpx     VSP
                sbc     VSP + 1
@rts:           rts

; Collect garbage, with the internal $Cxxx ROM switched in.  A nonzero:
; code blocks stay where they are (while a line runs), and the prompt
; collects again before the next line.  Keeps T0-T3.
COLLECT:        sta     GCPIN
                sta     GCFLAG          ; (the prompt's collection clears it)
                ldx     #3
@save:          lda     T0,x
                pha
                dex
                bpl     @save
                lda     RDCXROM
                pha
                sta     SETCXROM
                jsr     GC
                pla
                bmi     @in
                sta     CLRCXROM
@in:            ldx     #0
@rest:          pla
                sta     T0,x
                inx
                cpx     #4
                bne     @rest
                rts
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
                .assert C_TRUE = C_FALSE + 1 && C_FALSE = 1, error, "BOOLR0"
BOOLR0:         lda     R0
                cmp     #TG_CONST
                bne     TYPERR2
                lda     R0 + 1
                dec     a
                cmp     #2
                bcs     TYPERR2
                inc     a
                rts

; R0 must be an integer; make it the unsigned 16-bit integer with the
; same low 16 bits.
INTR0:          ldx     #R0
; The same for the register at X.
INTX:           lda     0,x
                beq     @ok
                cmp     #$FF
                bne     TYPERR2
                stz     0,x
@ok:            rts
TYPERR2:        jmp     TYPERR

; C clear if both R0 and R1 are integers.
BOTHINT:        lda     R0
                jsr     ISINT
                bcs     ISRTS
                lda     R1
                bra     ISINT

; C clear if the tag in A is a number (ISINT: an integer, 0 or $FF).
; Keeps X and Y.
ISNUM:          cmp     #TG_FLOAT
                bne     ISINT
                lda     #0
ISINT:          cmp     #$FF            ; ($FF + C is 0)
                adc     #0
                cmp     #1
ISRTS:          rts

; C clear if both R0 and R1 are numbers.
BOTHNUM:        lda     R0
                jsr     ISNUM
                bcs     ISRTS
                lda     R1
                bra     ISNUM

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
                bra     FAC2VAL
@ok:            rts

; Load the number in the register at X (R0 or R1) into the FAC.
VAL2FAC:        lda     0,x
                beq     @int
                cmp     #$FF
                beq     @int
                cmp     #TG_FLOAT
                bne     TYPERR2
                jsr     PAYLD           ; the float is after the header
                jmp     MOVFM
@int:           jmp     INT2FAC

; A (low), Y = where the payload of the object that the register at X
; points to starts, after its header.
PAYLD:          lda     1,x
                clc
                adc     #HDRLEN
                pha
                lda     2,x
                adc     #0
                tay
                pla
                rts

; Make the FAC a value in R0: an integer if it is a whole number in the
; integer range, otherwise a new float on the heap.
FAC2VAL:        jsr     FACINT
                bcc     @float
                jmp     IVTOR0
@float:         lda     #HDRLEN + 4
                sta     T0
                stz     T1
                lda     #TG_FLOAT
                jsr     ALLOCR0
                ldx     #R0
                jsr     PAYLD
                tax
                jmp     MOVMF

; Do a floating-point operation on R0 and R1: X is 0 (+), 2 (-), 4 (*)
; or 6 (/).  The result goes in R0.
FLOATOP:        phx
                jsr     LEFTRIGHT
                plx
                jsr     @call
                bra     FAC2VAL
@call:          jmp     (FOPTAB,x)
FOPTAB:         .word   WFADD, WFSUB, WFMUL, DIVIDE

; Left operand (R0) in the ARG and in TMPF, right operand (R1) in the FAC.
LEFTRIGHT:      ldx     #R0
                jsr     VAL2FAC
                ldx     #TMPF
                jsr     MOVMFZ
                ldx     #R1
                jsr     VAL2FAC
                lda     #TMPF
                jmp     LOADZ

; ---------------------------------------------------------------------------
; Strings.  A view of a string is a pointer and a 16-bit length: SA and
; SAL, or SB and SBL (SB - SA = 4).

; Point SA/SAL (Y = 0) or SB/SBL (Y = 4) at the characters of the string
; in the register at X (VIEWR0: SA at R0).  C set if it isn't a string.
; X becomes Y.
VIEWR0:         ldx     #R0
                ldy     #0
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
; on.  C set if there are none left.  Keeps X.  (GETCH0: view SA.)
GETCH0:         ldx     #0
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

; Copy the rest of view X (COPYV0: SA) to PTR2, moving PTR2 on.
COPYV0:         ldx     #0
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
                jmp     IVTOR0
@heap:          jsr     NEWSTR
                jsr     COPYAB
                lda     (PTR1)
                bra     SETR0
@long:          jmp     LONGERR

COPYAB:         jsr     COPYV0
                ldx     #SB - SA
                bra     COPYV

; Allocate a heap string of CNT characters (3 or more).  PTR1 is the
; object, and PTR2 is where the characters go.
; A short string has a 1-byte length and a long one 2; the high byte
; written for a short one is overwritten by its characters.
NEWSTR:         ldy     #TG_STR
                ldx     #HDRLEN + 1     ; where the characters go
                lda     CNT + 1
                beq     @short
                ldy     #TG_LSTR
                inx
@short:         phx
                phy
                txa
                clc
                adc     CNT
                sta     T0
                lda     CNT + 1
                adc     #0
                sta     T1
                bcc     @fits
                jmp     MEMERR
@fits:          pla
                jsr     ALLOCH
                ldy     #HDRLEN
                lda     CNT
                sta     (PTR1),y
                iny
                lda     CNT + 1
                sta     (PTR1),y
                pla
                ldx     PTR1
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

; Point R0 at the heap object at PTR1, with tag A (ALLOCR0: a new one,
; from ALLOCH).
ALLOCR0:        jsr     ALLOCH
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
