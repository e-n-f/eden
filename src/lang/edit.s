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
; the entry runs doesn't scroll it.  An entry longer than the screen
; keeps the rest of its rows in the free memory above the heap, ENA rows
; above the screen and ENB below (EADDR), and Up and Down at the
; screen's edge bring them back (EPULLUP, EPULLDN).  Nothing allocates
; while an entry is edited or parsed, so that memory stays free.
;
; There is no other text buffer: the screen memory (text page 1, $0400)
; is the buffer for the rows on the screen.  Characters there have the high bit set (SP is a space), so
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
; Ctrl-E's flag; ENA and ENB, the rows above and below the screen; ECV,
; the cursor's row counted from the entry's first.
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
; (Ctrl-J), Delete $FF, left arrow $88 (Ctrl-H), Ctrl-X $98, Ctrl-E $85,
; Tab $89 (the other control keys, ECTRL); $A0-$FE are characters to
; insert ('}' first goes to ECLOSE).  The handler for left arrow and
; Delete gets the key in A, to tell them apart.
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
                bcc     @ctl
                cmp     #'}' | $80
                XB      XBNE, EKINS
                jmp     ECLOSE
@ctl:           jmp     ECTRL           ; Ctrl-X, Ctrl-E, Tab
; Down arrow on the screen's last row of the entry (EKDOWN, EKDNX).
EKEND:          jsr     EKDNX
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
; EMORE2: the end of EMORE (LANGD2), here for room.  A is the column for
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
                bne     @up
                jsr     EUPX            ; on the screen's first row: the
@up:            dec     CV              ; row above comes back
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
EKJOIN:         jmp     EJOIN           ; (a trampoline, for reach)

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
ERUNIT:         jsr     EPRERUN
                stz     ELS
                inc     ERUN            ; (from 0)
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
; end (T_EOF).  Otherwise EMORE, below, which doesn't return.
ENEXTL:         lda     ELAST           ; (counted from the first row)
                jsr     EVOF
                cmp     ELS
                bcs     ENROW           ; a row is left
                dec     NESTN           ; (the entry's own)
                beq     ENWRTS          ; (the end: C clear, from the
                                        ; compare)
; Parsed to the end with brackets still open: a new row at the end,
; indented two spaces for each.
; The parse is abandoned (the 6502 stack reset, PARSING cleared); the
; code written so far is thrown away, and Return parses the entry again
; from its first row.  NESTN is the brackets still open (the entry's own
; level is taken off).  Goes on in EMORE2 (LANGD1B).
EMORE:          ldx     #$FF
                txs
                stz     PARSING
                lda     ELAST           ; the new row goes after the last
                sta     CV
                lda     NESTN           ; column 2 * NESTN + 1
                asl     a
                inc     a
                XB      XBRA, EMORE2
ENROW:          lda     ELS
                inc     ELS
                jsr     EVROW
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
; is kept empty), it goes below the screen first, or the screen scrolls
; up if the cursor is on it (EMKROOM).
ENEWROW:        jsr     EROOM           ; (C set: no room for more rows)
                bcs     ENWRTS
                jsr     EMKROOM
          ldx     ELAST           ; move the rows below down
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
ENWRTS:         rts                     ; (C set from EROOM)

        .segment "LANG2"                ; (for room)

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
; Copy the 40 bytes at BASL to BAS2.
ECOPY:          ldy     #EMAXW
@c:             lda     (BASL),y
                sta     (BAS2L),y
                dey
                bpl     @c
                rts

        .segment "LANGD2"

; A = screen row A, counted from the entry's first row (ENEXTL, EDEPTH;
; the rows above the screen come first: EVROW).
EVOF:           sec
                sbc     ETOPR
                clc
                adc     ENA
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
                stz     ENA             ; no rows off the screen yet
                stz     ENB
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
EDLOOPJ:        jmp     EDLOOP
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
                tax                     ; (C set: CV is at least 3)
                sbc     ELAST
                stx     ELAST
                clc                     ; (A: how far it moved)
                adc     ETOPR
                bmi     @loop           ; (off the top)
                sta     ETOPR
                ldx     ELS             ; the row with the error, counted
                dex                     ; from the first
                stx     ER
@back:          lda     ER              ; above the screen's rows: bring
                cmp     ENA             ; rows back until it is there
                bcs     @on
                jsr     EPULLUP
                bra     @back
@on:            sbc     ENA             ; (C set) its row on the screen
                clc
                adc     ETOPR
                sta     CV
                ldx     TOKS
                inx
                stx     CH              ; at the token it was found at
                bra     EDLOOPJ

        .segment "LANG"

; Indent the cursor's row as Return would have (Tab, and ECLOSE): its
; text, from its first character (EF) to its last (ELEND - 1), moves to
; the column EINDENT gives (ER), and the cursor goes to its start.
; (EDEPTH counts the brackets before the cursor: with the cursor at the
; text's start, those before the row.)  BASL is the cursor's row.
EREIND:         jsr     ELASTNS
                iny
                sty     ELEND
                ldy     #1
                jsr     EFIRST
                sty     EF
                sty     CH
                jsr     EINDENT         ; (A = ER)
                sta     CH
; Move the text from column EF to ER: left in one pass (EMOVE), and
; right by rotating columns 1-39 right one (column 39 to 1), ER - EF
; times.  (The text fits, from EINDENT.)
                sec                     ; (A = ER)
                sbc     EF
                beq     @rts
                bcc     @left
                tax
@rot:           ldy     #EMAXW
                lda     (BASL),y
                pha
@r:             dey                     ; columns 38 down to 1, right one
                lda     (BASL),y
                iny
                sta     (BASL),y
                dey
                cpy     #1
                bne     @r
                pla
                sta     (BASL),y
                dex
                bne     @rot
@rts:           rts
@left:          ldy     EF              ; (in place: EMOVE copies up)
                ldx     CV
                jmp     EMOVE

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
                ldx     CV              ; keep the bottom row empty
                cpx     #23
                bcc     @rows
                jsr     ESCRUP          ; (its ELAST is set again below)
                ldx     CV
@rows:          stx     ELAST
@up:            cpx     ETOPR           ; every row after the first
                beq     EPREOK          ; starts with '+'
                txa
                jsr     BASCALC
                lda     (BASL)
                cmp     #'+' | $80
                bne     @bad
                dex
                bra     @up
@bad:
EPREBAD:        jsr     BELL            ; (the value stays printed, and a
                jmp     LOOP            ; new prompt goes below it)
EPREOK:         lda     #1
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
                lda     CV              ; ECV: the cursor's row, and ER
                jsr     EVOF            ; the one being read, counted from
                sta     ECV             ; the entry's first
                stz     ER
@row:           lda     ER
                jsr     EVROW
                stz     EQ              ; (strings end with the row)
                ldy     #1
@ch:            lda     ER              ; on the cursor's row, stop at
                cmp     ECV             ; the cursor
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
                cmp     ECV
                bcs     @done
                inc     ER
                bra     @row
@done:          jsr     VTAB
                lda     ETMP
                bpl     @rts
                lda     #0              ; (negative: 0)
@rts:           rts


        .segment "LANG2"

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
                lda     CV              ; (none)
                cmp     ELAST
                bne     @none
                lda     ENB             ; (rows below the screen's: not
                bne     @none           ; the last)
                jmp     ERUNIT          ; the last row: run the entry
@none:          ldy     CH              ; (ELEND = CH)
                dey
@text:          iny
                sty     ELEND
                ldy     CH
                jsr     EFIRST          ; (leading spaces stay behind)
                sty     EF
                jsr     EINDENT         ; ER = its new column
                jsr     ENEWROW         ; (BASL: the new row)
                bcs     EBEEPX          ; no room
                ldy     EF
                ldx     CV              ; from the row being split
                dex
                jsr     EMOVE           ; move the text
; The cursor to column ER, and go on editing (EJOIN ends here too).
ERCH:           lda     ER
                sta     CH
                jmp     EDLOOP

; The brackets, for EDEPTH and EINDENT: the opening ones (0-2), then the
; closing ones (3-5).
EBRACK:         .byte   "([{)]}"

; The control keys that aren't arrows, Return or Delete (EDLOOP): Ctrl-X,
; Ctrl-E and Tab.  Others do nothing.
ECTRL:          cmp     #$98            ; Ctrl-X
                beq     ECTRLX
                cmp     #$85            ; Ctrl-E
                beq     ECTRLE
                cmp     #$89            ; Tab: the row's indent again
                bne     @l
                jsr     EREIND
@l:             jmp     EDLOOP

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

; Ctrl-E: if the entry is one row with only a name in it (or names with
; dots between, as d.f), run it, then edit it again (EPRE).  Otherwise
; beep.
; (The test is only that the row has nothing but letters, digits, '_'
; and '.', at least one.  EDITF = $85 marks the run for LOOP.)
ECTRLE:         lda     ELAST
                cmp     ETOPR
                bne     EBEEPX          ; more than one row
                lda     ENB             ; (none below the screen, which
                bne     EBEEPX          ; a run doesn't read)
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

; '}' (EDLOOP): typed with only spaces before it in its row, it goes in
; the last of them, and the row is indented again (EREIND), with the
; cursor after it.  Otherwise (and in column 1) it is inserted as any
; character is (EKINS).
ECLOSE:         pha                     ; (the key)
                lda     CH              ; the first character before the
                sta     ELEND           ; cursor, or CH if there is none
                ldy     #1
                jsr     EFIRST
                pla
                cpy     CH
                bne     @ins            ; some text before it
                dey
                beq     @ins            ; column 1
                sta     (BASL),y        ; over the space before the cursor
                jsr     EREIND
                jmp     EKRIGHT         ; the cursor after it
@ins:           jmp     EKINS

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
                bne     @j
                jsr     EUPX            ; the screen's first: the row above
                jsr     VTAB            ; comes back (none: the first row)
@j:             jsr     ELASTNS         ; its text, columns EQ to ELEND - 1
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
                adc     ELEND           ; most 39: C is clear, so this
                sbc     EQ              ; takes one more off)
                cmp     #EMAXW
                bcs     EBEEPX
                ldy     EQ
                ldx     CV              ; from this row
                jsr     EMOVE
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
                lda     ENB             ; the last row below the screen,
                beq     @rch            ; if any, comes back to fill the
                jsr     EPULLDN         ; screen's rows again
@rch:           jmp     ERCH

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

; Move columns Y to ELEND - 1 of row X to row BASL, from column ER on,
; leaving spaces.  BASL is row X after.
; (BAS2 = BASL + ER - Y first, so that (BAS2),Y is column ER of the
; destination row, then BASL = row X.)
EMOVE:          phy
                lda     ER
                clc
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
                bcs     @row            ; (no borrow)
                dec     BAS2H
@row:           txa
                jsr     BASCALC
                ply
@c:             cpy     ELEND
                bcs     @rts
                lda     (BASL),y
                sta     (BAS2L),y
                lda     #SP
                sta     (BASL),y
                iny
                bra     @c
@rts:           rts

; A and ER = the column for text moved to a new row (EKRETX): two for each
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
                inx                     ; (none: the DEX undone)
@out:           dex                     ; one level less
@col:           txa
                asl     a
                inc     a
                sta     ETMP            ; 2 * X + 1
                lda     #EMAXW + 1      ; room: 39 - (ELEND - EF)
                clc                     ; (the SBC takes one more off,
                adc     EF              ; with C clear)
                sbc     ELEND
                cmp     ETMP
                bcc     @rts            ; less than that: the room
                lda     ETMP
@rts:           sta     ER
                rts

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
; Rows off the screen.  An entry may be longer than the screen: ENA of
; its rows are above the screen's, and ENB below.  They are kept in the
; free memory above the heap, at HEAPNX: nothing allocates while an entry
; is edited, nor while it is parsed (which only checks it), and after
; that they aren't needed.  Each is 40 bytes, the row as the screen
; holds it (column 0's '>' or '+' too, and the high bits), so a pointer
; to one reads like BASL does.  Row n above the screen is kept at HEAPNX
; + 80 * n, and row n below at 40 bytes after that (EADDR); n < 120.
; Row n above is the entry's row n, counted from its first, and the
; screen's rows come after them (EVROW); the rows below are the nearest
; last.  ENB is 0 when the entry runs, since Return runs it only on its
; last row.

        .segment "LANG2"

; BASL = the entry's row A, counted from its first.  Uses X and BAS2.
EVROW:          cmp     ENA
                bcc     @above
                sbc     ENA             ; (C set) on the screen
                clc
                adc     ETOPR
                jmp     BASCALC
@above:         ldx     #0
                jsr     EADDR
                sta     BASL
                sty     BASH
                rts

; BAS2 = where row A above the screen (X = 0) or below it (X = 1) is
; kept: HEAPNX + 40 * (2 * A + X).  It is in A (low) and Y (high) too.
; Uses X.
EADDR:          cpx     #1              ; (C = X)
                rol     a
                tax
                lda     HEAPNX
                ldy     HEAPNX + 1
                inx
@add:           dex
                beq     @done
                clc
                adc     #EMAXW + 1
                bcc     @add
                iny
                bra     @add
@done:          sta     BAS2L
                sty     BAS2H
                rts

; C set if there is no room for another row in the entry: if it has 120
; rows, or if the heap's free memory doesn't reach past where the last
; would be kept, if all of them were off the screen (each side's rows
; then fit, however they are shared).
EROOM:          lda     ELAST           ; the rows: above and on the
                jsr     EVOF            ; screen,
                sec
                adc     ENB             ; and below
                cmp     #120
                bcs     ECHKR
                ldx     #1
                jsr     EADDR
; C set if the 40 bytes at BAS2 aren't free heap: they must end on a page
; below HEAPLIM (where a memory block may start), and RESERVE below the
; value stack, as ALLOCH's would.  (By pages, to be simple.)
ECHK:           lda     BAS2H
                inc     a
                cmp     HEAPLIM
                bcs     ECHKR
                adc     #>RESERVE
                cmp     VSP + 1
ECHKR:          rts

; Before Return runs the entry (ERUNIT): if more than 20 of its rows are
; on the screen,
; the first go above it (and stay on the screen), so that the 3 rows a
; syntax error prints below the entry can't scroll any of it off the top
; before EDERR finds it.
EPRERUN:        lda     ELAST
                sec
                sbc     ETOPR
                cmp     #20
                bcc     ECHKR
                jsr     EPUSHT
                bra     EPRERUN

; Take the last row above the screen (X = 0) or below it (X = 1) back,
; into screen row A.  BASL is that row after.
EPOP:           pha
                dec     ENA,x
                lda     ENA,x
                jsr     EADDR
                pla
                jsr     BASCALC
                ldy     #EMAXW
@c:             lda     (BAS2L),y
                sta     (BASL),y
                dey
                bpl     @c
                rts

; The entry's first row on the screen goes above it, and ETOPR down one
; (the screen is left as it is).
EPUSHT:         lda     ETOPR
                inc     ETOPR
                ldx     #0
; Keep screen row A as the last above the screen (X = 0) or below it (X =
; 1).  C set if there was no room (EROOM checks before a row is added,
; so only Ctrl-E's listing, ESTASH, can run out).
EPUSH:          jsr     BASCALC
                lda     ENA,x
                cmp     #120
                bcs     ECHKR           ; (C set: full)
                phx
                jsr     EADDR
                jsr     ECHK
                plx
                bcs     ECHKR
                inc     ENA,x
                jmp     ECOPY           ; (BASL to BAS2; C stays clear)

; Ctrl-E's listing (EPRE) is about to scroll the screen up (LBREAK): the
; entry's first row goes up one, and if it is at the top it goes above
; the screen.  With no room for it, EPRE gives up (EPREBAD: a beep, and
; the rest isn't listed).  (While editing, EROOM has made sure of room.)
ESTASH:         lda     ETOPR
                bne     @up
                jsr     EPUSHT
                bcc     @up
                jmp     EPREBAD
@up:            dec     ETOPR
                rts

; Room for a row below the cursor's (ENEWROW, EPULLUP): if the entry's
; last row is row 22, it goes below the screen, or, if the cursor is on
; it, the screen scrolls up (ESCRUP).  So the cursor's row stays where it
; is unless it is at the bottom.
EMKROOM:        lda     ELAST
                cmp     #22
                bcc     ESCRUR
                cmp     CV
                bne     EMKBEL
; Room for a row below: the screen scrolls up one, and the entry's first
; row goes above it if it was at the top.
ESCRUP:         jsr     ESTASH
                jsr     SCROLL
                dec     ELAST
                dec     CV
ESCRUR:         rts
EMKBEL:         dec     ELAST           ; (A: row 22)
                ldx     #1
                jmp     EPUSH

; Up from the screen's first row of the entry (EKUP, EJOIN): the row
; above comes back (EPULLUP), or, with none, beep and go on editing
; instead of returning.
EUPX:           lda     ENA
                bne     EPULLUP
                pla                     ; (the return address)
                pla
                jmp     EBEEP

; The last row above the screen comes back, above the screen's rows of
; the entry.  CV stays on its row.  If the entry starts at the top of the
; screen, its rows move down one (and if its last is row 22, that goes
; below the screen first).
EPULLUP:        lda     ETOPR
                bne     @room
                jsr     EMKROOM         ; (CV is 0)
@down:          ldx     ELAST           ; (from the last up)
@d:             txa
                inx
                jsr     ECPROW          ; (row X to X + 1)
                dex
                dex
                bpl     @d
                inc     ELAST
                inc     CV
                lda     #1              ; (ETOPR stays 0)
@room:          dec     a               ; (A: ETOPR)
                sta     ETOPR
                ldx     #0
                jmp     EPOP

; Down arrow on the screen's last row of the entry (EKDOWN): the row
; below comes back, if there is one; if not, the cursor goes to the end
; of the text.
EKDNX:          lda     ENB
                bne     @pull
                jmp     ECEND
@pull:          inc     CV
; The last row below the screen comes back, below the screen's rows of
; the entry (which scroll up first if the last is row 22).
EPULLDN:        lda     ELAST
                cmp     #22
                bcc     @room
                jsr     ESCRUP
@room:          inc     ELAST
                lda     ELAST
                ldx     #1
                jmp     EPOP
