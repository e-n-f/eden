; EDEN.SYSTEM's gr package: graphics, like Applesoft's (docs/reference.md, "gr").
;
; Hi-res is Woz's "Apple-II Hi-Resolution Graphics Subroutines" (9/13/77),
; as listed in the Programmer's Aid #1 manual (Appendix I, pages 66-75),
; with these changes: lines are Bresenham's, centred, with diagonal steps
; (GLINE, below); clearing works out the odd bytes' colour once (BKGND);
; DRAW and XDRAW are one routine (DRAW1, with GXOR); the zero page differs
; (below); and the page is a variable, HPAGV, as in Applesoft.  The page
; is a graphics context's (gr.page): each hi-res function takes one first,
; and draws on its page in its colour.  A page is a fixed memory block
; (system.s, MKBLOCK), which the heap goes round for as long as the block
; is kept.
; Lo-res is the Monitor's PLOT and SCRN, with lines from the same walk
; (GLINE) as hi-res's, and ellipses from the same ELLIPSE.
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
; DRAW1.  QDRNT is a line's directions, or a shape's rotation quadrant.
; SHAPEL/SHAPEH is also BKGND's pointer, and a line's K, KL/KH.  EL/EH
; are also DRAW's two step accumulators.  COUNTH is the high byte of a
; line's move count.  HSCALE is a shape's scale.  HNDX and HMASK are also
; a lo-res line's current block, LX and LY.)
LX      = HNDX
LY      = HMASK
KL      = SHAPEL
KH      = SHAPEH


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
PLOT    = $F800                         ; the Monitor's lo-res routines
                                        ; (a block at y = A, x = Y)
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
                .byte   5, "xplot", 3, 255
                .word   GXPLOT
                .byte   5, "hoval", 5, 5
                .word   GHELL
                .byte   5, "xoval", 5, 5
                .word   GXELL
                .byte   4, "draw", 3, 7
                .word   GDRAW
                .byte   5, "xdraw", 3, 7
                .word   GXDRAW
                .byte   5, "lores", 0, 0
                .word   GLORES
                .byte   5, "color", 1, 1
                .word   GCOLOR1
                .byte   4, "plot", 2, 255
                .word   GPLOT
                .byte   4, "oval", 4, 4
                .word   GELL
                .byte   4, "scrn", 2, 2
                .word   GSCRN
                .byte   5, "hfill", 3, 3
                .word   GHFILL
                .byte   4, "fill", 2, 2
                .word   GFILL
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
GXY:            pha
                inc     a
                ldx     #192
                jsr     GBYTE           ; y, 0-191
                plx
                pha
                txa
                jsr     GINT            ; x
; (GLAST: the same, from x in A, X, with y pushed.)
GXCHK:          beq     @ok             ; x < 280
                cpx     #1              ; (256-279: a high byte of 1 and
                bne     GFCERR          ; a low byte below 24)
                cmp     #280 - 256
                bcs     GFCERR
@ok:            phx                     ; (X = 0 or 1)
                tax                     ; (A, X = x low, high: to X, Y)
                ply
                pla                     ; A = y
                rts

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
; (Here, by GFCERR, for the branch.)
GNEWPG:         jsr     OBASE1          ; (where the fallback would be)
                lda     #0
                ldx     #3
                jsr     GBYTE           ; n, 0-2
                lsr     a               ; n * $2000: the start
                ror     a
                ror     a
                ror     a               ; ($20 or $40, as the high byte)
                beq     GFCERR          ; (0 for n = 0)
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
                jsr     GSET            ; "mem": the block (and R0 = the
                                        ; dict again)
                lda     #3              ; "hcolor": 3 (white)
                sta     R2 + 1
                stz     R2
                stz     R2 + 2
                lda     #<(NHCOLOR - HDRLEN)
                jsr     GSET
                stz     R2 + 1          ; "x" and "y": 0 (RDSET leaves R2
                lda     #<(NX - HDRLEN) ; as it is)
                jsr     GSET
                lda     #<(NY - HDRLEN)
                jsr     GSET
                lda     #TG_CONST       ; "class": gr, so g.f(args) is
                sta     R2              ; gr.f(g, args) (DMCALL)
                lda     #C_GR
                sta     R2 + 1
                lda     #<(CLASSN - HDRLEN)
                ldy     #>(CLASSN - HDRLEN)
                jsr     GSETY
                jmp     POP             ; R0 = the dict
; Set the name at A (as for GFIELD; GSETY: at A, Y) to R2 in the dict R0;
; then R0 = the value stack's top (PEEK: for gr.page, the dict again).
GSET:           ldy     #NPAGE
GSETY:          sta     R1 + 1
                sty     R1 + 2
                lda     #TG_NAME
                sta     R1
                jsr     RDSET
                jmp     PEEK

; Arguments A and A + 1 as a lo-res point: A = y, Y = x.
; x must be 0-39 and y 0-47, or it is an illegal quantity error.
GLXY:           pha
                inc     a
                ldx     #48
                jsr     GBYTE           ; y
                plx
                pha
                txa
                ldx     #40
                jsr     GBYTE           ; x
                tay
                pla
                rts

; Argument 0, a graphics context (gr.page): HPAGV = its page, and
; (GCTX) HCOLOR = the pattern of its colour, g.hcolor.
; A context is a dict whose "mem" is a block of exactly hi-res page 1 or
; 2 ($2000 or $4000, 8192 bytes long); anything else is a type error.
; g.hcolor must be 0-7.  (The dict's own keys are looked up each time,
; with names kept here as the code keeps them: TG_NAME values, which
; match the string keys with the same characters.)
GCTX:           jsr     GCTXP
                lda     #<(NHCOLOR - HDRLEN)
                jsr     GFIELD          ; R0 = g.hcolor
; HCOLOR and A = the pattern of colour R0, 0-7.
GHCOL:          ldx     #8
                jsr     GBYTER0         ; 0-7
                tax
                lda     COLRTAB,x       ; its pattern
                sta     HCOLOR
                rts
GCTXP:          lda     #<(NMEM - HDRLEN)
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
; R0 = argument 0's value for the name at A (low; a TG_NAME value's
; address, HDRLEN before the name's length, in NPAGE), or null.  A type
; error if argument 0 isn't a dict.
GFIELD:         pha
                jsr     ARG0R0          ; R0 = g
                pla
                ldy     #NPAGE
                sta     R1 + 1
                sty     R1 + 2
                lda     #TG_NAME
                sta     R1
                lda     R0
                cmp     #TG_DICT
                bne     GTYPE0
                jmp     GETC            ; R0 = R0[R1]

; (The keys gr.page gives a context, NMEM to NSCALE, are in math.s, in
; FPAGE: they must be in one page, NPAGE.)

; The context's last point, g.x and g.y, as GXY gives a point (A = y,
; X = x low, Y = x high); an illegal quantity error if it is off the
; screen.
GLAST:          lda     #<(NY - HDRLEN)
                jsr     GFIELD          ; R0 = g.y
                ldx     #192
                jsr     GBYTER0         ; 0-191
                pha
                lda     #<(NX - HDRLEN)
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
                jsr     GSET
                jsr     ARG0R0
                stz     R2
                lda     Y0
                sta     R2 + 1
                stz     R2 + 2
                lda     #<(NY - HDRLEN)
                jmp     GSET

; ---------------------------------------------------------------------------
; Hi-res.

; gr.clear(g, c): g's page to colour c (black if none), as HGR clears.
GCLEAR:         jsr     GCTXP
                lda     #0              ; (black)
                ldx     NARGS
                cpx     #2
                bcc     @clr
                lda     #1
                jsr     ARGR0
                jsr     GHCOL           ; c, 0-7 (HCOLOR too: no matter)
@clr:           sta     HCOLOR1
                jsr     BKGND
                jmp     ENULL

; gr.hplot(g, x, y, x2, y2, …): a dot at (x, y) on g's page in g.hcolor,
; then lines to each point after it, as HPLOT x,y TO x2,y2 TO …  The
; last point becomes g.x and g.y.  gr.xplot: the same, but each dot is
; inverted (GXOR's bit 7).
GXPLOT:         lda     #$80
                bra     GHPL1
GHPLOT:         lda     #0
GHPL1:          sta     GXOR            ; the mode, for GDOT
                jsr     GPAIRS
                jsr     GCTXC
                lda     #1
                jsr     GXY             ; (x, y)
                jsr     HPOSNC          ; the current point
                jsr     GDOT            ; and its dot
                lda     #3              ; lines from argument 3 on
                bra     GLINES

; gr.hto(g, x, y, …): lines from g's last point (g.x, g.y), as HPLOT
; TO x,y TO …
GHTO:           stz     GXOR            ; (plotting in g.hcolor)
                jsr     GPAIRS
                jsr     GCTXC
                jsr     GLAST           ; (x, y)
                jsr     HPOSNC          ; the current point
                jsr     GDOT            ; and its dot, as HPLOT TO's
                lda     #1              ; lines from argument 1 on
; Lines from the current point to each point from argument A on, each
; becoming the current point; then the last is g's (GSAVE), and null.
GLINES:         sta     GNEXT
                cmp     NARGS
                beq     @done           ; (no more points)
                jsr     GXY
                phy                     ; GLINE: A = x low, X = x high,
                tay                     ; Y = y
                txa
                plx
                jsr     GLINEC
                lda     GNEXT           ; the next pair
                inc     a
                inc     a
                bra     GLINES
@done:          jmp     GSAVE

; Colour cells.  A colour cell is a pair of dots, at x = 2k and 2k + 1
; (k 0-139); green, violet, orange and blue each light one dot of a pair
; (violet and blue the even one), white both and black neither.  Lines
; and ovals in those four colours (not inverted) are walked on the 140
; cells, plotting the colour's dot of each cell on the way, rather than
; on the 280 dots through the pattern, which lights only every other dot
; of the walk: so a steep line has no gaps, and a line or oval is one
; cell thick and joined at its corners, which gr.hfill needs, to stay
; inside it.  GXOR's bit 5 is this mode.

; GCTX, and then GXOR = $20 (cells) if it is 0 (plotting) and g.hcolor
; alternates dots (bits 5 and 6 of the pattern differ).
GCTXC:          jsr     GCTX
                lda     GXOR
                bne     @rts
                lda     HCOLOR
                asl     a
                eor     HCOLOR
                and     #$40
                beq     @rts
                lda     #$20
                sta     GXOR
@rts:           rts

; HPOSN, at the colour's dot of x's cell in cell mode; X0L stays x.
HPOSNC:         phx
                pha
                jsr     SNAPX
                pla
                jsr     HPOSN
                pla
                sta     X0L
                rts

; In cell mode, X (x's low byte) to the colour's dot of its cell: odd for
; green and orange (pattern bit 0 clear), even for violet and blue.
; (A is changed.)
SNAPX:          lda     GXOR
                and     #$20
                beq     @rts
                lda     HCOLOR
                lsr     a               ; (C: violet or blue)
                txa
                ora     #1
                bcc     @odd
                eor     #1
@odd:           tax
@rts:           rts

; GLINE, from cell X0 / 2 to cell x / 2 in cell mode (each move across
; is two dots); then X0L/X0H is x, as GLINE leaves it otherwise.
; (HSCALE and COLLSN keep x: they are DRAW's.)
GLINEC:         pha
                lda     GXOR
                and     #$20
                bne     @cell
                pla
                jmp     GLINE
@cell:          pla
                sta     HSCALE
                stx     COLLSN
                txa
                lsr     a               ; x / 2 (x < 280: X is 0 after)
                tax
                lda     HSCALE
                ror     a
                lsr     X0H             ; and X0 / 2
                ror     X0L
                jsr     GLINE
                lda     HSCALE
                sta     X0L
                lda     COLLSN
                sta     X0H
                rts

; A = draw's argument X, a byte, if the call gives it; otherwise g's
; field named at A, as GFIELD takes it, if g has one (so
; g.rot and g.scale are kept from draw to draw, as ROT= and SCALE= are
; in Applesoft).  C clear: A is it; C set: neither.
GOPT:           cpx     NARGS
                bcs     @field          ; (not given)
                txa
                ldx     #0
                jsr     GBYTE
                bra     @ok
@field:         jsr     GFIELD          ; R0 = the field, or null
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

; After the context, the arguments come in pairs (an odd number of
; arguments in all).
; (An even number is an argument count error, as the table can only give
; the fewest and the most.)  (Here, by gr.draw, for its branch.)
GPAIRS:         lda     NARGS
                lsr     a               ; (C: the count's low bit)
                bcc     GARGERR
                rts
GARGERR:        ldx     #ERRARGS
                jmp     ERROR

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
                beq     GARGERR
                jsr     GCTX
                lda     #<(NROT - HDRLEN)
                ldx     #5              ; rot: argument 5, or g.rot
                jsr     GOPT
                bcc     @rot
                lda     #0              ; (neither: 0)
@rot:           sta     QDRNT           ; (till DRAW1)
                lda     #<(NSCALE - HDRLEN)
                ldx     #6              ; scale: argument 6, or g.scale
                jsr     GOPT
                bcc     @scale
                lda     #1              ; (neither: 1)
@scale:         sta     HSCALE
                lda     #2              ; n
                ldx     #0
                jsr     GBYTE
                cmp     #0
                beq     @fcerr          ; (0)
                sta     GSHAPE
                lda     NARGS           ; (x, y), or g's last point
                cmp     #5
                bcc     @last
                lda     #3
                jsr     GXY
                bra     @pt
@fcerr:         jmp     FCERR           ; (for branches)
@last:          jsr     GLAST
@pt:            sta     Y0              ; (y, x low, x high, till HPOSN)
                stx     X0L
                sty     X0H
; The table last: anything before it could allocate (FLOOR makes a
; float), and the collector move a string.  SA, SAL = a view of the
; table, and SHAPEL/SHAPEH = the table.
                lda     #1
                jsr     ARGR0           ; R0 = the table
                jsr     MEMR0           ; a block: RS, RL
                bcs     @str
                ldx     #3              ; (as a view)
@view:          lda     RS,x
                sta     SA,x
                dex
                bpl     @view
                bra     @tab
@str:           jsr     VIEWR0          ; a string: SA, SAL
                JCS     TYPERR
@tab:           lda     SA
                sta     SHAPEL
                lda     SA + 1
                sta     SHAPEH
                .assert SAL = SA + 2 && RL = RS + 2, error, "SA, RS"
; Shape n: n must be at most the count, and its offset, at 2n, within
; the table (2n + 1 below the length), and the offset below the length.
; EL/EH (DRAW's, free until it starts) point at the offset.
                lda     SAL             ; (a table of no bytes has no
                ora     SAL + 1         ; count)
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
                cmp     SAL
                lda     EH
                sbc     SAL + 1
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
                cmp     SAL
                lda     (EL),y
                sbc     SAL + 1
                bcs     @fcerr
                lda     (EL)            ; SHAPEL/SHAPEH = the shape
                clc
                adc     SHAPEL
                sta     SHAPEL
                lda     (EL),y
                adc     SHAPEH
                sta     SHAPEH
                lda     Y0
                ldx     X0L
                ldy     X0H
                jsr     HPOSN           ; the shape's start
                lda     QDRNT
                jsr     DRAW1
                jsr     HWHERE          ; where it ended: g's last point
                jsr     GKEEP
                lda     COLLSN          ; R0 = the collision count
                jmp     BYTER0

; X0L/X0H, Y0 = the point of the current dot (HBASL/HBASH, HNDX, HMASK),
; which DRAW1 moves without keeping its x and y.  The inverse
; of HPOSN: HBASH and HBASL are page + (y & 7) * $400 + ((y >> 3) & 7)
; * $80 + (y >> 6) * 40, and x is HNDX * 7 + the dot's bit in HMASK.
HWHERE:         lda     HBASL           ; (y >> 3) & 7: HBASH's bits 0-1
                asl     a               ; and HBASL's bit 7 (C)
                lda     HBASH
                and     #3
                rol     a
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
                stz     X0H
                txa
                ldy     HNDX            ; plus 7 for each byte before it
@byte:          dey
                bmi     @x
                clc
                adc     #7
                bcc     @byte
                inc     X0H
                bra     @byte
@x:             sta     X0L
                rts

; ---------------------------------------------------------------------------
; Lo-res and text.

; gr.show(g): show g's page: page 1 with four rows of text below it (the
; text window becomes those rows, 20-23, with the cursor on the bottom
; one, as Applesoft's HGR does), or page 2 on the whole screen (as HGR2).
; (Here, by GMIXED, for the branch.)
GSHOW:          jsr     GCTXP
                bit     HIRESSW         ; (reading a soft switch sets
                bit     TXTCLR          ; it)
                lda     HPAGV
                cmp     #$40
                bne     GMIXED          ; text below the graphics
                bit     HIPAGE
                bit     FULSET
                bra     GNULL

; gr.lores(): lo-res (Applesoft's GR) with four rows of text, cleared to
; black.
; The text window becomes rows 20-23, with the cursor on the bottom one.
GLORES:         bit     LORES
                bit     TXTCLR
                jsr     CLRTOP
; Page 1 with four rows of text below the graphics (the text window rows
; 20-23); then null.
GMIXED:         bit     LOPAGE
                bit     MIXSET
                lda     #20
; The text window from row A to the bottom, the cursor on the bottom row;
; then null.
GWND:           jsr     SETWND
GNULL:          jmp     ENULL

; gr.mix(b): four rows of text below the graphics (true), or none.
; (Anything but true is none.)
GMIX:           jsr     ARG0R0
                ldx     #0              ; (FULSET)
                lda     R0
                cmp     #TG_CONST
                bne     @f
                lda     R0 + 1
                cmp     #C_TRUE
                bne     @f
                inx                     ; (MIXSET)
@f:             bit     FULSET,x
                bra     GNULL

; gr.color(c): the lo-res colour, 0-15.
GCOLOR1:        lda     #0
                ldx     #16
                jsr     GBYTE
                jsr     SETCOL
                bra     GNULL

; gr.plot(x, y, x2, y2, …): a lo-res block at (x, y) (x 0-39, y 0-47),
; then lines to each point after it, as gr.hplot draws them on hi-res.
; The arguments come in pairs (an even number of them).
GPLOT:          lda     NARGS
                lsr     a
                bcc     @pairs
                jmp     GARGERR
@pairs:         lda     #$40            ; (lo-res: GXOR's bit 6)
                sta     GXOR
                lda     #0
                jsr     GLXY            ; A = y, Y = x
                sta     Y0              ; the current point, for GLINE
                sta     LY              ; and GLINE
                sty     X0L
                sty     LX
                stz     X0H
                jsr     PLOT
                lda     #2              ; lines from argument 2 on
@line:          sta     GNEXT
                cmp     NARGS
                beq     GNULL           ; (no more points)
                jsr     GLXY
                pha                     ; GLINE: A = x, X = 0, Y = y
                tya
                ply
                ldx     #0
                jsr     GLINE
                lda     GNEXT           ; the next pair
                inc     a
                inc     a
                bra     @line

; The ellipses' state (ELLIPSE, below), in EV: 32-bit values, then bytes.
EERR    = 0
ESX     = 4
ESY     = 8
EDSX    = 12                            ; (ESX's step: ESX + 8)
EDSY    = 16                            ; (ESY's: ESY + 8)
EE2     = 20
EB4     = 24                            ; b, as 32 bits
EA4     = 28                            ; a, as 32 bits: then u
EONE    = 32                            ; 1 and 2, for ESTEPS's counts
ETWO    = 33
EV      = DBUF
EY      = EV + 34                       ; y
EVZERO  = 35                            ; (GELL2 zeroes EV up to here)
ECXL    = EV + 35                       ; the centre
ECXH    = EV + 36
ECY     = EV + 37
ELXL    = EV + 38                       ; the screen: x below ELXL/ELXH,
ELXH    = EV + 39                       ; y below ELY
ELY     = EV + 40
ELQ     = EV + 41                       ; EDOT4's quarter
EMODE   = EV + 42                       ; EOPM's: bit 7 subtract, bit 6
ELCNT   = EV + 43                       ; keep
EREP    = EV + 44                       ; ELLIPSE's count and step
EIDX    = EV + 45
                .assert EV + 46 <= FBUF, error, "EV"

; gr.hoval(g, x, y, rx, ry): an ellipse on g's page in g.hcolor,
; centred at (x, y), with radii rx and ry, 0-255; gr.xoval inverts its
; dots instead.  gr.oval(x, y, rx, ry): the same in lo-res blocks.
; The centre must be on the screen; dots off it aren't drawn.  (g.x and
; g.y stay as they are.)
GXELL:          lda     #$80
                bra     GHEL1
GHELL:          lda     #0
GHEL1:          sta     GXOR
                jsr     GCTXC
                lda     #1
                jsr     GXY             ; A = y, X = x low, Y = x high
                stx     ECXL
                sty     ECXH
                ldx     #1              ; (hi-res: ELIMS's second)
                ldy     #3              ; rx is argument 3
                bra     GELL2
GELL:           lda     #$40            ; (lo-res: GXOR's bit 6)
                sta     GXOR
                lda     #0
                jsr     GLXY            ; A = y, Y = x
                sty     ECXL
                stz     ECXH
                ldx     #0
                ldy     #2              ; rx is argument 2
GELL2:          sta     ECY
                stx     ELXH            ; the screen: 40 x 48, or 280 x
                lda     ELIMX,x         ; 192 (ELXH 1)
                sta     ELXL
                lda     ELIMY,x
                sta     ELY
                ldx     #EVZERO - 1     ; EV's 32-bit values, and EY, to 0
@zero:          stz     EV,x
                dex
                bpl     @zero
                inc     EV + EONE
                lda     #2
                sta     EV + ETWO
                phy
                tya
                ldx     #0
                jsr     GBYTE           ; rx (any byte)
                sta     EV + EA4
                pla
                inc     a
                ldx     #0
                jsr     GBYTE           ; ry
                sta     EV + EB4
                lda     GXOR            ; cell mode: about cell x / 2,
                and     #$20            ; with rx (rx + 1) / 2 cells, on
                beq     @walk           ; 140 cells (EDOT4 turns them
                lsr     ECXH            ; back into dots)
                ror     ECXL
                stz     ELXH
                lda     #140
                sta     ELXL
                lda     EV + EA4
                clc
                adc     #1
                ror     a
                sta     EV + EA4
@walk:          jsr     ELLIPSE
                jmp     ENULL
ELIMX:          .byte   40, <280
ELIMY:          .byte   48, 192

; ---------------------------------------------------------------------------
; Flood fill.

; gr.hfill(g, x, y): the colour cells around (x, y) on g's page, in
; g.hcolor: the cell there, and every cell joined to it up, down, left
; or right through cells that look the same (the same two dots lit; the
; palette bit doesn't count).  Each is set to g.hcolor's pair of dots,
; with its bytes' palette bits.  gr.fill(x, y): the same with lo-res
; blocks of one colour, in gr.color's colour; rows 40-47 only on the
; whole-screen graphics (gr.mix(false)).  Nothing happens if the cells
; are that colour already.  Gives null.
; A span fill: the stack (in DBUF and FBUF, which no file is using: they
; are closed first) holds cells (k, y) to start from.  From each, the run
; of matching cells it is in is found and set, and for the rows above
; and below, the first cell of each matching run under it is pushed.
; More than (RUN - FSTACK) / 2 cells waiting is a too complex error.
; Ctrl-C stops it (a break error).
; The state, in DRAW's and GLINE's zero page:
FK      = DXL                           ; the cell: k (column) and y (row)
FY      = QDRNT
FJ      = DXH                           ; hi-res: k mod 7, and 2 (k div 7)
FB      = DY                            ; (the byte pair's first byte)
FV      = COUNTH                        ; (FGET's bits)
FM      = SHAPEL                        ; (FDOT's mask)
FOLD    = EL                            ; the cells' look before
HCO     = EH                            ; the colour pattern of odd bytes
FSP     = HSCALE                        ; the stack pointer (and COLLSN)
FLO     = DBUF                          ; the run's first and last cells
FHI     = DBUF + 1
FWID    = DBUF + 2                      ; the screen: 140 or 40 cells wide,
FHT     = DBUF + 3                      ; 192, 48 or 40 high
FNEW    = DBUF + 4                      ; the cells' look after
FINR    = DBUF + 5                      ; FSCAN: in a matching run
FCY     = DBUF + 6                      ; the run's row
FLIM    = DBUF + 7                      ; FPAIR: the last cell it may take
FOLD0   = DBUF + 8                      ; hi-res: a byte pair whose cells
FOLD1   = DBUF + 9                      ; all look as FOLD (dots 0-6),
FNEW0   = DBUF + 10                     ; and as FNEW
FNEW1   = DBUF + 11
FSTACK  = DBUF + 12
                .assert FBUF + $400 = RUN, error, "FSTACK"
RDMIX   = $C01B                         ; bit 7: text below the graphics

GHFILL:         stz     GXOR
                jsr     GCTX
                lda     #1
                jsr     GXY             ; A = y, X, Y = x
                pha
                tya                     ; the cell: x / 2
                lsr     a
                txa
                ror     a
                tax
                lda     HCOLOR          ; the look: 0 black, 3 white, 2
                and     #3              ; even dots (violet: $55, so 1
                beq     @look           ; here), 1 odd ($2A: 2)
                cmp     #3
                beq     @look
                eor     #3
@look:          sta     FNEW
                lda     HCOLOR          ; odd bytes' pattern: the 7 dots
                asl     a               ; inverted if it alternates
                eor     HCOLOR
                and     #$40
                beq     @same
                lda     #$7F
@same:          eor     HCOLOR
                sta     HCO
                and     #$7F
                sta     FNEW1
                lda     HCOLOR
                and     #$7F
                sta     FNEW0
                lda     #140
                ldy     #192
                bra     FILL
GFILL:          lda     #$40            ; (lo-res: GXOR's bit 6)
                sta     GXOR
                lda     #0
                jsr     GLXY            ; A = y, Y = x
                pha
                tya
                tax
                lda     GCOLOR
                and     #$0F
                sta     FNEW
                lda     #40
                ldy     #48
                bit     RDMIX
                bpl     FILL
                ldy     #40
; The cell X, the row on the stack, A cells across and Y rows down.
FILL:           sta     FWID
                sty     FHT
                pla
                cmp     FHT
                bcc     @row
                jmp     FCERR           ; (a text row: no)
@row:
                phx
                pha
                jsr     CLOSEALL        ; (FBUF free)
                lda     #<FSTACK
                sta     FSP
                lda     #>FSTACK
                sta     FSP + 1
                pla
                plx
                jsr     FPOS
                jsr     FGET
                sta     FOLD
                cmp     FNEW
                bne     @go
                jmp     ENULL           ; (that colour already)
@go:            tax                     ; (hi-res: FOLD is 0-3)
                lda     FLOOK0,x
                sta     FOLD0
                lda     FLOOK1,x
                sta     FOLD1
                jsr     FPUSH
@pop:           jsr     CHKBRK
                lda     FSP             ; (the stack empty: done)
                cmp     #<FSTACK
                bne     @more
                lda     FSP + 1
                cmp     #>FSTACK
                bne     @more
                jmp     ENULL
@more:          lda     FSP             ; pop (k, y)
                sec
                sbc     #2
                sta     FSP
                bcs     @p1
                dec     FSP + 1
@p1:            lda     (FSP)
                tax
                ldy     #1
                lda     (FSP),y
                jsr     FPOS
                jsr     FGET
                cmp     FOLD
                bne     @pop            ; (filled since it was pushed)
@left:          lda     FK              ; back to the run's first cell
                beq     @first
                jsr     FLEFT
                jsr     FGET
                cmp     FOLD
                beq     @left
                jsr     FRIGHT
@first:         lda     FK
                sta     FLO
                ldx     FWID
                dex
                stx     FLIM
@set:           jsr     FPAIR           ; set the run, to its last cell:
                dec     a               ; 7 cells at once where they all
                bne     @one            ; match
                ldy     FB
                lda     HCOLOR
                sta     (HBASL),y
                iny
                lda     HCO
                sta     (HBASL),y
                inc     FB
                inc     FB
                lda     FK
                clc
                adc     #6
                sta     FHI
                inc     a
                sta     FK
                bra     @end
@one:           jsr     FSET
                lda     FK
                sta     FHI
                inc     a
                cmp     FWID
                bcs     @rows
                jsr     FRIGHT
@end:           lda     FK
                cmp     FWID
                bcs     @rows
                jsr     FGET
                cmp     FOLD
                beq     @set
@rows:          lda     FY              ; the rows above and below
                sta     FCY
                dec     a               ; (above row 0: $FF, past FH)
                jsr     FSCAN
                lda     FCY
                inc     a
                jsr     FSCAN
                jmp     @pop

; Row A, from FLO to FHI: push the first cell of each matching run.
; (Nothing for a row off the screen: A >= FHT.)
FSCAN:          cmp     FHT
                bcs     @rts
                ldx     FLO
                jsr     FPOS
                stz     FINR
                lda     FHI
                sta     FLIM
@cell:          jsr     FPAIR           ; 7 cells at once where they all
                beq     @one            ; match, or all are filled
                dec     a
                bne     @no7
                lda     FINR
                bne     @skip7
                jsr     FPUSH
                inc     FINR
                bra     @skip7
@no7:           stz     FINR
@skip7:         lda     FK
                clc
                adc     #7
                sta     FK
                inc     FB
                inc     FB
                lda     FHI
                cmp     FK
                bcs     @cell
                rts
@one:           jsr     FGET
                cmp     FOLD
                bne     @out
                lda     FINR
                bne     @next
                jsr     FPUSH
                inc     FINR
                bra     @next
@out:           stz     FINR
@next:          lda     FK
                cmp     FHI
                bcs     @rts
                jsr     FRIGHT
                bra     @cell
@rts:           rts

; Hi-res, at the first cell of a byte pair (FJ 0) whose 7 cells end at
; or before FLIM: A = 1 if they all look as FOLD, 2 if all as FNEW; else
; (or lo-res) A = 0.  (Z from A.)
FPAIR:          bit     GXOR
                bvs     @no
                lda     FJ
                bne     @no
                lda     FK
                clc
                adc     #6
                cmp     FLIM
                beq     @in
                bcs     @no
@in:            ldy     FB
                lda     (HBASL),y
                and     #$7F
                tax
                iny
                lda     (HBASL),y
                and     #$7F
                cpx     FOLD0
                bne     @new
                cmp     FOLD1
                bne     @new
                lda     #1
                rts
@new:           cpx     FNEW0
                bne     @no
                cmp     FNEW1
                bne     @no
                lda     #2
                rts
@no:            lda     #0
                rts

; Push the cell (FK, FY); too complex if the stack is full.
FPUSH:          lda     FSP + 1
                cmp     #>RUN
                bcs     @full
                lda     FK
                sta     (FSP)
                lda     FY
                ldy     #1
                sta     (FSP),y
                lda     FSP
                clc
                adc     #2
                sta     FSP
                bcc     @rts
                inc     FSP + 1
@rts:           rts
@full:          ldx     #ERRCPX
                jmp     ERROR

; The cell X in row A.  Hi-res: the row's address (HPOSN), and FJ and FB.
FPOS:           sta     FY
                stx     FK
                bit     GXOR
                bvs     @rts
                ldx     #0
                ldy     #0
                jsr     HPOSN
                ldx     #0              ; (HPOSN changed it)
                lda     FK
@div:           cmp     #7
                bcc     @end
                sbc     #7
                inx
                inx
                bra     @div
@end:           sta     FJ
                stx     FB
@rts:           rts

; One cell right or left.
FRIGHT:         inc     FK
                bit     GXOR
                bvs     @rts
                inc     FJ
                lda     FJ
                cmp     #7
                bne     @rts
                stz     FJ
                inc     FB
                inc     FB
@rts:           rts
FLEFT:          dec     FK
                bit     GXOR
                bvs     @rts
                dec     FJ
                bpl     @rts
                lda     #6
                sta     FJ
                dec     FB
                dec     FB
@rts:           rts

; A = the cell's look: hi-res, its even dot (2) and odd dot (1); lo-res,
; its colour.
FGET:           bit     GXOR
                bvs     @lo
                stz     FV
                ldx     FJ
                lda     FB
                ora     FOFF0,x
                tay
                lda     (HBASL),y
                and     FMSK0,x
                cmp     #1              ; (C: lit)
                rol     FV
                lda     FB
                ora     FOFF1,x
                tay
                lda     (HBASL),y
                and     FMSK1,x
                cmp     #1
                rol     FV
                lda     FV
                rts
@lo:            lda     FY
                ldy     FK
                jmp     SCRN

; Set the cell: hi-res, its two dots from the colour's pattern for their
; bytes, with the palette bit; lo-res, a block in the colour.
FSET:           bit     GXOR
                bvs     FSETLO
                ldx     FJ
                lda     FB
                ora     FOFF0,x
                tay
                lda     FMSK0,x
                jsr     FDOT
                ldx     FJ
                lda     FB
                ora     FOFF1,x
                tay
                lda     FMSK1,x
; The dot of mask A in byte Y of the row, and bit 7, from the pattern
; (HCOLOR for an even byte, HCO for an odd one).
FDOT:           ora     #$80
                sta     FM
                tya
                lsr     a               ; (C: an odd byte)
                lda     HCOLOR
                bcc     @even
                lda     HCO
@even:          eor     (HBASL),y
                and     FM
                eor     (HBASL),y
                sta     (HBASL),y
                rts
FSETLO:         lda     FY
                ldy     FK
                jmp     PLOT

; A cell's two dots, for k mod 7 = 0-6, from the pair of bytes FB and
; FB + 1 (14 dots, 7 cells): the even dot's byte (0 or 1) and mask, then
; the odd dot's.
FLOOK0:         .byte   0, $2A, $55, $7F       ; FOLD0 and FOLD1, for
FLOOK1:         .byte   0, $55, $2A, $7F       ; each look
FOFF0:          .byte   0, 0, 0, 0, 1, 1, 1
FMSK0:          .byte   $01, $04, $10, $40, $02, $08, $20
FOFF1:          .byte   0, 0, 0, 1, 1, 1, 1
FMSK1:          .byte   $02, $08, $20, $01, $04, $10, $40

; gr.scrn(x, y): the lo-res colour there.
GSCRN:          lda     #0
                jsr     GLXY
                jsr     SCRN
                jmp     BYTER0          ; R0 = it, 0-15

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
; Plot the current dot, in GXOR's mode: on hi-res in HCOLOR1 (only the
; dot's bit, and bit 7, change), or inverted (bit 7: its bit only); or
; with bit 6, the lo-res block at (LX, LY), in the Monitor's colour.
; (X is kept.)
GDOT:           ldy     HNDX
                bit     GXOR
                bvs     @lo
                bmi     @x
                lda     HCOLOR1
                eor     (HBASL),y
                and     HMASK
                bra     @put
@x:             lda     #$7F
                and     HMASK
@put:           eor     (HBASL),y
                sta     (HBASL),y
                rts
@lo:            lda     LY
                ldy     LX
                jmp     PLOT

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

; A shape's step (DRAW1).  SHAPEX's low 3 bits are the vector:
; bits 0-1 a direction (0 up, 1 right, 2 down, 3 left), bit 2 whether to
; plot before moving.  QDRNT (the rotation's quadrant) is added to the
; direction, and C: a step along the rotated vector's sine is a quarter
; turn more (LRUD2 with C set).
; LRUDX: XDRAW's plot (GXOR's bit 7 set), which inverts the dot, and
; counts in COLLSN the dots it turns on.
LRUDX:          lda     #$7F
                and     HMASK
                and     (HBASL),y
                bne     LRUD3           ; (on: turn it off)
                inc     COLLSN          ; (off: turn it on, and count it)
                lda     #$7F
                and     HMASK
                bpl     LRUD3           ; (always: bit 7 is clear)
; LRUD1, LRUD2: DRAW's, which plots in HCOLOR1 and counts in COLLSN the
; dots that were that colour already (or XDRAW's, LRUDX).
LRUD1:          clc
LRUD2:          lda     SHAPEX
                and     #4
                beq     LRUD4           ; (no plot)
                bit     GXOR
                bmi     LRUDX           ; (xdraw)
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

; A line from the last point (X0L/X0H, Y0) to x = A (low), X (high), y
; = Y, which becomes the last point, plotted with GDOT in GXOR's mode
; (bit 6: lo-res, from (LX, LY), with X = 0; otherwise hi-res, from the
; current dot).  It is Bresenham's, for any direction at once (as Alois
; Zingl's): each step moves across, or up or down, or both (a diagonal
; step, with no dot at the corner), so a line has one dot in each column
; or row along its length, each within half a dot of the true line (Woz's
; HLIN moves only one way at a time, and plots the corners).  The error
; term F loses |DY| for each move across and gains DX for each move up
; or down; a step moves across if F >= 0, and up or down if F < K, from F
; before either.  F starts at DX - |DY| / 2 (rounded up) and K is (DX +
; |DY| + 1) / 2, so the line is centred, and mostly the same dots are
; drawn either way round.  The start isn't plotted: it is the last point,
; already plotted (and inverted only once, for gr.xplot).
; DXL/DXH = |x - X0|, DY = -|y - Y0| - 1, QDRNT's bit 7 set going down and
; bit 6 going left; X and COUNTH count the moves (DX + |DY| of them) up
; to -1 ($FFFF).
GLINE:          pha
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
                sbc     DXL             ; X, COUNTH = DY - DX: -(DX + |DY|
                tax                     ; + 1)
                lda     #$FF
                sbc     DXH
                sta     COUNTH
                lda     DXL             ; K = (DX - DY) / 2
                sec
                sbc     DY
                sta     KL
                lda     DXH
                sbc     #$FF
                lsr     a
                sta     KH
                ror     KL
                lda     #0              ; F = DX - -DY / 2
                sec
                sbc     DY
                lsr     a
                sta     EL
                lda     DXL
                sec
                sbc     EL
                sta     EL
                lda     DXH
                sbc     #0
                sta     EH
@step:          txa                     ; (the count at $FFFF: done)
                and     COUNTH
                inc     a
                beq     @rts
                lda     EL              ; N: F < K, a move up or down
                cmp     KL
                lda     EH
                sbc     KH
                php
                lda     EH              ; F >= 0: a move across
                bmi     @ud
                jsr     @across
@ud:            plp
                bpl     @dot
                jsr     @updown
@dot:           jsr     GDOT
                bra     @step
; One move, F updated, and the count.
@across:        bit     GXOR
                bvs     @lacr
                ldy     HNDX
                lda     QDRNT
                asl     a               ; (N: bit 6, left)
                jsr     LFTRT
                lda     GXOR            ; (cell mode: two dots)
                and     #$20
                beq     @a1
                lda     QDRNT
                asl     a
                jsr     LFTRT
                bra     @a1
@lacr:          bit     QDRNT           ; (V: left)
                bvs     @left
                inc     LX
                bra     @a1
@left:          dec     LX
@a1:            sec                     ; F -= |DY| (DY + C)
                lda     EL
                adc     DY
                sta     EL
                lda     EH
                sbc     #0
                bra     @end
@updown:        bit     GXOR
                bvs     @lud
                lda     QDRNT           ; (N: bit 7, down)
                clc
                jsr     UPDWN
                bra     @u1
@lud:           bit     QDRNT           ; (N: down)
                bmi     @down
                dec     LY
                bra     @u1
@down:          inc     LY
@u1:            clc
                lda     EL              ; F += DX
                adc     DXL
                sta     EL
                lda     EH
                adc     DXH
@end:           sta     EH
                inx
                bne     @rts
                inc     COUNTH
@rts:           rts

; An ellipse, centred at (ECXL/ECXH, ECY), with radii a (EV + EA4) and
; b (EV + EB4), plotted with GDOT in GXOR's mode.  Alois Zingl's
; algorithm: a quarter of it is walked from (a, 0) to (0, b), with u
; from a down to 0 and y from 0 up to b, each step moving u, or y, or
; both, from an error term; each point of the walk is plotted in the four
; quarters (EDOT4), but once only where u or y is 0, so that
; gr.xoval inverts each dot once.  The error term and its steps are
; 32 bits (EV, in DBUF, os.cat's buffer: free while gr draws):
;   ERR  the error term, at first (1 - 2a) b^2 + a^2
;   SX   (1 - 2a) b^2 at first, and DSX = 2 b^2 more for each move of u
;   SY   a^2 at first, and DSY = 2 a^2 more for each move of y
;   E2   2 ERR, before a step: u moves if E2 >= SX, y if E2 <= SY
; then the rest of the column, if the walk got to u = 0 before y = b.
; (For radii up to 255, the values stay below 2^27.)
; The start, in steps: the destination with EOPM's mode (bit 6: keep,
; and bit 7: subtract), the source, and the count (EV's byte there): the
; destination gets the source added (or subtracted) that many times.
EKEEP   = $40
ESUB    = $C0
ESTEPS:         .byte   ESX + EKEEP, EB4, EB4   ; SX = b^2
                .byte   EDSX + EKEEP, ESX, ETWO ; DSX = 2 b^2
                .byte   ESY + EKEEP, EA4, EA4   ; SY = a^2
                .byte   EDSY + EKEEP, ESY, ETWO ; DSY = 2 a^2
                .byte   EERR + EKEEP, ESY, EONE ; ERR = a^2
                .byte   ESX + ESUB, EDSX, EA4   ; SX = (1 - 2a) b^2
                .byte   EERR + EKEEP, ESX, EONE ; ERR = SX + a^2
ESTEPN          = * - ESTEPS
ELLIPSE:        ldy     #0
@step:          sty     EIDX
                ldx     ESTEPS + 2,y    ; the count
                lda     EV,x
                sta     EREP
                lda     ESTEPS,y        ; (the mode)
                sta     EMODE
@rep:           ldy     EIDX
                lda     EREP
                beq     @next
                dec     EREP
                lda     ESTEPS,y
                and     #$3F            ; (the destination)
                tax
                lda     ESTEPS + 1,y
                tay
                jsr     EOPM
                bra     @rep
@next:          iny
                iny
                iny
                cpy     #ESTEPN
                bne     @step
@walk:          jsr     EDOT4           ; (u, y)
                ldx     #3              ; E2 = 2 ERR
@copy:          lda     EV + EERR,x
                sta     EV + EE2,x
                dex
                bpl     @copy
                ldx     #EE2
                ldy     #EERR
                jsr     EADD
                ldx     #EE2            ; E2 >= SX: move u
                ldy     #ESX
                jsr     ECMP
                bcs     @y
                ldx     #ESX
                jsr     ELMOVE
                lda     EV + EA4        ; u - 1, as 16 bits
                bne     @u
                dec     EV + EA4 + 1
@u:             dec     EV + EA4
@y:             ldx     #ESY            ; E2 <= SY: move y
                ldy     #EE2
                jsr     ECMP
                bcs     @end
                ldx     #ESY
                jsr     ELMOVE
                inc     EY
@end:           lda     EV + EA4 + 1    ; (u past 0, $FFFF: the
                beq     @walk           ; quarter is done)
                stz     EV + EA4        ; u = 0, for the rest of the
@col:           lda     EY              ; column
                cmp     EV + EB4
                bcs     EDRTS
                inc     EY
                jsr     EDOT4
                bra     @col

; Plot (u, y) in each quarter about the centre (cx, cy): (cx + u, cy +
; y), (cx - u, cy + y), (cx + u, cy - y) and (cx - u, cy - y), but not
; those with - u where u is 0, or with - y where y is 0, or off the
; screen.
EDOT4:          lda     #3
                sta     ELQ
@q:             lda     ELQ
                lsr     a               ; (C: bit 0, cx - u)
                ldy     #0              ; u, as 16 bits (high byte Y)
                lda     EV + EA4
                bcc     @x
                beq     @next
                eor     #$FF            ; - u (u isn't 0: no carry)
                inc     a
                dey
@x:             clc                     ; x = cx + that
                adc     ECXL
                tax
                tya
                adc     ECXH
                tay                     ; X, Y = x
                cpx     ELXL            ; (negative is 65536 more: off)
                sbc     ELXH
                bcs     @next
                lda     ELQ
                and     #2              ; (bit 1: cy - y)
                beq     @yd
                lda     EY
                beq     @next
                eor     #$FF            ; (- y)
                sec
                adc     ECY
                bcc     @next           ; (above the top)
                bcs     @dot
@yd:            lda     EY
                clc
                adc     ECY
                bcs     @next
@dot:           cmp     ELY
                bcs     @next           ; (below the bottom)
                stx     LX              ; A = y: the lo-res block (HPOSN
                sta     LY              ; sets these for hi-res)
                bit     GXOR
                bvs     @plot
                jsr     ECELL
                jsr     HPOSN
@plot:          jsr     GDOT
@next:          dec     ELQ
                bpl     @q
EDRTS:          rts

; In cell mode, the cell x (X, Y) to its colour's dot, 2x or 2x + 1;
; then A = y (LY), for HPOSN.
ECELL:          lda     GXOR
                and     #$20
                beq     @rts
                txa
                asl     a
                tax
                tya
                rol     a
                tay
                jsr     SNAPX
@rts:           lda     LY
                rts

; One move of u (X = ESX) or y (X = ESY): its term gets its step, and
; the error term gets the term.
ELMOVE:         phx
                txa
                clc
                adc     #8              ; (the step: 8 bytes on)
                tay
                jsr     EADD
                ply
                ldx     #EERR
; 32-bit arithmetic on EV: EV + X += EV + Y (EADD), or EV + X - EV + Y
; without keeping it (ECMP); then C set if the result is negative.
; (EOPM: as EMODE has it, which can subtract and keep it.)
EADD:           lda     #$40
                .byte   $2C             ; (BIT: past the next LDA)
ECMP:           lda     #$80
                sta     EMODE
EOPM:           lda     EMODE
                asl     a               ; (C: subtracting, no borrow)
                lda     #4
                sta     ELCNT
@byte:          lda     EV,y
                bit     EMODE
                bpl     @add
                eor     #$FF            ; (the complement, to subtract)
@add:           adc     EV,x
                bit     EMODE           ; (V: keep it)
                bvc     @next
                sta     EV,x
@next:          inx
                iny
                dec     ELCNT
                bne     @byte
                cmp     #$80
                rts

; HMASK for each dot of a byte, 0-6, with bit 7 set (HPOSN).
MSKTBL:         .byte   $81, $82, $84, $88, $90, $A0, $C0
EQ1C:           .byte   $1C             ; (for BIT: HBASH's y & 7 bits)
; 255 cos(i pi / 32) for i = 0-16, a sixteenth of a quarter turn apart
; (DRAW1); the last is $FF, so that with 1 added it is 0.
COSTABL:        .byte   $FF, $FE, $FA, $F4, $EC, $E1, $D4, $C5
                .byte   $B4, $A1, $8D, $78, $61, $49, $31, $18, $FF

; Draw the shape at (SHAPEL), rotation A, from the position (HPOSN):
; XDRAW if GXOR's bit 7 is set (LRUD2), inverting the screen's dots.
; Each byte of the shape holds up to three vectors, in bits 0-2, 3-5 and
; 6-7 (the last can't plot), taken from the lowest; the rest of a byte
; that is 0 is skipped, and a 0 byte ends the shape.  Each vector is
; HSCALE steps long, each step split into a part along it and a part
; across it (the rotation's cosine and sine, DXL and DY) by two
; accumulators, EL and EH, which start at a half.
; First the quadrant and the sine and cosine for rotation A, and the
; shape's first byte, with X = 0 and Y = HNDX: QDRNT = A / 16 (bits 4-5
; count: the step code ANDs with 3); with i = A & 15, DXL = COSTABL(i)
; and DY = COSTABL(16 - i) + 1.  COLLSN = 0.
DRAW1:          tax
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

; A context's hcolor colours, 0-7, as byte patterns: black, green, violet,
; white, then the same with bit 7 set: black, orange, blue, white.
COLRTAB:        .byte   0, $2A, $55, $7F, $80, $AA, $D5, $FF

GLIM:           .byte   0               ; GBYTE's limit
GTMP:           .byte   0               ; scratch
GNEXT:          .byte   0               ; hplot and hto: the next point
GXOR:           .byte   0               ; bit 7: xdraw, or xplot; bit 6:
                                        ; lo-res (GLINE, GDOT); bit 5:
                                        ; colour cells (GCTXC)
GSHAPE:         .byte   0               ; draw's shape
HPAGV:          .byte   $20             ; the page: $20 or $40 (GCTXP)
