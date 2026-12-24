; The RAM build's code in main memory (RAMBUILD only: lang.s includes this
; in segment RAMMAIN, at FWT, $BC00-$BEFF).  EDEN.SYSTEM's loader copies it
; there.
;
; The RAM build runs from the aux language card, with aux zero page and
; stack (ALTZP).  The firmware's routines are in the ROM at the same
; addresses as the language, so they can only be called with the language
; card switched to the ROM; and ProDOS is in the main language card, so it
; can only be called with ALTZP off.  Code that switches either must not
; be in the language card itself: it is here.
;
;   ROMIN    ($C082) reads the ROM at $D000-$FFFF;
;   LCBANK1  ($C088) reads the language card's RAM, bank 1, and doesn't
;            write it.  The language is in bank 1 of the aux card.
;
; Both are written to, not read: a write switches them as a read does,
; and STA changes no flags.
;
; RDLCRAM's bit 7 says which is in: set for the RAM.  Output (CSW) can be
; reached either way: from the language, with the RAM in, and from the
; Monitor's own routines (CROUT, PRBYTE, PRBL2, GETLN's echo), with the
; ROM in.  So CSW always points here, at a routine that works from
; either (SCREEN, LCWRAP, SLOTW), and CSWWRAP turns what SETCSW is given
; into one of them.

; (ROMIN, LCBANK1, RDLCRAM, ALTZPOFF and ALTZPON: zp.s)

; The trampolines: firmware routine number N (zp.s, FWENTRY) at FWT +
; FWSTEP N.  (AUXHEAP: through FWMAIN, with main memory in, as the
; screen is main memory's, but for MOVE, which moves the language's own
; memory.)
.macro  FWT_    name, num, own
        .assert * = FWT + FWSTEP * (num), error, "FWT"
.ifdef AUXHEAP
.ifblank own
        jsr     FWMAIN
.else
        nop
        nop
        nop
.endif
.endif
        sta     ROMIN
        jsr     .ident(.concat("FW_", .string(name)))
        sta     LCBANK1
        rts
.endmacro
        FWT_    HOME,     0
        FWT_    SETTXT,   1
        FWT_    PREAD,    2
        FWT_    GETLN,    3
        FWT_    GETLN1,   4
        FWT_    RDKEY,    5
        FWT_    CROUT,    6
        FWT_    PRBYTE,   7
        FWT_    MOVE,     8, own
        FWT_    BASCALC,  9
        FWT_    VTAB,    10
        FWT_    SCROLL,  11
        FWT_    CLREOP,  12
        FWT_    BELL,    13
        FWT_    PRYX2,   14
        FWT_    PRBL2,   15
        FWT_    PLOT,    16
        FWT_    CLRTOP,  17
        FWT_    SETCOL,  18
        FWT_    SCRN,    19
        FWT_    SETWND,  20
        FWT_    WAIT,    21
        .assert * = FWT + FWSTEP * FWN, error, "FWN"

.ifdef AUXHEAP
; A trampoline's first step (JSR FWMAIN): the rest of it (the firmware's
; routine) runs with main memory in, and returns to FWBACK, which puts
; back the memory that was in.  That is kept on the stack, which both
; share (ALTZP), as is all this needs: the 3 bytes under the trampoline's
; return address are made room for, and are FWBACK's address and RDRAMRD
; (bit 7 set: aux memory was in).  Keeps A, X, Y and the flags, both
; ways (the routine's own results).
FWMAIN:         php
                pha
                phx
                pha                     ; (room for 3 bytes)
                pha
                pha
                tsx                     ; X, A, P and the return address
                lda     $0104,x         ; down 3
                sta     $0101,x
                lda     $0105,x
                sta     $0102,x
                lda     $0106,x
                sta     $0103,x
                lda     $0107,x
                sta     $0104,x
                lda     $0108,x
                sta     $0105,x
                lda     #<(FWBACK - 1)  ; where the rest returns to
                sta     $0106,x
                lda     #>(FWBACK - 1)
                sta     $0107,x
                lda     RDRAMRD         ; which memory was in
                sta     $0108,x
                jsr     TOMAIN
                plx
                pla
                plp
                rts                     ; (to the rest of the trampoline)
FWBACK:         php
                pha
                phx
                tsx                     ; X, A, P, then RDRAMRD
                lda     $0104,x
                bpl     @main
                jsr     TOAUX
@main:          lda     $0103,x         ; P over it
                sta     $0104,x
                plx
                pla
                plp
                plp
                rts
.endif

; CSW while MEASURE measures (listing.s), in place of LCOUNT: the
; Monitor's routines (PRBYTE for a string's \xHH, PRBL2 for an indent)
; reach it with the ROM in.  It counts down MLIM, in zero page, which
; both share, as LCOUNT does; at none, the text doesn't fit: MNOFIT, with
; the language card's RAM (and with AUXHEAP, aux memory) in, as the
; language needs, goes back to MEASURE with the 6502 stack reset.  (This
; code is in both memories, so switching RAMRD here is safe.)  Keeps A, X
; and Y.
MCOUNT:         dec     MLIM
                bne     @rts
.ifdef AUXHEAP
                sta     RAMRDON
                sta     RAMWRTON
.endif
                sta     LCBANK1
                jmp     MNOFIT
@rts:           rts

; CSW for the screen: the Monitor's COUT1, in the ROM.  (AUXHEAP: with
; main memory in, as the screen is main memory's.)
SCREEN:
.ifdef AUXHEAP
                bit     RDRAMRD
                bpl     SCREEN1
                jsr     TOMAIN
                jsr     SCREEN1
                jmp     TOAUX
SCREEN1:
.endif
                bit     RDLCRAM
                bpl     @rom            ; (the ROM is in already)
                sta     ROMIN
                jsr     COUT1
                sta     LCBANK1
                rts
@rom:           jmp     COUT1

.ifdef AUXHEAP
; EDEN.SYSTEM runs with RAMRD and RAMWRT off, in main memory, and the
; language with them on (below): each calls the other through these.
; (Called from main memory, TOAUX returns to the aux copy of its caller,
; so its caller must be here, or in EDEN.SYSTEM's mirrored part, which is
; in both too; and likewise TOMAIN.  The language card is in both.)
; They keep A, X, Y and the flags.
TOAUX:          sta     RAMRDON
                sta     RAMWRTON
                rts
TOMAIN:         sta     RAMRDOFF
                sta     RAMWRTOFF
                rts

; CSW for an output routine in main memory (MNTGT: EDEN.SYSTEM's, for
; os.save): run with main memory switched in, from either.
MAINW:          bit     RDRAMRD
                bpl     @go             ; (main's already)
                jsr     TOMAIN
                jsr     @go
                jmp     TOAUX
@go:            jmp     (MNTGT)
.endif

; CSW for a routine in the language card (LCTGT: to.str's capture).  (With
; AUXHEAP, with aux memory switched in, as the language runs.)
LCWRAP:
.ifdef AUXHEAP
                bit     RDRAMRD
                bmi     @aux            ; (aux's already)
                jsr     TOAUX
                jsr     @aux
                jmp     TOMAIN
@aux:
.endif
                bit     RDLCRAM
                bmi     @go             ; (the RAM is in already)
                sta     LCBANK1
                jsr     @go
                sta     ROMIN
                rts
@go:            jmp     (LCTGT)

; CSW for a card's output routine (SLTGT, $Cn00 to start, as PR#): in the
; ROM, as the card may call the Monitor.  The card may point CSW at its
; own entry when it is first called; that becomes SLTGT, and CSW comes
; back here.
SLOTW:
.ifdef AUXHEAP
                bit     RDRAMRD         ; (with main memory in, as the
                bpl     SLOTW1          ; card may use the screen's)
                jsr     TOMAIN
                jsr     SLOTW1
                jmp     TOAUX
SLOTW1:
.endif
                pha
                bit     RDLCRAM
                bpl     @rom
                sta     ROMIN
                pla
                jsr     @go
                sta     LCBANK1
                bra     @fix
@rom:           pla
                jsr     @go
@fix:           pha
                lda     CSW + 1
                cmp     #>SLOTW
                beq     @ok             ; (not changed)
.ifdef AUXHEAP
                phx
                phy
                tax
                lda     CSW
                ldy     #SLTGT - TGTS
                jsr     SETTGT
                ply
                plx
.else
                sta     SLTGT + 1
                lda     CSW
                sta     SLTGT
.endif
                lda     #<SLOTW
                sta     CSW
                lda     #>SLOTW
                sta     CSW + 1
@ok:            pla
                rts
@go:            jmp     (SLTGT)

; For SETCSW (pkgs.s): A (low), X = an output routine; gives what CSW
; points at for it: a routine in the language card through LCWRAP, a
; card's through SLOTW, one in main memory as it is (AUXHEAP: through
; MAINW, but for this code's own).
CSWWRAP:        cpx     #$D0
                bcs     @lc
                cpx     #$C1
.ifdef AUXHEAP
                bcs     @slot
                cpx     #>FWT
                bcs     @rts            ; (this code's)
                ldy     #MNTGT - TGTS
                jsr     SETTGT
                lda     #<MAINW
                ldx     #>MAINW
                rts
@slot:          ldy     #SLTGT - TGTS
                jsr     SETTGT
.else
                bcc     @rts            ; (main memory)
                sta     SLTGT
                stx     SLTGT + 1
.endif
                lda     #<SLOTW
                ldx     #>SLOTW
                rts
@lc:            sta     LCTGT
                stx     LCTGT + 1
                lda     #<LCWRAP
                ldx     #>LCWRAP
@rts:           rts

; A ProDOS call: "jsr MLIX / .byte call / .word parameters", as for MLI
; itself, from the language's aux zero page and stack.  The call is
; copied into @call, and made with main zero page and stack (MAINSP, kept
; between calls); C and A are ProDOS's.
MLIX:           pla                     ; the return address: the JSR's
                sta     @rd + 1         ; last byte
                pla
                sta     @rd + 2
                ldx     #3              ; the 3 bytes after it, to @call
@rd:            lda     $FFFF,x
                sta     @call + 2,x
                dex
                bne     @rd
                lda     @rd + 1         ; return past them
                clc
                adc     #3
                tax
                lda     @rd + 2
                adc     #0
                pha
                txa
                pha
                tsx
                stx     AUXSP
                sta     ALTZPOFF
                ldx     MAINSP
                txs
@call:          jsr     $BF00           ; (MLI)
                .byte   0
                .word   0
                tsx                     ; (C and A are kept)
                stx     MAINSP
                sta     ALTZPON
                ldx     AUXSP
                txs
                rts

; hw.peek and hw.call (pkgs.s): with the ROM in, as under Applesoft, so
; that $D000-$FFFF is the ROM, and machine code can call the Monitor.
; (With AUXHEAP, main memory too, where memory blocks are: machine code
; runs as it would without Eden.  hw.poke writes main memory, pkgs.s.)
ROMPEEK:        sta     ROMIN
.ifdef AUXHEAP
                sta     RAMRDOFF
                lda     (R1 + 1)
                sta     RAMRDON
.else
                lda     (R1 + 1)
.endif
                sta     LCBANK1         ; (no change to the flags)
                rts
ROMCALL:        sta     ROMIN
.ifdef AUXHEAP
                jsr     TOMAIN
                jsr     @go
                jsr     TOAUX
.else
                jsr     @go
.endif
                sta     LCBANK1
                rts
@go:            jmp     (R1 + 1)

; Reset (SOFTEV): the //e switches ALTZP off and the language card to the
; ROM; switch them back, and go to the prompt.
.ifdef AUXHEAP
; With AUXHEAP the language runs with RAMRD and RAMWRT on: its data, the
; heap and the value stack are aux memory.  The screen is main memory's
; (80STORE is off, so that PAGE2 shows page 2): what uses it runs with
; main memory in (FWMAIN, SCREEN, SLOTW, and the editor's own, edit.s).
; This code is in both main and aux memory (the loader puts it in both),
; so it runs whichever is read.
RESETV:         sta     ALTZPON
                sta     LCBANK1
                sta     STOR80OFF
                sta     RAMRDON         ; (from here, the aux copy)
                sta     RAMWRTON
                jmp     WARM

; The loader's last step: the language's world on, and its start, with
; EDEN.SYSTEM's packages in place.
AUXGO:          sta     STOR80OFF
                sta     RAMRDON
                sta     RAMWRTON
                jmp     COLDOS
.else
RESETV:         sta     ALTZPON
                sta     LCBANK1
                jmp     WARM
.endif

AUXSP:          .byte   0
MAINSP:         .byte   0               ; (the loader sets it)
LCTGT:          .word   0
TGTS:                                   ; (AUXHEAP: SETTGT's)
SLTGT:          .word   0
.ifdef AUXHEAP
MNTGT:          .word   0

; Target Y (SLTGT or MNTGT, less TGTS) = A (low), X, in both main and
; aux memory, as the routines that jump through them may run with either
; switched in.  Keeps A and X, and which memory is written.
SETTGT:         pha
                lda     RDRAMWRT        ; C = aux memory written
                asl     a
                pla
                php
                sta     RAMWRTOFF
                jsr     @store
                sta     RAMWRTON
                jsr     @store
                plp
                bcs     @rts
                sta     RAMWRTOFF
@rts:           rts
@store:         sta     TGTS,y
                pha
                txa
                sta     TGTS + 1,y
                pla
                rts
.endif
