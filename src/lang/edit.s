; The editor (docs/reference.md): each entry at the prompt is edited on
; the screen (EGETLN).  Return on its last row parses it from its rows
; (ENEXTL), and runs it; if a bracket is still open at the end, the
; parser comes back here for another row.
;
; The text is what is on the screen, from row ETOPR to ELAST: each row
; is a line, with '>' (the first) or '+' in column 0 and up to 39
; characters after it.  CH and CV are the cursor.  This takes 40 columns.
; The last row stays above the bottom one, so that the return before
; the entry runs doesn't scroll it.

EMAXW   = 39                            ; characters in a row
SP      = ' ' | $80                     ; a space on the screen
BASL    = $28
BASH    = $29
BAS2L   = $2A
BAS2H   = $2B
CV      = $25
BASCALC = $FBC1                         ; BASL for row A
VTAB    = $FC22                         ; BASL for row CV
RDKEY   = $FD0C
SCROLL  = $FC70
CLREOP  = $FC42
BELL    = $FF3A
PCL     = $3A
PCH     = $3B
PRYX2   = $FD96

; A branch to another segment (the segments here are next to each other
; in the ROM, but ca65 can't tell): the opcode, then the offset, which the
; linker checks.
.macro  XB      op, target
                .byte   op
                .assert target - * - 1 >= -128 && target - * - 1 <= 127, error, "XB: branch out of range"
                .byte   <(target - * - 1)
.endmacro
XBEQ    = $F0
XBNE    = $D0
XBCC    = $90
XBCS    = $B0
XBRA    = $80

        .segment "LANGD1"

; The editing loop.  (RDKEY gives the key with its high bit set.)  The
; handlers are in LANGD1B, in an order that keeps them in reach.
EDLOOP:         jsr     VTAB            ; (BASL is the cursor's row)
                jsr     RDKEY
                cmp     #$95
                XB      XBEQ, EKRIGHT
                cmp     #$8D
                XB      XBEQ, EKRET
                cmp     #$8B
                XB      XBEQ, EKUP
                cmp     #$8A
                XB      XBEQ, EKDOWN
                cmp     #$FF
                beq     @left
                cmp     #$88
@left:          XB      XBEQ, EKLEFT
                cmp     #SP
                XB      XBCS, EKINS
                cmp     #$98            ; Ctrl-X
                beq     @x
                cmp     #$85            ; Ctrl-E
                bne     EDLOOP          ; (another control key)
                jmp     ECTRLE
@x:             jmp     ECTRLX
; Down arrow on the last row (EKDOWN): to the end of its text.
EKEND:          jsr     ECEND
                bra     EDLOOP

        .segment "LANGD1B"

; Insert a character, if there are fewer than EMAXW - 1 in the row (the
; cursor may be after the last).
EKINS:          tax
                ldy     #EMAXW - 1
                lda     (BASL),y
                cmp     #SP
                bne     EBEEP
@r:             dey
                cpy     CH
                bcc     @put
                lda     (BASL),y
                iny
                sta     (BASL),y
                dey
                bra     @r
@put:           txa
                iny
                sta     (BASL),y
; Right arrow.
EKRIGHT:        lda     CH
                cmp     #EMAXW
                bcs     EDLOOPB
                inc     CH
EDLOOPB:        jmp     EDLOOP

; Return (EKRETX).
EKRET:          jmp     EKRETX
EMORE2:         and     #$1F            ; (EMORE; deep: start again from
                sta     CH              ; the left)
ENEWR2:         jsr     ENEWROW
                bcc     EDLOOPB
                bra     EBEEP

; Up and down arrows.
EKUP:           lda     CV
                cmp     ETOPR
                beq     EKREC
                dec     CV
                bra     EDLOOPB
EKDOWN:         lda     CV
                cmp     ELAST
                XB      XBCS, EKEND
                inc     CV
                bra     EDLOOPB

; Left arrow, and Delete: delete the character before the cursor.  At
; the start of the row, Delete joins it to the row above (EJOIN).
EKLEFT:         ldy     CH
                dey
                beq     EKJOIN
                sty     CH
                cmp     #$FF
                bne     EDLOOPB
@l:             cpy     #EMAXW
                bcs     @end
                iny
                lda     (BASL),y
                dey
                sta     (BASL),y
                iny
                bra     @l
@end:           lda     #SP
                sta     (BASL),y
                bra     EDLOOPB

EBEEP:          jsr     BELL
                bra     EDLOOPB
EKJOIN:         jmp     EJOIN
EKREC:          jmp     ERECALL

        .segment "LANGM5"

; The cursor after the end of its row's text.
ECEND:          jsr     ELASTNS
                iny
                sty     CH
                rts

        .segment "LANGM4"

ERUNIT:         lda     ETOPR           ; (from LOOP: EGETLN)
                sta     ELS
                inc     a
                sta     ERUN
                lda     ELAST
                sta     CV
                jsr     VTAB
                jsr     CROUT
                jsr     CLREOP          ; (an old error message)
                jmp     LOOP

        .segment "LANGD2"

; The entry's next row, in IN for the lexer, with ELS the one after.  C
; clear at the end, unless brackets are still open: then edit it again.
ENEXTL:         lda     ELAST
                cmp     ELS
                bcs     @row
                dec     NESTN           ; (the entry's own)
                beq     @eof
                jmp     EMORE
@eof:           rts
@row:           lda     ELS
                inc     ELS
                jsr     BASCALC
                jsr     ELASTNS         ; leave out the spaces at the end
                lda     #0              ; (column Y goes to IN - 1 + Y)
@c:             sta     IN,y
                lda     (BASL),y
                and     #$7F
                dey
                bpl     @c
                stz     LEXP
                jsr     VTAB            ; (BASL back for printing)
                sec
                rts

; A new row below the cursor's, with the cursor on it.  C set if there
; is no room.
ENEWROW:        lda     ELAST
                cmp     #22
                bcc     @room
                lda     ETOPR           ; (low on the screen: scroll, if
                beq     @rts            ; the entry isn't all of it)
                jsr     SCROLL
                dec     ETOPR
                dec     ELAST
                dec     CV
@room:          ldx     ELAST           ; move the rows below down
@down:          cpx     CV
                beq     @new
                txa
                inx
                jsr     ECPROW          ; (row X to X + 1)
                dex
                dex
                bra     @down
@new:           inc     ELAST           ; clear the new one
                inc     CV
                lda     CV
                ldx     #'+' | $80
                jsr     ECLR
                clc
@rts:           rts

; Copy row A to row X.  BASL is row A after.
ECPROW:         pha
                txa
                jsr     BASCALC
                lda     BASL
                sta     BAS2L
                lda     BASH
                sta     BAS2H
                pla
                jsr     BASCALC
                ldy     #EMAXW
@c:             lda     (BASL),y
                sta     (BAS2L),y
                dey
                bpl     @c
                rts

; Clear row A, with X in column 0.  BASL is that row after.
ECLR:           jsr     BASCALC
                ldy     #EMAXW
                lda     #SP
@c:             sta     (BASL),y
                dey
                bne     @c
                txa
                sta     (BASL)
                rts

; The prompt (LOOP): edit a new entry, or take the entry's first row to
; parse it.  A is PARSING ($81), with NESTN as if in a block.
EGETLN:         lda     ERUN
                bne     @run
                lda     CH              ; a new entry: on a row of its own,
                beq     @col0           ; above the bottom one
                jsr     CROUT
@col0:          lda     CV
                cmp     #23
                bcc     @row
                jsr     SCROLL          ; (the bottom row is empty)
                dec     CV
@row:           lda     CV
                sta     ETOPR
                sta     ELAST
                ldx     #'>' | $80
                jsr     ECLR
                lda     #1
                sta     CH
                sta     EEND            ; (no error message)
                jmp     EDLOOP
@run:           stz     ERUN
                jsr     ENEXTL
                lda     #1
                sta     NESTN
                sta     NEST
                lda     #$81
                rts

; After an error message (ERROR): a syntax error in an entry from the
; editor edits it again, with the cursor where the error is.
EDERR:          bit     PARSING
                bmi     @edit
@loop:          jmp     LOOP
@edit:          ldx     #$FF
                txs
                stz     PARSING
                lda     CV              ; the entry ends three rows up
                sta     EEND            ; (for Ctrl-X)
                sec                     ; (the caret and the message may
                sbc     #3              ; have scrolled it)
                tax
                sec
                sbc     ELAST
                stx     ELAST
                tax                     ; X = how far it moved
                clc
                adc     ETOPR
                bmi     @loop           ; (off the top)
                sta     ETOPR
                txa
                clc
                adc     ELS
                dec     a
                sta     CV
                ldx     TOKS
                inx
                stx     CH
                jmp     EDLOOP

        .segment "LANG"

; Ctrl-E: if the entry is one row with only a name in it (or names with
; dots between, as d.f), run it, then edit it again (EPRE).  Otherwise
; beep.
ECTRLE:         lda     ELAST
                cmp     ETOPR
                bne     @no
                jsr     ELASTNS         ; (BASL: its row)
@c:             lda     (BASL),y        ; (column 0, '>', if it's empty)
                and     #$7F
                cmp     #'.'
                beq     @ok
                jsr     ISALNUM
                bcs     @no
@ok:            dey
                bne     @c
                lda     #$85
                sta     EDITF
                jmp     ERUNIT
@no:            jmp     EBEEP

; After an entry from Ctrl-E has run (LOOP): edit it again, with " = "
; and the value after it, which is a function's code with its rows broken
; to fit (LBREAK starts them with '+').  If a row didn't fit even so, or
; it is longer than the screen, just beep.
EPRE:           dec     CV              ; (it printed nothing: ERUNIT)
                jsr     VTAB
                jsr     ELASTNS
                iny
                iny
                sty     CH
                lda     #'='
                jsr     PRCHSP
                inc     EDITF           ; ($43: '+' after a break)
                jsr     PRVAL
                ldx     CV              ; keep the bottom row empty
                cpx     #23
                bcc     @rows
                jsr     SCROLL
                dec     CV
                dex
@rows:          stx     ELAST           ; every row up to the '>' one
@up:            txa                     ; starts with '+'
                jsr     BASCALC
                lda     (BASL)
                cmp     #'>' | $80
                beq     @ok
                cmp     #'+' | $80
                bne     @bad
                dex
                bpl     @up
@bad:           jsr     BELL
                jmp     LOOP
@ok:            stx     ETOPR
                lda     #1
                sta     EEND            ; (no error message)
                jmp     EDLOOP

; A = the brackets open before the cursor, from the entry's first row,
; outside strings and comments (0 if more have closed).  BASL is the
; cursor's row after.
EDEPTH:         stz     ETMP
                lda     ETOPR
                sta     ER
@row:           lda     ER
                jsr     BASCALC
                stz     EQ              ; (strings end with the row)
                ldy     #1
@ch:            lda     ER
                cmp     CV
                bne     @any
                cpy     CH
                bcs     @done
@any:           cpy     #EMAXW + 1
                bcs     @next
                lda     (BASL),y
                iny
                and     #$7F
                bit     EQ
                bpl     @code
                cmp     #$5C            ; \ in a string: skip the next
                bne     @q
                iny
@q:             cmp     #'"'
                bne     @ch
@tog:           lda     EQ
                eor     #$80
                sta     EQ
                bra     @ch
@code:          cmp     #'"'
                beq     @tog
                cmp     #'/'
                bne     @br
                lda     (BASL),y
                cmp     #'/' | $80
                beq     @next           ; a comment: the rest of the row
                bra     @ch
@br:            ldx     #5
@t:             cmp     EBRACK,x
                beq     @hit
                dex
                bpl     @t
                bra     @ch
@hit:           inc     ETMP
                cpx     #3
                bcc     @ch             ; (an opening one)
                dec     ETMP
                dec     ETMP
                bra     @ch
@next:          lda     ER
                cmp     CV
                bcs     @done
                inc     ER
                bra     @row
@done:          lda     CV
                jsr     BASCALC
                lda     ETMP
                bpl     @rts
                lda     #0
@rts:           rts

EBRACK:         .byte   "([{)]}"

        .segment "LANG2"

; Ctrl-X: abandon the entry.  The next prompt goes below it, or below
; the message of a syntax error in it (EEND, from EDERR).
ECTRLX:         lda     EEND
                dec     a
                cmp     ELAST
                bcs     @below
                lda     ELAST
@below:         sta     CV
                jmp     LOOP

; The entry is parsed to its end with brackets still open (ENEXTL): a
; new row at the end, indented two spaces for each.
EMORE:          ldx     #$FF
                txs
                stz     PARSING
                lda     ELAST
                sta     CV
                lda     NESTN
                asl     a
                inc     a
                jmp     EMORE2

; Return: on the last row with nothing after the cursor, parse and run
; the entry.  Otherwise split the row at the cursor: what is after it,
; from column EF without the spaces, goes on a new row below (EINDENT).
EKRETX:         jsr     ELASTNS         ; the end of the text after the
                cpy     CH              ; cursor
                bcs     @text
                ldy     CH              ; (none)
                sty     ELEND
                lda     CV
                cmp     ELAST
                bne     @split
                jmp     ERUNIT
@text:          iny
                sty     ELEND
@split:         ldy     CH
                jsr     EFIRST
                sty     EF
                jsr     EINDENT
                pha
                jsr     ENEWROW         ; (BASL: the new row)
                pla
                bcs     EBEEPX
                sta     ER
                ldy     EF
                jsr     EPTR            ; BAS2 = there, less column EF
                lda     CV
                dec     a
                jsr     BASCALC
                ldy     EF
                jsr     ECOPY
                lda     ER
                sta     CH
                jmp     EDLOOP
EBEEPX:         jmp     EBEEP

; Delete at the start of a row (EKLEFT): join it to the row above, with
; a space between, if it fits.  Left arrow there beeps.
EJOIN:          cmp     #$FF
                bne     EBEEPX
                lda     CV
                cmp     ETOPR
                beq     EBEEPX          ; (the first row)
                jsr     ELASTNS         ; its text, columns EQ to ELEND - 1
                iny                     ; (1 and 1 if it is empty)
                sty     ELEND
                ldy     #1
                jsr     EFIRST
                sty     EQ
                lda     CV              ; where it goes in the row above:
                dec     a               ; column ER
                jsr     BASCALC
                jsr     ELASTNS
                beq     @at             ; (empty: column 1)
                lda     ELEND           ; a space, unless nothing moves
                cmp     EQ
                beq     @at
                iny
@at:            iny
                sty     ER
                tya                     ; room for it?
                clc
                adc     ELEND
                sec
                sbc     EQ
                cmp     #EMAXW + 1
                bcs     EBEEPX
                lda     ER
                ldy     EQ
                jsr     EPTR
                lda     CV
                jsr     BASCALC
                ldy     EQ
                jsr     ECOPY
                ldx     CV              ; take the row out: the rows below
@up:            cpx     ELAST           ; move up
                bcs     @clr
                txa
                inc     a
                jsr     ECPROW
                inx
                bra     @up
@clr:           lda     ELAST
                ldx     #SP
                jsr     ECLR
                dec     ELAST
                dec     CV
                lda     ER
                sta     CH
                jmp     EDLOOP

; Up arrow on the first row (EKUP): in a new entry with nothing typed,
; the entry above it on the screen again (the nearest '>' row, and the
; '+' rows under it), with the cursor at its end.
ERECALL:        lda     ELAST
                cmp     ETOPR
                bne     EBEEPX
                jsr     ELASTNS         ; (BASL: the cursor's row)
                bne     EBEEPX
                ldx     CV
                jsr     EPROMPT
                bmi     EBEEPX
                txa                     ; ER = how far above it is (the
                eor     #$FF            ; same after a scroll)
                sec
                adc     CV
                sta     ER
@copy:          lda     CV
                sec
                sbc     ER
                ldx     CV
                jsr     ECPROW
                jsr     ELASTNS         ; the cursor at its end
                iny
                sty     CH
                lda     CV              ; another row of it?
                sec
                sbc     ER
                inc     a
                cmp     ETOPR
                bcs     @end
                jsr     BASCALC
                lda     (BASL)
                cmp     #'+' | $80
                bne     @end
                jsr     ENEWROW
                bcc     @copy
@end:           jmp     EDLOOP

; X = the nearest row above row X with '>' in column 0 (N set if none).
EPROMPT:        dex
                bmi     @rts
                txa
                jsr     BASCALC
                lda     (BASL)
                cmp     #'>' | $80
                bne     EPROMPT
@rts:           rts

; Y = the last column of row BASL with a character, or 0 (with Z set).
ELASTNS:        ldy     #EMAXW
@l:             lda     (BASL),y
                cmp     #SP
                bne     @rts
                dey
                bne     @l
@rts:           rts

; Y = the first column from Y, before ELEND, with a character, or ELEND.
EFIRST:         cpy     ELEND
                bcs     @rts
                lda     (BASL),y
                cmp     #SP
                bne     @rts
                iny
                bra     EFIRST
@rts:           rts

; BAS2 = BASL + A - Y.
EPTR:           clc
                adc     BASL
                sta     BAS2L
                lda     BASH
                adc     #0
                sta     BAS2H
                tya
                eor     #$FF            ; (- Y, with the carry)
                sec
                adc     BAS2L
                sta     BAS2L
                bcs     @rts
                dec     BAS2H
@rts:           rts

; Move columns Y to ELEND - 1 of row BASL to the same columns at BAS2,
; leaving spaces.
ECOPY:          cpy     ELEND
                bcs     @rts
                lda     (BASL),y
                sta     (BAS2L),y
                lda     #SP
                sta     (BASL),y
                iny
                bra     ECOPY
@rts:           rts

; A = the column for text moved to a new row (EKRETX): two for each
; bracket open before the cursor, one fewer if the text starts with a
; closing one, and no further than leaves room for the text.
EINDENT:        jsr     EDEPTH
                tax
                beq     @col
                ldy     EF
                lda     (BASL),y
                and     #$7F
                ldy     #2
@cl:            cmp     EBRACK + 3,y
                beq     @out
                dey
                bpl     @cl
                bra     @col
@out:           dex
@col:           txa
                asl     a
                inc     a
                sta     ETMP
                lda     #EMAXW          ; room: 39 - (ELEND - EF)
                clc
                adc     EF
                sec
                sbc     ELEND
                cmp     ETMP
                bcc     @rts
                lda     ETMP
@rts:           rts

; (BRK in the Monitor prints the PC with this, the disassembler's.)
        .export INSDS1
INSDS1:         ldx     PCL
                ldy     PCH
                jmp     PRYX2
