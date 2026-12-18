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
;
; ---------------------------------------------------------------------------
; What it works on.
;
; A heap object starts with a 3-byte header, the same size as a value:
;
;       +0  type | mark     the tag of the values that point to it (all
;                           types are even, $80-$F2), with the mark bit
;                           as bit 0
;       +1  size low        the size in bytes, header included
;       +2  size high
;
; Only lists ($A0), dicts ($B0), closures ($C0) and blocks of values ($F0)
; hold values, and nothing but 3-byte values after the header; floats,
; strings and blocks of bytes (code) hold none.  A value points into the
; heap if its tag has the top bit set and isn't $FF (a negative integer),
; and its payload is an address in one of the heap's two regions:
;
;       main:    HEAPLO ($6000) up to HEAPNX (and the value stack above)
;       hi-res:  H2LO * 256 ($2000, or $4000 with EDEN.SYSTEM's gr) up
;                to HEAPNX2, used only once the main region is full
;
; Each region is compacted on its own: objects never move from one to the
; other.  Between objects there may be filler bytes ($01, not a header:
; 1 byte each), which FILLGAP leaves; the heap walks step over them.
;
; Threading.  While compacting, the header of an object O is swapped with
; a value V that points to O: O's header then holds a "thread", which is
; V's tag without its top bit ($00-$7F, so never a header, and never
; $01, a filler byte, as no tag is $81) and V's address, and V holds what
; O's header held.  Threading every value that points to O makes a chain
; from O's header through all of them, ending in O's real header.
; Unthreading O (UNTHR) follows the chain, writing O's new address into
; each value (with its tag back), and puts the header back.
;
; The passes:
;
; 1. The raw pointers OBJ, SA and SB become values in DSLOT, so that the
;    rest of the collector sees them as roots (FINDOBJ).
; 2. Mark: set the mark bit of every object the roots lead to, using a
;    stack of objects whose values are still to be looked at (MSTK,
;    $1200-$1FFF, 1,792 addresses).  If it fills, the object is marked
;    but not pushed, and GOVF is set to look again (RESCAN).
; 3. Pass 1: thread the roots, then for each live object in address
;    order: work out where it goes (NEWA), unthread it (which fixes every
;    value threaded to it so far: the roots and the objects before it)
;    and thread its own values.
; 4. Pass 2: for each live object in order: unthread it again (fixing the
;    values in the objects after it), clear its mark, and slide it down
;    to NEWA.
; 5. The regions' new ends go in HEAPNX and HEAPNX2, and OBJ, SA and SB
;    are worked out again from the objects' new places.
;
; Its zero page (zp.s) is GV, GP (A1L), GE (A2L), GF (A4L), GR, GQ, GTAG,
; NEWA, GSP and GOVF, which hold nothing from one collection to the next,
; and GCPIN.  Its other variables (GS, GVEC, RVEC, WVEC, GT, GEND, GREG,
; R1END, DSLOT, DOFLO, DOFHI) are at $1180-$11FF, next to the mark
; stack; GCFLAG there is COLLECT's and the prompt's.
;
; The code is spread over the free blocks of the internal ROM (lang.cfg):
; LANGCX ($C4C8), LANGC8A ($C800), LANGC8 ($C9A8), LANGCF ($CF37) and
; LANGCE ($CED4).  The internal ROM must be switched in (SETCXROM) while
; any of it runs.

; GC: collect garbage.  On entry GCPIN is nonzero if a line is running
; (code blocks stay put); COLLECT sets it, and keeps T0-T3 for its
; caller.  Everything else the collector uses is scratch.
;
; First, the raw pointers: for each of OBJ, SA and SB (DTAB, X = 2 to 0),
; find the heap object it points into.  If there is one, DSLOT gets a
; value pointing to that object (Y = 6, 3, 0: 3 bytes each), and DOFLO,
; DOFHI the offset into it; if not, DSLOT gets an integer, which no pass
; looks at.
GC:             ldx     #2              ; the raw pointers as values
                ldy     #6
@der:           phx
                phy
                lda     DTAB,x          ; GR = the pointer (DTAB holds its
                tax                     ; zero-page address)
                lda     0,x
                sta     GR
                lda     1,x
                sta     GR + 1
                jsr     FINDOBJ         ; C set: in the object at GV
                ply
                plx
                lda     #0              ; (an integer: nothing)
                bcc     @slot
                lda     GR              ; the offset: GR - GV
                sbc     GV              ; (C set)
                sta     DOFLO,x
                lda     GR + 1
                sbc     GV + 1
                sta     DOFHI,x
                lda     (GV)            ; the tag: the object's type,
                and     #$FE            ; without the mark bit
@slot:          sta     DSLOT,y
                lda     GV              ; and its address
                sta     DSLOT + 1,y
                lda     GV + 1
                sta     DSLOT + 2,y
                dey
                dey
                dey
                dex
                bpl     @der

; Mark.  GSP = the mark stack, empty; each root is marked (MARKR) and the
; objects it leads to with it (FIELDS calls GVEC, MARKV, for each value).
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
@pass1:         lda     #<THREAD        ; GVEC = THREAD, for FIELDS, and
                sta     GVEC            ; (with A and X still THREAD) for
                ldx     #>THREAD        ; ROOTS too
                stx     GVEC + 1
                jsr     ROOTS
                jsr     START2          ; GV = GF = the start of the heap
@p1:            jsr     ATEND2
                bcs     @pass2
                jsr     UNTHR           ; (C clear: filler)
                bcc     @next1
                jsr     LIVE
                bcc     @next1          ; (garbage: it isn't kept)
                lda     NEWA            ; GF = where the next one goes
                clc
                adc     GS
                sta     GF
                lda     NEWA + 1
                adc     GS + 1
                sta     GF + 1
                lda     GV              ; and thread its values
                sta     GP
                lda     GV + 1
                sta     GP + 1
                jsr     SETGE
                jsr     FIELDS
@next1:         jsr     NEXTGV
                bra     @p1

; Pass 2: point what was threaded since to each live object, and move it.
; GF goes along with the objects' new places, as it did in pass 1, so it
; comes to the same NEWA for each.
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
@move:          lda     NEWA            ; NEWA = GV (but GF isn't): a
                cmp     GV              ; code block that stays
                bne     @slide
                lda     NEWA + 1
                cmp     GV + 1
                bne     @slide
                jsr     FILLGAP         ; a code block that stays
                lda     GV              ; (and the next goes after it)
                sta     GF
                lda     GV + 1
                sta     GF + 1
@stay:          lda     GF              ; GF past it
                clc
                adc     GS
                sta     GF
                lda     GF + 1
                adc     GS + 1
                sta     GF + 1
@next2:         jsr     NEXTGV
                bra     @p2
; Slide it down with the Monitor's MOVE: A1 (GP) = GV, A2 (GE) = its
; last byte, A4 (GF) = where it goes.  MOVE leaves A1 one past the last
; byte copied, and A4 one past where it went, so GF is moved on too.
@slide:         lda     GV              ; MOVE A1 through A2 to A4 (GF)
                sta     GP
                clc
                adc     GS
                tax
                lda     GV + 1
                sta     GP + 1
                adc     GS + 1
                tay
                txa                     ; GE = GV + GS - 1 (YX - 1)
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

; The regions now end at R1END and GF; put the raw pointers back.  A
; DSLOT value with the top bit set pointed to an object, and was moved
; with it: the pointer is its new address plus the offset.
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
                bpl     @nx             ; (an integer: it pointed nowhere)
                lda     DOFLO,x
                clc
                adc     DSLOT + 1,y
                sta     GT
                lda     DOFHI,x
                adc     DSLOT + 2,y
                sta     GT + 1
                phx
                lda     DTAB,x          ; into OBJ, SA or SB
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

; GV += GS: on to the next object (or filler byte).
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
;
; NEWA is GF, the next free place, except that while a line runs (GCPIN)
; a code block stays where it is.  Each link of the chain is a thread in
; the header: the pointing value's tag less its top bit, and the value's
; address (in GQ).  The value holds the next link, or at the end the real
; header, which goes back into the object; the value gets its tag back
; and NEWA as its address.  The chain ends when the header's first byte
; has its top bit set: a type, not a thread.  Clobbers A, X, Y, GQ.
UNTHR:          lda     (GV)
                cmp     #1
                beq     GSIZE           ; (a filler byte)
                lda     GF              ; where it goes: the next free
                sta     NEWA            ; place, or where it is if it is
                lda     GF + 1          ; a code block that stays
                sta     NEWA + 1
                lda     GCPIN
                beq     @loop
                lda     (GV)            ; (a thread's tag is its value's,
                ora     #$80            ; without the top bit)
                and     #$FE            ; (and a header's mark bit off)
                cmp     #TG_BYTES
                bne     @loop
                lda     GV
                sta     NEWA
                lda     GV + 1
                sta     NEWA + 1
@loop:          lda     (GV)            ; a header, or a thread?
                bmi     GSIZE           ; (a header: done, GS its size)
                ora     #$80            ; a thread: the value's tag
                tax
                ldy     #1              ; GQ = the value's address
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
; a filler byte.  The header must not be threaded.  Clobbers A, Y.
GSIZE:          lda     (GV)
                cmp     #1
                bne     @obj
                sta     GS              ; (1 byte)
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

; Call (WVEC), A (low) X (high), with GV at each object in the heap
; (filler bytes are skipped).  The routine may clobber A, X, Y, GS and
; anything but GV.
;
; Only RESCAN uses this, in the mark phase.  NOTE: it doesn't call START2,
; so ATEND2 goes by GEND and GREG as the last collection's pass 2 left
; them: GREG nonzero and GEND the end of the hi-res region, below HEAPLO.
; So after the first collection since a cold start, the walk stops at
; once, without calling RESCAN at all; it looks as if the mark stack's
; overflow isn't handled as intended.
WALK:           sta     WVEC
                stx     WVEC + 1
                lda     #<HEAPLO
                sta     GV
                lda     #>HEAPLO
                sta     GV + 1
@loop:          jsr     ATEND2
                bcs     @rts
                jsr     GSIZE
                bcc     @next           ; (a filler byte)
                jsr     @call
                jsr     GSIZE           ; (GS again, after the call)
@next:          jsr     NEXTGV
                bra     @loop
@call:          jmp     (WVEC)
@rts:           rts

; Call (GVEC) with GQ at each value of the object from GP to GE, if it is
; one that holds values (lists, dicts, closures and blocks of values).
; GVEC is MARKV while marking and THREAD in pass 1.  The routine may
; clobber A, X, Y, GR and GTAG, but not GQ, GP or GE.
FIELDS:         lda     (GP)
                cmp     #TG_LIST        ; floats and strings ($80-$93)
                bcc     @rts            ; hold none,
                and     #TG_BYTES ^ TG_BLK
                bne     @rts            ; nor do blocks of bytes ($F2)
                lda     GP              ; GQ = the first value, after the
                clc                     ; header
                adc     #HDRLEN
                sta     GQ
                lda     GP + 1
                adc     #0
                sta     GQ + 1
@loop:          lda     GQ              ; until GQ reaches GE
                cmp     GE
                lda     GQ + 1
                sbc     GE + 1
                bcs     @rts
                jsr     @call
                lda     GQ              ; the next value
                clc
                adc     #3
                sta     GQ
                bcc     @loop
                inc     GQ + 1
                bra     @loop
@call:          jmp     (GVEC)
@rts:           rts

; GE = the end of the object at GP (one past its last byte), from its
; header's size.  Clobbers A, Y.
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

; C set if the value at GQ points into the heap, at GR.  Not for an
; inline value (a tag without its top bit set, or $FF, a negative
; integer), nor for a pointer outside the heap's regions (a static object
; in ROM, say).  Clobbers A, X, Y.
HEAPV:          lda     (GQ)
                bpl     NOTIN
                cmp     #$FF            ; (a negative integer)
                beq     NOTIN
                ldy     #1              ; GR = its payload, an address
                lda     (GQ),y
                sta     GR
                iny
                lda     (GQ),y
                sta     GR + 1
                jmp     INHEAP
; Return with C clear (also the end of MARKV and RESCAN when there is
; nothing to do).
NOTIN:          clc
                rts

; Marking: a root, then everything it leads to.  (ROOTS calls this with
; GQ at each root.)
MARKR:          jsr     MARKV
; Mark everything the objects on the mark stack lead to: pop each, and
; mark its values (FIELDS, with GVEC = MARKV), which may push more.
DRAIN:          lda     GSP             ; (MSTK is at a page start)
                bne     @pop            ; empty when GSP is back at MSTK
                lda     GSP + 1
                cmp     #>MSTK
                beq     @rts
@pop:           lda     GSP             ; GSP -= 2
                sec
                sbc     #2
                sta     GSP
                bcs     @1
                dec     GSP + 1
@1:             lda     (GSP)           ; GP = the object popped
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
; stack to look at them (or note that the stack is full: it is marked all
; the same, and RESCAN finds it later).
MARKO:          lda     (GR)            ; the mark bit (bit 0) into C
                lsr     a
                bcs     @rts            ; marked already
                sec                     ; set it
                rol     a
                sta     (GR)
                cmp     #TG_LIST        ; (as in FIELDS: no values in
                bcc     @rts            ; floats, strings
                and     #TG_BYTES ^ TG_BLK
                bne     @rts            ; or blocks of bytes)
                lda     GSP + 1         ; full when GSP reaches MSTKEND
                cmp     #>MSTKEND       ; (a page start)
                bcs     @full
                lda     GR              ; push GR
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
; (since raw addresses point into those, they are all kept).  Its header
; must be unthreaded.
LIVE:           lda     (GV)
                lsr     a
                bcs     @rts            ; (marked)
                lda     GCPIN           ; (not running a line: C clear)
                beq     @rts
                lda     (GV)            ; (unmarked: TG_BYTES is the
                cmp     #TG_BYTES       ; highest type)
@rts:           rts

; For WALK: mark what a marked object leads to.  (After the mark stack
; overflowed, a marked object may not have had its values looked at.)
RESCAN:         lda     (GV)
                lsr     a
                bcc     NOTIN           ; (not marked: nothing to do)
                lda     GV
                sta     GP
                lda     GV + 1
                sta     GP + 1
                jsr     SETGE
                jsr     FIELDS          ; (GVEC is MARKV)
                bra     DRAIN

; Thread the value at GQ, if it points into the heap: swap it with the
; object's header, which then points back to it (a thread: the value's
; tag without the top bit, and the value's address).
;
; The thread is built in GTAG, GTAG + 1 and GTAG + 2, which are GTAG and
; GQ (zp.s puts GQ right after GTAG), so it is swapped in as 3 bytes.
THREAD:         jsr     HEAPV
                bcc     @rts
                lda     (GQ)
                and     #$7F
                sta     GTAG
                ldy     #2
@swap:          lda     (GR),y          ; header byte Y to the value,
                pha
                lda     GTAG,y          ; thread byte Y to the header
                sta     (GR),y
                pla
                sta     (GQ),y
                dey
                bpl     @swap
@rts:           rts

; Values (in DSLOT) and offsets for the raw pointers.  (PTR2 is never
; kept across an allocation, except into a code block, which stays.)
; DTAB holds the zero-page addresses of the raw pointers, indexed by X
; = 0 to 2 as DOFLO and DOFHI are; their values are at DSLOT + 3 * X.
        .segment "LANGC8A"
DTAB:           .byte   OBJ, SA, SB
        .segment "LANGC8"

; The roots in memory: value registers and environments, then DSLOT.
; The address of root X (0 to NROOTS - 1) is ROOTHI,X * 256 + ROOTLO,X:
; R0, R1, R2 (the value registers), ENV (the global environment), FENV
; (the running function's environment, or null), and the three values in
; DSLOT.  (The two halves are in different blocks of the ROM, for room.)
ROOTLO:         .byte   R0, R1, R2, ENV, FENV
                .byte   <DSLOT, <(DSLOT + 3), <(DSLOT + 6)
NROOTS          = 8
        .segment "LANGCF"
ROOTHI:         .byte   0, 0, 0, 0, 0
                .byte   >DSLOT, >(DSLOT + 3), >(DSLOT + 6)
        .segment "LANGC8"

; ---------------------------------------------------------------------------
; In the internal $C800 ROM, which the internal $Cxxx switch also shows.
; (Nothing here may touch $CFFF, which would switch that space off.)
; (This is FINDOBJ and ROOTS, at $C9A8; the blocks below are elsewhere in
; the internal ROM, each in its own segment.)

; C set if GR points into a heap object, then at GV.  (C clear if it
; isn't in the heap, or is in a filler byte.)  This walks the region GR
; is in from its start, object by object, to the last one that starts at
; or below GR.  Clobbers A, X, Y, GS, GT.
FINDOBJ:        jsr     INHEAP
                bcc     @rts
                stz     GV              ; (both regions start a page)
                lda     GR + 1          ; GV = the start of GR's region:
                cmp     #>HEAPLO        ; HEAPLO, or H2LO * 256
                lda     #>HEAPLO
                bcs     @start
                lda     H2LO
@start:         sta     GV + 1
@loop:          lda     GV              ; GT = this object
                sta     GT
                lda     GV + 1
                sta     GT + 1
                jsr     GSIZE
                jsr     NEXTGV          ; GV = the next
                lda     GR              ; until the next is past GR
                cmp     GV
                lda     GR + 1
                sbc     GV + 1
                bcs     @loop
                lda     GT              ; back to where GR is
                sta     GV
                lda     GT + 1
                sta     GV + 1
                lda     (GV)            ; (not a filler byte)
                eor     #1              ; (C clear only if the byte is 1)
                cmp     #1
@rts:           rts

; Call (RVEC), A (low) X (high), with GQ at each root.  The routine may
; clobber A, X, Y, GQ, GR and GTAG, but not GV or GT.
;
; First the roots in memory (ROOTLO, ROOTHI).  Then the value stack, from
; VSP up to the top (VSTOPH): mostly 3-byte values, but where a function
; was called (FRAMEV, and the FRAMEV each frame saved, going up), there
; is a call's frame instead, as CALL (funcs.s) makes it:
;
;       +0      n, the number of 6502 stack bytes saved
;       +1..+n  the 6502 stack as it was: CODEP (+1), CODEBLK (+3), FENV
;               (+5, the caller's environment, a value), FRAMEV (+8,
;               the frame before), LOOPD, QUIET, and then the caller's
;               own return addresses and loops
;
; In a frame, only the saved FENV is a value; the rest are raw addresses,
; into code or the ROM.  At the prompt FRAMEV is VSTOP, which isn't
; reached.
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
@stack:         lda     GV + 1          ; (VSTOP is a page start)
                cmp     VSTOPH
                bcs     @rts
                lda     GV              ; at the next frame?
                cmp     GT
                bne     @value
                lda     GV + 1
                cmp     GT + 1
                bne     @value
                ldy     #8              ; a call's frame: the 6502 stack it
                lda     (GV),y          ; saved, from CALL's pushes of
                sta     GT              ; CODEP, CODEBLK, FENV, FRAMEV,...
                iny                     ; (GT = the frame before, from the
                lda     (GV),y          ; saved FRAMEV)
                sta     GT + 1
                lda     #5              ; the saved environment
                jsr     @at
                lda     (GV)            ; past the frame
                sec                     ; (GV += n + 1)
                adc     GV
                sta     GV
                bcc     @stack
                inc     GV + 1
                bra     @stack
@value:         lda     #0              ; a value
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
@call:          jmp     (RVEC)          ; (and call the routine)
@rts:           rts


        .segment "LANGCF"

; Fill GF up to GV, where a code block stays, with a dead string or with
; filler bytes.  A gap of 3 bytes or more becomes the header of a string
; (TG_STR, unmarked, so the next collection takes it) the gap's size; a
; gap of 1 or 2 bytes, too small for a header, becomes bytes of $01.  GF
; must be below GV.  Clobbers A, X, Y.
FILLGAP:        lda     GV              ; X, A = GV - GF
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
@hdr:           ldy     #2              ; the size (A is still its high
                sta     (GF),y          ; byte)
                dey
                txa
                sta     (GF),y
                lda     #TG_STR
                sta     (GF)
                rts


        .segment "LANGCX"

; GV and GF to the start of the heap: the main region, then the hi-res
; one (each object stays in its region).  GEND = the main region's end
; (HEAPNX), and GREG = 0: in the main region.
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

        .segment "LANGCF"

; C set if GV is at the end of the heap.  At the end of the main region,
; R1END = GF, and GV and GF go to the start of the hi-res one.
; (So after a pass, R1END is where the main region's live objects end,
; and GF where the hi-res region's do.)
ATEND2:         lda     GV              ; GV below GEND: C clear
                cmp     GEND
                lda     GV + 1
                sbc     GEND + 1
                bcc     @rts
                lda     GREG            ; at the end of the hi-res region
                bne     @rts            ; (C set)
                inc     GREG
                lda     GF
                sta     R1END
                lda     GF + 1
                sta     R1END + 1
                stz     GV              ; (a page start)
                stz     GF
                lda     H2LO
                sta     GV + 1
                sta     GF + 1
                lda     HEAPNX2
                sta     GEND
                lda     HEAPNX2 + 1
                sta     GEND + 1
                bra     ATEND2          ; (the hi-res region may be empty)
@rts:           rts

        .segment "LANGCE"

; C set if GR is in the heap: in the main region below HEAPNX, or in the
; hi-res one below HEAPNX2.  (Page H2LO up to HEAPLO is the hi-res
; region, and HEAPLO up the main one.)  Clobbers A, X.
INHEAP:         lda     GR + 1
                cmp     H2LO
                bcc     @no             ; below the heap
                ldx     #HEAPNX         ; X = the region's end pointer
                cmp     #>HEAPLO
                bcs     @main
                ldx     #HEAPNX2
@main:          lda     GR              ; below it?
                cmp     0,x
                lda     GR + 1
                sbc     1,x
                bcs     @no
                sec
                rts
@no:            clc
                rts
