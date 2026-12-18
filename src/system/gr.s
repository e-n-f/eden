; EDEN.SYSTEM's gr package: graphics, like Applesoft's (docs/reference.md, "gr").
;
; Hi-res is Woz's "Apple-II Hi-Resolution Graphics Subroutines" (9/13/77),
; as listed in the Programmer's Aid #1 manual (Appendix I, pages 66-75),
; with these changes: lines are centred (HLHALF); clearing works out the
; odd bytes' colour once (BKSET); DRAW and XDRAW share their start
; (ROTSET); and the zero page and page number differ (below).  Only page 1
; ($2000-$3FFF) is used: the heap keeps page 2 (H2LO, set by the loader).
; Lo-res is the Monitor's PLOT, HLINE, VLINE and SCRN.
;
; The routines' zero page moves off the interpreter's: $15-$1F and $C9-$CF
; are free, and $26-$27 is the Monitor's lo-res scratch, as in Applesoft.
; HMASK leaves $30 (Woz's), the Monitor's lo-res COLOR.

HMASK   = $15
DXL     = $16                           ; delta x for a line, and a shape's
DXH     = $17
SHAPEX  = $17                           ; vectors
DY      = $18
QDRNT   = $19
SHAPEL  = $1A                           ; a shape
SHAPEH  = $1B
HCOLOR1 = $1C                           ; the running colour mask
COUNTH  = $1D
EL      = $1E                           ; a line's error term
EH      = $1F
HBASL   = $26                           ; the row's address
HBASH   = $27
X0L     = $C9                           ; the last point
X0H     = $CA
Y0      = $CB
HCOLOR  = $CC                           ; gr.hcolor's colour
HNDX    = $CD                           ; the byte in the row
HSCALE   = $CE
COLLSN  = $CF                           ; dots a shape drew over

HPAG    = $20                           ; hi-res page 1

TXTCLR  = $C050                         ; graphics
TXTSET  = $C051                         ; text
FULSET  = $C052                         ; the whole screen
MIXSET  = $C053                         ; four rows of text at the bottom
LOPAGE  = $C054                         ; page 1
LORES   = $C056
HIRESSW = $C057

WNDTOP  = $22
GCOLOR  = $30                           ; the Monitor's lo-res colour
H2      = $2C                           ; HLINE's right end
V2      = $2D                           ; VLINE's bottom
PLOT    = $F800                         ; the Monitor's lo-res routines
HLINE   = $F819
VLINE   = $F828
CLRTOP  = $F836
SETCOL  = $F864
SCRN    = $F871
SETWND  = $FB4B                         ; top row A; the cursor to the bottom

; gr's table, as the ROM's are (pkgs.s).
GRTAB:          .byte   3, "hgr", 0, 0
                .word   GHGR
                .byte   6, "hcolor", 1, 1
                .word   GHCOLOR
                .byte   5, "hplot", 2, 254
                .word   GHPLOT
                .byte   3, "hto", 2, 254
                .word   GHTO
                .byte   6, "hclear", 0, 1
                .word   GHCLEAR
                .byte   4, "draw", 3, 5
                .word   GDRAW
                .byte   5, "xdraw", 3, 5
                .word   GXDRAW
                .byte   5, "lores", 0, 0
                .word   GLORES
                .byte   5, "color", 1, 1
                .word   GCOLOR1
                .byte   4, "plot", 2, 2
                .word   GPLOT
                .byte   4, "hlin", 3, 3
                .word   GHLIN
                .byte   4, "vlin", 3, 3
                .word   GVLIN
                .byte   4, "scrn", 2, 2
                .word   GSCRN
                .byte   4, "text", 0, 0
                .word   GTEXT
                .byte   3, "mix", 1, 1
                .word   GMIX
                .byte   0

; ---------------------------------------------------------------------------
; Arguments.

; A = argument A as an integer 0-255 below X (any byte if X is 0; a float
; is floored), or a range error.
GBYTE:          stx     GLIM
                jsr     GINT
                bne     GFCERR
                ldx     GLIM
                beq     @rts
                cmp     GLIM
                bcs     GFCERR
@rts:           rts

; A (low), X (high) = argument A as an unsigned integer (a float is
; floored, a negative number is 65536 more).  Z set if X is 0.
GINT:           jsr     ARGR0
                sta     SETCXROM        ; (FLOOR is in the $Cxxx ROM)
                jsr     FLOOR
                sta     CLRCXROM
                ldx     #R0
                jsr     INTX
                lda     R0 + 1
                ldx     R0 + 2
                rts

GFCERR:         jmp     FCERR

; Arguments A and A + 1 as a hi-res point: A = y, X = x low, Y = x high.
GXY:            sta     GARG
                inc     a
                ldx     #192
                jsr     GBYTE
                pha
                lda     GARG
                jsr     GINT
                beq     @ok             ; x < 280
                cpx     #1
                bne     GFCERR
                cmp     #280 - 256
                bcs     GFCERR
@ok:            tay                     ; (X = 0 or 1)
                txa
                sty     GTMP
                tay
                ldx     GTMP
                pla
                rts

; Arguments A and A + 1 as a lo-res point: A = y, Y = x.
GLXY:           sta     GARG
                inc     a
                ldx     #48
                jsr     GBYTE
                pha
                lda     GARG
                ldx     #40
                jsr     GBYTE
                tay
                pla
                rts

; Nonzero arguments come in pairs.
GPAIRS:         lda     NARGS
                lsr     a
                bcs     @err
                rts
@err:           ldx     #ERRARGS
                jmp     ERROR

; ---------------------------------------------------------------------------
; Hi-res.

; gr.hgr(): hi-res page 1 with four rows of text, cleared to black.
GHGR:           bit     LOPAGE
                bit     MIXSET
                bit     HIRESSW
                bit     TXTCLR
                lda     #20             ; text below the graphics
                jsr     SETWND
                lda     #0
                bra     GCLR

; gr.hcolor(c): the colour, 0-7, for hplot, hto and draw.
GHCOLOR:        lda     #0
                ldx     #8
                jsr     GBYTE
                tax
                lda     COLRTAB,x
                sta     HCOLOR
                jmp     ENULL

; gr.hclear(c): the screen to colour c (black if none), as HGR clears.
GHCLEAR:        lda     NARGS
                beq     GCLR
                lda     #0
                ldx     #8
                jsr     GBYTE
                tax
                lda     COLRTAB,x
GCLR:           sta     HCOLOR1
                jsr     BKGND
                jmp     ENULL

; gr.hplot(x, y, x2, y2, …): a dot at (x, y), then lines to each point
; after it, as HPLOT x,y TO x2,y2 TO …
GHPLOT:         jsr     GPAIRS
                lda     #0
                jsr     GXY
                jsr     HPLOT
                lda     #2
                bra     GLINES

; gr.hto(x, y, …): lines from the last point, as HPLOT TO x,y TO …
GHTO:           jsr     GPAIRS
                lda     Y0              ; (the screen's row address may
                ldx     X0L             ; have been used for lo-res)
                ldy     X0H
                jsr     HPOSN
                lda     #0
GLINES:         sta     GNEXT
                cmp     NARGS
                beq     @done
                jsr     GXY
                sty     GTMP              ; HILIN: A = x low, X = x high,
                tay                     ; Y = y
                txa
                ldx     GTMP
                jsr     HILIN
                lda     GNEXT
                inc     a
                inc     a
                bra     GLINES
@done:          jmp     ENULL

; gr.draw(shape, x, y, rot, scale): a shape at (x, y) in the colour, as
; DRAW does: the shape is a string of the bytes of one shape table entry
; (up to 255).  rot is 0-63 (0 if none, 16 a quarter turn clockwise) and
; scale 1-255 (1 if none; 0 is 256).  Gives the number of dots that were
; already on (Applesoft's collision count).
GDRAW:          clc
                .byte   $24             ; (bit: skip the sec)
; gr.xdraw(shape, x, y, rot, scale): as draw, but each dot inverts the
; screen's.
GXDRAW:         sec
                ror     GXOR
                lda     #0              ; rot
                ldx     #3
                cpx     NARGS
                bcs     @rot
                txa
                ldx     #0
                jsr     GBYTE
@rot:           sta     GROT
                lda     #1              ; scale
                ldx     #4
                cpx     NARGS
                bcs     @scale
                txa
                ldx     #0
                jsr     GBYTE
@scale:         sta     HSCALE
                lda     #1              ; (x, y)
                jsr     GXY
                sta     GPT
                stx     GPT + 1
                sty     GPT + 2
                jsr     STRARG0         ; the shape, to DBUF with a 0 after
                lda     SAL + 1         ; (last: a float x or y could have
                bne     GFCERR2         ; moved the string)
                ldy     SAL
@copy:          dey
                cpy     #$FF
                beq     @copied
                lda     (SA),y
                sta     DBUF,y
                bra     @copy
@copied:        ldy     SAL
                lda     #0
                sta     DBUF,y
                lda     GPT
                ldx     GPT + 1
                ldy     GPT + 2
                jsr     HPOSN
                lda     #<DBUF
                sta     SHAPEL
                lda     #>DBUF
                sta     SHAPEH
                lda     GROT
                bit     GXOR
                bmi     @xor
                jsr     DRAW1
                bra     @done
@xor:           jsr     XDRAW1
@done:          lda     COLLSN
                ldx     #0
                jmp     SETINT
GFCERR2:        jmp     FCERR

; ---------------------------------------------------------------------------
; Lo-res and text.

; gr.lores(): lo-res (Applesoft's GR) with four rows of text, cleared to
; black.
GLORES:         bit     LOPAGE
                bit     MIXSET
                bit     LORES
                bit     TXTCLR
                jsr     CLRTOP
                lda     #20
GWND:           jsr     SETWND
                jmp     ENULL

; gr.text(): text, the whole screen.
GTEXT:          bit     TXTSET
                bit     LOPAGE
                lda     #0
                bra     GWND

; gr.mix(b): four rows of text below the graphics (true), or none.
GMIX:           jsr     ARG0R0
                lda     R0
                cmp     #TG_CONST
                bne     @f
                lda     R0 + 1
                cmp     #C_TRUE
                bne     @f
                bit     MIXSET
                jmp     ENULL
@f:             bit     FULSET
                jmp     ENULL

; gr.color(c): the lo-res colour, 0-15.
GCOLOR1:        lda     #0
                ldx     #16
                jsr     GBYTE
                jsr     SETCOL
                jmp     ENULL

; gr.plot(x, y): a lo-res block (x 0-39, y 0-47).
GPLOT:          lda     #0
                jsr     GLXY
                jsr     PLOT
                jmp     ENULL

; gr.hlin(x1, x2, y): a lo-res row from x1 to x2.
GHLIN:          lda     #1              ; x2, y
                jsr     GLXY
                sty     H2
                pha
                lda     #0
                ldx     #40
                jsr     GBYTE
                cmp     H2              ; x1 to Y, the larger to H2
                bcc     @1
                ldx     H2
                sta     H2
                txa
@1:             tay
                pla
                jsr     HLINE
                jmp     ENULL

; gr.vlin(y1, y2, x): a lo-res column from y1 to y2.
GVLIN:          lda     #1              ; y2, x
                ldx     #48
                jsr     GBYTE
                sta     V2
                lda     #2
                ldx     #40
                jsr     GBYTE
                pha
                lda     #0
                ldx     #48
                jsr     GBYTE
                ply
                cmp     V2              ; y1 to A, the larger to V2
                bcc     @1
                ldx     V2
                sta     V2
                txa
@1:             jsr     VLINE
                jmp     ENULL

; gr.scrn(x, y): the lo-res colour there.
GSCRN:          lda     #0
                jsr     GLXY
                jsr     SCRN
                ldx     #0
                jmp     SETINT

; ---------------------------------------------------------------------------
; Woz's hi-res routines (Programmer's Aid #1), with HPAG a constant.

; Clear the page to HCOLOR1 (and its odd bytes' colour).
BKGND:          ldy     #0
                sty     SHAPEL
                lda     #HPAG
                sta     SHAPEH
                ldx     HCOLOR1         ; even bytes
                jsr     CSHIFT          ; HCOLOR1: odd bytes
@loop:          txa
                sta     (SHAPEL),y
                iny
                lda     HCOLOR1
                sta     (SHAPEL),y
                iny
                bne     @loop
                inc     SHAPEH
                lda     SHAPEH
                and     #$1F
                bne     @loop
                jmp     CSHIFT

; Position at y = A, x = X (low), Y (high).
HPOSN:          sta     Y0
                stx     X0L
                sty     X0H
                pha
                and     #$C0
                sta     HBASL
                lsr     a
                lsr     a
                ora     HBASL
                sta     HBASL
                pla
                sta     HBASH
                asl     a
                asl     a
                asl     a
                rol     HBASH
                asl     a
                rol     HBASH
                asl     a
                ror     HBASL
                lda     HBASH
                and     #$1F
                ora     #HPAG
                sta     HBASH
                txa
                cpy     #0
                beq     @2
                ldy     #$23
                adc     #4
@1:             iny
@2:             sbc     #7
                bcs     @1
                sty     HNDX
                tax
                lda     MSKTBL - $F9,x
                sta     HMASK
                tya
                lsr     a
                lda     HCOLOR
                sta     HCOLOR1
                bcs     CSHFT2
                rts
HPLOT:          jsr     HPOSN
                lda     HCOLOR1
                eor     (HBASL),y
                and     HMASK
                eor     (HBASL),y
                sta     (HBASL),y
                rts

LFTRT:          bpl     RIGHT
                lda     HMASK           ; left
                lsr     a
                bcs     LEFT1
                eor     #$C0
LR1:            sta     HMASK
                rts
LEFT1:         dey
                bpl     LEFT2
                ldy     #$27
LEFT2:         lda     #$C0
NEWNDX:         sta     HMASK
                sty     HNDX
CSHIFT:         lda     HCOLOR1
CSHFT2:         asl     a
                cmp     #$C0
                bpl     HRTS1
                lda     HCOLOR1
                eor     #$7F
                sta     HCOLOR1
HRTS1:           rts
RIGHT:          lda     HMASK
                asl     a
                eor     #$80
                bmi     LR1
                lda     #$81
                iny
                cpy     #$28
                bcc     NEWNDX
                ldy     #0
                bcs     NEWNDX

LRUDX1:         clc
LRUDX2:         lda     SHAPEX
                and     #4
                beq     LRUD4
                lda     #$7F
                and     HMASK
                and     (HBASL),y
                bne     LRUD3
                inc     COLLSN
                lda     #$7F
                and     HMASK
                bpl     LRUD3
LRUD1:          clc
LRUD2:          lda     SHAPEX
                and     #4
                beq     LRUD4
                lda     (HBASL),y
                eor     HCOLOR1
                and     HMASK
                bne     LRUD3
                inc     COLLSN
LRUD3:          eor     (HBASL),y
                sta     (HBASL),y
LRUD4:          lda     SHAPEX
                adc     QDRNT
                and     #3
EQ3             = * - 1
                cmp     #2
                ror     a
                bcs     LFTRT
UPDWN:          bmi     DOWN4
                clc                     ; up
                lda     HBASH
                bit     EQ1C
                bne     @up4
                asl     HBASL
                bcs     @up2
                bit     EQ3
                beq     @up1
                adc     #$1F
                sec
                bcs     @up3
@up1:           adc     #$23
                pha
                lda     HBASL
                adc     #$B0
                bcs     @up5
                adc     #$F0
@up5:           sta     HBASL
                pla
                bcs     @up3
@up2:           adc     #$1F
@up3:           ror     HBASL
@up4:           adc     #$FC
UPDWN1:         sta     HBASH
                rts
DOWN4:          lda     HBASH
                adc     #4
EQ4             = * - 1
                bit     EQ1C
                bne     UPDWN1
                asl     HBASL
                bcc     @down1
                adc     #$E0
                clc
                bit     EQ4
                beq     @down2
                lda     HBASL
                adc     #$50
                eor     #$F0
                beq     @down3
                eor     #$F0
@down3:         sta     HBASL
                lda     #HPAG
                bcc     @down2
@down1:         adc     #$E0
@down2:         ror     HBASL
                bcc     UPDWN1

; A line from the last point to x = A (low), X (high), y = Y.  The error
; term starts at (DX + DY) / 2, so the line is centred (HLHALF; Woz's
; starts it at DX).
HILIN:          pha
                sec
                sbc     X0L
                pha
                txa
                sbc     X0H
                sta     QDRNT
                bcs     @hlin2
                pla
                eor     #$FF
                adc     #1
                pha
                lda     #0
                sbc     QDRNT
@hlin2:         sta     DXH
                pla
                sta     DXL
                pla
                sta     X0L
                stx     X0H
                tya
                clc
                sbc     Y0
                bcc     @hlin3
                eor     #$FF
                adc     #$FE
@hlin3:         sta     DY
                sty     Y0
                ror     QDRNT
                sec
                sbc     DXL
                tax
                lda     #$FF
                sbc     DXH
                sta     COUNTH
                eor     #$FF            ; HLHALF: (EL,EH) = (DX+DY)/2, from
                lsr     a               ; the dot count's complement
                sta     EH
                txa
                eor     #$FF
                ror     a
                sta     EL
                sec
                ldy     HNDX
                bcs     @movex2
@movex:         asl     a
                jsr     LFTRT
                sec
@movex2:        lda     EL
                adc     DY
                sta     EL
                lda     EH
                sbc     #0
@count:         sta     EH
                lda     (HBASL),y
                eor     HCOLOR1
                and     HMASK
                eor     (HBASL),y
                sta     (HBASL),y
                inx
                bne     @hlin4
                inc     COUNTH
                beq     @rts
@hlin4:         lda     QDRNT
                bcs     @movex
                jsr     UPDWN
                clc
                lda     EL
                adc     DXL
                sta     EL
                lda     EH
                adc     DXH
                bvc     @count
@rts:           rts

MSKTBL:         .byte   $81, $82, $84, $88, $90, $A0, $C0
EQ1C:           .byte   $1C
COSTABL:        .byte   $FF, $FE, $FA, $F4, $EC, $E1, $D4, $C5
                .byte   $B4, $A1, $8D, $78, $61, $49, $31, $18, $FF

; Draw the shape at (SHAPEL), rotation A, from the position (HPOSN).
DRAW1:          jsr     ROTSET
@draw3:         sta     SHAPEX
                ldx     #$80
                stx     EL
                stx     EH
                ldx     HSCALE
@draw4:         lda     EL
                sec
                adc     DXL
                sta     EL
                bcc     @draw5
                jsr     LRUD1
                clc
@draw5:         lda     EH
                adc     DY
                sta     EH
                bcc     @draw6
                jsr     LRUD2
@draw6:         dex
                bne     @draw4
                lda     SHAPEX
                lsr     a
                lsr     a
                lsr     a
                bne     @draw3
                inc     SHAPEL
                bne     @draw7
                inc     SHAPEH
@draw7:         lda     (SHAPEL,x)
                bne     @draw3
                rts

; The same, inverting the screen's dots.
XDRAW1:         jsr     ROTSET
@xdraw3:        sta     SHAPEX
                ldx     #$80
                stx     EL
                stx     EH
                ldx     HSCALE
@xdraw4:        lda     EL
                sec
                adc     DXL
                sta     EL
                bcc     @xdraw5
                jsr     LRUDX1
                clc
@xdraw5:        lda     EH
                adc     DY
                sta     EH
                bcc     @xdraw6
                jsr     LRUDX2
@xdraw6:        dex
                bne     @xdraw4
                lda     SHAPEX
                lsr     a
                lsr     a
                lsr     a
                bne     @xdraw3
                inc     SHAPEL
                bne     @xdraw7
                inc     SHAPEH
@xdraw7:        lda     (SHAPEL,x)
                bne     @xdraw3
                rts

; DRAW's and XDRAW's start (the same in each): the quadrant and the
; sine and cosine for rotation A, and the shape's first byte, with X = 0
; and Y = HNDX.
ROTSET:         tax
                lsr     a
                lsr     a
                lsr     a
                lsr     a
                sta     QDRNT
                txa
                and     #$F
                tax
                ldy     COSTABL,x
                sty     DXL
                eor     #$F
                tax
                ldy     COSTABL + 1,x
                iny
                sty     DY
                ldy     HNDX
                ldx     #0
                stx     COLLSN
                lda     (SHAPEL,x)
                rts

COLRTAB:        .byte   0, $2A, $55, $7F, $80, $AA, $D5, $FF

GLIM:           .byte   0               ; GBYTE's limit
GARG:           .byte   0               ; GXY's argument
GTMP:             .byte   0               ; scratch
GNEXT:          .byte   0               ; hplot and hto: the next point
GXOR:           .byte   0               ; bit 7: xdraw
GROT:           .byte   0               ; draw's rotation
GPT:            .byte   0, 0, 0         ; and position
