; ---------------------------------------------------------------------------
; gr in the ROM: lo-res graphics without EDEN.SYSTEM (docs/reference.md,
; "gr").  gr.lores, gr.color, gr.plot, gr.scrn and gr.mix, as
; EDEN.SYSTEM's gr has them (which uses these same handlers: its table,
; src/system/gr.s, points at them), so that a program draws the same
; either way.  Hi-res, gr.oval and the rest come with EDEN.SYSTEM.
;
; Lo-res is the Monitor's, which is still in the ROM: SETGR, PLOT and
; SCRN, on text page 1 ($0400-$07FF), so it takes none of the heap.
; Lines are EDEN.SYSTEM's (GLINE, gr.s), for lo-res's coordinates, which
; fit in a byte.

        .segment "LANG"                 ; (the table with the others)

; gr's table without EDEN.SYSTEM (PKGTABS, pkgs.s), as the others are.
GRTABR:         .byte   5, "lores", 0, 0
                .word   GLORES
                .byte   5, "color", 1, 1
                .word   GCOLOR1
                .byte   4, "plot", 2, 255
                .word   GPLOT
                .byte   4, "scrn", 2, 2
                .word   GSCRN
                .byte   3, "mix", 1, 1
                .word   GMIX
                .byte   0

        .segment "LANG2"

; gr.lores(): lo-res (Applesoft's GR) on page 1 with four rows of text,
; cleared to black.  The text window becomes rows 20-23, with the cursor
; on the bottom one.  (The Monitor's SETGR does all but the first two, as
; for GR.)
GLORES:
.ifdef RAMBUILD
                jsr     DBLOFF          ; (not double hi-res)
.endif
                bit     LORES
                bit     LOWSCR
                jsr     SETGR
                bra     HNULL           ; (hw.call's JMP ENULL, pkgs.s)

.ifdef RAMBUILD
; The RAM build's gr.dpage shows double hi-res (EDEN.SYSTEM's gr.show):
; 80-column video and DHIRES.  Text and lo-res switch both off.
DBLOFF:         sta     CLR80VID
                sta     DHIRESOFF
                rts
.endif

; gr.mix(b): four rows of text below the graphics (true), or none
; (false; anything else is a type error, as for con.inverse).
GMIX:           jsr     BOOLARG0        ; C_FALSE 1 or C_TRUE 2
                tax
                bit     FULSET - C_FALSE,x ; (MIXSET is FULSET + 1)
                bra     HNULL

; gr.plot's, from its entry GPLOT (in the $Cxxx ROM, below), so with that
; ROM switched in, as LOPT needs.
GPLOTX:         lda     NARGS
                lsr     a
                bcs     @argerr
                jsr     LOPT0
                sty     LOX             ; (the line's start)
                sta     LOY
@line:          jsr     LOLINE
                lda     LONX            ; the next pair
                inc     a
                inc     a
                cmp     NARGS
                beq     HNULL           ; (no more points)
                jsr     LOPT
                bra     @line
@argerr:        jmp     ARGSERR

; Arguments A and A + 1 (LOPT0: 0 and 1) as a point: A = y (0-47), Y = x
; (0-39), as PLOT and SCRN take them, and LONX = A.  y is checked first, then x: an illegal quantity
; error if either is off the screen.  Only with the internal $Cxxx ROM
; switched in (LOBYTE and LOPT0 are there).
LOPT:           sta     LONX
                inc     a
                ldx     #48
                jsr     LOBYTE          ; y
                pha
                lda     LONX
                ldx     #40
                jsr     LOBYTE          ; x
                tay
                pla
                rts

.ifdef RAMBUILD
        .segment "LANG2"                ; (the RAM build's LANG is fuller)
.else
        .segment "LANG"                 ; (for room)
.endif

; A line from the current block (LOX, LOY) to y = A, x = Y, which becomes
; the current block, each of its blocks plotted.  It is EDEN.SYSTEM's
; GLINE (gr.s), which says how: Bresenham's for any direction at once,
; each step a move across, or up or down, or both, from the error term F;
; centred, with F starting at DX - (|DY| + 1) / 2 and K = (DX + |DY| +
; 1) / 2.  Lo-res's values fit in a byte: DX is at most 39 and |DY| 47,
; so F stays from -46 to 57 and F - K from -70 to 37, signed.  GLINE
; doesn't plot the start (the last point, already plotted); this does,
; which is the same on lo-res (PLOT just sets the block's colour), and
; plots gr.plot's first point.
; LODX = |x - LOX| and LODY = |y - LOY|; LOQD's bit 7 is set going right,
; and bit 6 going down; X counts the moves down, from DX + |DY| + 1 to 1.
LOLINE:         ldx     #1
                jsr     @abs            ; |DY|, and down or up
                tya
                dex
                jsr     @abs            ; A = DX, and right or left
                sec                     ; X = DX + |DY| + 1, and K half
                adc     LODY            ; that
                tax
                lsr     a
                sta     LOK
                lda     LODY            ; F = DX - (|DY| + 1) / 2: as
                lsr     a               ; ~((|DY| + 1) / 2 - DX - 1),
                adc     #0              ; with C clear from the ADC
                sbc     LODX
                eor     #$FF
                sta     LOF
@step:          lda     LOY             ; plot the current block
                ldy     LOX
                jsr     PLOT
                cpx     #1              ; (no moves left: done)
                beq     @rts
                lda     LOF             ; F >= 0: a move across
                tay                     ; (F kept in Y for the next test)
                bmi     @ud
                bit     LOQD            ; (N: right)
                bmi     @r
                dec     LOX
                .byte   $2C             ; (BIT abs: past the INC)
@r:             inc     LOX
                sec                     ; F -= |DY|
                sbc     LODY
                sta     LOF
                dex
@ud:            cpy     LOK             ; N: F < K, a move up or down
                bpl     @step           ; (F - K is from -70 to 37)
                bit     LOQD            ; (V: down)
                bvs     @d
                dec     LOY
                .byte   $2C             ; (BIT abs: past the INC)
@d:             inc     LOY
                clc                     ; F += DX (A is F still: the BIT
                adc     LODX            ; and INC or DEC keep it)
                sta     LOF
                dex
                bra     @step
; LODX + X = |A - (LOX + X)|, and C (set if A is the more) into LOQD.
@abs:           sec
                sbc     LOX,x
                bcs     @pos
                eor     #$FF            ; (C clear)
                adc     #1
@pos:           sta     LODX,x
                ror     LOQD
@rts:           rts
                .assert LODX - LOX = 2 && LODY - LOY = 2, error, "LOLINE"

; ---------------------------------------------------------------------------
; gr's handlers that take numbers start in free bytes of the internal
; $Cxxx ROM, so that MCALL (pkgs.s) switches it in for all of the call:
; LOBYTE can then call FLOOR (math's, which is there too) as it is.
; (Lo-res and the soft switches are the same either way.)

        .segment "LANGC8"
GPLOT:          jmp     GPLOTX          ; gr.plot(x, y, x2, y2, …)

        .segment "LANGCX"
; gr.scrn(x, y): the lo-res colour there.
GSCRN:          jsr     LOPT0           ; A = y, Y = x
                jsr     SCRN
                bra     CXBYTE          ; R0 = it, 0-15 (BYTER0: TCODE's
                                        ; JMP, pkgs.s, in this segment)

        .segment "LANGCF"
; gr.color(c): the lo-res colour, 0-15.
GCOLOR1:        ldx     #16
                jsr     LOBYTE0
                jsr     SETCOL
                bra     CNULL           ; (con.inverse's JMP ENULL, pkgs.s)

        .segment "LANGC84"
LOPT0:          lda     #0
                jmp     LOPT

        .segment "LANGCE1"              ; (free now: LOBYTE0 is with
                                        ; LOBYTE)

        .segment "LANGCE"
; A = argument A, a number from 0 to X - 1 (a float is floored first, as
; math.floor does), as ARGLT (pkgs.s) checks it once it is an integer:
; an illegal quantity error if it is out of range (a negative number is
; 65536 more, so it is too), and a type error if it isn't a number, or
; is a float too big to be an integer.
LOBYTE0:        lda     #0              ; (the first argument)
LOBYTE:         dex                     ; (the most it may be)
                phx
                jsr     ARGR0           ; R0 = the argument
                jsr     FLOOR
                jsr     R0TOR1          ; R1 = it, as an integer (a type
                jsr     R1INT           ; error if it isn't one)
                jmp     ARGLTR1         ; (the check)
