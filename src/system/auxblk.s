; The RAM build's blocks in the heap (RAMBUILD only; system.s includes
; this in the resident part).
;
; The RAM build's heap is aux memory, from HEAPLO up to MIRLO, and its
; memory blocks are main memory, so the two never meet (system.s, "Memory
; blocks"), but for an aux block: a block of aux memory, which only
; gr.dpage makes (gr.s), for the aux half of a double hi-res page.  Its
; object is a block object (TG_MEM, 7 bytes) with bit 15 of its length
; set (MEMR0 takes it for no block, so nothing reads or writes it as
; main memory; PRMEM prints it with "aux").  AUSED marks its pages, as
; USED does main memory's blocks'.
;
; The heap goes round the aux blocks as the ROM build's goes round its
; blocks, with the same routines, made simpler (no file's buffer is in
; this heap) and reading and writing the heap through RDMP, RDHP, RDGV
; and STAUX: making one moves the objects in its way past it (AINWAY,
; ASHIFT, ASHMOVE), the allocator steps over them (ASTEP, through
; HOLEHK), and the collector places each object past them (APLACE,
; through PLACEHK).  The two hooks in PKGRAM are SEC, RTS and RTS while
; there is no aux block (ASETLIM), so a program without one pays
; nothing.  SHIFT's plan, RUNS and GAPS, is in BOUNCE, main memory.
; This code runs with main memory in, as all of EDEN.SYSTEM's but
; MIRROR's does; the hooks and the collector's calls come to it through
; thunks in MIRROR (ASTEPH, APLACEH, ASHVALH, ASHOBJH).

HNP     = >MIRLO                        ; (no aux block is at MIRLO or
                                        ; above: the value stack's top)
RUNS    = BOUNCE                        ; SHIFT's plan (as the ROM build's)
RUNSEND = BOUNCE + $0600
GAPS    = BOUNCE + $0700
                .assert <GAPS = 0, error, "GAPS"
GAPSEND = BOUNCE + BOUNCEL
.define LDAHP   AUXLDA HP, RDHP
.define STAHP   AUXSTA HP
.define LDAGV   AUXLDA GV, RDGV

; Make an aux block at RS for RL bytes: R0 = it, with C clear; or C set,
; with A = E_INUSE, if that memory can't be had: it must start at $2000
; or above (a page above HEAPLO) and end a page below the value stack,
; and no aux block may have its pages.  As MKBLOCK: the object first (in
; R2, a root), a collection (two, if a block was given up), and then the
; objects in its way moved past it (AINWAY).  Uses MP, HP and RP.
MKABLK:         ldx     #0
                jsr     PAGES           ; RSP, REP: its pages
                bcs     @fail
                lda     RSP
                cmp     #>HEAPLO + 1
                bcc     @fail
                lda     REP             ; (a page below the value stack)
                cmp     VSP + 1
                bcs     @fail
                lda     #7              ; the object (start and length 0
                sta     T0              ; until it has its memory)
                stz     T1
                lda     #TG_MEM
                jsr     ALLOCR0
                ldx     #R0
                ldy     #R2
                jsr     MOVR            ; R2 = it
                stz     FREED
                jsr     COLLECT         ; (MEMHOOK: AUSED)
                lda     FREED
                beq     @kept
                jsr     COLLECT
@kept:          ldx     RSP
@used:          cpx     REP             ; the pages: no aux block's
                bcs     @objs
                lda     AUSED,x
                bne     @fail
                inx
                bra     @used
@objs:          jsr     AINWAY          ; (and ASHIFT)
                bcs     @fail
                lda     #1              ; the pages are the block's
                jsr     AMARKRS
                sta     MANY
                jsr     ASETLIM         ; (HEAPLIM, VSFLR and the hooks)
                lda     R2 + 1          ; the start and length into the
                sta     MP              ; object, with the length's top
                lda     R2 + 2          ; bit: aux
                sta     MP + 1
                lda     RL + 1
                ora     #$80
                sta     RL + 1
                ldy     #HDRLEN + 3
@fill:          lda     RS - HDRLEN,y
                STAMP
                dey
                cpy     #HDRLEN
                bcs     @fill
                jsr     R2TOR0          ; R0 = it
                clc
                rts
@fail:          lda     #E_INUSE
                sec
                rts

; AUSED = A for each of the new block's pages, RSP up to REP (AMARKRS),
; or RSP + Y up to REP + Y (AMARKY).  Keeps A.  (MARKRS's, for AUSED.)
AMARKRS:        ldy     #0
AMARKY:         ldx     RSP,y
@mark:          pha
                txa
                cmp     REP,y
                pla
                bcs     @rts
                sta     AUSED,x
                inx
                bra     @mark
@rts:           rts

; X = the first page from page X up that an aux block has (HNP if none).
ANEXT:          cpx     #HNP
                bcs     @none
                lda     AUSED,x
                bne     @rts
                inx
                bra     ANEXT
@none:          ldx     #HNP
@rts:           rts

; X = the first page after page X (an aux block's) that none has.
AEND:           inx
                cpx     #HNP
                bcs     @rts
                lda     AUSED,x
                bne     AEND
@rts:           rts

; A = the page of the end + 2 of an object of SPS bytes at A (low), X
; (high): the page that must be below the next aux block for it to fit
; there.  C set if that is past $FFFF.  Keeps X.  (OBJEND's, with no
; file's handle.)
AOBJEND:        clc
                adc     SPS
                tay
                txa
                adc     SPS + 1
                bcs     @rts
                cpy     #$FE            ; (+ 2: one more page if the low
                adc     #0              ; byte is $FE or $FF)
@rts:           rts

; A dead object (a block of bytes) at HP, in the heap, up to page X's
; start (ADEADX), or up to A (low), X (high) (ADEAD).  Keeps X.
ADEADX:         lda     #0
ADEAD:          sec                     ; its size: the end - HP
                sbc     HP
                ldy     #1
                STAHP
                txa
                sbc     HP + 1
                iny
                STAHP
                lda     #TG_BYTES
                ldy     #0
                STAHP
                rts

; HEAPLIM = the page before the first aux block above HEAPNX ($FF if
; none), and VSFLR = the page after the highest (0 if none), from AUSED;
; and the heap's hooks on (to ASTEPH and APLACEH) if there is one, off
; (as the ROM's: SEC, RTS and RTS) if not.  (SETLIM's, for AUSED.)
ASETLIM:        ldx     HEAPNX + 1
                jsr     ANEXT
                dex
                cpx     #HNP - 1        ; (none: $FF)
                bne     @lim
                ldx     #$FF
@lim:           stx     HEAPLIM
                ldx     #HNP - 1
@high:          lda     AUSED,x
                bne     @flr
                dex
                cpx     #>HEAPLO
                bcs     @high
                ldx     #$FF            ; (none: 0)
@flr:           inx
                stx     VSFLR
                ldx     #0              ; the hooks, in aux memory's page 3
                lda     VSFLR           ; (PKGRAM): off with no aux block
                beq     @hooks
                ldx     #HOOKON - HOOKS ; (on)
@hooks:         ldy     #0
                sta     RAMWRTON
@hk:            lda     HOOKS,x
                sta     HOLEHK,y
                lda     HOOKS + 3,x
                sta     PLACEHK,y
                inx
                iny
                cpy     #3
                bne     @hk
                sta     RAMWRTOFF
                rts
HOOKS:          sec                     ; off: HOLEHK, then PLACEHK
                rts
                .byte   0
                rts
                .byte   0, 0
HOOKON:         jmp     ASTEPH          ; on
                jmp     APLACEH

; ALLOCH's hook (HOLEHK, through ASTEPH): the object doesn't fit below
; HEAPLIM.  Step over the aux block above HEAPNX: a dead object from
; HEAPNX to the block's end, HEAPNX there, HEAPLIM the next; C clear, to
; try again.  C set if there is none.  Keeps T0-T3.  (STEPBLK's.)
ASTEP:          ldx     HEAPLIM         ; the block's first page
                inx
                sec                     ; (none: HEAPLIM is $FF; C set)
                beq     @rts
                jsr     AEND            ; and X = its end
                lda     HEAPNX          ; the dead object, at HEAPNX
                sta     HP
                lda     HEAPNX + 1
                sta     HP + 1
                jsr     ADEADX
                stz     HEAPNX          ; HEAPNX at the block's end
                stx     HEAPNX + 1
                jsr     ASETLIM
                clc
@rts:           rts

; The collector's hook (PLACEHK, through APLACEH), from UNTHR for each
; object at GV, with GF where the next live object goes: if the object
; is live and doesn't fit below the next aux block above GF (with 3
; bytes to spare), move GF past that block, and so on; in pass 2, when
; objects move, the space GF passes becomes a dead object.  Each pass
; starts with GV at HEAPLO: then BNEXT = the first aux block's page, and
; GPASS goes from 1 to 0 (pass 1) or 0 to 1 (pass 2; MEMHOOK sets it
; back to 1 after each collection).  A live object's header may be
; threaded: then its size is at the end of the chain.  Uses HP; keeps
; GV, GT and the collector's other state but GF.  (PLACE's, with no
; file's handle.)
APLACE:         lda     GV              ; at the start of a pass?
                bne     @mid
                lda     GV + 1
                cmp     #>HEAPLO
                bne     @mid
                lda     GPASS
                eor     #1
                sta     GPASS
                ldx     #>HEAPLO
                jsr     ANEXT
                stx     BNEXT
@mid:           lda     BNEXT           ; no aux block above GF: done
                cmp     #HNP
                beq     @rts
                ldy     #0
                LDAGV                   ; live: threaded (top bit clear),
                bpl     @live           ; or marked
                lsr     a
                bcc     @rts
@live:          lda     GV              ; HP = the end of the chain: its
                sta     HP              ; header
                lda     GV + 1
                sta     HP + 1
@chain:         ldy     #0
                LDAHP
                bmi     @size
                iny
                LDAHP
                tax
                iny
                LDAHP
                sta     HP + 1
                stx     HP
                bra     @chain
@size:          ldy     #1              ; SPS = its size
                LDAHP
                sta     SPS
                iny
                LDAHP
                sta     SPS + 1
@fit:           lda     GF              ; it fits if the page of its end
                ldx     GF + 1          ; + 2 is below page BNEXT
                jsr     AOBJEND
                bcs     @past
                cmp     BNEXT
                bcc     @rts
@past:          ldx     BNEXT           ; no: past the block, to X
                jsr     AEND
                lda     GPASS           ; (pass 2: the dead object)
                beq     @moved
                lda     GF
                sta     HP
                lda     GF + 1
                sta     HP + 1
                jsr     ADEADX
@moved:         stz     GF
                stx     GF + 1
                jsr     ANEXT           ; the next block
                stx     BNEXT
                cpx     #HNP
                bne     @fit
@rts:           rts

; Move the objects in the way of an aux block at pages RSP up to REP out
; of it (ASHIFT), if there are any: the first object (walking the heap,
; after a collection) that ends after RSP * 256 - 3, and those after it.
; C clear if there are none, or they moved; C set if they can't.  Uses
; MP, HP and RP.  (INWAY's, with no file's handle.)
AINWAY:         jsr     MPFIRST         ; MP = HEAPLO
@loop:          bcs     @none           ; (at the end)
                ldy     #1              ; in the way if end + 3 > RSP *
                LDAMP                   ; 256: if end + 2 is in page RSP
                clc                     ; or above
                adc     MP
                tax
                iny
                LDAMP
                adc     MP + 1
                cpx     #$FE            ; (+ 2: one more page if the low
                adc     #0              ; byte is $FE or $FF)
                cmp     RSP
                bcs     ASHIFT
                jsr     MPNEXT          ; no: the next
                bra     @loop
@none:          clc
                rts

; Move the objects from MP up to HEAPNX out of the way of the aux block
; at pages RSP up to REP, stepping over the other aux blocks: SHIFT's
; plan and its carrying out (system.s), with no file's handle, its
; tables in BOUNCE, and the heap read and written in aux memory.  C set
; if it can't be done (no room, or a table full): then nothing has
; moved.  Uses MP, HP and RP.
ASHIFT:         lda     #2              ; the new block's pages: 2
                jsr     AMARKRS
                lda     MP              ; SPC = MP
                sta     SPC
                lda     MP + 1
                sta     SPC + 1
                lda     #<(RUNS - 6)    ; no runs
                sta     HP
                lda     #>(RUNS - 6)
                sta     HP + 1
                lda     #<GAPS          ; no gaps
                sta     RP
                lda     #>GAPS
                sta     RP + 1
                jsr     MPEND           ; at the end?
                bra     @item
@next:          jsr     MPNEXT          ; MP = the next (by SPS)
@item:          bcc     @size
                jmp     @done
@size:          ldy     #1              ; SPS = its size
                LDAMP
                sta     SPS
                iny
                LDAMP
                sta     SPS + 1
                lda     MP              ; a dead object over an old block
                clc                     ; ends at the start of a page
                adc     SPS             ; after one of that block's (1:
                bne     @live           ; an old block's); a live one
                lda     MP + 1          ; doesn't end in a block's page
                adc     SPS + 1
                tax
                lda     AUSED - 1,x
                dec     a
                beq     @next           ; (dead: dropped)
@live:          lda     SPC             ; SPP = where it goes: from SPC
                sta     SPP
                lda     SPC + 1
                sta     SPP + 1
@place:         lda     SPP             ; SPE = the page of its end + 2
                ldx     SPP + 1
                jsr     AOBJEND
                bcs     @full
                sta     SPE
                ldx     SPP + 1         ; it fits below the next block
                jsr     ANEXT           ; (or there is none) if SPE is
                cpx     #HNP            ; below the block's page
                bcs     @fits
                cpx     SPE
                beq     @step
                bcs     @fits
@step:          jsr     AEND            ; no: try past that block
                stz     SPP
                stx     SPP + 1
                bra     @place
@full:          jmp     @fail           ; (for branches)
@fits:          lda     SPP             ; SHO = how far: SPP - MP
                sec
                sbc     MP
                sta     SHO
                lda     SPP + 1
                sbc     MP + 1
                sta     SHO + 1
                lda     SPP             ; a gap from SPC to SPP?
                cmp     SPC
                bne     @gap
                lda     SPP + 1
                cmp     SPC + 1
                beq     @far
@gap:           jsr     PUSHGAP
                bcs     @full
@far:           lda     SHO             ; not moving at all: no run
                ora     SHO + 1
                beq     @adv
                lda     HP + 1          ; the last run, if there is one,
                cmp     #>RUNS          ; ends at MP and moves as far:
                bcc     @new            ; this one is in it too
                ldy     #2
                lda     (HP),y
                cmp     MP
                bne     @new
                iny
                lda     (HP),y
                cmp     MP + 1
                bne     @new
                iny
                lda     (HP),y
                cmp     SHO
                bne     @new
                iny
                lda     (HP),y
                cmp     SHO + 1
                beq     @end
@new:           lda     HP              ; or a new run, from MP
                clc
                adc     #6
                sta     HP
                bcc     @new1
                inc     HP + 1
@new1:          lda     HP + 1          ; (the table full)
                cmp     #>RUNSEND
                bcs     @fail
                ldy     #0
                lda     MP
                sta     (HP),y
                iny
                lda     MP + 1
                sta     (HP),y
                ldy     #4
                lda     SHO
                sta     (HP),y
                iny
                lda     SHO + 1
                sta     (HP),y
@end:           ldy     #2              ; the run ends at this one's end
                lda     MP
                clc
                adc     SPS
                sta     (HP),y
                iny
                lda     MP + 1
                adc     SPS + 1
                sta     (HP),y
@adv:           lda     SPP             ; SPC = where it will end
                clc
                adc     SPS
                sta     SPC
                lda     SPP + 1
                adc     SPS + 1
                sta     SPC + 1
                jmp     @next
@fail:          lda     #0              ; the new block's pages: not yet
                jsr     AMARKRS
                sec
                rts
@done:          lda     VSP             ; a page below the value stack:
                cmp     SPC             ; VSP - SPC at least a page (C
                lda     VSP + 1         ; set and a high byte of 1 or
                sbc     SPC + 1         ; more)
                bcc     @fail
                beq     @fail
                lda     RP              ; MP = the gaps' end
                sta     MP
                lda     RP + 1
                sta     MP + 1
                jsr     ASHMOVE
                lda     SPC             ; HEAPNX = where the last ends
                sta     HEAPNX
                lda     SPC + 1
                sta     HEAPNX + 1
                clc
                rts

; Carry out ASHIFT's plan, as SHMOVE does SHIFT's: every value that
; points into a run is moved as far as the run (ASHVAL, through the
; collector's ROOTS, WALK and FIELDS), and the raw pointers OBJ, SA and
; SB; then the runs' bytes, from the last run's last byte down (ACOPYDN,
; in aux memory); then the gaps' dead objects (from MP down to GAPS).
ASHMOVE:        jsr     UNBASE
                lda     #<ASHVALH       ; the roots (and GVEC = ASHVALH
                ldx     #>ASHVALH       ; for each object's values)
                jsr     ROOTS
                lda     #<ASHOBJH
                ldx     #>ASHOBJH
                jsr     WALK
                ldx     #OBJ            ; the raw pointers
                jsr     SHPTR
                ldx     #SA
                jsr     SHPTR
                ldx     #SB
                jsr     SHPTR
                jsr     REBASE          ; (CODEBLK may have moved)
@run:           lda     HP + 1          ; each run, from the last
                cmp     #>RUNS
                bcc     @gaps
                ldy     #2              ; A1 = its end, A4 = where that
                lda     (HP),y          ; goes, A2 = its start
                sta     A1L
                ldy     #4
                clc
                adc     (HP),y
                sta     A4L
                ldy     #3
                lda     (HP),y
                sta     A1L + 1
                ldy     #5
                adc     (HP),y
                sta     A4L + 1
                ldy     #0
                lda     (HP),y
                sta     A2L
                iny
                lda     (HP),y
                sta     A2L + 1
                jsr     ACOPYDN
                lda     HP
                sec
                sbc     #6
                sta     HP
                bcs     @run
                dec     HP + 1
                bra     @run
@gaps:          lda     MP              ; each gap, from the last: a dead
                bne     @dead           ; object
                lda     MP + 1
                cmp     #>GAPS
                beq     @rts
@dead:          lda     MP              ; MP -= 4: the gap
                sec
                sbc     #4
                sta     MP
                bcs     @dead1
                dec     MP + 1
@dead1:         ldy     #0              ; from its start (HP) to its end
                lda     (MP),y
                sta     HP
                iny
                lda     (MP),y
                sta     HP + 1
                iny
                lda     (MP),y
                pha
                iny
                lda     (MP),y
                tax
                pla
                jsr     ADEAD
                bra     @gaps
@rts:           rts

; For WALK (through ASHOBJH): the values of the object at GV (FIELDS
; calls ASHVALH for each).
ASHOBJ:         lda     GV
                sta     GP
                lda     GV + 1
                sta     GP + 1
                jsr     SETGE
                jmp     FIELDS

; For ROOTS and FIELDS (through ASHVALH): if the value at GQ points into
; a run (HEAPV: an object in the heap), move its address as far as the
; run (SHPTR on GR, which is written back, in aux memory, moved or not).
ASHVAL:         jsr     HEAPV           ; GR = where it points
                bcc     @rts
                ldx     #GR
                jsr     SHPTR
                ldy     #1
                lda     GR
                AUXSTA  GQ
                iny
                lda     GR + 1
                AUXSTA  GQ
@rts:           rts

; The same for the raw pointer at zero-page X: if the address there is
; in a run (from its start to its end), move it as far as the run.  Keeps
; X.  Uses RP.  The runs are in order, so the search stops at one that
; starts after it.  (As the ROM build's.)
SHPTR:          lda     #<RUNS
                sta     RP
                lda     #>RUNS
                sta     RP + 1
@loop:          lda     HP              ; past the last run: no
                cmp     RP
                lda     HP + 1
                sbc     RP + 1
                bcc     @rts
                ldy     #0              ; before this one's start: no
                lda     0,x
                cmp     (RP),y
                iny
                lda     1,x
                sbc     (RP),y
                bcc     @rts
                iny                     ; before its end: in it
                lda     0,x
                cmp     (RP),y
                iny
                lda     1,x
                sbc     (RP),y
                bcc     @yes
                lda     #6              ; the next
                jsr     ADDRP
                bra     @loop
@yes:           iny                     ; as far as it moves
                lda     0,x
                clc
                adc     (RP),y
                sta     0,x
                iny
                lda     1,x
                adc     (RP),y
                sta     1,x
@rts:           rts

; A gap from SPC to SPP into GAPS; C set if the table is full.  (As the
; ROM build's.)
PUSHGAP:        lda     RP + 1
                cmp     #>GAPSEND
                bcs     @rts
                ldy     #3
@copy:          lda     SPC,y
                sta     (RP),y
                dey
                bpl     @copy
                .assert SPP = SPC + 2, error, "SPC"
                lda     #4
                jsr     ADDRP
                clc
@rts:           rts

; RP += A.
ADDRP:          clc
                adc     RP
                sta     RP
                bcc     @rts
                inc     RP + 1
@rts:           rts

; What the language calls, and runs, in MIRROR (in both memories).
        MIRROR_ON
ASTEPH:         jsr     TOMAIN          ; HOLEHK, when on
                jsr     ASTEP
                jmp     TOAUX           ; (C kept)
APLACEH:        jsr     TOMAIN          ; PLACEHK, when on
                jsr     APLACE
                jmp     TOAUX
ASHVALH:        jsr     TOMAIN          ; the collector's, for ASHMOVE
                jsr     ASHVAL
                jmp     TOAUX
ASHOBJH:        jsr     TOMAIN
                jsr     ASHOBJ
                jmp     TOAUX

; Copy the bytes from A2 up to A1 (A1 its end: the byte before it is the
; last) to end at A4, from the last down, in aux memory; then main memory
; is in again.  (ASHMOVE's runs: none moves down, so nothing is written
; over before it is copied.)
ACOPYDN:        sta     RAMRDON         ; (on from here in the aux copy)
                sta     RAMWRTON
@loop:          lda     A1L             ; down to its start
                cmp     A2L
                bne     @byte
                lda     A1L + 1
                cmp     A2L + 1
                beq     @done
@byte:          lda     A1L             ; A1 -= 1, A4 -= 1
                bne     @1
                dec     A1L + 1
@1:             dec     A1L
                lda     A4L
                bne     @2
                dec     A4L + 1
@2:             dec     A4L
                lda     (A1L)
                sta     (A4L)
                bra     @loop
@done:          sta     RAMRDOFF
                sta     RAMWRTOFF
                rts
        MIRROR_OFF
