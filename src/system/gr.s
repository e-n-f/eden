; EDEN.SYSTEM's gr package: graphics, like Applesoft's (docs/reference.md, "gr").
;
; Hi-res is Woz's "Apple-II Hi-Resolution Graphics Subroutines" (9/13/77),
; as listed in the Programmer's Aid #1 manual (Appendix I, pages 66-75),
; with these changes: lines are centred (HLHALF); clearing works out the
; odd bytes' colour once (BKGND); DRAW and XDRAW share their start
; (ROTSET); the zero page differs (below); and the page is a variable,
; HPAGV, as in Applesoft.  The page is a graphics context's (gr.page):
; each hi-res function takes one first, and draws on its page in its
; colour.  A page is a fixed memory block (system.s, MKBLOCK), which the
; heap goes round for as long as the block is kept.
; Lo-res is the Monitor's PLOT, HLINE, VLINE and SCRN.
;
; The routines' zero page moves off the interpreter's: $15-$1F and $C9-$CF
; are free, and $26-$27 is the Monitor's lo-res scratch, as in Applesoft.
; HMASK leaves $30 (Woz's), the Monitor's lo-res COLOR.
;
; This file is included in system.s's resident part.  Each gr function is
; a package handler (system.s: arguments on the value stack, NARGS of
; them, fetched with GETARG; the result in R0).  All give null (ENULL)
; but gr.page, which gives a context, and gr.draw, gr.xdraw and gr.scrn,
; which give an integer.
;
; The hi-res screen.  280 x 192 dots; each row is 40 bytes, 7 dots to a
; byte (bit 0 the leftmost), and bit 7 of each byte shifts its 7 dots half
; a dot right, which picks the second pair of colours (orange and blue in
; place of green and violet).  Row y starts at
;   page + (y & 7) * $400 + ((y >> 3) & 7) * $80 + (y >> 6) * 40,
; so HBASH holds the page, y & 7 (in bits 2-4) and bits 4-5 of y (in bits
; 0-1), and HBASL bit 3 of y (in bit 7) and the third of the screen (0,
; 40 or 80).  A colour is a byte pattern: black and white are all 0s or 1s,
; and green, violet, orange and blue alternate dots, so their pattern is
; inverted (in bits 0-6) from one byte to the next, as 7 is odd (CSHIFT).
; The drawing state, kept from call to call:
;   HBASL/HBASH  the current row's address
;   HNDX         the current byte in the row (0-39)
;   HMASK        the current dot in that byte: its bit, and bit 7
;   HCOLOR1      the colour pattern for the current byte
;   X0L/X0H, Y0  the current point (the last one plotted)
;   HCOLOR       the context's colour pattern, for even bytes (GCTX)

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
HCOLOR  = $CC                           ; the context's colour
HNDX    = $CD                           ; the byte in the row
HSCALE   = $CE
COLLSN  = $CF                           ; dots a shape drew over
; (DXL/DXH and DY are also a shape's rotation: its cosine and sine, from
; ROTSET.  QDRNT is a line's directions, or a shape's rotation quadrant.
; SHAPEL/SHAPEH is also BKGND's pointer.  EL/EH are also DRAW's two
; step accumulators.  COUNTH is the high byte of a line's dot count.
; HSCALE is a shape's scale.)


TXTCLR  = $C050                         ; graphics
TXTSET  = $C051                         ; text
FULSET  = $C052                         ; the whole screen
MIXSET  = $C053                         ; four rows of text at the bottom
LOPAGE  = $C054                         ; page 1
HIPAGE  = $C055                         ; page 2
LORES   = $C056
HIRESSW = $C057

WNDTOP  = $22
GCOLOR  = $30                           ; the Monitor's lo-res colour
H2      = $2C                           ; HLINE's right end
V2      = $2D                           ; VLINE's bottom
PLOT    = $F800                         ; the Monitor's lo-res routines
                                        ; (a block at y = A, x = Y)
HLINE   = $F819                         ; (row A, from x = Y to H2)
VLINE   = $F828                         ; (column Y, from y = A to V2)
CLRTOP  = $F836                         ; (lo-res rows 0-39 to black)
SETCOL  = $F864                         ; (COLOR = colour A, 0-15)
SCRN    = $F871                         ; (A = the colour at y = A, x = Y)
SETWND  = $FB4B                         ; top row A; the cursor to the bottom

; gr's table, as the ROM's are (pkgs.s): name length, name, fewest and
; most arguments, handler.
GRTAB:          .byte   4, "page", 1, 2
                .word   GNEWPG
                .byte   4, "show", 1, 1
                .word   GSHOW
                .byte   5, "clear", 1, 2
                .word   GCLEAR
                .byte   5, "hplot", 3, 255
                .word   GHPLOT
                .byte   3, "hto", 3, 255
                .word   GHTO
                .byte   4, "draw", 3, 7
                .word   GDRAW
                .byte   5, "xdraw", 3, 7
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
                .byte   0               ; (the end of the table)

; ---------------------------------------------------------------------------
; Arguments.

; A = argument A as an integer 0-255 below X (any byte if X is 0; a float
; is floored), or a range error.  (GBYTER0: R0 rather than an argument.)
; (The range error is "illegal quantity", FCERR: a negative number is
; 65536 more, so it is out of range too.  A value that isn't a number, or
; a float too big to be an integer, is a type error, from GINT.)
GBYTE:          stx     GLIM
                jsr     GINT
                bra     GBYTE1
GBYTER0:        stx     GLIM
                jsr     GINTR0
GBYTE1:         bne     GFCERR          ; (256 or more)
                ldx     GLIM
                beq     @rts            ; (no limit)
                cmp     GLIM
                bcs     GFCERR          ; (the limit or more)
@rts:           rts

; A (low), X (high) = argument A as an unsigned integer (a float is
; floored, a negative number is 65536 more).  Z set if X is 0.
; Leaves R0 the integer.  (GINTR0: R0 rather than an argument.)  FLOOR
; is in the internal $Cxxx ROM, which MCALL doesn't switch in for a
; handler in RAM, so it is switched in around it.
GINT:           jsr     ARGR0
GINTR0:         sta     SETCXROM        ; (FLOOR is in the $Cxxx ROM)
                jsr     FLOOR
                sta     CLRCXROM
                ldx     #R0
                jsr     INTX            ; (an integer, as 16 bits; type
                lda     R0 + 1          ; error if it isn't one)
                ldx     R0 + 2
                rts

GFCERR:         jmp     FCERR           ; (for branches)

; Arguments A and A + 1 as a hi-res point: A = y, X = x low, Y = x high.
; x must be 0-279 and y 0-191, or it is an illegal quantity error.
GXY:            sta     GARG
                inc     a
                ldx     #192
                jsr     GBYTE           ; y, 0-191
                pha
                lda     GARG
                jsr     GINT            ; x
; (GLAST: the same, from x in A, X, with y pushed.)
GXCHK:          beq     @ok             ; x < 280
                cpx     #1              ; (256-279: a high byte of 1 and
                bne     GFCERR          ; a low byte below 24)
                cmp     #280 - 256
                bcs     GFCERR
@ok:            tay                     ; (X = 0 or 1)
                txa                     ; (A, X = x low, high: to X, Y)
                sty     GTMP
                tay
                ldx     GTMP
                pla                     ; A = y
                rts

; Arguments A and A + 1 as a lo-res point: A = y, Y = x.
; x must be 0-39 and y 0-47, or it is an illegal quantity error.
GLXY:           sta     GARG
                inc     a
                ldx     #48
                jsr     GBYTE           ; y
                pha
                lda     GARG
                ldx     #40
                jsr     GBYTE           ; x
                tay
                pla
                rts

; After the context, the arguments come in pairs (an odd number of
; arguments in all).
; (An even number is an argument count error, as the table can only give
; the fewest and the most.)
GPAIRS:         lda     NARGS
                lsr     a               ; (C: the count's low bit)
                bcc     GARGERR
                rts
GARGERR:        ldx     #ERRARGS
                jmp     ERROR

; Argument 0, a graphics context (gr.page): HPAGV = its page, and
; (GCTX) HCOLOR = the pattern of its colour, g.hcolor.
; A context is a dict whose "mem" is a block of exactly hi-res page 1 or
; 2 ($2000 or $4000, 8192 bytes long); anything else is a type error.
; g.hcolor must be 0-7.  (The dict's own keys are looked up each time,
; with names kept here as the code keeps them: TG_NAME values, which
; match the string keys with the same characters.)
GCTX:           jsr     GCTXP
                jsr     ARG0R0          ; g again (GETC replaced R0)
                lda     #<(NHCOLOR - HDRLEN)
                ldy     #>(NHCOLOR - HDRLEN)
                jsr     GFIELD          ; R0 = g.hcolor
                ldx     #8
                jsr     GBYTER0         ; 0-7
                tax
                lda     COLRTAB,x       ; its pattern
                sta     HCOLOR
                rts
GCTXP:          jsr     ARG0R0          ; g
                lda     #<(NMEM - HDRLEN)
                ldy     #>(NMEM - HDRLEN)
                jsr     GFIELD          ; R0 = g.mem
                jsr     MEMR0           ; RS, RL: its start and length
                bcs     @type
                lda     RS              ; a page: $xx00, $2000 long,
                ora     RL
                bne     @type
                lda     RL + 1
                cmp     #$20
                bne     @type
                lda     RS + 1          ; at $2000 or $4000
                cmp     #$20
                beq     @ok
                cmp     #$40
                bne     @type
@ok:            sta     HPAGV
                rts
@type:
GTYPE0:         jmp     TYPERR
; R0 = the dict R0's value for the name at A (low), Y (high) (a TG_NAME
; value's address: HDRLEN before the name's length), or null.  A type
; error if R0 isn't a dict.
GFIELD:         sta     R1 + 1
                sty     R1 + 2
                lda     #TG_NAME
                sta     R1
                lda     R0
                cmp     #TG_DICT
                bne     GTYPE0
                jmp     GETC            ; R0 = R0[R1]

; The keys gr.page gives a context, and GCTX reads: a length, then the
; characters, as a name is in the code.
NMEM:           .byte   3, "mem"
NHCOLOR:        .byte   6, "hcolor"
NX:             .byte   1, "x"
NY:             .byte   1, "y"
NROT:           .byte   3, "rot"
NSCALE:         .byte   5, "scale"

; The context's last point, g.x and g.y, as GXY gives a point (A = y,
; X = x low, Y = x high); an illegal quantity error if it is off the
; screen.
GLAST:          jsr     ARG0R0
                lda     #<(NY - HDRLEN)
                ldy     #>(NY - HDRLEN)
                jsr     GFIELD          ; R0 = g.y
                ldx     #192
                jsr     GBYTER0         ; 0-191
                pha
                jsr     ARG0R0
                lda     #<(NX - HDRLEN)
                ldy     #>(NX - HDRLEN)
                jsr     GFIELD          ; R0 = g.x
                jsr     GINTR0
                jmp     GXCHK           ; (0-279, then as GXY)

; Keep the last point (X0L/X0H, Y0) in the context, as g.x and g.y; then
; null (GKEEP: return).  (The keys are there, as gr.page made them,
; unless the program took them out: then they are added again.)
GSAVE:          jsr     GKEEP
                jmp     ENULL
GKEEP:          jsr     ARG0R0
                stz     R2
                lda     X0L
                sta     R2 + 1
                lda     X0H
                sta     R2 + 2
                lda     #<(NX - HDRLEN)
                ldy     #>(NX - HDRLEN)
                jsr     GSET
                jsr     ARG0R0
                stz     R2
                lda     Y0
                sta     R2 + 1
                stz     R2 + 2
                lda     #<(NY - HDRLEN)
                ldy     #>(NY - HDRLEN)
                jmp     GSET

; ---------------------------------------------------------------------------
; Hi-res.

; gr.page(n): a graphics context for hi-res page n (1 or 2): a dict,
; {"mem": the page's block, "hcolor": 3, "x": 0, "y": 0, "class": gr}:
; x and y are the last point (GSAVE), where gr.hto starts, and the class
; makes g.hplot(x, y) gr.hplot(g, x, y).  The block is the page's 8192
; bytes, $2000 or $4000 (MKBLOCK, system.s), which the heap goes round
; while the block is kept, moving any objects there out of the way; if
; they can't be had (the page is another block's, or the objects can't
; be moved), it is a "memory in use" error.
; gr.page(n, f): the same, or f if the page can't be had.
; The page isn't cleared or shown: gr.clear and gr.show do that.
GNEWPG:         lda     #1              ; (where the fallback would be)
                sta     OBASE
                lda     #0
                ldx     #3
                jsr     GBYTE           ; n, 0-2
                cmp     #0              ; (GBYTE's flags aren't A's)
                JEQ     FCERR           ; (0)
                lsr     a               ; n * $2000: the start
                ror     a
                ror     a
                ror     a               ; ($20 or $40, as the high byte)
                sta     RS + 1
                stz     RS
                stz     RL              ; 8192 bytes
                lda     #$20
                sta     RL + 1
                jsr     MKBLOCK         ; R0 = the block
                JCS     FAIL
                ldx     #R0             ; (in R2, a root, while the dict
                ldy     #R2             ; is made)
                jsr     MOVR
                jsr     NEWDICT         ; R0 = {}
                jsr     PUSH            ; (kept on the value stack)
                lda     #<(NMEM - HDRLEN)
                ldy     #>(NMEM - HDRLEN)
                jsr     GSET            ; "mem": the block
                jsr     PEEK            ; R0 = the dict again
                lda     #3              ; "hcolor": 3 (white)
                sta     R2 + 1
                stz     R2
                stz     R2 + 2
                lda     #<(NHCOLOR - HDRLEN)
                ldy     #>(NHCOLOR - HDRLEN)
                jsr     GSET
                jsr     PEEK
                stz     R2 + 1          ; "x": 0
                lda     #<(NX - HDRLEN)
                ldy     #>(NX - HDRLEN)
                jsr     GSET
                jsr     PEEK
                stz     R2 + 1          ; "y": 0
                lda     #<(NY - HDRLEN)
                ldy     #>(NY - HDRLEN)
                jsr     GSET
                jsr     PEEK
                lda     #TG_CONST       ; "class": gr, so g.f(args) is
                sta     R2              ; gr.f(g, args) (DMCALL)
                lda     #C_GR
                sta     R2 + 1
                lda     #<(CLASSN - HDRLEN)
                ldy     #>(CLASSN - HDRLEN)
                jsr     GSET
                jmp     POP             ; R0 = the dict
; Set the name at A, Y (as for GFIELD) to R2 in the dict R0.
GSET:           sta     R1 + 1
                sty     R1 + 2
                lda     #TG_NAME
                sta     R1
                jmp     RDSET

; gr.show(g): show g's page: page 1 with four rows of text below it (the
; text window becomes those rows, 20-23, with the cursor on the bottom
; one, as Applesoft's HGR does), or page 2 on the whole screen (as HGR2).
GSHOW:          jsr     GCTXP
                bit     HIRESSW         ; (reading a soft switch sets
                bit     TXTCLR          ; it)
                lda     HPAGV
                cmp     #$40
                beq     @two
                bit     LOPAGE
                bit     MIXSET
                lda     #20             ; text below the graphics
                jmp     GWND
@two:           bit     HIPAGE
                bit     FULSET
                jmp     ENULL

; gr.clear(g, c): g's page to colour c (black if none), as HGR clears.
GCLEAR:         jsr     GCTXP
                lda     #0              ; (black)
                ldx     NARGS
                cpx     #2
                bcc     @clr
                lda     #1
                ldx     #8
                jsr     GBYTE           ; c, 0-7
                tax
                lda     COLRTAB,x
@clr:           sta     HCOLOR1
                jsr     BKGND
                jmp     ENULL

; gr.hplot(g, x, y, x2, y2, …): a dot at (x, y) on g's page in g.hcolor,
; then lines to each point after it, as HPLOT x,y TO x2,y2 TO …  The
; last point becomes g.x and g.y.
GHPLOT:         jsr     GPAIRS
                jsr     GCTX
                lda     #1
                jsr     GXY             ; (x, y)
                jsr     HPLOT           ; the dot, and the current point
                lda     #3              ; lines from argument 3 on
                bra     GLINES

; gr.hto(g, x, y, …): lines from g's last point (g.x, g.y), as HPLOT
; TO x,y TO …
GHTO:           jsr     GPAIRS
                jsr     GCTX
                jsr     GLAST           ; (x, y)
                jsr     HPOSN           ; the current point
                lda     #1              ; lines from argument 1 on
; Lines from the current point to each point from argument A on, each
; becoming the current point; then the last is g's (GSAVE), and null.
GLINES:         sta     GNEXT
                cmp     NARGS
                beq     @done           ; (no more points)
                jsr     GXY
                sty     GTMP            ; HILIN: A = x low, X = x high,
                tay                     ; Y = y
                txa
                ldx     GTMP
                jsr     HILIN
                lda     GNEXT           ; the next pair
                inc     a
                inc     a
                bra     GLINES
@done:          jmp     GSAVE

; A = draw's argument X, a byte, if the call gives it; otherwise g's
; field named at A (low), Y (high), as GFIELD takes it, if g has one (so
; g.rot and g.scale are kept from draw to draw, as ROT= and SCALE= are
; in Applesoft).  C clear: A is it; C set: neither.
GOPT:           cpx     NARGS
                bcs     @field          ; (not given)
                txa
                ldx     #0
                jsr     GBYTE
                bra     @ok
@field:         pha
                phy
                jsr     ARG0R0          ; g
                ply
                pla
                jsr     GFIELD          ; R0 = the field, or null
                lda     R0
                cmp     #TG_CONST
                bne     @byte
                lda     R0 + 1
                sec
                beq     @rts            ; (null: C_NULL is 0)
@byte:          ldx     #0
                jsr     GBYTER0
@ok:            clc
@rts:           rts

; gr.draw(g, table, n, x, y, rot, scale): shape n of the shape table at
; (x, y) on g's page in g.hcolor, as DRAW n AT x,y does; gr.draw(g,
; table, n) draws it at g's last point (g.x, g.y), as DRAW n does at
; the last point.  Either way the point the shape ends at becomes g's
; last point.  The table is Applesoft's: the number of shapes, a byte
; that isn't used, then each shape's offset from the table's start (2
; bytes, low first), shape 1 first; each shape's bytes end with a 0.  It
; may be a string (as os.read or os.bload(path, null) give) or a block
; (os.bload).  rot is 0-63 (0 if none, 16 a quarter turn clockwise) and
; scale 1-255 (0 is 256): to give them, give x and y too.  Without them
; they are g.rot and g.scale, if g has them (as ROT= and SCALE= are kept
; in Applesoft: g.rot = 16), or 0 and 1.
; Gives the number of dots that were already on (Applesoft's collision
; count).
; n must be 1 to the number of shapes, and its offset within the table,
; or it is an illegal quantity error.  (The shape's bytes themselves
; are not checked: a shape without its 0 runs on past the table.)  An x
; without a y is an argument count error.
; (More exactly: the count is the dots it plotted that were already the
; colour.  rot may be any byte, but only its low 6 bits count.)
GDRAW:          clc
                .byte   $24             ; (bit: skip the sec)
; gr.xdraw(g, table, n, x, y, rot, scale): as draw, but each dot inverts
; the screen's.
; (Its count is the dots that it turned on: those that were off.)
GXDRAW:         sec
                ror     GXOR            ; (bit 7 = C: which)
                lda     NARGS           ; (x without y)
                cmp     #4
                JEQ     GARGERR
                jsr     GCTX
                lda     #<(NROT - HDRLEN)
                ldy     #>(NROT - HDRLEN)
                ldx     #5              ; rot: argument 5, or g.rot
                jsr     GOPT
                bcc     @rot
                lda     #0              ; (neither: 0)
@rot:           sta     GROT
                lda     #<(NSCALE - HDRLEN)
                ldy     #>(NSCALE - HDRLEN)
                ldx     #6              ; scale: argument 6, or g.scale
                jsr     GOPT
                bcc     @scale
                lda     #1              ; (neither: 1)
@scale:         sta     HSCALE
                lda     #2              ; n
                ldx     #0
                jsr     GBYTE
                cmp     #0
                JEQ     FCERR           ; (0)
                sta     GSHAPE
                lda     NARGS           ; (x, y), or g's last point
                cmp     #5
                bcc     @last
                lda     #3
                jsr     GXY
                bra     @pt
@fcerr:         jmp     FCERR           ; (for branches)
@last:          jsr     GLAST
@pt:            sta     GPT             ; (y, x low, x high)
                stx     GPT + 1
                sty     GPT + 2
; The table last: anything before it could allocate (FLOOR makes a
; float), and the collector move a string.  SHAPEL/SHAPEH = the table,
; GTLEN its length.
                lda     #1
                jsr     ARGR0           ; R0 = the table
                jsr     MEMR0           ; a block: RS, RL
                bcs     @str
                lda     RS
                sta     SHAPEL
                lda     RS + 1
                sta     SHAPEH
                lda     RL
                sta     GTLEN
                lda     RL + 1
                bra     @len
@str:           jsr     VIEWR0          ; a string: SA, SAL
                JCS     TYPERR
                lda     SA
                sta     SHAPEL
                lda     SA + 1
                sta     SHAPEH
                lda     SAL
                sta     GTLEN
                lda     SAL + 1
@len:           sta     GTLEN + 1
; Shape n: n must be at most the count, and its offset, at 2n, within
; the table (2n + 1 below the length), and the offset below the length.
; EL/EH (DRAW's, free until it starts) point at the offset.
                lda     GTLEN           ; (a table of no bytes has no
                ora     GTLEN + 1       ; count)
                beq     @fcerr
                lda     (SHAPEL)        ; the count
                cmp     GSHAPE
                bcc     @fcerr         ; (fewer than n)
                lda     GSHAPE          ; EL/EH = 2n
                asl     a
                sta     EL
                lda     #0
                rol     a
                sta     EH
                lda     EL              ; 2n + 1 (2n is even) below the
                ora     #1              ; length?
                cmp     GTLEN
                lda     EH
                sbc     GTLEN + 1
                bcs     @fcerr
                lda     EL              ; EL/EH = the table + 2n
                clc
                adc     SHAPEL
                sta     EL
                lda     EH
                adc     SHAPEH
                sta     EH
                ldy     #1
                lda     (EL)            ; the offset < the length?
                cmp     GTLEN
                lda     (EL),y
                sbc     GTLEN + 1
                JCS     FCERR
                lda     (EL)            ; SHAPEL/SHAPEH = the shape
                clc
                adc     SHAPEL
                sta     SHAPEL
                lda     (EL),y
                adc     SHAPEH
                sta     SHAPEH
                lda     GPT
                ldx     GPT + 1
                ldy     GPT + 2
                jsr     HPOSN           ; the shape's start
                lda     GROT
                bit     GXOR
                bmi     @xor
                jsr     DRAW1
                bra     @done
@xor:           jsr     XDRAW1
@done:          jsr     HWHERE          ; where it ended: g's last point
                jsr     GKEEP
                lda     COLLSN          ; R0 = the collision count
                ldx     #0
                jmp     SETINT

; X0L/X0H, Y0 = the point of the current dot (HBASL/HBASH, HNDX, HMASK),
; which DRAW1 and XDRAW1 move without keeping its x and y.  The inverse
; of HPOSN: HBASH and HBASL are page + (y & 7) * $400 + ((y >> 3) & 7)
; * $80 + (y >> 6) * 40, and x is HNDX * 7 + the dot's bit in HMASK.
HWHERE:         lda     HBASH           ; (y >> 3) & 7: HBASH's bits 0-1
                and     #3              ; and HBASL's bit 7
                asl     a
                sta     GTMP
                lda     HBASL
                asl     a               ; (C: bit 7)
                lda     GTMP
                adc     #0
                asl     a               ; * 8
                asl     a
                asl     a
                sta     GTMP
                lda     HBASH           ; y & 7: HBASH's bits 2-4
                lsr     a
                lsr     a
                and     #7
                ora     GTMP
                sta     GTMP
                lda     HBASL           ; y >> 6: HBASL's low 7 bits / 40
                and     #$7F            ; (0, 40 or 80)
                ldx     #$FF
                sec
@third:         inx
                sbc     #40
                bcs     @third
                txa                     ; * 64 (X is 0-2)
                lsr     a
                ror     a
                ror     a
                ora     GTMP
                sta     Y0
                lda     HMASK           ; x: the dot's bit, 0-6,
                and     #$7F
                ldx     #$FF
@bit:           inx
                lsr     a
                bne     @bit
                stx     X0L
                stz     X0H
                ldy     HNDX            ; plus 7 for each byte before it
@byte:          dey
                bmi     @x
                lda     X0L
                clc
                adc     #7
                sta     X0L
                bcc     @byte
                inc     X0H
                bra     @byte
@x:             rts

; ---------------------------------------------------------------------------
; Lo-res and text.

; gr.lores(): lo-res (Applesoft's GR) with four rows of text, cleared to
; black.
; The text window becomes rows 20-23, with the cursor on the bottom one.
GLORES:         bit     LOPAGE
                bit     MIXSET
                bit     LORES
                bit     TXTCLR
                jsr     CLRTOP
                lda     #20
; The text window from row A to the bottom, the cursor on the bottom row;
; then null.
GWND:           jsr     SETWND
                jmp     ENULL

; gr.text(): text, the whole screen.
GTEXT:          bit     TXTSET
                bit     LOPAGE
                lda     #0              ; (the window: all 24 rows)
                bra     GWND

; gr.mix(b): four rows of text below the graphics (true), or none.
; (Anything but true is none.)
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
; (Either way round: HLINE wants the left end in Y and the right in H2.)
GHLIN:          lda     #1              ; x2, y
                jsr     GLXY
                sty     H2
                pha                     ; (y)
                lda     #0
                ldx     #40
                jsr     GBYTE           ; x1
                cmp     H2              ; x1 to Y, the larger to H2
                bcc     @1
                ldx     H2              ; (x1 >= x2: swap them)
                sta     H2
                txa
@1:             tay
                pla                     ; A = y
                jsr     HLINE
                jmp     ENULL

; gr.vlin(y1, y2, x): a lo-res column from y1 to y2.
; (Either way round: VLINE wants the top in A and the bottom in V2.)
GVLIN:          lda     #1              ; y2, x
                ldx     #48
                jsr     GBYTE
                sta     V2
                lda     #2
                ldx     #40
                jsr     GBYTE
                pha                     ; (x)
                lda     #0
                ldx     #48
                jsr     GBYTE           ; y1
                ply                     ; Y = x
                cmp     V2              ; y1 to A, the larger to V2
                bcc     @1
                ldx     V2              ; (y1 >= y2: swap them)
                sta     V2
                txa
@1:             jsr     VLINE
                jmp     ENULL

; gr.scrn(x, y): the lo-res colour there.
GSCRN:          lda     #0
                jsr     GLXY
                jsr     SCRN
                ldx     #0
                jmp     SETINT          ; R0 = it, 0-15

; ---------------------------------------------------------------------------
; Woz's hi-res routines (Programmer's Aid #1), with the page in HPAGV
; (set from the context by GCTXP).

; Clear the page to HCOLOR1 (and its odd bytes' colour).
; Writes the page ($2000-$3FFF or $4000-$5FFF) two bytes at a time, the even byte's pattern (X)
; and the odd byte's (HCOLOR1, after CSHIFT); Woz's worked out the
; pattern again for every byte.  HCOLOR1 ends as it began.  Uses
; SHAPEL/SHAPEH as the pointer.
BKGND:          ldy     #0
                sty     SHAPEL
                lda     HPAGV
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
                inc     SHAPEH          ; the next page, until $4000 or
                                        ; $6000
                lda     SHAPEH
                and     #$1F
                bne     @loop
                jmp     CSHIFT          ; (HCOLOR1 back as it was)

; Position at y = A, x = X (low), Y (high).
; Sets the current point (Y0, X0L, X0H), the row's address (HBASL/HBASH),
; the byte (HNDX, and Y) and the dot's mask (HMASK), and HCOLOR1 from
; HCOLOR, shifted for an odd byte.  Doesn't plot.  Leaves Y = HNDX.
HPOSN:          sta     Y0
                stx     X0L
                sty     X0H
                pha
                and     #$C0            ; HBASL = the third (y >> 6) * 40
                sta     HBASL           ; (as (y & $C0) + (y & $C0) / 4,
                lsr     a               ; which is that * 2: the ROR
                lsr     a               ; below halves it, putting y's
                ora     HBASL           ; bit 3 in bit 7)
                sta     HBASL
                pla
                sta     HBASH           ; HBASH = (y & 7) * 4 + bits 4-5
                asl     a               ; of y, from y shifted left
                asl     a               ; through it
                asl     a
                rol     HBASH
                asl     a
                rol     HBASH
                asl     a
                ror     HBASL
                lda     HBASH
                and     #$1F
                ora     HPAGV           ; (on the context's page)
                sta     HBASH
; The byte and the dot: x / 7 and x mod 7, by subtracting 7s.
                txa                     ; (x low)
                cpy     #0
                beq     @2              ; (C set: x < 256)
                ldy     #$23            ; x >= 256: start at byte 36,
                adc     #4              ; with the 4 that 256 is past
                                        ; 36 * 7 (the C from the CPY and
                                        ; the borrow of the first SBC
                                        ; cancel out)
@1:             iny
@2:             sbc     #7
                bcs     @1
                sty     HNDX            ; Y = the byte
                tax                     ; (A = the remainder - 7 + 256,
                lda     MSKTBL - $F9,x  ; $F9-$FF: hence the - $F9)
                sta     HMASK
                tya
                lsr     a               ; (C: an odd byte)
                lda     HCOLOR
                sta     HCOLOR1
                bcs     CSHFT2          ; (odd: shift the pattern)
                rts
; Position at y = A, x = X (low), Y (high), and plot a dot there in
; HCOLOR1 (only the dot's bit, and bit 7, change).
HPLOT:          jsr     HPOSN
                lda     HCOLOR1
                eor     (HBASL),y
                and     HMASK
                eor     (HBASL),y
                sta     (HBASL),y
                rts

; Move the current dot one left (N set) or right (N clear), wrapping at
; the row's ends, with HMASK, HNDX (and Y) and HCOLOR1 kept in step.
LFTRT:          bpl     RIGHT
                lda     HMASK           ; left
                lsr     a
                bcs     LEFT1           ; (it was the byte's first dot)
                eor     #$C0            ; (bit 7 back, and bit 6 off)
LR1:            sta     HMASK
                rts
; Into the byte before (39 from 0), at its last dot ($C0: dot 6).
LEFT1:         dey
                bpl     LEFT2
                ldy     #$27
LEFT2:         lda     #$C0
; A new byte: HMASK = A, HNDX = Y, and the colour pattern shifted.
NEWNDX:         sta     HMASK
                sty     HNDX
; Shift the colour pattern HCOLOR1 for the next byte (CSHFT2: with A =
; HCOLOR1).  A pattern of alternating dots (bits 5 and 6 differ: green,
; violet, orange, blue) has its 7 dots inverted; black and white stay.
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
                eor     #$80            ; (bit 7 back; N clear when the
                bmi     LR1             ; dot shifts out of the byte)
                lda     #$81            ; the next byte's first dot
                iny
                cpy     #$28
                bcc     NEWNDX
                ldy     #0              ; (40: back to 0)
                bcs     NEWNDX

; A shape's step (DRAW1, XDRAW1).  SHAPEX's low 3 bits are the vector:
; bits 0-1 a direction (0 up, 1 right, 2 down, 3 left), bit 2 whether to
; plot before moving.  QDRNT (the rotation's quadrant) is added to the
; direction, and C: a step along the rotated vector's sine is a quarter
; turn more (LRUD2, LRUDX2 with C set).
; LRUDX1, LRUDX2: XDRAW's, which inverts the dot, and counts in COLLSN
; the dots it turns on.
LRUDX1:         clc
LRUDX2:         lda     SHAPEX
                and     #4
                beq     LRUD4           ; (no plot)
                lda     #$7F
                and     HMASK
                and     (HBASL),y
                bne     LRUD3           ; (on: turn it off)
                inc     COLLSN          ; (off: turn it on, and count it)
                lda     #$7F
                and     HMASK
                bpl     LRUD3           ; (always: bit 7 is clear)
; LRUD1, LRUD2: DRAW's, which plots in HCOLOR1 and counts in COLLSN the
; dots that were that colour already.
LRUD1:          clc
LRUD2:          lda     SHAPEX
                and     #4
                beq     LRUD4           ; (no plot)
                lda     (HBASL),y
                eor     HCOLOR1
                and     HMASK
                bne     LRUD3           ; (the bits that differ)
                inc     COLLSN
; Plot: invert the bits in A.
LRUD3:          eor     (HBASL),y
                sta     (HBASL),y
; Move: direction (SHAPEX + QDRNT + C) & 3.
LRUD4:          lda     SHAPEX
                adc     QDRNT
                and     #3
EQ3             = * - 1                 ; (the operand: a 3, for BIT)
                cmp     #2              ; 0 up, 1 right, 2 down, 3 left:
                ror     a               ; C = bit 0 (left or right), N =
                bcs     LFTRT           ; bit 1 (down or left)
; Move the current row one up (N clear) or down (N set), wrapping between
; the top and bottom rows.  Changes HBASL/HBASH only (C clear at entry).
UPDWN:          bmi     DOWN4
                clc                     ; up
                lda     HBASH
                bit     EQ1C
                bne     @up4            ; (y & 7 isn't 0: HBASH - 4)
                asl     HBASL           ; (C: bit 3 of y)
                bcs     @up2
                bit     EQ3
                beq     @up1            ; (bits 3-5 of y are 0)
                adc     #$1F            ; (y & 7 from 0 to 7, bits 4-5
                sec                     ; less 1, bit 3 to 1)
                bcs     @up3
@up1:           adc     #$23            ; (to the third above, 40 bytes
                pha                     ; back, or from the top to the
                lda     HBASL           ; bottom)
                adc     #$B0
                bcs     @up5
                adc     #$F0
@up5:           sta     HBASL
                pla
                bcs     @up3            ; (always)
@up2:           adc     #$1F            ; (y & 7 from 0 to 7, bit 3 to 0)
@up3:           ror     HBASL
@up4:           adc     #$FC
UPDWN1:         sta     HBASH
                rts
DOWN4:          lda     HBASH
                adc     #4
EQ4             = * - 1                 ; (the operand: a 4, for BIT)
                bit     EQ1C
                bne     UPDWN1          ; (y & 7 didn't wrap to 0: done)
                asl     HBASL           ; (C: bit 3 of y)
                bcc     @down1
                adc     #$E0            ; (bits 4-5 of y up 1)
                clc
                bit     EQ4
                beq     @down2          ; (they didn't wrap to 0)
                lda     HBASL           ; (to the third below, 40 bytes
                adc     #$50            ; on, or from the bottom to the
                eor     #$F0            ; top)
                beq     @down3
                eor     #$F0
@down3:         sta     HBASL
                lda     HPAGV
                bcc     @down2          ; (always)
@down1:         adc     #$E0            ; (bit 3 to 1)
@down2:         ror     HBASL
                bcc     UPDWN1          ; (always)

; A line from the last point to x = A (low), X (high), y = Y.  The error
; term starts at (DX + DY) / 2, so the line is centred (HLHALF; Woz's
; starts it at DX).
; Each step moves one dot across or one dot down or up, never both, and
; plots: DX + DY + 1 dots in all, counted up to 0 in X and COUNTH.  The
; error term (EL, EH) loses DY for each step across and gains DX for each
; step up or down; it steps across while it stays at or above 0.  The
; end becomes the current point.
HILIN:          pha
                sec
                sbc     X0L
                pha
                txa
                sbc     X0H
                sta     QDRNT           ; (bit 7: going left)
                bcs     @hlin2
                pla                     ; DX = |x - X0|
                eor     #$FF
                adc     #1
                pha
                lda     #0
                sbc     QDRNT
@hlin2:         sta     DXH
                pla
                sta     DXL
                pla
                sta     X0L             ; the end: the current point
                stx     X0H
                tya
                clc
                sbc     Y0              ; DY = -|y - Y0| - 1
                bcc     @hlin3
                eor     #$FF
                adc     #$FE
@hlin3:         sta     DY
                sty     Y0
                ror     QDRNT           ; (bit 7: going down; bit 6: left)
                sec
                sbc     DXL             ; X, COUNTH = DY - DX: -(DX + DY
                tax                     ; + 1), the dot count, negated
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
                bcs     @movex2         ; (always: the first dot is at
                                        ; the start)
@movex:         asl     a               ; (N: bit 6, left)
                jsr     LFTRT           ; a step across
                sec
@movex2:        lda     EL              ; E -= |DY| (DY + C)
                adc     DY
                sta     EL
                lda     EH
                sbc     #0
@count:         sta     EH
                lda     (HBASL),y       ; plot
                eor     HCOLOR1
                and     HMASK
                eor     (HBASL),y
                sta     (HBASL),y
                inx                     ; one dot fewer to go
                bne     @hlin4
                inc     COUNTH
                beq     @rts            ; (all of them)
@hlin4:         lda     QDRNT
                bcs     @movex          ; (C from E: still >= 0)
                jsr     UPDWN           ; a step up or down (N: bit 7)
                clc
                lda     EL              ; E += DX
                adc     DXL
                sta     EL
                lda     EH
                adc     DXH
                bvc     @count          ; (always)
@rts:           rts

; HMASK for each dot of a byte, 0-6, with bit 7 set (HPOSN).
MSKTBL:         .byte   $81, $82, $84, $88, $90, $A0, $C0
EQ1C:           .byte   $1C             ; (for BIT: HBASH's y & 7 bits)
; 255 cos(i pi / 32) for i = 0-16, a sixteenth of a quarter turn apart
; (ROTSET); the last is $FF, so that with 1 added it is 0.
COSTABL:        .byte   $FF, $FE, $FA, $F4, $EC, $E1, $D4, $C5
                .byte   $B4, $A1, $8D, $78, $61, $49, $31, $18, $FF

; Draw the shape at (SHAPEL), rotation A, from the position (HPOSN).
; Each byte of the shape holds up to three vectors, in bits 0-2, 3-5 and
; 6-7 (the last can't plot), taken from the lowest; the rest of a byte
; that is 0 is skipped, and a 0 byte ends the shape.  Each vector is
; HSCALE steps long, each step split into a part along it and a part
; across it (the rotation's cosine and sine, DXL and DY) by two
; accumulators, EL and EH, which start at a half.
DRAW1:          jsr     ROTSET
@draw3:         sta     SHAPEX          ; the next vectors
                ldx     #$80
                stx     EL
                stx     EH
                ldx     HSCALE          ; (0: 256 steps)
@draw4:         lda     EL
                sec
                adc     DXL
                sta     EL
                bcc     @draw5
                jsr     LRUD1           ; a step along
                clc
@draw5:         lda     EH
                adc     DY
                sta     EH
                bcc     @draw6
                jsr     LRUD2           ; a step across (C set)
@draw6:         dex
                bne     @draw4
                lda     SHAPEX          ; the byte's next vector
                lsr     a
                lsr     a
                lsr     a
                bne     @draw3
                inc     SHAPEL          ; the next byte
                bne     @draw7
                inc     SHAPEH
@draw7:         lda     (SHAPEL,x)      ; (X is 0)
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
; QDRNT = A / 16 (bits 4-5 count: the step code ANDs with 3); with i =
; A & 15, DXL = COSTABL(i) and DY = COSTABL(16 - i) + 1.  COLLSN = 0.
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

; A context's hcolor colours, 0-7, as byte patterns: black, green, violet,
; white, then the same with bit 7 set: black, orange, blue, white.
COLRTAB:        .byte   0, $2A, $55, $7F, $80, $AA, $D5, $FF

GLIM:           .byte   0               ; GBYTE's limit
GARG:           .byte   0               ; GXY's argument
GTMP:           .byte   0               ; scratch
GNEXT:          .byte   0               ; hplot and hto: the next point
GXOR:           .byte   0               ; bit 7: xdraw
GROT:           .byte   0               ; draw's rotation,
GPT:            .byte   0, 0, 0         ; position,
GSHAPE:         .byte   0               ; shape,
GTLEN:          .word   0               ; and table's length
HPAGV:          .byte   $20             ; the page: $20 or $40 (GCTXP)
