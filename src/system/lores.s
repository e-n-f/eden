; ---------------------------------------------------------------------------
; gr's lo-res: gr.lores, gr.color, gr.plot, gr.scrn and gr.mix
; (docs/reference.md, "gr").  gr.oval is gr.s's.  (These were in the ROM
; for a time; they came back here to make room there for the 80-column
; editor.)
;
; Lo-res is the Monitor's: SETGR, PLOT and SCRN, on text page 1
; ($0400-$07FF), so it takes none of the heap.  Lines are GLINE's walk
; (gr.s), in bytes, which lo-res's coordinates allow.  Included in gr.s,
; in the resident part.

; gr.lores(): lo-res (Applesoft's GR) on page 1 with four rows of text,
; cleared to black.  The text window becomes rows 20-23, with the cursor
; on the bottom one.  (The Monitor's SETGR does all but the first two, as
; for GR.)
GLORES:
.ifdef RAMBUILD
                sta     CLR80VID        ; (not double hi-res: dhgr.s)
                sta     DHIRESOFF
.endif
                bit     LORES
                bit     LOWSCR
                jsr     SETGR
LONULL:         jmp     ENULL

; gr.mix(b): four rows of text below the graphics (true), or none
; (false; anything else is a type error, as for con.inverse).
                .assert C_TRUE = C_FALSE + 1 && C_FALSE = 1, error, "GMIX"
                .assert MIXSET = FULSET + 1, error, "GMIX"
GMIX:           jsr     ARG0R0
                lda     R0
                cmp     #TG_CONST
                bne     @type
                ldx     R0 + 1          ; 1 or 2, less 1
                dex
                cpx     #2
                bcs     @type
                bit     FULSET,x
                bra     LONULL
@type:          jmp     TYPERR

; gr.color(c): the lo-res colour, 0-15.
GCOLOR1:        lda     #0
                ldx     #16
                jsr     GBYTE
                jsr     SETCOL
                bra     LONULL

; gr.scrn(x, y): the lo-res colour there.
GSCRN:          jsr     LOPT0           ; A = y, Y = x
                jsr     SCRN
                jmp     BYTER0          ; R0 = it, 0-15

; gr.plot(x, y, x2, y2, …): a block, then lines to each point after it.
GPLOT:          lda     NARGS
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
                beq     LONULL          ; (no more points)
                jsr     LOPT
                bra     @line
@argerr:        jmp     ARGSERR

; Arguments A and A + 1 (LOPT0: 0 and 1) as a point: A = y (0-47), Y = x
; (0-39), as PLOT and SCRN take them, and LONX = A.  y is checked first,
; then x: an illegal quantity error if either is off the screen.  (GBYTE
; keeps LOX and LOY, which a line goes on from.)
LOPT0:          lda     #0
LOPT:           sta     LONX
                inc     a
                ldx     #48
                jsr     GBYTE           ; y
                pha
                lda     LONX
                ldx     #40
                jsr     GBYTE           ; x
                tay
                pla
                rts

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
