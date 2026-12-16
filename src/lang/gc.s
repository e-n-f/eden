; The garbage collector (docs/values.md, "Garbage collection"): mark what
; the roots reach, then slide it to the start of the heap, finding every
; pointer to each object by threading (Jonkers).  It lives in the internal
; $Cxxx ROM, and COLLECT (value.s) switches that in to call it.
;
; The roots are the value registers, the environments, the value stack
; (with the saved environment in each call's frame), and OBJ, SA and SB,
; which may point into the middle of an object: those are turned
; into the object (as a value in DSLOT) and an offset, and back after.
;
; Code blocks (TG_BYTES) are pointed into by raw addresses while a line
; runs, from zero page and both stacks, so then (GCPIN) they are all live
; and stay where they are, and the space before one that can't be filled is left
; as a dead string, or as filler bytes ($01) if there are only 1 or 2.
; At the prompt, after a line that collected, they move like the rest.

GC:             ldx     #2              ; the raw pointers as values
                ldy     #6
@der:           phx
                phy
                lda     DTAB,x
                tax
                lda     0,x
                sta     GR
                lda     1,x
                sta     GR + 1
                jsr     FINDOBJ
                ply
                plx
                lda     #0              ; (an integer: nothing)
                bcc     @slot
                lda     GR
                sbc     GV              ; (C set)
                sta     DOFLO,x
                lda     GR + 1
                sbc     GV + 1
                sta     DOFHI,x
                lda     (GV)
                and     #$FE
@slot:          sta     DSLOT,y
                lda     GV
                sta     DSLOT + 1,y
                lda     GV + 1
                sta     DSLOT + 2,y
                dey
                dey
                dey
                dex
                bpl     @der

; Mark.
                lda     #<MSTK
                sta     GSP
                lda     #>MSTK
                sta     GSP + 1
                stz     GOVF
                lda     #<MARKV
                sta     GVEC
                lda     #>MARKV
                sta     GVEC + 1
                lda     #<MARKR
                ldx     #>MARKR
                jsr     ROOTS
@again:         lda     GOVF            ; until the mark stack is enough,
                beq     @pass1          ; look again at everything marked
                stz     GOVF
                lda     #<RESCAN
                ldx     #>RESCAN
                jsr     WALK
                bra     @again

; Pass 1: thread the roots; then for each live object, work out where it
; goes, point everything threaded to it so far there, and thread what it
; points to.
@pass1:         lda     #<THREAD
                sta     GVEC
                ldx     #>THREAD
                stx     GVEC + 1
                jsr     ROOTS
                jsr     START2
@p1:            jsr     ATEND2
                bcs     @pass2
                jsr     UNTHR           ; (C clear: filler)
                bcc     @next1
                jsr     LIVE
                bcc     @next1
                lda     NEWA            ; GF = where the next one goes
                clc
                adc     GS
                sta     GF
                lda     NEWA + 1
                adc     GS + 1
                sta     GF + 1
                lda     GV
                sta     GP
                lda     GV + 1
                sta     GP + 1
                jsr     SETGE
                jsr     FIELDS
@next1:         jsr     NEXTGV
                bra     @p1

; Pass 2: point what was threaded since to each live object, and move it.
@pass2:         jsr     START2
@p2:            jsr     ATEND2
                bcs     @done
                jsr     UNTHR
                bcc     @next2
                jsr     LIVE
                bcc     @next2
                lda     (GV)            ; unmark it
                and     #$FE
                sta     (GV)
                lda     GF              ; where it is already?
                cmp     GV
                bne     @move
                lda     GF + 1
                cmp     GV + 1
                beq     @stay
@move:          lda     NEWA
                cmp     GV
                bne     @slide
                lda     NEWA + 1
                cmp     GV + 1
                bne     @slide
                jsr     FILLGAP         ; a code block that stays
                lda     GV
                sta     GF
                lda     GV + 1
                sta     GF + 1
@stay:          lda     GF
                clc
                adc     GS
                sta     GF
                lda     GF + 1
                adc     GS + 1
                sta     GF + 1
@next2:         jsr     NEXTGV
                bra     @p2
@slide:         lda     GV              ; MOVE A1 through A2 to A4 (GF)
                sta     GP
                clc
                adc     GS
                tax
                lda     GV + 1
                sta     GP + 1
                adc     GS + 1
                tay
                txa
                bne     @2
                dey
@2:             dex
                stx     GE
                sty     GE + 1
                ldy     #0
                jsr     MOVE
                lda     GP              ; (now past it)
                sta     GV
                lda     GP + 1
                sta     GV + 1
                bra     @p2

; The regions now end at R1END and GF; put the raw pointers back.
@done:          lda     R1END
                sta     HEAPNX
                lda     R1END + 1
                sta     HEAPNX + 1
                lda     GF
                sta     HEAPNX2
                lda     GF + 1
                sta     HEAPNX2 + 1
                ldx     #2
                ldy     #6
@rest:          lda     DSLOT,y
                bpl     @nx
                lda     DOFLO,x
                clc
                adc     DSLOT + 1,y
                sta     GT
                lda     DOFHI,x
                adc     DSLOT + 2,y
                sta     GT + 1
                phx
                lda     DTAB,x
                tax
                lda     GT
                sta     0,x
                lda     GT + 1
                sta     1,x
                plx
@nx:            dey
                dey
                dey
                dex
                bpl     @rest
                rts

; GV += GS.
NEXTGV:         lda     GV
                clc
                adc     GS
                sta     GV
                lda     GV + 1
                adc     GS + 1
                sta     GV + 1
                rts

; For the object (or filler byte) at GV: NEWA = where it goes, point every
; value threaded to it there, and GS = its size.  C clear if it is a
; filler byte.
UNTHR:          lda     (GV)
                cmp     #1
                bne     @obj
                sta     GS
                stz     GS + 1
                clc
                rts
@obj:           lda     GF              ; where it goes: the next free
                sta     NEWA            ; place, or where it is if it is
                lda     GF + 1          ; a code block that stays
                sta     NEWA + 1
                lda     GCPIN
                beq     @loop
                lda     (GV)            ; (a thread's tag is its value's,
                ora     #$80            ; without the top bit)
                and     #$FE
                cmp     #TG_BYTES
                bne     @loop
                lda     GV
                sta     NEWA
                lda     GV + 1
                sta     NEWA + 1
@loop:          lda     (GV)            ; a header, or a thread?
                bmi     GSIZE
                ora     #$80            ; a thread: the value's tag
                tax
                ldy     #1
                lda     (GV),y
                sta     GQ
                iny
                lda     (GV),y
                sta     GQ + 1
                ldy     #2              ; the next link goes in the header
@link:          lda     (GQ),y
                sta     (GV),y
                dey
                bpl     @link
                txa                     ; and the value points to NEWA
                sta     (GQ)
                ldy     #1
                lda     NEWA
                sta     (GQ),y
                iny
                lda     NEWA + 1
                sta     (GQ),y
                bra     @loop

; GS = the size of the object (or filler byte) at GV.  C set unless it is
; a filler byte.
GSIZE:          lda     (GV)
                cmp     #1
                bne     @obj
                sta     GS
                stz     GS + 1
                clc
                rts
@obj:           ldy     #1
                lda     (GV),y
                sta     GS
                iny
                lda     (GV),y
                sta     GS + 1
                sec
                rts

; Call (WVEC), A (low) X (high), with GV at each object in the heap.
WALK:           sta     WVEC
                stx     WVEC + 1
                lda     #<HEAPLO
                sta     GV
                lda     #>HEAPLO
                sta     GV + 1
@loop:          jsr     ATEND2
                bcs     @rts
                jsr     GSIZE
                bcc     @next
                jsr     @call
                jsr     GSIZE
@next:          jsr     NEXTGV
                bra     @loop
@call:          jmp     (WVEC)
@rts:           rts

; Call (GVEC) with GQ at each value of the object from GP to GE, if it is
; one that holds values (lists, dicts, closures and blocks of values).
FIELDS:         lda     (GP)
                cmp     #TG_LIST
                bcc     @rts
                and     #TG_BYTES ^ TG_BLK
                bne     @rts
                lda     GP
                clc
                adc     #HDRLEN
                sta     GQ
                lda     GP + 1
                adc     #0
                sta     GQ + 1
@loop:          lda     GQ
                cmp     GE
                lda     GQ + 1
                sbc     GE + 1
                bcs     @rts
                jsr     @call
                lda     GQ
                clc
                adc     #3
                sta     GQ
                bcc     @loop
                inc     GQ + 1
                bra     @loop
@call:          jmp     (GVEC)
@rts:           rts

; GE = the end of the object at GP.
SETGE:          ldy     #1
                lda     (GP),y
                clc
                adc     GP
                sta     GE
                iny
                lda     (GP),y
                adc     GP + 1
                sta     GE + 1
                rts

; C set if the value at GQ points into the heap, at GR.
HEAPV:          lda     (GQ)
                bpl     NOTIN
                cmp     #$FF            ; (a negative integer)
                beq     NOTIN
                ldy     #1
                lda     (GQ),y
                sta     GR
                iny
                lda     (GQ),y
                sta     GR + 1
                jmp     INHEAP
NOTIN:          clc
                rts

; Marking: a root, then everything it leads to.
MARKR:          jsr     MARKV
; Mark everything the objects on the mark stack lead to.
DRAIN:          lda     GSP             ; (MSTK is at a page start)
                bne     @pop
                lda     GSP + 1
                cmp     #>MSTK
                beq     @rts
@pop:           lda     GSP
                sec
                sbc     #2
                sta     GSP
                bcs     @1
                dec     GSP + 1
@1:             lda     (GSP)
                sta     GP
                ldy     #1
                lda     (GSP),y
                sta     GP + 1
                jsr     SETGE
                jsr     FIELDS
                bra     DRAIN
@rts:           rts

; Mark the object the value at GQ points to, if it is in the heap.
MARKV:          jsr     HEAPV
                bcc     NOTIN
; Mark the object at GR, and if it holds values, push it on the mark
; stack to look at them (or note that the stack is full).
MARKO:          lda     (GR)
                lsr     a
                bcs     @rts            ; marked already
                sec
                rol     a
                sta     (GR)
                cmp     #TG_LIST
                bcc     @rts
                and     #TG_BYTES ^ TG_BLK
                bne     @rts
                lda     GSP + 1
                cmp     #>MSTKEND
                bcs     @full
                lda     GR
                sta     (GSP)
                ldy     #1
                lda     GR + 1
                sta     (GSP),y
                lda     GSP
                clc
                adc     #2
                sta     GSP
                bcc     @rts
                inc     GSP + 1
@rts:           rts
@full:          sta     GOVF            ; (nonzero)
                rts

; C set if the object at GV is live: marked, or a code block that stays
; (since raw addresses point into those, they are all kept).
LIVE:           lda     (GV)
                lsr     a
                bcs     @rts
                lda     GCPIN
                beq     @rts
                lda     (GV)            ; (unmarked: TG_BYTES is the
                cmp     #TG_BYTES       ; highest type)
@rts:           rts

; For WALK: mark what a marked object leads to.
RESCAN:         lda     (GV)
                lsr     a
                bcc     NOTIN
                lda     GV
                sta     GP
                lda     GV + 1
                sta     GP + 1
                jsr     SETGE
                jsr     FIELDS
                jmp     DRAIN

; Thread the value at GQ, if it points into the heap: swap it with the
; object's header, which then points back to it (a thread: the value's
; tag without the top bit, and the value's address).
THREAD:         jsr     HEAPV
                bcc     @rts
                lda     (GQ)
                and     #$7F
                sta     GTAG
                ldy     #2
@swap:          lda     (GR),y
                pha
                lda     GTAG,y
                sta     (GR),y
                pla
                sta     (GQ),y
                dey
                bpl     @swap
@rts:           rts

; Values (in DSLOT) and offsets for the raw pointers.  (PTR2 is never
; kept across an allocation, except into a code block, which stays.)
DTAB:           .byte   OBJ, SA, SB

; The roots in memory: value registers and environments, then DSLOT.
ROOTLO:         .byte   R0, R1, R2, ENV, FENV
                .byte   <DSLOT, <(DSLOT + 3), <(DSLOT + 6)
ROOTHI:         .byte   0, 0, 0, 0, 0
                .byte   >DSLOT, >(DSLOT + 3), >(DSLOT + 6)
NROOTS          = ROOTHI - ROOTLO

; ---------------------------------------------------------------------------
; In the internal $C800 ROM, which the internal $Cxxx switch also shows.
; (Nothing here may touch $CFFF, which would switch that space off.)

        .segment "LANGC8"

; C set if GR points into a heap object, then at GV.
FINDOBJ:        jsr     INHEAP
                bcc     @rts
                stz     GV              ; (both regions start a page)
                lda     GR + 1
                cmp     #>HEAPLO
                lda     #>HEAPLO
                bcs     @start
                lda     #>HIRES
@start:         sta     GV + 1
@loop:          lda     GV
                sta     GT
                lda     GV + 1
                sta     GT + 1
                jsr     GSIZE
                jsr     NEXTGV
                lda     GR
                cmp     GV
                lda     GR + 1
                sbc     GV + 1
                bcs     @loop
                lda     GT              ; back to where GR is
                sta     GV
                lda     GT + 1
                sta     GV + 1
                lda     (GV)            ; (not a filler byte)
                eor     #1
                cmp     #1
@rts:           rts

; Call (RVEC), A (low) X (high), with GQ at each root.
ROOTS:          sta     RVEC
                stx     RVEC + 1
                ldx     #NROOTS - 1
@mem:           lda     ROOTLO,x
                sta     GQ
                lda     ROOTHI,x
                sta     GQ + 1
                phx
                jsr     @call
                plx
                dex
                bpl     @mem
                lda     VSP             ; the value stack
                sta     GV
                lda     VSP + 1
                sta     GV + 1
                lda     FRAMEV          ; (where the next frame is)
                sta     GT
                lda     FRAMEV + 1
                sta     GT + 1
@stack:         lda     GV
                cmp     #<VSTOP
                lda     GV + 1
                sbc     #>VSTOP
                bcs     @rts
                lda     GV
                cmp     GT
                bne     @value
                lda     GV + 1
                cmp     GT + 1
                bne     @value
                ldy     #8              ; a call's frame: the 6502 stack it
                lda     (GV),y          ; saved, from CALL's pushes of
                sta     GT              ; CODEP, CODEBLK, FENV, FRAMEV,...
                iny
                lda     (GV),y
                sta     GT + 1
                lda     #5              ; the saved environment
                jsr     @at
                lda     (GV)            ; past the frame
                sec
                adc     GV
                sta     GV
                bcc     @stack
                inc     GV + 1
                bra     @stack
@value:         lda     #0
                jsr     @at
                lda     #3
                clc
                adc     GV
                sta     GV
                bcc     @stack
                inc     GV + 1
                bra     @stack
@at:            clc                     ; GQ = GV + A
                adc     GV
                sta     GQ
                lda     GV + 1
                adc     #0
                sta     GQ + 1
@call:          jmp     (RVEC)
@rts:           rts

; ---------------------------------------------------------------------------
; The rest is in the main ROM, for room: it runs only from GC.  First,
; in a free block of the Monitor's.

        .segment "LANGM1"

; Fill GF up to GV, where a code block stays, with a dead string or with
; filler bytes.
FILLGAP:        lda     GV
                sec
                sbc     GF
                tax
                lda     GV + 1
                sbc     GF + 1
                bne     @hdr
                cpx     #3
                bcs     @hdr
                lda     #1              ; 1 or 2 bytes
                sta     (GF)
                dex
                beq     @rts
                ldy     #1
                sta     (GF),y
@rts:           rts
@hdr:           ldy     #2
                sta     (GF),y
                dey
                txa
                sta     (GF),y
                lda     #TG_STR
                sta     (GF)
                rts

; ---------------------------------------------------------------------------
; And in the other part of the main ROM.

        .segment "LANG"

; GV and GF to the start of the heap: the main region, then the hi-res
; one (each object stays in its region).
START2:         lda     #<HEAPLO
                sta     GV
                sta     GF
                lda     #>HEAPLO
                sta     GV + 1
                sta     GF + 1
                lda     HEAPNX
                sta     GEND
                lda     HEAPNX + 1
                sta     GEND + 1
                stz     GREG
                rts

; C set if GV is at the end of the heap.  At the end of the main region,
; R1END = GF, and GV and GF go to the start of the hi-res one.
ATEND2:         lda     GV
                cmp     GEND
                lda     GV + 1
                sbc     GEND + 1
                bcc     @rts
                lda     GREG
                bne     @rts
                inc     GREG
                lda     GF
                sta     R1END
                lda     GF + 1
                sta     R1END + 1
                lda     #<HIRES
                sta     GV
                sta     GF
                lda     #>HIRES
                sta     GV + 1
                sta     GF + 1
                lda     HEAPNX2
                sta     GEND
                lda     HEAPNX2 + 1
                sta     GEND + 1
                bra     ATEND2
@rts:           rts

; C set if GR is in the heap: in the main region below HEAPNX, or in the
; hi-res one below HEAPNX2.
INHEAP:         lda     GR + 1
                cmp     #>HIRES
                bcc     @no
                ldx     #HEAPNX
                cmp     #>HEAPLO
                bcs     @main
                ldx     #HEAPNX2
@main:          lda     GR
                cmp     0,x
                lda     GR + 1
                sbc     1,x
                bcs     @no
                sec
                rts
@no:            clc
                rts
