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
; last rows; ELS, the next row for the lexer (and for EINDENT, which
; reads the rows into IN too); ERUN, nonzero to run the entry; EEND, the
; row after a syntax error's message (1: none); ETMP, ELEND, ER and EF,
; scratch for splitting and joining rows; EDITF, Ctrl-E's flag; ENA and
; ENB, the rows above and below the screen.
;
; The editor lives in what was the Monitor's disassembler ($F882-$FA3F,
; less the two pieces of the 80-column firmware that stay: lang.cfg,
; patches.s), with some of it in the Monitor's other free blocks and in
; $D000-$F7FF; the .segment lines say which.

; A row's last column, EMAX, is 39, or 79 in 80 columns: one less than
; the window's width (EGETLN sets it).  The comments count in 40.
SP      = ' ' | $80                     ; a space on the screen
BASL    = $28                           ; the Monitor's pointer to the
BASH    = $29                           ; cursor's row in screen memory
BAS2L   = $2A                           ; (a second row pointer, the
BAS2H   = $2B                           ; Monitor's, for scrolling)
PCL     = $3A                           ; the Monitor's PC (for INSDS1)
PCH     = $3B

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
; A row's memory, from here: column Y of the screen's row at BASL or
; BAS2L, or of an entry's row kept off the screen, in the heap's free
; memory (EADDR).  SLDA and SSTA keep X, Y and the flags (so the flags
; after SLDA aren't the LDA's: compare what it gives).
; In 80 columns (80STORE on: con.text(80)) the screen's column Y is byte
; Y / 2 of the row, in aux memory (HIPAGE) for an even Y and main memory
; for an odd one; a row kept off the screen is its 80 bytes in a row.
; (RAMBUILD: the screen is main memory's, while the language runs with
; aux memory in, and the heap is aux memory's: in 40 columns these
; switch main memory in for the screen, $0400-$07FF, only.  In 80
; columns 80STORE says which memory that is, whatever RAMRD and RAMWRT
; say.  This code is in the language card, which they don't change.)
.macro  SLDA    ptr
                jsr     .ident(.concat("SRD", .string(ptr)))
.endmacro
.macro  SSTA    ptr
                jsr     .ident(.concat("SWR", .string(ptr)))
.endmacro
        .pushseg
.ifdef RAMBUILD
        .segment "LANG2"                ; (for room)
.else
        .segment "LANG"
.endif
SRDBAS2L:       phx
                ldx     #BAS2L
                bra     SRD
SRDBASL:        phx
                ldx     #BASL
SRD:            php
                phy
                jsr     SCOL
                lda     (SCP)
                bra     SEND
SWRBAS2L:       phx
                ldx     #BAS2L
                bra     SWR
SWRBASL:        phx
                ldx     #BASL
SWR:            php
                phy
                pha
                jsr     SCOL
                pla
                sta     (SCP)
SEND:           bit     RD80COL         ; (80 columns: main memory's
                bpl     @40             ; half again)
                sta     LOWSCR
@40:
.ifdef RAMBUILD
                sta     RAMRDON         ; (aux memory again)
                sta     RAMWRTON
.endif
                ply
                plp
                plx
                rts
; SCP = the address of column Y of the row at (0,X), switching in the
; memory it is in.  Uses A and Y.
SCOL:           tya
                bit     RD80COL
                bpl     @40
                lsr     a               ; 80 columns: byte Y / 2, in aux
                bcs     @add            ; memory for an even column
                sta     HIPAGE
.ifdef RAMBUILD
                bra     @add
@40:            sta     RAMRDOFF        ; (40 columns: main memory)
                sta     RAMWRTOFF
.else
@40:
.endif
@add:           clc
                adc     0,x
                sta     SCP
                lda     1,x
                adc     #0
                sta     SCP + 1
                rts
        .popseg
XBRA    = $80

        .segment "LANGD1"

; The editing loop.  (RDKEY gives the key with its high bit set.)  The
; handlers are in LANGD1B, in an order that keeps them in reach.
; Each handler ends by jumping back here (EDLOOP or EDLOOPB), or goes to
; LOOP to run the entry or start a new one.  The //e's keys: right arrow
; $95 (Ctrl-U), up arrow $8B (Ctrl-K), down arrow $8A (Ctrl-J), Delete
; $FF, left arrow $88 (Ctrl-H); Return $8D, Ctrl-X $98, Ctrl-E $85 and
; Tab $89 (the other control keys, ECTRL); $A0-$FE are characters to
; insert ('}' first goes to ECLOSE).  The handler for left arrow and
; Delete gets the key in A, to tell them apart.
EDLOOP:         jsr     EKEY            ; (BASL is the cursor's row)
                cmp     #$95            ; right arrow
                XB      XBEQ, EKRIGHT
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
                jsr     ECLOSE          ; (C set: done; the cursor after it)
                XB      XBCS, EKRIGHT
                XB      XBRA, EKINS     ; (C clear: insert it, A the key)
@ctl:           jmp     ECTRL           ; Return, Ctrl-X, Ctrl-E, Tab
; Down arrow on the screen's last row of the entry (EKDOWN, EKDNX).
EKEND:          jsr     EKDNX
                bra     EDLOOP

        .segment "LANGD1B"

; Insert a character, if there are fewer than EMAX - 1 in the row (the
; cursor may be after the last).
; A is the key.  The test is that column EMAX - 1 (38) is a space, with
; the cursor before column 39; if so, columns CH to 37 move right one,
; the character goes in column CH, and the cursor moves right (on into
; EKRIGHT).  Otherwise the row is wrapped (EWRAP), which comes back here,
; or beeps.  With the cursor in column 39, a space in column 38 is the
; entry's (typed there, or moved past), though it looks the same as the
; row's padding: writing the character over it would join two words
; (return q would become returnq).  So the row counts as full; EWRAP
; moves the space with the text after the row's last break.
EKINS:          tax                     ; X: the character
                ldy     EMAX
                dey
                lda     CH
                cmp     EMAX
                bcs     @full           ; (the cursor in column 39)
                SLDA    BASL
                cmp     #SP
                beq     @r
@full:          jmp     EWRAP           ; the row is full
@r:             cpy     CH              ; move columns 37 down to CH
                beq     @put            ; right one (Y: the column
                dey                     ; each goes to, 38 down)
                SLDA    BASL
                iny
                SSTA    BASL
                dey
                bra     @r
@put:           txa                     ; (Y = CH)
                SSTA    BASL
; Right arrow.
; (Up to column EMAX, one after the last a character can be in.)
EKRIGHT:        lda     CH
                cmp     EMAX
                bcs     EDLOOPB
                inc     CH
EDLOOPB:        XB      XBRA, EDLOOP    ; (in reach, back in LANGD1)

; Up and down arrows.
; Up beeps on the entry's first row; down on the last row moves to the
; end of its text (EKEND).  The column stays.
EKUP:           jsr     EUPX            ; (on the screen's first row: the
                dec     CV              ; row above comes back)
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
; character there, with a space into column 39 (EMOVE).  In column 1
; both go to EJOIN (which beeps for left arrow), with C set for Delete.
EKLEFT:         cmp     #$FF            ; C set for Delete, clear for left
                ldy     CH              ; arrow
                dey
                beq     EKJOIN          ; at column 1: the start
                sty     CH
                bcc     EDLOOPB         ; left arrow: done
                sty     ER              ; Delete: columns CH+1 to 39 move
                iny                     ; left one
                sty     EF
                lda     WNDWDTH         ; (EMAX + 1)
                sta     ELEND
                ldx     CV
                jsr     EMOVE
                bra     EDLOOPB

EKJOIN:         jmp     EJOIN           ; (a trampoline, for reach)

; EMORE2: the end of EMORE (LANGD2), here for room (and at the end, in
; reach of EMORE's branch).  A is the column for the new row (two for
; each bracket open, plus one), cut to 0-31 so that a deep entry starts
; again from the left.  ENEWR2: a new row below the cursor's, with the
; cursor on it; beep if there is no room (falling into EBEEP).
EMORE2:         and     #$1F            ; (EMORE; deep: start again from
                sta     CH              ; the left)
ENEWR2:         jsr     ENEWROW
                bcc     EDLOOPB
; Beep, and go on editing.
EBEEP:          jsr     BELL
                bra     EDLOOPB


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

; The entry's next row, in IN for the lexer, with ELS the one after
; (ENROW).  C clear at the end, unless brackets are still open: then
; edit it again.
; Called by NEXTL (pkgs.s) when the lexer reaches the end of a row, and
; by EGRUN for the first row.  After the last row, NESTN is counted down
; for the open block EGRUN started it with: 0 means every bracket is
; closed, and C clear tells the lexer it is the end (T_EOF).  Otherwise
; EMORE, below, which doesn't return.
ENEXTL:         lda     ELAST           ; (counted from the first row)
                jsr     EVOF
                cmp     ELS
                bcs     ENROW           ; a row is left
                dec     NESTN           ; (the entry's own)
                beq     ENROWR          ; (the end: C clear, from the
                                        ; compare: an RTS)
                .byte   $24             ; (skip the SEC, with C still
                                        ; clear: BIT zp)
; Parsed to the end with brackets still open: a new row at the end,
; indented two spaces for each.
; The parse is abandoned (the 6502 stack reset, PARSING cleared); the
; code written so far is thrown away, and Return parses the entry again
; from its first row.  NESTN is the brackets still open (the entry's own
; level is taken off).  Goes on in EMORE2 (LANGD1B).
; EDERR abandons the parse the same way, and comes in at EDEDIT, with C
; set to tell them apart.
EDEDIT:         sec                     ; (EDERR)
EMORE:          ldx     #$FF            ; (C clear: EMORE)
                txs
                stz     PARSING
                bcs     EDAGAIN         ; (EDERR)
                lda     ELAST           ; the new row goes after the last
                sta     CV
                lda     NESTN           ; column 2 * NESTN + 1
                asl     a
                inc     a
                XB      XBRA, EMORE2

; The row for the lexer (ENEXTL, above, which is the entry to this): row
; ELS of the entry, into IN, and ELS the one after.  The row's text,
; columns 1 up to the last that isn't a space, goes into IN from IN + 0,
; with the high bits cleared and a 0 after it, and LEXP = 0; then C is
; set.
ENROW:          lda     ELS
                inc     ELS
                jsr     EVROW           ; (C clear: a kept row, in IN)
                bcc     @done
                jsr     ELASTNS         ; leave out the spaces at the end
                lda     #0              ; (column Y goes to IN - 1 + Y)
@c:             sta     IN,y            ; (the 0 first, at the end)
                SLDA    BASL   
                and     #$7F
                dey
                bpl     @c              ; (column 0, the '>' or '+', is
                                        ; read but not stored)
@done:          stz     LEXP
                jsr     VTAB            ; (BASL back for printing)
                sec
ENROWR:         rts                     ; (ENEXTL's, with C clear)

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
; TOKS + 1 (IN starts at column 1).  The parse is abandoned in EMORE's
; code, which comes back to EDAGAIN.
EDERR:          bit     PARSING
                bmi     EDEDIT          ; (abandon the parse: EMORE)
EDLOOP2:        jmp     LOOP
EDAGAIN:        lda     CV              ; the entry ends three rows up
                sta     EEND            ; (for Ctrl-X)
                sbc     #3              ; (the caret and the message may
                tax                     ; have scrolled it; C set, from
                sbc     ELAST           ; EDEDIT: CV is at least 3)
                stx     ELAST
                clc                     ; (A: how far it moved)
                adc     ETOPR
                bmi     EDLOOP2         ; (off the top)
                sta     ETOPR
                dec     ELS             ; the row with the error, counted
                                        ; from the first (ELS is free now:
                                        ; the parse is over)
@back:          lda     ELS             ; above the screen's rows: bring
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

; The prompt (LOOP): edit a new entry, or take the entry's first row to
; parse it.  A is PARSING ($81), with NESTN as if in a block.
; With ERUN clear, a new entry: a '>' row of its own, under whatever was
; printed last, and the editing loop.  That never returns here: running
; it goes through ERUNIT and LOOP, which calls EGETLN again, now with
; ERUN set (EGRUN).
EGETLN:         lda     ERUN
                bne     EGRUN
                jsr     EFREE           ; no rows off the screen yet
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
                jsr     ECLR            ; (Y = 0)
                iny                     ; the cursor after the '>'
                sty     CH
; ENOMSG: no error message below the entry (EEND = 1, for Ctrl-X), and
; edit it.  (EPRE comes here too.)
ENOMSG:         lda     #1              ; (no error message)
                sta     EEND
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

; A new row below the cursor's, with the cursor on it.  C set if there
; is no room.
; The rows below the cursor's move down one, and the new row is cleared
; with '+' in column 0 (on into ECLR, which leaves C clear); ELAST and CV
; move down one, and BASL is the new row.  If the entry's last row is
; already row 22 (the bottom row, 23, is kept empty), it goes below the
; screen first, or the screen scrolls up if the cursor is on it
; (EMKROOM).
ENEWROW:        jsr     EROOM           ; (C set: no room for more rows)
                bcs     ENWRTS
                jsr     EMKROOM
                lda     CV              ; move the rows below down
                jsr     EDOWN
                lda     CV              ; clear the new one
                ldx     #'+' | $80
; Clear row A, with X in column 0.  BASL is that row after, Y is 0, and C
; is clear (BASCALC always leaves it so: its last ASL shifts out bit 6 of
; (A AND $18) + 0 or $80).
; (X is a screen character: '>' or '+' with the high bit, or SP.)
ECLR:           jsr     BASCALC
                ldy     EMAX
                lda     #SP
@c:             SSTA    BASL           ; columns 39 down to 1
                dey
                bne     @c
                txa
                jmp     SWRBASL         ; column 0 (Y is 0: SSTA BASL)


; A = screen row A, counted from the entry's first row (ENEXTL, EINDENT;
; the rows above the screen come first: EVROW).
EVOF:           sec
                sbc     ETOPR
                clc
                adc     ENA
ENWRTS:         rts                     ; (ENEWROW's too)

        .segment "LANG"

; Indent the cursor's row as Return would have (Tab, and ECLOSE): its
; text, from its first character (EF) to its last (ELEND - 1), moves to
; the column EINDENT gives (ER), and the cursor goes to its start.  C is
; set after (from the CMP, or EMOVE's).
; (EINDENT counts the brackets before the cursor: with the cursor at the
; text's start, those before the row.)  BASL is the cursor's row.
EREIND:         jsr     ETEXT           ; (Y = EF)
                sty     CH
                jsr     EINDENT         ; (A = ER)
                sta     CH
                cmp     EF
                beq     EBRKR           ; (it is there: EMOVE would clear it)
                ldx     CV
                jmp     EMOVE           ; (in place, either way)

; X = where A is in EBRACK, with Z set, or $FF with Z clear.  (Here,
; before EINDENT, for EREIND's branch.)
EBRK:           ldx     #EBRKEND - EBRACK - 1
@t:             cmp     EBRACK,x
                beq     EBRKR
                dex
                bpl     @t
EBRKR:          rts                     ; (EREIND's too)

; A and ER = the column for the text EF to ELEND - 1 of the cursor's row
; (EKRETX, EREIND): two for each bracket open before the cursor, one
; fewer if the text starts with a closing one, and no further than leaves
; room for the text.  BASL is the cursor's row (and after).
; Also EWB: in the cursor's row, the last comma, semicolon, opening
; bracket, or operator followed by a space (@op), outside a string,
; before the cursor and before column 38, as its index in IN (its column
; less 1), or $FF if there is none (for EWRAP).
; The brackets are counted in ETMP, outside strings, from the entry's
; first row (each row read into IN in turn by ENROW, so ELS is the next;
; the cursor's row, ELS = ER, ends at the cursor): +1 for each of ( [ {,
; -1 for each of ) ] }, and 0 if more have closed.  A string ends at a
; closing quote or the end of its row; a backslash in one skips the next
; character.  Then the column is 2 * depth + 1, after the '+'; if there
; isn't room for the text there, it goes at 39 less its length, so that
; it ends in column 38.
EINDENT:        stz     ETMP
                stz     ELS
                lda     CV              ; ER: one after the cursor's row,
                jsr     EVOF            ; counted from the first
                inc     a
                sta     ER
@row:           jsr     ENROW           ; (Y = $FF; BASL: the cursor's row)
                lda     ELS
                cmp     ER
                php                     ; (C set: the cursor's row, the last)
                bcc     @code
                ldx     CH              ; it ends at the cursor
                stz     IN - 1,x
                sty     EWB             ; (none yet: $FF, Y)
                .byte   $2C             ; (skip the INC: BIT abs)
@open:          inc     ETMP
; A break for EWRAP, unless in column 38, the row's last (or Y $FF):
; nothing would come after it to move, and the row would still be full.
@brk:           tya                     ; (column Y + 1)
                inc     a
                inc     a
                cmp     EMAX
                bcs     @code
                sty     EWB
@code:          iny                     ; outside a string
                lda     IN,y
                beq     @next
                cmp     #'"'
                beq     @str
                jsr     EBRK            ; a bracket, ',' or ';'?
                bne     @op
                cpx     #6
                bcs     @brk            ; (',' or ';')
                cpx     #3
                bcs     @open           ; (an opening one)
                dec     ETMP
                bra     @code
; An operator's last character, followed by a space, is a break too:
; anything but a space (or a control character), a letter, a digit, '_'
; or '.' (closing brackets and '"' are taken above).  No operator can end
; a statement (ENDQ, lex.s), and the space keeps a two-character one
; (==, =>, +=) and a number's exponent (1e+5) whole.
@op:            cmp     #'.'
                beq     @code
                cmp     #' ' + 1
                bcc     @code
                jsr     ISALNUM         ; (keeps Y)
                bcc     @code
                ldx     IN + 1,y        ; followed by a space?
                cpx     #' '
                beq     @brk
                bra     @code
@str:           jsr     STRSKIP         ; to the closing quote (C set),
                bcs     @code           ; or the row's end
@next:          plp
                bcc     @row
                ldy     EF              ; the text's first character: a
                SLDA    BASL           ; closing bracket?
                and     #$7F
                jsr     EBRK
                cpx     #3              ; (C clear if so)
                lda     ETMP            ; the depth, one less if so
                sbc     #0
                bpl     @col
                lda     #0              ; (negative: 0)
@col:           asl     a               ; (C clear: A was 0-127)
                inc     a
                sta     ETMP            ; 2 * depth + 1
                lda     WNDWDTH         ; room: 39 - (ELEND - EF)
                adc     EF              ; (the SBC takes one more off,
                sbc     ELEND           ; with C clear)
                cmp     ETMP
                bcc     @rts            ; less than that: the room
                lda     ETMP
@rts:           sta     ER
                rts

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
                ldy     #0
                SLDA    BASL
                cmp     #'+' | $80
                bne     @bad
                dex
                bra     @up
@bad:
EPREBAD:        jsr     BELL            ; (the value stays printed, and a
                jmp     LOOP            ; new prompt goes below it)
EPREOK:         stz     EDITF           ; (editing again: ALLOCH may
                jmp     ENOMSG          ; collect)

        .segment "LANG2"

; A = the room left on the row being printed: 255 less its length so far
; (CAPCOL, pkgs.s) while to.str or os.save takes the output (SAVCSW set),
; as to.val reads rows of up to 255; else 40 less the cursor's column,
; on the screen (and for Ctrl-E's editing).  So the same rules break the
; rows of a list (PRLIST, ops.s), a string (QSPLIT) and a function's code
; (MEASURE, listing.s) everywhere.  (CAPCOL wraps past 255, but a row that long
; can't be read back anyway.)  Uses X.
; (The width less CH, W - CH, is ~(CH - W - 1), so both are an EOR #$FF
; at the end.)
ROWROOM:        jsr     ECOL            ; (CH)
                clc                     ; (CH - W - 1)
                sbc     WNDWDTH
                ldx     SAVCSW + 1
                beq     @eor            ; the screen
                lda     CAPCOL
@eor:           eor     #$FF
                rts

; For PRQSTR (ops.s), which asks only with fewer than 8 columns left
; (room for an escape and '" +'): C set if a string, with SAL characters
; left, is to go on on the next row here, as the rest and its closing
; quote would take all but one of them, or more (so a string that fits
; isn't split).  Never while MEASURE measures (LMEAS), which would print
; the break into the measuring.  A is the room less 8 (ROWROOM - 8, as
; PRQSTR works it out), with C clear.
QSPLIT:         ldx     SAL + 1         ; C set if SAL is 256 or more
                cpx     #1
                bcs     @meas
                adc     #6              ; room - 2 (C clear)
                eor     #$FF            ; C set if SAL >= room - 2
                sec
                adc     SAL
@meas:          bit     LMEAS           ; (keeps C)
                bpl     @rts
                clc                     ; measuring: no
@rts:           rts


; The brackets, for EINDENT (EBRK): the closing ones (0-2), then the
; opening ones (3-5); then ',' and ';' (6-7), EWRAP's other breaks.
EBRACK:         .byte   ")]}([{,;"
EBRKEND:

; The control keys that aren't arrows or Delete (EDLOOP): Return,
; Ctrl-X, Ctrl-E and Tab.  Others do nothing.
ECTRL:          cmp     #$8D            ; Return
                beq     EKRETX
                cmp     #$98            ; Ctrl-X
                beq     ECTRLX
                cmp     #$85            ; Ctrl-E
                beq     ECTRLE
                cmp     #$89            ; Tab: the row's indent again
                bne     EDLOOPK
                jsr     EREIND
                bra     EDLOOPK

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
@c:             SLDA    BASL           ; (column 0, '>', if it's empty)
                and     #$7F
                cmp     #'.'
                beq     @ok
                jsr     ISALNUM
                bcs     EBEEPX
@ok:            dey                     ; from the last column down to 1
                bne     @c
                lda     #$85
                sta     EDITF
EKRUN:          jmp     ERUNIT          ; (EKRETX's too)
EBEEPX:         jmp     EBEEP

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
                beq     EKRUN           ; the last) the last row: run it
@none:          ldy     CH              ; (ELEND = CH)
                dey
@text:          jsr     ESPLIT
                bcs     EBEEPX          ; no room
; The cursor to column ER, and go on editing (EJOIN ends here too).
ERCH:           lda     ER
                sta     CH
EDLOOPK:        jmp     EDLOOP

; Delete at the start of a row (EKLEFT): join it to the row above, with
; a space between, if it fits.  Left arrow there beeps.
; C is set for Delete, clear for left arrow (EKLEFT).  The row's text,
; without its indent, goes after the text of the row above (with no
; space if either is empty), the row is taken out, and the cursor goes
; where the text now starts.  Beeps on the first row, or if the joined
; row would be over 38 characters.
EJOIN:          bcc     EBEEPX          ; left arrow
                jsr     EUPX            ; the screen's first: the row above
                jsr     VTAB            ; comes back (none: the first row)
                jsr     ETEXT           ; its text, columns EF to ELEND - 1
                lda     CV              ; (1 and 1 if it is empty) goes in
                dec     a               ; the row above, at column ER
                jsr     BASCALC
                jsr     ELASTNS
                beq     @at             ; (empty: column 1)
                lda     ELEND           ; a space, unless nothing moves
                cmp     EF
                beq     @at
                iny
@at:            iny
                sty     ER
                tya                     ; room for it?
                clc                     ; (ER + its length must be at
                adc     ELEND           ; most 39: C is clear, so this
                sbc     EF              ; takes one more off)
                cmp     EMAX
                bcs     EBEEPX
                ldx     CV              ; from this row
                jsr     EMOVE           ; (keeps X)
@up:            cpx     ELAST           ; take the row out: the rows
                bcs     @clr            ; below move up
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
                beq     ERCH            ; if any, comes back to fill the
                jsr     EPULLDN         ; screen's rows again
                bra     ERCH

; '}' (EDLOOP): typed with only spaces before it in its row, it goes in
; the last of them, and the row is indented again (EREIND), with the
; cursor after it.  Otherwise (and in column 1) it is inserted as any
; character is (EKINS).
; A is the key.  C set if the } went in (EDLOOP then moves the cursor
; right, after it: EKRIGHT); C clear to insert it, with A still the key.
ECLOSE:         pha                     ; (the key)
                lda     CH              ; the first character before the
                sta     ELEND           ; cursor, or CH if there is none
                jsr     EFIRST1
                pla
                cpy     CH
                bne     @ins            ; some text before it
                dey
                beq     @ins            ; column 1
                SSTA    BASL           ; over the space before the cursor
                jmp     EREIND          ; (which leaves C set)
@ins:           clc
                rts

; Split the cursor's row at the cursor (EKRETX, EWRAP): its columns CH
; to Y, without the spaces before them (EF on), go on a new row below at
; the column EINDENT gives (ER), with the cursor on it.  C set if there
; is no room for a row (and nothing moved).
ESPLIT:         iny
                sty     ELEND
                ldy     CH
                jsr     EFIRST          ; (leading spaces stay behind)
                jsr     EINDENT         ; ER = its new column
                jsr     ENEWROW         ; (BASL: the new row)
                bcs     @rts            ; no room
                ldx     CV              ; from the row being split
                dex
                jsr     EMOVE           ; move the text
                clc
@rts:           rts

; A character typed into a full row (EKINS): wrap the row after its
; last comma, semicolon, opening bracket, or operator followed by a
; space, outside a string (EINDENT's EWB), as if Return were pressed
; after it (ESPLIT), and then insert the character, with the cursor
; where its text went.  Beep if there is none, or no room for a row.  A
; row isn't broken anywhere else, as the end of a row may end a
; statement (as in Go: SEMIQ, lex.s); after these it never does, and it
; can't be in a string.  The row is full, so its text ends in column 38
; (ELEND 39).  X is the key.
EWRAP:          phx                     ; (the key)
                lda     CH              ; (and the cursor's column)
                pha
                lda     EMAX            ; the whole row
                sta     CH
                jsr     EINDENT         ; EWB: its last break, or $FF
                ldy     EWB
                iny
                beq     @no             ; (none)
                iny                     ; the text after it, to column 38
                sty     CH
                ldy     EMAX
                dey
                jsr     ESPLIT
                bcs     @no             ; (no room for a row)
                pla                     ; the cursor: in the text that
                cmp     EF              ; moved, it moves with it
                bcc     @old
                sbc     EF
                clc
                adc     ER
                .byte   $2C             ; (BIT abs: past the DEC)
@old:           dec     CV              ; (or it stays in its row)
                sta     CH
                jsr     VTAB
                pla
                jmp     EKINS           ; (now with room)
@no:            pla
                sta     CH
                pla
                jmp     EBEEP

; ---------------------------------------------------------------------------
; Row helpers.  BASL is the row they work on.

; Y = the last column of row BASL with a character, or 0 (with Z set).
; (Z is clear when one is found.)  (In the disassembler's space, for
; room.)
        .pushseg
        .segment "LANGD2"
ELASTNS:        ldy     EMAX
@l:             SLDA    BASL
                cmp     #SP
                bne     @rts
                dey
                bne     @l
@rts:           rts
        .popseg

; ELEND = one past the last column of row BASL with a character (1 if
; it is empty), then EFIRST1.
ETEXT:          jsr     ELASTNS
                iny
                sty     ELEND
; Y and EF = the first column from column 1 (EFIRST1) or from Y (EFIRST),
; before ELEND, with a character, or ELEND.
EFIRST1:        ldy     #1
EFIRST:         cpy     ELEND
                bcs     @rts
                SLDA    BASL   
                cmp     #SP
                bne     @rts
                iny
                bra     EFIRST
@rts:           sty     EF
                rts

; Move columns EF to ELEND - 1 of row X to row BASL, from column ER on,
; leaving spaces.  BASL is row X after; keeps X; C is set (EREIND relies
; on that).
; (BAS2 is the row it goes to, and EDLT = ER - EF: column Y of row X goes
; to column Y + EDLT.)  To the left it copies from the first column,
; otherwise from the last, so that it can move text within a row (but
; not by 0: that clears it).
EMOVE:          lda     BASL
                sta     BAS2L
                lda     BASH
                sta     BAS2H
                txa
                jsr     BASCALC
                lda     ER
                sec
                sbc     EF
                sta     EDLT
                bcc     @up             ; (C clear: to the left)
                ldy     ELEND           ; to the right: from the last
@dn:            cpy     EF
                beq     @rts
                dey
                jsr     @mv
                bra     @dn
@up:            ldy     EF              ; to the left: from the first
@u:             cpy     ELEND
                bcs     @rts
                jsr     @mv
                iny
                bra     @u
@mv:            SLDA    BASL            ; column Y
                phy
                pha
                tya
                clc
                adc     EDLT
                tay
                pla
                SSTA    BAS2L           ; to column Y + EDLT
                ply
                lda     #SP
                SSTA    BASL
@rts:           rts

; ---------------------------------------------------------------------------
; Rows off the screen.  An entry may be longer than the screen: ENA of
; its rows are above the screen's, and ENB below.  They are kept in the
; free memory above the heap, at HEAPNX: nothing allocates while an entry
; is edited, nor while it is parsed (which only checks it), and after
; that they aren't needed.  Each is 40 bytes (80 in 80 columns: EMAX +
; 1), the row's characters in order (column 0's '>' or '+' too, and the
; high bits), so SLDA reads one as it reads the screen.  Row n above the
; screen is kept at HEAPNX + 80 * n (160 in 80 columns), and row n
; below at a row's bytes after that (EADDR); n < 120.
; Row n above is the entry's row n, counted from its first, and the
; screen's rows come after them (EVROW); the rows below are the nearest
; last.  ENB is 0 when the entry runs, since Return runs it only on its
; last row.

        .segment "LANG2"

; Before Return runs the entry (ERUNIT): if more than 20 of its rows are
; on the screen, the first go above it (and stay on the screen), so that
; the 3 rows a syntax error prints below the entry can't scroll any of it
; off the top before EDERR finds it.
EPRERUN:        lda     ELAST
                sec
                sbc     ETOPR
                cmp     #20
                bcc     @rts
                jsr     EPUSHT
                bra     EPRERUN
@rts:           rts

; (BRK in the Monitor prints the PC with this, the disassembler's, in
; the disassembler's own place.)
        .pushseg
        .segment "LANGD1"
; The Monitor's BRK handler calls INSDS1 ($F882 before) to print the
; address of the BRK, and patches.s points it here.  This one prints
; only a Return, the address in hex and a '-' (PRYX2), with none of the
; disassembler's work after it.
        .export INSDS1
INSDS1:         ldx     PCL
                ldy     PCH
                jmp     PRYX2
        .popseg

        .pushseg
        .segment "LANG"                 ; (for room)
; A key for EDLOOP: RDKEY, with BASL the cursor's row, and the cursor's
; column in CH before and after (ECOL).
EKEY:           jsr     ECOL
                jsr     VTAB
                jsr     RDKEY
                pha
                jsr     ECOL
                pla
                rts
        .popseg

; A = CH = the cursor's column, with Z set if it is 0.  In 80 columns
; (80STORE on: con.text(80)) the firmware keeps the column as OURCH, and
; leaves CH and OLDCH 0 after it prints or reads a key; a CH set since,
; one that isn't OLDCH, is the column instead, as the firmware takes it
; (its routines do the same first).  So here CH, OURCH and OLDCH all
; become the column, and a CH set after this is taken unless it is the
; same.  OURCV becomes CV, as its routines would make it if its mode
; byte allowed (Reset sets it so that they don't).  Keeps X and Y.
; (ERROR, ROWROOM, con.at and the prompt call this before reading CH.)
ECOL:           bit     RD80COL
                bpl     @ch
                lda     CV
                sta     OURCV
                lda     CH
                cmp     OLDCH
                beq     @old
                sta     OURCH
@old:           lda     OURCH
                sta     CH
                sta     OLDCH
@ch:            lda     CH
                rts

; The rows off the screen.  Each is a heap object of its own, a block
; of values (TG_BLK), so the collector moves it like any other:
;
;       +0  TG_BLK, size    the header
;       +3  link            the row kept before it on the same side (a
;                           TG_BLK value), or an integer for none
;       +6  text            the row's columns from 0 up to the last that
;                           isn't a space, with the high bits cleared,
;                           then a 0, and 0s to a multiple of 3
;
; The text reads to the collector as values whose tags are characters,
; below $80, which it doesn't follow.  EUP is the last row kept above the
; screen and EDN the last below it (the nearest the screen): each is a
; stack, ENA and ENB rows deep, and one of the collector's roots
; (ROOTLO, gc.s).  EFREE lets them go, at each new entry and once an
; entry has been checked, so the heap has their memory back.

; BAS2 = the last row kept above the screen (X = 0) or below it (X = 3).
ETOP:           lda     EUP + 1,x
                sta     BAS2L
                lda     EUP + 2,x
                sta     BAS2H
                rts

; BAS2 += 6: from a kept row to its text.
E6:             lda     BAS2L
                clc
                adc     #6
                sta     BAS2L
                bcc     @rts
                inc     BAS2H
@rts:           rts

; No rows off the screen (a new entry, COLD, and an entry that has been
; checked: main.s).
EFREE:          stz     ENA
                stz     ENB
                stz     EUP             ; (tag 0: an integer, which the
                stz     EDN             ; collector doesn't follow)
                rts

; The entry's row A, counted from its first, for ENROW: on the screen,
; BASL = it, with C set; above it, its text from column 1 and its 0 into
; IN, with C clear and Y = $FF.
EVROW:          cmp     ENA
                bcc     @above
                sbc     ENA             ; (C set) on the screen
                clc
                adc     ETOPR
                jsr     BASCALC
                sec
                rts
; (It is ENA - 1 - A rows down the stack.)
@above:         eor     #$FF            ; ENA - 1 - A (C clear)
                adc     ENA
                pha
                ldx     #0
                jsr     ETOP
                plx
@down:          dex
                bmi     @text
                ldy     #5              ; the link's address
                lda     (BAS2L),y
                pha
                dey
                lda     (BAS2L),y
                sta     BAS2L
                pla
                sta     BAS2H
                bra     @down
@text:          jsr     E6
                ldy     #0
@c:             iny
                lda     (BAS2L),y
                sta     IN - 1,y
                bne     @c
                ldy     #$FF            ; (as the screen's leaves it:
                clc                     ; EINDENT)
                rts

; C set if there is no room for another row in the entry: if it has 120
; rows.
EROOM:          lda     ELAST           ; the rows: above and on the
                jsr     EVOF            ; screen,
                sec
                adc     ENB             ; and below
                cmp     #120
                rts

EFULL:          jmp     EPREBAD         ; (EPUSH's)

; The entry's first row on the screen goes above it, and ETOPR down one
; (the screen is left as it is).
EPUSHT:         lda     ETOPR
                inc     ETOPR
                ldx     #0
; Keep screen row A as the last above the screen (X = 0) or below it (X =
; 3): a new object, allocated as any other (so with no room, out of
; memory; and ALLOCH doesn't collect while Ctrl-E's listing is printed).
; At most 120 on a side: past that, beep and give up the entry, as EPRE
; gives up a listing, with a new prompt below it (EPREBAD).
EPUSH:          jsr     BASCALC         ; (keeps X)
                lda     ENA,x
                cmp     #120
                bcs     EFULL
                phx
                jsr     ELASTNS         ; Y = the text's last column
                iny                     ; the size: 6, and 3 for each 3
                lda     #6              ; of the Y + 2 bytes of the text
                clc                     ; and its 0
@size:          adc     #3
                dey
                dey
                dey
                bpl     @size
                sta     T0
                stz     T1
                lda     #TG_BLK
                jsr     ALLOCH          ; PTR1 = it
                plx
                inc     ENA,x
                lda     PTR1 + 1        ; it becomes the last, and links to
                pha                     ; the one before
                lda     PTR1
                pha
                lda     #TG_BLK
                pha
                ldy     #3
@link:          lda     EUP,x
                sta     (PTR1),y
                pla
                sta     EUP,x
                inx
                iny
                cpy     #6
                bne     @link
                lda     PTR1            ; BAS2 = its text
                sta     BAS2L
                lda     PTR1 + 1
                sta     BAS2H
                jsr     E6
                jsr     ELASTNS
@c:             SLDA    BASL
                and     #$7F
                sta     (BAS2L),y
                dey
                bpl     @c
                rts

; Ctrl-E's listing (EPRE) is about to scroll the screen up (LBREAK): the
; entry's first row goes up one, and if it is at the top it goes above
; the screen.  With no room for it, EPRE gives up (EFULL).
ESTASH:         lda     ETOPR
                bne     @up
                jsr     EPUSHT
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
                ldx     #3
                jmp     EPUSH

; Up from the cursor's row (EKUP, EJOIN): if it is the screen's first of
; the entry, the row above comes back (EPULLUP), or, with none, beep and
; go on editing instead of returning.
EUPX:           lda     CV
                cmp     ETOPR
                bne     ESCRUR          ; (not the first: RTS)
                lda     ENA
                bne     EPULLUP
                pla                     ; (the return address)
                pla
                jmp     EBEEP

; The last row above the screen comes back, above the screen's rows of
; the entry.  CV stays on its row.  If the entry starts at the top of the
; screen, its rows move down one (and if its last is row 22, that goes
; below the screen first).
; (ETOPR is $FF for a while at the top, which EMKROOM and EDOWN don't
; read here: EMKROOM reads it only to scroll, in ESCRUP, which needs the
; cursor on the entry's last row at row 22, and here the cursor is on
; its first, at the top (EUPX), or three rows below its last (EDERR).)
EPULLUP:        dec     ETOPR           ; the row above the first
                bpl     @room
                jsr     EMKROOM         ; (ETOPR was 0)
                lda     #$FF            ; all the rows move down
                jsr     EDOWN
                inc     ETOPR           ; (ETOPR stays 0)
@room:          lda     ETOPR
                ldx     #0
                bra     EPOP

; Down arrow on the screen's last row of the entry (EKDOWN): the row
; below comes back, if there is one; if not, the cursor goes to the end
; of the text.
EKDNX:          lda     ENB
                bne     @pull
                jmp     ECEND
@pull:          jsr     EMKROOM         ; (the cursor is on the last row:
                inc     CV              ; at row 22 the screen scrolls up)
; The last row below the screen comes back, below the screen's rows of
; the entry.  (Its last row must be above row 22: EJOIN has just taken
; one out, and EKDNX made room.)
EPULLDN:        inc     ELAST
                lda     ELAST
                ldx     #3
; Take the last row above the screen (X = 0) or below it (X = 3) back,
; into screen row A.  BASL is that row after.
EPOP:           dec     ENA,x
                pha
                jsr     ETOP            ; BAS2 = it
                ldy     #3              ; the one it links to is the last
@link:          lda     (BAS2L),y
                sta     EUP,x
                inx
                iny
                cpy     #6
                bne     @link
                jsr     E6              ; its text
                pla
                ldx     #SP             ; row A all spaces (Y = 0 after)
                jsr     ECLR
@c:             lda     (BAS2L),y       ; then the text, up to its 0
                beq     @rts
                ora     #$80
                SSTA    BASL
                iny
                bra     @c
@rts:           rts

; Copy row A to row X.  BASL is row X after.
; (All 40 columns, column 0 too.  BAS2 is row A.)  Keeps X.
ECPROW:         jsr     BASCALC         ; (keeps X and Y)
                lda     BASL            ; BAS2 = row A
                sta     BAS2L
                lda     BASH
                sta     BAS2H
                txa
ECPROWB:        jsr     BASCALC         ; BASL = row X
; Copy the screen row at BAS2 to BASL, as it lies in memory, 40 bytes
; at a time: in 80 columns the aux memory half (the even columns), then
; the main memory half.
ECOPY:
.ifdef RAMBUILD
                sta     RAMRDOFF        ; (the screen: main memory's, or
                sta     RAMWRTOFF       ; 80STORE's)
.endif
                bit     RD80COL
                bpl     @half           ; (40 columns: all of it)
                sta     HIPAGE          ; aux memory's half,
                jsr     @half
                sta     LOWSCR          ; then main memory's
@half:          ldy     #39
@h:             lda     (BAS2L),y
                sta     (BASL),y
                dey
                bpl     @h
.ifdef RAMBUILD
                sta     RAMRDON         ; (aux memory again: harmless
                sta     RAMWRTON        ; after the first half)
.endif
                rts

; The rows after row A, to ELAST, move down one (from the last up), and
; ELAST and CV one more (ENEWROW, EPULLUP).  A = $FF: all of them.
EDOWN:          sta     ETMP
                ldx     ELAST
@d:             cpx     ETMP
                beq     @inc
                txa
                inx
                jsr     ECPROW          ; (row X to X + 1)
                dex
                dex
                bra     @d
@inc:           inc     ELAST
                inc     CV
                rts
