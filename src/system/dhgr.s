; Double hi-res (RAMBUILD only; gr.s includes this in the resident part).
;
; A context from gr.dpage has an "aux" block of the aux half of its page
; (auxblk.s), and GCTXP sets DFLAG's bit 7 for it: then gr's hi-res
; routines draw on double hi-res, 560 dots across.  Each row is 80 bytes
; of 7 dots, which alternate between aux and main memory: byte c (0-79)
; of a row is at the row's address + c / 2, in aux memory if c is even,
; and the dot x is bit x mod 7 of byte x / 7 (bit 7 isn't shown).  The
; 16 colours, 0-15 (numbered as lo-res's), are 4-dot patterns: dot x is
; on in colour c if bit x mod 4 of c is set.  So a colour cell is 4 dots,
; at x = 4k to 4k + 3 (k 0-139), and in cell mode (GXOR's bit 5: colours
; 1-14 but for xplot and xoval, GCTXC) lines and ovals are walked on the
; 140 cells, each cell they pass through set to the colour's pattern,
; all four dots; black, white and the inverting functions draw on the 560
; dots, and shapes plot each dot through the colour's pattern.
;
; The current dot, as for hi-res: HBASL/HBASH the row (HPOSN's and
; UPDWN's, as on hi-res), HNDX its byte, 0-79, and HMASK its bit (bit 7
; clear); DPHASE is x mod 4.  HCOLOR is the colour, 0-15.
;
; EDEN.SYSTEM runs with main memory in: it writes aux memory with RAMWRT
; on, and reads it through DAUXRD, in MIRROR (which is in both).

; (CLR80VID, SET80VID, DHIRESON, DHIRESOFF and IOUDISON: zp.s)

; GCTXP's last step: DFLAG = $80 if g.aux is the aux block of g's page,
; HPAGV (a block of aux memory, 8192 bytes, at that page), or 0; and
; LFTRT goes to DLFTRT or the hi-res LFTRTH.  (MEMR0 takes an aux block
; for no block, with RS, RL set; for anything that isn't a block, they
; are left as g.mem set them, 8192 bytes, not an aux block's length.)
GDBL:           stz     DFLAG
                lda     #<(NAUX - HDRLEN)
                jsr     GFIELD          ; R0 = g.aux, or null
                jsr     MEMR0
                bcc     @set            ; (a block of main memory)
                lda     RL + 1
                cmp     #$A0            ; (an aux block, 8192 bytes)
                bne     @set
                lda     RL
                ora     RS
                bne     @set
                lda     RS + 1
                cmp     HPAGV
                bne     @set
                lda     #$80
                sta     DFLAG
@set:           ldx     #<LFTRTH
                ldy     #>LFTRTH
                bit     DFLAG
                bpl     @lr
                ldx     #<DLFTRT
                ldy     #>DLFTRT
@lr:            stx     LFTRT + 1
                sty     LFTRT + 2
                rts

; gr.show's: double hi-res page HPAGV on the whole screen.
DSHOW:          sta     SET80VID
                sta     IOUDISON
                sta     DHIRESON
                bit     HIRESSW
                bit     TXTCLR
                bit     FULSET
                bit     LOPAGE
                lda     HPAGV
                cmp     #$40
                bne     @null
                bit     HIPAGE
@null:          jmp     ENULL

; HPOSN's, from its row on: the byte (HNDX, and Y) and dot (HMASK) of x,
; X (low) and Y (high), 0-559, and DPHASE.  x / 7: 8 at a time while 56
; can be taken, then one at a time.
DPOSN:          txa
                and     #3
                sta     DPHASE
                stx     DTL
                sty     DTH
                ldy     #0
@56:            lda     DTL
                sec
                sbc     #56
                tax
                lda     DTH
                sbc     #0
                bcc     @7              ; (under 56 left)
                sta     DTH
                stx     DTL
                tya
                adc     #7              ; (C set: 8 more)
                tay
                bra     @56
@7:             lda     DTL
@7l:            cmp     #7
                bcc     @dot
                sbc     #7
                iny
                bra     @7l
@dot:           tax
                lda     DMSK,x
                sta     HMASK
                sty     HNDX
                rts

; GDOT's: plot the current dot in GXOR's mode: inverted (bit 7), or in
; HCOLOR; in cell mode (bit 5), the cell from it, 4 dots, each in its
; place in the pattern (the dot is the cell's first: x is a multiple of
; 4).  Keeps X.
DDOT:           phx
                lda     GXOR
                bmi     @inv
                and     #$20
                bne     @cell
                jsr     DSET
@x:             plx
                rts
@inv:           jsr     DRD
                eor     HMASK
                jsr     DWR
                bra     @x
@cell:          lda     HNDX            ; (back here after)
                pha
                lda     HMASK
                pha
                lda     DPHASE
                pha
                ldx     #4
@c:             phx
                jsr     DSET
                jsr     DRIGHT
                plx
                dex
                bne     @c
                pla
                sta     DPHASE
                pla
                sta     HMASK
                pla
                sta     HNDX
                bra     @x

; The current dot as the colour has it there.  (Uses X.)
DSET:           ldx     DPHASE
                lda     HCOLOR
                and     DBITS,x
                php                     ; (Z: off)
                jsr     DRD
                ora     HMASK
                plp
                bne     DWR
                eor     HMASK
; Write A to the current dot's byte.  (Keeps A; Y is the byte's place.)
DWR:            pha
                lda     HNDX
                lsr     a               ; (C: odd, main memory)
                tay
                pla
                bcs     @main
                sta     RAMWRTON
                sta     (HBASL),y
                sta     RAMWRTOFF
                rts
@main:          sta     (HBASL),y
                rts
; A = the current dot's byte.  (Y is its place; C set for main memory.)
DRD:            lda     HNDX
                lsr     a
                tay
                bcs     @main
                jmp     DAUXRD
@main:          lda     (HBASL),y
                rts

; LFTRT's: move the current dot one left (N set) or right (N clear), or
; in cell mode two, as GLINE's moves across in cell mode come in pairs
; (so a cell's 4).  (Keeps X.)
DLFTRT:         php
                lda     GXOR
                and     #$20
                beq     @1
                plp
                php
                jsr     @1d
@1:             plp
@1d:            bmi     DLEFT
; One dot right, or left (DLEFT), wrapping at the row's ends.
DRIGHT:         lda     DPHASE
                inc     a
                and     #3
                sta     DPHASE
                lda     HMASK
                asl     a
                bpl     @ok             ; (bit 7: past the byte)
                ldy     HNDX
                iny
                cpy     #80
                bcc     @n
                ldy     #0
@n:             sty     HNDX
                lda     #1
@ok:            sta     HMASK
                rts
DLEFT:          lda     DPHASE
                dec     a
                and     #3
                sta     DPHASE
                lda     HMASK
                lsr     a
                bne     @ok
                ldy     HNDX
                dey
                bpl     @n
                ldy     #79
@n:             sty     HNDX
                lda     #$40
@ok:            sta     HMASK
                rts

; LRUD2's plot for a shape (C kept, for LRUD4's move): XDRAW's (GXOR's
; bit 7) inverts the dot, counting it in COLLSN if it was off; DRAW's
; sets it to the colour's pattern there, counting it if it was that
; already.  (Keeps X, DRAW1's count.)
DLRUD:          php
                phx
                bit     GXOR
                bmi     @x
                jsr     DRD             ; the dot: on (1) or off
                and     HMASK
                cmp     #1
                lda     #0
                rol     a
                sta     DTL
                ldx     DPHASE          ; the pattern's: on (1) or off
                lda     HCOLOR
                and     DBITS,x
                cmp     #1
                lda     #0
                rol     a
                eor     DTL
                bne     @set            ; (they differ)
                inc     COLLSN
@set:           jsr     DSET
                bra     @done
@x:             jsr     DRD
                and     HMASK
                bne     @inv
                inc     COLLSN          ; (off: turned on)
@inv:           jsr     DRD
                eor     HMASK
                jsr     DWR
@done:          plx
                plp
                jmp     LRUD4

; gr.clear's: the page, both halves, to colour HCOLOR.  The pattern
; repeats every 4 bytes, 28 dots: DPAT, with byte j's bit b dot 7j + b.
; Rows start at even addresses (the third of a row's 120 bytes is 40),
; so the page's even bytes are DPAT's 0 (aux) and 1 (main), and its odd
; bytes 2 (aux) and 3 (main).
DCLEAR:         ldx     #0              ; dot
                ldy     #0              ; byte
@j:             lda     #7
                sta     DTL
@b:             phy
                txa
                and     #3
                tay
                lda     HCOLOR
                and     DBITS,y
                ply
                cmp     #1              ; (C: on)
                ror     DTH             ; (first in at bit 7: lower after)
                inx
                dec     DTL
                bne     @b
                lsr     DTH             ; (7 dots: bits 0-6)
                lda     DTH
                sta     DPAT,y
                iny
                cpy     #4
                bne     @j
                lda     DPAT + 1        ; main: bytes 1 and 3
                ldx     DPAT + 3
                jsr     @fill
                sta     RAMWRTON
                lda     DPAT            ; aux: 0 and 2
                ldx     DPAT + 2
                jsr     @fill
                sta     RAMWRTOFF
                jmp     ENULL
; The page with A at even bytes and X at odd: a pass over each, two
; bytes at a time, the odd from SHAPEL 1.  (Only zero page and the
; registers: with RAMWRT on, EDEN.SYSTEM's own memory isn't written.)
@fill:          phx
                ldy     #0
                jsr     @half
                pla
                ldy     #1
@half:          sty     SHAPEL
                ldx     HPAGV
                stx     SHAPEH
                ldy     #0
@l:             sta     (SHAPEL),y
                iny
                iny
                bne     @l
                inc     SHAPEH
                ldx     SHAPEH
                cpx     #$40            ; (to $4000 or $6000)
                beq     @rts
                cpx     #$60
                bne     @l
@rts:           rts

; The firmware's routines (the language's trampolines, ramio.s) with
; double hi-res shown: with 80-column video on, they take the screen as
; 80 columns, half in aux memory, and switch 80STORE on to reach it,
; which the language's switching of memory needs off.  So FWMAIN goes to
; main memory through DFWIN (at MIRLO, math.s), which also turns video
; to 40 columns, and FWBACK puts it back through DFWOUT: but to wait for
; a key (RDKEY, GETLN), the keyboard's input routine KEYIN is reached
; through DKEYIN, which waits with 80 columns on, the picture shown.
; (This runs with main memory in, but DFWIN's first two instructions,
; in MIRROR, below.)  All keep A, X, Y and the flags.  80-column text
; (con.text(80)) has 80-column video and 80STORE on: the firmware's
; routines are left to do their 80 columns.
DFWIN1:         php
                pha
                stz     D80
                bit     RD80VID
                bpl     @x
                bit     RD80COL         ; (80-column text, with 80STORE:
                bmi     @x              ; the firmware's, as it is)
                sta     CLR80VID
                dec     D80             ; ($FF: put it back)
                lda     KSW + 1
                cmp     #>KEYIN
                bne     @x
                lda     KSW
                cmp     #<KEYIN
                bne     @x              ; (not the keyboard)
                lda     #<DKEYIN
                sta     KSW
                lda     #>DKEYIN
                sta     KSW + 1
@x:             pla
                plp
                rts
DFWOUT:         php
                pha
                bit     D80
                bpl     @x
                stz     D80
                sta     SET80VID
                lda     KSW + 1
                cmp     #>DKEYIN
                bne     @x
                lda     KSW
                cmp     #<DKEYIN
                bne     @x
                lda     #<KEYIN
                sta     KSW
                lda     #>KEYIN
                sta     KSW + 1
@x:             pla
                plp
                rts
DKEYIN:         bit     D80             ; (not after Reset)
                bpl     @in
                sta     SET80VID
@w:             bit     KBD
                bpl     @w
                sta     CLR80VID
@in:            jmp     KEYIN
D80:            .byte   0

DMSK:           .byte   $01, $02, $04, $08, $10, $20, $40
DBITS:          .byte   1, 2, 4, 8
DFLAG:          .byte   0               ; bit 7: double hi-res (GDBL)
DPHASE:         .byte   0               ; the current dot's x mod 4
DTL:            .byte   0               ; scratch
DTH:            .byte   0
DPAT:           .res    4               ; DCLEAR's pattern

        MIRROR_ON
; (DFWIN: from aux memory, so here; the rest is main memory's, below.)
DFWIN:          sta     RAMRDOFF        ; (TOMAIN)
                sta     RAMWRTOFF
                jmp     DFWIN1

; A = aux memory's byte at (HBASL),Y.  (In MIRROR: in both memories, so
; it runs on with aux memory read.)  Keeps C.
DAUXRD:         sta     RAMRDON
                lda     (HBASL),y
                sta     RAMRDOFF
                rts
        MIRROR_OFF
