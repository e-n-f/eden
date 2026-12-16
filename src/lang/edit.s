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
                bne     EDLOOP          ; (another control key)
; Ctrl-X: abandon the entry.  The next prompt goes below it, or below
; the message of a syntax error in it (EEND, from EDERR).
                lda     EEND
                dec     a
                cmp     ELAST
                bcs     @below
                lda     ELAST
@below:         sta     CV
                jmp     LOOP

        .segment "LANGD1B"

; Insert a character, if the last column is free.
EKINS:          tax
                ldy     #EMAXW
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
                beq     EBEEP
                dec     CV
                bra     EDLOOPB
EKDOWN:         lda     CV
                cmp     ELAST
                bcs     EBEEP
                inc     CV
                bra     EDLOOPB

; Left arrow, and Delete: delete the character before the cursor.
EKLEFT:         ldy     CH
                dey
                beq     EBEEP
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
                ldy     #EMAXW          ; leave out the spaces at the end
@sp:            lda     (BASL),y
                cmp     #SP
                bne     @end
                dey
                bne     @sp
@end:           lda     #0              ; (column Y goes to IN - 1 + Y)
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
@room:          lda     ELAST           ; move the rows below down, row
                inc     a               ; X to X + 1 (BASL: X + 1)
                jsr     BASCALC
                ldx     ELAST
@down:          cpx     CV
                beq     @new
                lda     BASL
                sta     BAS2L
                lda     BASH
                sta     BAS2H
                txa
                jsr     BASCALC
                ldy     #EMAXW
@c:             lda     (BASL),y
                sta     (BAS2L),y
                dey
                bpl     @c
                dex
                bra     @down
@new:           inc     ELAST           ; clear the new one (BASL)
                inc     CV
                ldx     #'+' | $80
                jsr     ECLR
                clc
@rts:           rts

; Clear row BASL, with X in column 0.
ECLR:           ldy     #EMAXW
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
                jsr     VTAB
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

        .segment "LANG2"

; Return: on the last row, parse and run the entry; otherwise a new row
; below, with the cursor at the indent of the row it is under.
EKRETX:         lda     CV
                cmp     ELAST
                bne     @mid
                jmp     ERUNIT
@mid:           ldy     #0              ; (BASL is the cursor's row)
@l:             iny
                lda     (BASL),y
                cmp     #SP
                bne     @ch
                cpy     #EMAXW
                bcc     @l
                ldy     #1              ; (an empty row)
@ch:            sty     CH
                jmp     ENEWR2

; (BRK in the Monitor prints the PC with this, the disassembler's.)
        .export INSDS1
INSDS1:         ldx     PCL
                ldy     PCH
                jmp     PRYX2
