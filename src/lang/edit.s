; ---------------------------------------------------------------------------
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
;
; There is no text buffer: the screen memory (text page 1, $0400) is the
; buffer.  Characters there have the high bit set (SP is a space), so
; text read from the screen is ANDed with $7F.  BASL/BASH point at the
; row being worked on (the Monitor's BASCALC or VTAB set them), and
; BAS2L/BAS2H at a second row, for copying.  Typed characters can fill
; columns 1-38 (EKINS keeps column 39 free, so that the cursor can sit
; after the last one); the lister's rows (EPRE) can reach column 39.
;
; How an entry runs: Return on the last row (EKRETX) goes to ERUNIT,
; which sets ERUN and jumps to LOOP (main.s).  LOOP calls EGETLN, which
; sees ERUN and, instead of editing, puts the first row in IN and returns
; to LOOP to parse it with PARSING = $81.  Each time the lexer reaches
; the end of a row it asks for the next (NEXTL, pkgs.s, then ENEXTL here),
; until the last; then, if brackets are still open, ENEXTL abandons the
; parse and goes back to editing with a new row (EMORE).  A syntax error
; comes back here too (EDERR), to edit the entry with the cursor at the
; error.  Since every way back into the editor resets the 6502 stack (at
; LOOP, EMORE or EDERR), the editor's routines can jump to each other
; and to LOOP freely.
;
; The editor's zero page (zp.s): ETOPR and ELAST, the entry's first and
; last rows; ELS, the next row for the lexer; ERUN, nonzero to run the
; entry; EEND, the row after a syntax error's message (1: none); ETMP,
; ELEND, EQ, ER and EF, scratch for splitting and joining rows; EDITF,
; Ctrl-E's flag.
;
; The editor lives in what was the Monitor's disassembler ($F882-$FA3F,
; less the two pieces of the 80-column firmware that stay: lang.cfg,
; patches.s), with some of it in the Monitor's other free blocks and in
; $D000-$F7FF; the .segment lines say which.

EMAXW   = 39                            ; characters in a row
SP      = ' ' | $80                     ; a space on the screen
BASL    = $28                           ; the Monitor's pointer to the
BASH    = $29                           ; cursor's row in screen memory
BAS2L   = $2A                           ; (a second row pointer, the
BAS2H   = $2B                           ; Monitor's, for scrolling)
CV      = $25                           ; the cursor's row (CH: column)
BASCALC = $FBC1                         ; BASL for row A
VTAB    = $FC22                         ; BASL for row CV
RDKEY   = $FD0C                         ; wait for a key, with the cursor
SCROLL  = $FC70                         ; scroll the screen up a row
CLREOP  = $FC42                         ; clear to the end of the screen
BELL    = $FF3A
PCL     = $3A                           ; the Monitor's PC (for INSDS1)
PCH     = $3B
PRYX2   = $FD96                         ; a Return, then Y X in hex, '-'

; A branch to another segment (the segments here are next to each other
; in the ROM, but ca65 can't tell): the opcode, then the offset, which the
; linker checks.
; (LANGD1 is $F882-$F8B6 and LANGD1B $F8D0-$F93F, with the 80-column
; firmware's TSTROM between them, so a branch between them is in range
; but ca65 can't compute it at assembly time; .assert checks it when
; linking.)
.macro  XB      op, target
                .byte   op
                .assert target - * - 1 >= -128 && target - * - 1 <= 127, error, "XB: branch out of range"
                .byte   <(target - * - 1)
.endmacro
XBEQ    = $F0                           ; the branch opcodes, for XB
XBNE    = $D0
XBCC    = $90
XBCS    = $B0
XBRA    = $80

        .segment "LANGD1"

; The editing loop.  (RDKEY gives the key with its high bit set.)  The
; handlers are in LANGD1B, in an order that keeps them in reach.
; Each handler ends by jumping back here (EDLOOP or EDLOOPB), or goes to
; LOOP to run the entry or start a new one.  The //e's keys: right arrow
; $95 (Ctrl-U), Return $8D, up arrow $8B (Ctrl-K), down arrow $8A
; (Ctrl-J), Delete $FF, left arrow $88 (Ctrl-H), Ctrl-X $98, Ctrl-E $85;
; $A0-$FE are characters to insert.  The handler for left arrow and Delete
; gets the key in A, to tell them apart.
EDLOOP:         jsr     VTAB            ; (BASL is the cursor's row)
                jsr     RDKEY
                cmp     #$95            ; right arrow
                XB      XBEQ, EKRIGHT
                cmp     #$8D            ; Return
                XB      XBEQ, EKRET
                cmp     #$8B            ; up arrow
                XB      XBEQ, EKUP
                cmp     #$8A            ; down arrow
                XB      XBEQ, EKDOWN
; Delete and left arrow share one long branch: for Delete, the BEQ lands
; on the XB with Z still set, so it is taken.
                cmp     #$FF            ; Delete
                beq     @left
                cmp     #$88            ; left arrow
@left:          XB      XBEQ, EKLEFT
                cmp     #SP             ; a character ($A0-$FE)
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
; A is the key.  The test is that column EMAXW - 1 (38) is a space; if
; so, columns CH to 37 move right one, the character goes in column CH,
; and the cursor moves right (on into EKRIGHT).  (With the cursor in
; column 39, the character goes in column 38.)  Otherwise beep.
EKINS:          tax                     ; X: the character
                ldy     #EMAXW - 1
                lda     (BASL),y
                cmp     #SP
                bne     EBEEP           ; the row is full
@r:             dey                     ; move columns Y = 37 down to CH
                cpy     CH              ; right one
                bcc     @put
                lda     (BASL),y
                iny
                sta     (BASL),y
                dey
                bra     @r
@put:           txa
                iny                     ; (Y was CH - 1)
                sta     (BASL),y
; Right arrow.
; (Up to column EMAXW, one after the last a character can be in.)
EKRIGHT:        lda     CH
                cmp     #EMAXW
                bcs     EDLOOPB
                inc     CH
EDLOOPB:        jmp     EDLOOP

; Return (EKRETX).
; (A trampoline: EDLOOP's XB can't reach EKRETX.)
EKRET:          jmp     EKRETX
; EMORE2: the end of EMORE (LANG2), here for room.  A is the column for
; the new row (two for each bracket open, plus one), cut to 0-31 so that
; a deep entry starts again from the left.  ENEWR2: a new row below the
; cursor's, with the cursor on it; beep if there is no room.
EMORE2:         and     #$1F            ; (EMORE; deep: start again from
                sta     CH              ; the left)
ENEWR2:         jsr     ENEWROW
                bcc     EDLOOPB
                bra     EBEEP

; Up and down arrows.
; Up beeps on the entry's first row; down on the last row moves to the
; end of its text (EKEND).  The column stays.
EKUP:           lda     CV
                cmp     ETOPR
                beq     EKREC           ; on the first row: history
                dec     CV
                bra     EDLOOPB
EKDOWN:         lda     CV
                cmp     ELAST
                XB      XBCS, EKEND     ; on the last row
                inc     CV
                bra     EDLOOPB

; Left arrow, and Delete: delete the character before the cursor.  At
; the start of the row, Delete joins it to the row above (EJOIN).
; A is the key: $FF for Delete, $88 for left arrow.  Both move the
; cursor left; Delete then moves the rest of the row left over the
; character there, with a space into column 39.  In column 1 both go to
; EJOIN (which beeps for left arrow).
EKLEFT:         ldy     CH
                dey
                beq     EKJOIN          ; at column 1: the start
                sty     CH
                cmp     #$FF
                bne     EDLOOPB         ; left arrow: done
@l:             cpy     #EMAXW          ; Delete: columns CH+1 to 39 move
                bcs     @end            ; left one
                iny
                lda     (BASL),y
                dey
                sta     (BASL),y
                iny
                bra     @l
@end:           lda     #SP             ; and column 39 is a space
                sta     (BASL),y
                bra     EDLOOPB

; Beep, and go on editing.
EBEEP:          jsr     BELL
                bra     EDLOOPB
EKJOIN:         jmp     EJOIN           ; (trampolines, for reach)
EKREC:          jmp     ERECALL

        .segment "LANGM5"

; The cursor after the end of its row's text.
; (Column 1 if the row is empty.)  BASL must be the cursor's row.
ECEND:          jsr     ELASTNS
                iny
                sty     CH
                rts

        .segment "LANGM4"

; ERUNIT: run the entry.  ELS (the next row for the lexer) is its first
; row, and ERUN is set (to ETOPR + 1, which isn't 0); the cursor goes to
; the start of the row below the last, and the rest of the screen is
; cleared.  LOOP then calls EGETLN, which sees ERUN.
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
; Called by NEXTL (pkgs.s) when the lexer reaches the end of a row, and
; by EGRUN for the first row.  The row's text, columns 1 up to the last
; that isn't a space, goes into IN from IN + 0, with the high bits
; cleared and a 0 after it, and LEXP = 0; then C is set.  After the last
; row, NESTN is counted down for the open block EGRUN started it with: 0
; means every bracket is closed, and C clear tells the lexer it is the
; end (T_EOF).  Otherwise EMORE, which doesn't return.
ENEXTL:         lda     ELAST
                cmp     ELS
                bcs     @row            ; a row is left
                dec     NESTN           ; (the entry's own)
                beq     @eof
                jmp     EMORE           ; brackets open: another row
@eof:           rts                     ; (C clear, from the compare)
@row:           lda     ELS
                inc     ELS
                jsr     BASCALC
                jsr     ELASTNS         ; leave out the spaces at the end
                lda     #0              ; (column Y goes to IN - 1 + Y)
@c:             sta     IN,y            ; (the 0 first, at the end)
                lda     (BASL),y
                and     #$7F
                dey
                bpl     @c              ; (column 0, the '>' or '+', is
                                        ; read but not stored)
                stz     LEXP
                jsr     VTAB            ; (BASL back for printing)
                sec
                rts

; A new row below the cursor's, with the cursor on it.  C set if there
; is no room.
; The rows below the cursor's move down one, and the new row is cleared
; with '+' in column 0; ELAST and CV move down one, and BASL is the new
; row.  If the entry's last row is already row 22 (the bottom row, 23,
; is kept empty), the screen scrolls up first, unless the entry starts
; at the top: then there is no room.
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
@down:          cpx     CV              ; (from the last up)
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
@rts:           rts                     ; (C set from the CMP #22)

; Copy row A to row X.  BASL is row A after.
; (All 40 columns, column 0 too.  BAS2 is row X.)  Keeps X.
ECPROW:         pha
                txa
                jsr     BASCALC         ; (keeps X and Y)
                lda     BASL            ; BAS2 = row X
                sta     BAS2L
                lda     BASH
                sta     BAS2H
                pla
                jsr     BASCALC         ; BASL = row A
                ldy     #EMAXW
@c:             lda     (BASL),y
                sta     (BAS2L),y
                dey
                bpl     @c
                rts

; Clear row A, with X in column 0.  BASL is that row after.
; (X is a screen character: '>' or '+' with the high bit, or SP.)
ECLR:           jsr     BASCALC
                ldy     #EMAXW
                lda     #SP
@c:             sta     (BASL),y        ; columns 39 down to 1
                dey
                bne     @c
                txa
                sta     (BASL)          ; column 0
                rts

; The prompt (LOOP): edit a new entry, or take the entry's first row to
; parse it.  A is PARSING ($81), with NESTN as if in a block.
; With ERUN clear, a new entry: a '>' row of its own, under whatever was
; printed last, and the editing loop.  That never returns here: running
; it goes through ERUNIT and LOOP, which calls EGETLN again, now with
; ERUN set (EGRUN).
EGETLN:         lda     ERUN
                bne     EGRUN
                lda     CH              ; a new entry: on a row of its own,
                beq     @col0           ; above the bottom one
                jsr     CROUT
@col0:          lda     CV
                cmp     #23
                bcc     @row
                jsr     SCROLL          ; (the bottom row is empty)
                dec     CV
@row:           lda     CV
                sta     ETOPR           ; one row: the first and the last
                sta     ELAST
                ldx     #'>' | $80
                jsr     ECLR
                lda     #1              ; the cursor after the '>'
                sta     CH
; ENOMSG: with A = 1, no error message below the entry (for Ctrl-X), and
; edit it.  (EPRE comes here too.)
ENOMSG:         sta     EEND            ; (no error message)
                jmp     EDLOOP
; Run the entry: its first row into IN.  NESTN = 1 and NEST = 1 make its
; top level count as an open block, so that the end of a row ends a
; statement there (SEMIQ, lex.s); ENEXTL takes that level off again at
; the end.  A = $81 for PSTART: bit 7, an entry from the editor (the ^
; under a syntax error, and EDERR).
EGRUN:          stz     ERUN
                jsr     ENEXTL
                lda     #1
                sta     NESTN
                sta     NEST
                lda     #$81
                rts

; After an error message (ERROR): a syntax error in an entry from the
; editor edits it again, with the cursor where the error is.
; ERROR (main.s) jumps here after printing the message.  PARSING has bit
; 7 set only while an entry from the editor is parsed; for any other
; error (one at run time, or in to.val's string) go back to the prompt.
; The screen is then: the entry, the row with the ^, the message (which
; ends with a Return), and the cursor at the start of the row after it.
; So the entry's last row is three up from the cursor, and if that is
; above ELAST the screen scrolled: the rows move by the same amount.  The
; error was found in the row before ELS (the lexer's next), at column
; TOKS + 1 (IN starts at column 1).
EDERR:          bit     PARSING
                bmi     @edit
@loop:          jmp     LOOP
@edit:          ldx     #$FF            ; (abandon the parse)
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
                sta     CV              ; the row with the error
                ldx     TOKS
                inx
                stx     CH              ; at the token it was found at
                jmp     EDLOOP

        .segment "LANG2"

        .segment "LANG"

; OBJ, LEN = the history list.  (OBJ is a root, kept by a collection.)
HISTOBJ:        lda     HIST + 1
                sta     OBJ
                lda     HIST + 2
                sta     OBJ + 1
                jmp     OBJLEN

; Ctrl-X: abandon the entry.  The next prompt goes below it, or below
; the message of a syntax error in it (EEND, from EDERR).
; (EEND - 1 is the message's row, or 0 when EEND is 1: no message.)
; LOOP's EGETLN then starts the new entry on the next row.
ECTRLX:         lda     EEND
                dec     a
                cmp     ELAST
                bcs     @below          ; the message is below the entry
                lda     ELAST
@below:         sta     CV
                jmp     LOOP

; After an entry from Ctrl-E has run (LOOP): edit it again, with " = "
; and the value after it, which is a function's code with its rows broken
; to fit (LBREAK starts them with '+').  If a row didn't fit even so, or
; it is longer than the screen, just beep.
; (LOOP comes here instead of printing the value, when EDITF is $42:
; ECTRLE set it to $85, and LOOP halved it.  Incremented here to $43, it
; tells LBREAK to start each row with '+'; LOOP halves it again after.)
; The new entry is found by going up from the last row the value took:
; every row must start with '+' until the '>'; a row the
; screen wrapped by itself has neither, and the check fails.  The cursor
; is left at the end of the value, with no error message below.
EPRE:           dec     CV              ; (it printed nothing: ERUNIT)
                jsr     VTAB            ; (back to the entry's last row)
                jsr     ECEND
                inc     CH              ; " = "
                lda     #'='
                jsr     PRCHSP
                inc     EDITF           ; ($43: '+' after a break)
                jsr     PRVAL           ; the value (ops.s)
; EPROWS: the rows printed, from the '>' row down to the cursor's, are
; the entry (ERECALL too).
EPROWS:         ldx     CV              ; keep the bottom row empty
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
                bpl     @up             ; (past row 0: no '>' left)
@bad:           jsr     BELL            ; (the value stays printed, and a
                jmp     LOOP            ; new prompt goes below it)
@ok:            stx     ETOPR
                lda     #1
                jmp     ENOMSG

; A = the brackets open before the cursor, from the entry's first row,
; outside strings (0 if more have closed).  BASL is the
; cursor's row after.
; ETMP counts: +1 for each of ( [ {, -1 for each of ) ] }.  ER is the
; row being read and EQ bit 7 is set inside a string.  A string ends at
; a closing quote or the end of its row; a backslash in one skips the
; next character.  For EINDENT
; (a split row's indent).
EDEPTH:         stz     ETMP
                lda     ETOPR
                sta     ER
@row:           lda     ER
                jsr     BASCALC
                stz     EQ              ; (strings end with the row)
                ldy     #1
@ch:            lda     ER              ; on the cursor's row, stop at
                cmp     CV              ; the cursor
                bne     @any
                cpy     CH
                bcs     @done
@any:           cpy     #EMAXW + 1      ; the end of the row?
                bcs     @next
                lda     (BASL),y
                iny
                and     #$7F
                bit     EQ
                bpl     @code
                cmp     #$5C            ; \ in a string: skip the next
                bne     @q
                iny
@q:             cmp     #'"'            ; a closing quote?
                bne     @ch
@tog:           lda     EQ              ; into or out of a string
                eor     #$80
                sta     EQ
                bra     @ch
@code:          cmp     #'"'
                beq     @tog
                ldx     #5              ; a bracket?
@t:             cmp     EBRACK,x
                beq     @hit
                dex
                bpl     @t
                bra     @ch
@hit:           inc     ETMP
                cpx     #3
                bcc     @ch             ; (an opening one)
                dec     ETMP            ; a closing one: -1 in all
                dec     ETMP
                bra     @ch
@next:          lda     ER              ; the next row, up to the cursor's
                cmp     CV
                bcs     @done
                inc     ER
                bra     @row
@done:          lda     CV
                jsr     BASCALC
                lda     ETMP
                bpl     @rts
                lda     #0              ; (negative: 0)
@rts:           rts

; The brackets, for EDEPTH and EINDENT: the opening ones (0-2), then the
; closing ones (3-5).
EBRACK:         .byte   "([{)]}"

        .segment "LANG2"

; The entry is parsed to its end with brackets still open (ENEXTL): a
; new row at the end, indented two spaces for each.
; The parse is abandoned (the 6502 stack reset, PARSING cleared); the
; code written so far is thrown away, and Return parses the entry again
; from its first row.  NESTN is the brackets still open (ENEXTL has
; taken off the entry's own level).  Goes on in EMORE2 (LANGD1B).
EMORE:          ldx     #$FF
                txs
                stz     PARSING
                lda     ELAST           ; the new row goes after the last
                sta     CV
                lda     NESTN           ; column 2 * NESTN + 1
                asl     a
                inc     a
                jmp     EMORE2

; Return: on the last row with nothing after the cursor, parse and run
; the entry.  Otherwise split the row at the cursor: what is after it,
; from column EF without the spaces, goes on a new row below (EINDENT).
; (With nothing after the cursor on another row, that is a new empty row.)
; ELEND is one past the text to move, EF its first column that isn't a
; space, ER the column it goes to on the new row, where the cursor goes
; too.  Beeps if there is no room for a row.
EKRETX:         jsr     ELASTNS         ; the end of the text after the
                cpy     CH              ; cursor
                bcs     @text           ; (a character at or after it)
                ldy     CH              ; (none)
                sty     ELEND
                lda     CV
                cmp     ELAST
                bne     @split
                jmp     ERUNIT          ; the last row: run the entry
@text:          iny
                sty     ELEND
@split:         ldy     CH
                jsr     EFIRST          ; (leading spaces stay behind)
                sty     EF
                jsr     EINDENT         ; A = its new column
                pha
                jsr     ENEWROW         ; (BASL: the new row)
                pla
                bcs     EBEEPX          ; no room
                sta     ER
                ldy     EF
                jsr     EPTR            ; BAS2 = there, less column EF
                lda     CV              ; BASL = the row being split
                dec     a
                jsr     BASCALC
                ldy     EF
                jsr     ECOPY           ; move the text
; The cursor to column ER, and go on editing (EJOIN ends here too).
ERCH:           lda     ER
                sta     CH
                jmp     EDLOOP

; Ctrl-E: if the entry is one row with only a name in it (or names with
; dots between, as d.f), run it, then edit it again (EPRE).  Otherwise
; beep.
; (The test is only that the row has nothing but letters, digits, '_'
; and '.', at least one.  EDITF = $85 marks the run for LOOP.)
ECTRLE:         lda     ELAST
                cmp     ETOPR
                bne     EBEEPX          ; more than one row
                jsr     ELASTNS         ; (BASL: its row)
@c:             lda     (BASL),y        ; (column 0, '>', if it's empty)
                and     #$7F
                cmp     #'.'
                beq     @ok
                jsr     ISALNUM
                bcs     EBEEPX
@ok:            dey                     ; from the last column down to 1
                bne     @c
                lda     #$85
                sta     EDITF
                jmp     ERUNIT
EBEEPX:         jmp     EBEEP

; Delete at the start of a row (EKLEFT): join it to the row above, with
; a space between, if it fits.  Left arrow there beeps.
; A is the key.  The row's text, without its indent, goes after the text
; of the row above (with no space if either is empty), the row is taken
; out, and the cursor goes where the text now starts.  Beeps on the first
; row, or if the joined row would be over 38 characters.
EJOIN:          cmp     #$FF
                bne     EBEEPX          ; left arrow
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
                clc                     ; (ER + its length must be at
                adc     ELEND           ; most 39)
                sec
                sbc     EQ
                cmp     #EMAXW + 1
                bcs     EBEEPX
                lda     ER
                ldy     EQ
                jsr     EPTR            ; BAS2: column EQ there is ER
                lda     CV
                jsr     BASCALC         ; BASL: this row again
                ldy     EQ
                jsr     ECOPY
                ldx     CV              ; take the row out: the rows below
@up:            cpx     ELAST           ; move up
                bcs     @clr
                txa
                inc     a
                jsr     ECPROW          ; (row X + 1 to X)
                inx
                bra     @up
@clr:           lda     ELAST           ; and the old last row is blank,
                ldx     #SP             ; column 0 too
                jsr     ECLR
                dec     ELAST
                dec     CV
                jmp     ERCH

; ---------------------------------------------------------------------------
; Row helpers.  BASL is the row they work on.

; Y = the last column of row BASL with a character, or 0 (with Z set).
; (Z is clear when one is found.)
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
; (So that (BAS2),Y is column A of row BASL: ECOPY then moves column Y
; of one row to column A of another, BAS2 having been set from the
; destination row.)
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
                bcs     @rts            ; (no borrow)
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
; (Column 2 * depth + 1, after the '+'.  The text is EF to ELEND - 1 of
; row BASL; if there isn't room for it at that column, it goes at 39
; less its length, so that it ends in column 38.)
EINDENT:        jsr     EDEPTH          ; X = the depth
                tax
                beq     @col
                ldy     EF              ; the text's first character
                lda     (BASL),y
                and     #$7F
                ldy     #2
@cl:            cmp     EBRACK + 3,y    ; ) ] or }?
                beq     @out
                dey
                bpl     @cl
                bra     @col
@out:           dex                     ; one level less
@col:           txa
                asl     a
                inc     a
                sta     ETMP            ; 2 * X + 1
                lda     #EMAXW          ; room: 39 - (ELEND - EF)
                clc
                adc     EF
                sec
                sbc     ELEND
                cmp     ETMP
                bcc     @rts            ; less than that: the room
                lda     ETMP
@rts:           rts

; (BRK in the Monitor prints the PC with this, the disassembler's.)
; The Monitor's BRK handler calls INSDS1 ($F882 before) to print the
; address of the BRK, and patches.s points it here.  This one prints
; only a Return, the address in hex and a '-' (PRYX2), with none of the
; disassembler's work after it.
        .export INSDS1
INSDS1:         ldx     PCL
                ldy     PCH
                jmp     PRYX2

; ---------------------------------------------------------------------------
; History.  HIST is a list of the last HMAX entries run, oldest first,
; each a string of its rows as they are on the screen (column 0, '>' or
; '+', to the last character), with a Return between rows.  LOOP saves
; each entry that parses (HSAVE), unless it is too long for IN.  HIST is
; a root of the collector (gc.s); COLD makes it.
;
; Up arrow on an entry's first row (ERECALL): if the entry is empty, it
; becomes the newest one in the history; if it is the one up arrow
; showed last (HIDX), unchanged, the one before that.  Anything else, or
; no more history, beeps: an entry that was typed or edited is never
; lost to the history.
HMAX    = 16

; Save the entry (ETOPR to ELAST) at the end of the history, dropping
; the oldest if there are HMAX.  BASL is the cursor's row after.
HSAVE:          jsr     EGATH           ; IN, SAL = its text
                bcs     @rts            ; (too long)
                jsr     INSTR           ; R0 = it as a string (pkgs.s)
                jsr     HISTOBJ         ; OBJ, LEN = the history
                lda     LEN
                cmp     #HMAX
                bcc     @add
                stz     IDX             ; full: values 1 to HMAX - 1 move
                stz     IDX + 1         ; down one, over the oldest
                jsr     ELEMAT          ; (PTR2 = value 0)
                ldy     #3
@move:          lda     (PTR2),y
                dey
                dey
                dey
                sta     (PTR2),y
                iny
                iny
                iny
                iny
                cpy     #HMAX * 3
                bne     @move
                dec     LEN             ; (APPEND puts it back)
@add:           jsr     APPEND
@rts:           jmp     VTAB

; Up arrow on the entry's first row: bring back an entry from the
; history in its place, or beep.
ERECALL:        jsr     EGATH           ; the entry's text
                bcs     @beep
                jsr     HISTOBJ
                lda     LEN             ; empty (just its '>'): from the
                ldx     SAL             ; newest
                dex
                beq     @prev
                lda     HIDX            ; is it the one shown last?
                cmp     LEN
                bcs     @beep           ; (HIDX isn't one)
                jsr     @get            ; R1 = that one
                jsr     R0TOR1
                jsr     INSTR           ; R0 = the entry, as a string
                jsr     EQUAL
                bne     @beep
                lda     HIDX
@prev:          tax                     ; (Z for A)
                beq     @beep           ; (no more)
                dec     a
                sta     HIDX
                jsr     @get            ; R0 = the one before
                jsr     R0STR           ; SA, SAL: its characters
                lda     ETOPR           ; in place of the entry, with the
                sta     CV              ; rest of the screen cleared
                jsr     VTAB
                stz     CH
                jsr     CLREOP
@ch:            jsr     GETCH0          ; print it
                bcs     @end
                cmp     #$0D            ; a Return, unless a full row
                bne     @put            ; has already moved the cursor
                ldx     CH              ; to the next
                beq     @ch
@put:           jsr     PRCH
                bra     @ch
@end:           jmp     EPROWS          ; (EPRE: the rows are the entry)
@beep:          jmp     EBEEP
; R0 = history entry A (OBJ: the history).
@get:           sta     IDX
                stz     IDX + 1
                jmp     GETELEM

; IN, SAL = the entry's text: each row's columns 0 to its last
; character, with a Return between rows.  C set if it may not fit in IN
; (255 characters): a row may take 40 bytes, with its Return.
EGATH:          ldx     #0              ; X: the next byte of IN
                lda     ETOPR           ; A: the row
@row:           sta     ER
                cpx     #256 - 40       ; (C set: too long)
                bcs     @rts
                jsr     BASCALC
                jsr     ELASTNS         ; Y = its last character's column
                sty     ETMP
                ldy     #0
@c:             lda     (BASL),y        ; columns 0 to ETMP
                and     #$7F
                sta     IN,x
                inx
                cpy     ETMP
                iny
                bcc     @c
                lda     ER              ; the last row?
                cmp     ELAST
                bcs     @done
                lda     #$0D            ; a Return between rows
                sta     IN,x
                inx
                lda     ER
                inc     a
                bra     @row
@done:          stx     SAL             ; (INSTR clears SAL + 1)
                clc
@rts:           rts
