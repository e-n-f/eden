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
; Code blocks (TG_BYTES) move like everything else, the running ones
; too: the places in them that the interpreter keeps are offsets from
; their start (stmt.s), and COLLECT (value.s) turns CODEP and TOKP into
; offsets while this runs.  The block of each running function is a root
; (CODEBV, and FR_CODEB in each frame).  So after a collection every
; object is live, and the objects are end to end, with nothing between
; them.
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
; and its payload is an address in the heap, HEAPLO ($1F00) up to HEAPNX
; (the value stack is above).
;
; Memory blocks.  EDEN.SYSTEM's memory blocks may be in the heap's
; memory.  The heap steps over each one it has passed with a dead block
; of bytes from the end of the objects before it to the block's end, so
; the walks below go over it like any other object.  When compacting,
; PLACEHK (EDEN.SYSTEM's PLACE) moves GF, where each live object goes,
; past any block the object doesn't fit below, making such a dead object
; (in pass 2); so objects from after a block may move down to before it.
; Without EDEN.SYSTEM, PLACEHK is an RTS.
;
; Threading.  While compacting, the header of an object O is swapped with
; a value V that points to O: O's header then holds a "thread", which is
; V's tag without its top bit ($00-$7F, so never a header) and V's
; address, and V holds what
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
;    $1200-$1EFF, 1,664 addresses).  If it fills, the object is marked
;    but not pushed, and GOVF is set to look again (RESCAN).
; 3. Pass 1: thread the roots, then for each live object in address
;    order: work out where it goes (NEWA), unthread it (which fixes every
;    value threaded to it so far: the roots and the objects before it)
;    and thread its own values.
; 4. Pass 2: for each live object in order: unthread it again (fixing the
;    values in the objects after it), clear its mark, and slide it down
;    to NEWA.
; 5. The heap's new end goes in HEAPNX, and OBJ, SA and SB
;    are worked out again from the objects' new places.
;
; Its zero page (zp.s) is GV, GP (A1L), GE (A2L), GF (A4L), GR, GQ, GTAG,
; NEWA, GSP and GOVF, which hold nothing from one collection to the
; next.  Its other variables (GS, GVEC, WVEC, GT, DSLOT, DOFLO,
; DOFHI) are at $1180-$1196, next to the mark stack.
;
; The code is spread over the free blocks of the internal ROM (lang.cfg):
; LANGCX ($C4C8), LANGC8A ($C800), LANGC8 ($C9A8) and LANGCF ($CF37).
; The internal ROM must be switched in (SETCXROM) while any of it runs.

; GV and GF to the start of the heap.  (Here, before GC, where its
; loops' branches stay within their pages: check after moving either.)
START2:         stz     GV              ; (HEAPLO is a page start)
                stz     GF
                lda     #>HEAPLO
                sta     GV + 1
                sta     GF + 1
                rts

; GC: collect garbage.  It keeps T0-T3 for COLLECT's caller (on the 6502
; stack, here rather than in COLLECT, value.s, for room), and makes CODEP
; and TOKP offsets in the running code meanwhile (UNBASE and REBASE,
; value.s: here too for room); everything else the collector uses is
; scratch.
;
; First, the raw pointers: for each of OBJ, SA and SB (DTAB, X = 2 to 0),
; find the heap object it points into.  If there is one, DSLOT gets a
; value pointing to that object (Y = 6, 3, 0: 3 bytes each), and DOFLO,
; DOFHI the offset into it; if not, DSLOT gets an integer, which no pass
; looks at.
; HOT: 1.7% of the time in collecting with live data.  Measure before
; making it slower (docs/implementation.md, "Speed").
GC:             jsr     UNBASE          ; (value.s: CODEP and TOKP as
                                        ; offsets, for COLLECT, here for
                                        ; room in LANG2)
                ldx     #3              ; save T0-T3 on the 6502 stack
@save:          lda     T0,x            ; (T3 first: T0 is on top)
                pha
                dex
                bpl     @save
                ldx     #2              ; the raw pointers as values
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
                lda     (GV)            ; the tag: the object's type
                                        ; (with the mark bit clear, as it
                                        ; is between collections)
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

; Mark.  GSP = the mark stack, empty; each root is marked (ROOTS sets
; GVEC to MARKV and calls it), and then the objects they lead to (DRAIN:
; FIELDS calls GVEC, MARKV, for each value).
                .assert <MSTK = 0, error, "MSTK at a page start"
                stz     GSP
                lda     #>MSTK
                sta     GSP + 1
                stz     GOVF
                lda     #<MARKV
                ldx     #>MARKV
                jsr     ROOTS
                jsr     DRAIN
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
@pass1:         lda     #<THREAD        ; GVEC = THREAD, for ROOTS and
                ldx     #>THREAD        ; then FIELDS
                jsr     ROOTS
                jsr     START2          ; GV = GF = the start of the heap
@p1:            jsr     ATEND2
                bcs     @pass2
                jsr     UNTHR
                lda     (GV)            ; live: marked?  (C, the mark bit)
                lsr     a
                bcc     @next1          ; (garbage: it isn't kept)
                ldx     #GF             ; GF = where the next one goes
                jsr     ADDGS           ; (NEWA + GS: UNTHR left NEWA = GF)
                jsr     GVFLDS          ; and thread its values
@next1:         jsr     NEXTGV
                bra     @p1

; Pass 2: point what was threaded since to each live object, and move it.
; GF goes along with the objects' new places, as it did in pass 1, so it
; comes to the same NEWA for each.
@pass2:         jsr     START2
@p2:            jsr     ATEND2
                bcs     @done
                jsr     UNTHR
                lda     (GV)            ; (live?)
                lsr     a
                bcc     @next2
                asl     a               ; unmark it (the LSR and ASL
                sta     (GV)            ; leave bit 0 clear)
                lda     GF              ; where it is already?
                cmp     GV
                bne     @slide
                lda     GF + 1
                cmp     GV + 1
                bne     @slide
                ldx     #GF             ; GF past it
                jsr     ADDGS
@next2:         jsr     NEXTGV
                bra     @p2
; Slide it down with the Monitor's MOVE: A1 (GP) = GV, A2 (GE) = its
; last byte, A4 (GF) = where it goes.  MOVE leaves A4 one past where it
; went, so GF is moved on too.  GV goes on to the next object first
; (MOVE doesn't use it).
@slide:         lda     GV              ; MOVE A1 through A2 to A4 (GF)
                sta     GP
                clc
                adc     GS
                tax
                lda     GV + 1
                sta     GP + 1
                adc     GS + 1
                tay
                stx     GV              ; GV = GV + GS (YX), the next
                sty     GV + 1
                txa                     ; GE = YX - 1, its last byte
                bne     @2
                dey
@2:             dex
                stx     GE
                sty     GE + 1
                ldy     #0
                jsr     MOVE
                bra     @p2

; The heap now ends at GF; put the raw pointers back.  A DSLOT value
; with the top bit set pointed to an object, and was moved with it: the
; pointer is its new address plus the offset.
@done:          lda     GF
                sta     HEAPNX
                lda     GF + 1
                sta     HEAPNX + 1
                ldx     #2
                ldy     #6
@rest:          lda     DSLOT,y
                bpl     @nx             ; (an integer: it pointed nowhere)
                phx
                lda     DOFLO,x         ; the pointer, low and high, on
                clc                     ; the 6502 stack
                adc     DSLOT + 1,y
                pha
                lda     DOFHI,x
                adc     DSLOT + 2,y
                pha
                lda     DTAB,x          ; into OBJ, SA or SB
                tax
                pla
                sta     1,x
                pla
                sta     0,x
                plx
@nx:            dey
                dey
                dey
                dex
                bpl     @rest
                .assert T0 + 4 < $100, error, "GC: T0 + 4,x in page 0"
                ldx     #<-4            ; restore T0-T3: X = $FC up to
@t:             pla                     ; $FF, and T0 + 4 + X wraps round
                sta     T0 + 4,x        ; page 0 to T0 up to T3
                inx
                bne     @t
                jmp     REBASE          ; (value.s: CODEP and TOKP as
                                        ; addresses again, for COLLECT)

; GV += GS: on to the next object.
; ADDGS: the same for the address at X (in page 0).  Keeps Y.
NEXTGV:         ldx     #GV
ADDGS:          lda     0,x
                clc
                adc     GS
                sta     0,x
                lda     1,x
                adc     GS + 1
                sta     1,x
                rts

; For the object at GV: NEWA = where it goes, GF (the next free place),
; point every value threaded to it there, and GS = its size.  First
; PLACEHK (defs.s) may move GF past memory blocks the object doesn't fit
; below.  Each link of the chain is a thread in the header: the pointing
; value's tag less its top bit, and the value's address (in GQ).  The
; value holds the next link, or at the end the real header, which goes
; back into the object; the value gets its tag back and NEWA as its
; address.  The chain ends when the header's first byte has its top bit
; set: a type, not a thread.  Clobbers A, X, Y, GQ.
; HOT: 1.8% of the time in collecting with live data.  Measure before
; making it slower (docs/implementation.md, "Speed").
UNTHR:          jsr     PLACEHK
                lda     GF              ; where it goes: the next free
                sta     NEWA            ; place
                lda     GF + 1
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
                sta     GQ + 1          ; the next link goes in the header
                                        ; (Y = 2: 3 bytes)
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

; GS = the size of the object at GV.  The header must not be threaded.
; Clobbers A, Y.
; HOT: 1.8% of the time in collecting with live data.  Measure before
; making it slower (docs/implementation.md, "Speed").
GSIZE:          ldy     #1
                lda     (GV),y
                sta     GS
                iny
                lda     (GV),y
                sta     GS + 1
GSRTS:          rts                     ; (WALK's end too)

; Call (WVEC), A (low) X (high), with GV at each object in the heap, up
; to HEAPNX.  The routine may clobber A, X, Y, GS and anything but GV.
;
; RESCAN uses this, in the mark phase, and EDEN.SYSTEM's SHMOVE.  START2
; sets GV to the heap's start: without it, the walk went from where the
; last collection's pass 2 left it, and stopped at once.
WALK:           sta     WVEC
                stx     WVEC + 1
                jsr     START2          ; GV = the start of the heap
@loop:          jsr     ATEND2
                bcs     GSRTS
                jsr     WVCALL
                jsr     GSIZE           ; GS, after the call
                jsr     NEXTGV
                bra     @loop

        .pushseg
        .segment "LANGCE1"              ; (for room)
WVCALL:         jmp     (WVEC)
        .popseg

; Call (GVEC) with GQ at each value of the object from GP to GE, if it is
; one that holds values (lists, dicts, closures and blocks of values).
; GVEC is MARKV while marking and THREAD in pass 1.  The routine may
; clobber A, X, Y, GR and GTAG, but not GQ, GP or GE.
; GVFLDS: the same for the object at GV (GP = GV); GPFLDS: at GP, first
; working out GE (SETGE).
GVFLDS:         lda     GV
                sta     GP
                lda     GV + 1
                sta     GP + 1
GPFLDS:         jsr     SETGE
; HOT: 2% of the time in collecting with live data.  Measure before
; making it slower (docs/implementation.md, "Speed").
FIELDS:         lda     (GP)
                cmp     #TG_LIST        ; floats and strings ($80-$93)
                bcc     @rts            ; hold none,
                and     #TG_BYTES ^ TG_BLK
                bne     @rts            ; nor do blocks of bytes ($F2)
                .assert HDRLEN = 3, error, "FIELDS: HDRLEN"
                lda     GP              ; GQ = GP, the header, which is
                sta     GQ              ; the size of a value: the first
                lda     GP + 1          ; value is the next one
                sta     GQ + 1
                bra     @next
@loop:          jsr     CALLGV
@next:          lda     GQ              ; the next value
                clc
                adc     #3
                sta     GQ
                bcc     @1
                inc     GQ + 1
@1:             cmp     GE              ; until GQ reaches GE (A is GQ's
                lda     GQ + 1          ; low byte)
                sbc     GE + 1
                bcc     @loop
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
; integer), nor for a pointer outside the heap (a static object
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
; C set if GR is in the heap: HEAPLO up to HEAPNX.  (Memory blocks the
; heap steps over are in this range, but no value points into one.)
; Clobbers A.
INHEAP:         lda     GR              ; below HEAPNX?
                cmp     HEAPNX
                lda     GR + 1
                sbc     HEAPNX + 1
                bcs     NOTIN
                lda     GR + 1          ; and not below HEAPLO (C set if
                cmp     #>HEAPLO        ; not: it is a page start)
                rts
; Return with C clear (also the end of INHEAP, MARKV and RESCAN when
; there is nothing to do, and of DRAIN).
NOTIN:          clc
                rts

; Mark everything the objects on the mark stack lead to: pop each, and
; mark its values (FIELDS, with GVEC = MARKV), which may push more.
; (GSP is always even, as MSTK is at a page start, so taking 2 from its
; low byte borrows from the high byte just when the low byte is 0.)
DRAIN:          lda     GSP             ; (MSTK is at a page start)
                bne     @pop            ; empty when GSP is back at MSTK
                lda     GSP + 1         ; (and then return through NOTIN:
                cmp     #>MSTK          ; nothing needs DRAIN's C)
                beq     NOTIN
                dec     GSP + 1         ; (the borrow)
@pop:           dec     GSP             ; GSP -= 2
                dec     GSP
                lda     (GSP)           ; GP = the object popped
                sta     GP
                ldy     #1
                lda     (GSP),y
                sta     GP + 1
                jsr     GPFLDS
                bra     DRAIN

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
                inc     GSP             ; GSP += 2 (it is even, so only
                inc     GSP             ; the second can carry)
                bne     @rts
                inc     GSP + 1
@rts:           rts
@full:          sta     GOVF            ; (nonzero)
                rts

; For WALK: mark what a marked object leads to.  (After the mark stack
; overflowed, a marked object may not have had its values looked at.)
RESCAN:         lda     (GV)
                lsr     a
                bcc     NOTIN           ; (not marked: nothing to do)
                jsr     GVFLDS          ; (GVEC is MARKV)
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
; kept across an allocation.)
; DTAB holds the zero-page addresses of the raw pointers, indexed by X
; = 0 to 2 as DOFLO and DOFHI are; their values are at DSLOT + 3 * X.
        .segment "LANGC8A"
DTAB:           .byte   OBJ, SA, SB
        .segment "LANGC8"

; The roots in memory: value registers and environments, then DSLOT.
; The address of root X (0 to NROOTS - 1) has ROOTLO,X as its low byte:
; R0, R1, R2 (the value registers), ENV (the global environment), FENV
; (the running function's environment, or null) and CODEBV (the running
; code block), which are the first NZROOTS, in zero page, and then the
; three values in DSLOT, in DSLOT's page (ROOTS works out the high byte).
ROOTLO:         .byte   R0, R1, R2, ENV, FENV, CODEBV
                .byte   <DSLOT, <(DSLOT + 3), <(DSLOT + 6), <EUP, <EDN
NROOTS          = 11
NZROOTS         = 6
                .assert >DSLOT = >(EDN + 2), error, "ROOTS: DSLOT's page"

; ---------------------------------------------------------------------------
; In the internal $C800 ROM, which the internal $Cxxx switch also shows.
; (Nothing here may touch $CFFF, which would switch that space off.)
; (This is ROOTS, at $C9A8, and FINDOBJ, in the $C4C8 block; the blocks
; below are elsewhere in the internal ROM, each in its own segment.)

        .segment "LANGCX"               ; (for room)
; C set if GR points into a heap object, then at GV; C clear if it isn't
; in the heap.  This walks the heap from its start, object by object, to
; the last one that starts at or below GR.  Clobbers A, X, Y, GS, GF.
FINDOBJ:        jsr     INHEAP
                bcc     @rts
                jsr     START2          ; GV = HEAPLO (and GF, unused here)
@loop:          jsr     GSIZE           ; YX = the next object (GV + GS)
                lda     GV
                clc
                adc     GS
                tax
                lda     GV + 1
                adc     GS + 1
                tay
                clc                     ; C set if it is past GR (YX - GR
                txa                     ; - 1 is 0 or more): GR is in the
                sbc     GR              ; one at GV
                tya
                sbc     GR + 1
                bcs     @rts
                stx     GV              ; GV = the next
                sty     GV + 1
                bra     @loop
@rts:           rts

        .segment "LANGC8"
; GVEC = A (low) X (high), and call (GVEC) with GQ at each root (so it
; is left for FIELDS, which calls it too).  The routine may
; clobber A, X, Y, GQ, GR and GTAG, but not GV or GT.
;
; First the roots in memory (ROOTLO).  Then the value stack, from
; VSP up to the top (VSTOPH): mostly 3-byte values, but where a function
; was called (FRAMEV, and the FRAMEV each frame saved, going up), there
; is a call's frame instead, as CALL (funcs.s) makes them:
;
;       +0      n, the number of 6502 stack bytes saved
;       +1..+n  the 6502 stack as it was: the caller's CODEP (an offset
;               in its code block), LOOPD, code block (a value), FRAMEV
;               (the frame before), FENV (a value)... (FR_CODEP... in
;               defs.s), and then the caller's own return addresses and
;               loops (whose places in the code are offsets too)
;
; In a frame, only the code block and FENV are values; the rest are
; offsets, raw addresses into the value stack or the ROM, or counts.  At
; the prompt FRAMEV is VSTOP, which isn't reached.
ROOTS:          sta     GVEC
                stx     GVEC + 1
                ldx     #NROOTS - 1
@mem:           lda     ROOTLO,x
                sta     GQ
                lda     #0              ; the high byte: zero page for
                cpx     #NZROOTS        ; the first NZROOTS, then DSLOT's
                bcc     @hi             ; page
                lda     #>DSLOT
@hi:            sta     GQ + 1
                phx
                jsr     CALLGV
                plx
                dex
                bpl     @mem
                ldx     #1              ; the value stack: GV = VSP, and
@vsp:           lda     VSP,x           ; GT = FRAMEV, where the next
                sta     GV,x            ; frame is
                lda     FRAMEV,x
                sta     GT,x
                dex
                bpl     @vsp
@stack:         lda     GV + 1          ; (VSTOP is a page start)
                cmp     VSTOPH
                bcs     @rts
                lda     GV              ; at the next frame?
                cmp     GT
                bne     @value
                lda     GV + 1
                cmp     GT + 1
                bne     @value
                ldy     #FR_FRAMEV      ; a call's frame: the 6502 stack
                lda     (GV),y          ; it saved, from CALL's pushes
                sta     GT              ; (GT = the frame before, from the
                iny                     ; saved FRAMEV)
                lda     (GV),y
                sta     GT + 1
                lda     #FR_CODEB       ; the caller's code block
                jsr     @at
                lda     #FR_FENV        ; and environment
                jsr     @at
                lda     (GV)            ; past the frame: GV += n + 1
                bra     @past
@value:         lda     #0              ; a value
                jsr     @at
                lda     #2              ; past it: GV += 3
@past:          sec                     ; (GV += A + 1)
                adc     GV
                sta     GV
                bcc     @stack
                inc     GV + 1
                bra     @stack
@rts:           rts
@at:            clc                     ; GQ = GV + A
                adc     GV
                sta     GQ
                lda     GV + 1
                adc     #0
                sta     GQ + 1
; Call (GVEC).  (FIELDS calls it here too.)
CALLGV:         jmp     (GVEC)          ; (and call the routine)


        .segment "LANGCX"

        .segment "LANGCF"

; C set if GV is at the end of the heap, HEAPNX.  (Nothing changes
; HEAPNX until the passes are done: PLACEHK only moves GF.)
ATEND2:         lda     GV
                cmp     HEAPNX
                lda     GV + 1
                sbc     HEAPNX + 1
                rts
