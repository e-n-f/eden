; The RAM build's code in main memory (RAMBUILD only: lang.s includes this
; in segment RAMMAIN, at FWT, $BD00).  EDEN.SYSTEM's loader copies it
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

; The trampolines: firmware routine number N (zp.s, FWENTRY) at FWT + 10 N.
.macro  FWT_    name, num
        .assert * = FWT + 10 * (num), error, "FWT"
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
        FWT_    MOVE,     8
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
        .assert * = FWT + 10 * FWN, error, "FWN"

; CSW while MEASURE measures (listing.s): LCOUNT, in the language card,
; which the Monitor's routines (PRBYTE for a string's \xHH, PRBL2 for an
; indent) reach with the ROM in.  (Not through LCWRAP: to.str's capture
; may be using LCTGT.)  When the text doesn't fit, LCOUNT goes back to
; MEASURE with the 6502 stack reset, leaving the language card's RAM in,
; as the language needs.  Keeps A, X and Y.
MCOUNT:         bit     RDLCRAM
                bmi     @go             ; (the RAM is in already)
                sta     LCBANK1
                jsr     @go
                sta     ROMIN
                rts
@go:            jmp     LCOUNT

; SETVID: output to the screen, as the Monitor's SETVID does, but with
; CSW at SCREEN (OUTRST, pkgs.s).  Keeps X and Y.
SETVID:         lda     #<SCREEN
                sta     CSW
                lda     #>SCREEN
                sta     CSW + 1
                rts

; CSW for the screen: the Monitor's COUT1, in the ROM.
SCREEN:         bit     RDLCRAM
                bpl     @rom            ; (the ROM is in already)
                sta     ROMIN
                jsr     COUT1
                sta     LCBANK1
                rts
@rom:           jmp     COUT1

; CSW for a routine in the language card (LCTGT: to.str's capture).
LCWRAP:         bit     RDLCRAM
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
SLOTW:          pha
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
                sta     SLTGT + 1
                lda     CSW
                sta     SLTGT
                lda     #<SLOTW
                sta     CSW
                lda     #>SLOTW
                sta     CSW + 1
@ok:            pla
                rts
@go:            jmp     (SLTGT)

; For SETCSW (pkgs.s): A (low), X = an output routine; gives what CSW
; points at for it: a routine in the language card through LCWRAP, a
; card's through SLOTW, one in main memory as it is.
CSWWRAP:        cpx     #$D0
                bcs     @lc
                cpx     #$C1
                bcc     @rts            ; (main memory)
                sta     SLTGT
                stx     SLTGT + 1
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
ROMPEEK:        sta     ROMIN
                lda     (R1 + 1)
                sta     LCBANK1         ; (no change to the flags)
                rts
ROMCALL:        sta     ROMIN
                jsr     @go
                sta     LCBANK1
                rts
@go:            jmp     (R1 + 1)

; Reset (SOFTEV): the //e switches ALTZP off and the language card to the
; ROM; switch them back, and go to the prompt.
.ifdef AUXHEAP
; With AUXHEAP the language runs with RAMRD and RAMWRT on: its data, the
; heap and the value stack are aux memory, all but the text screen
; (80STORE).  This code is in both main and aux memory (the loader puts
; it in both), so it runs whichever is read.
RESETV:         sta     ALTZPON
                sta     LCBANK1
AUXON:          sta     RAMRDON         ; (from here, the aux copy)
                sta     RAMWRTON
                bit     LOWSCR          ; (PAGE2 off: main's text page)
                sta     STOR80ON
                jmp     WARM

; The loader's last step: the language's world on, and a cold start.
AUXGO:          sta     RAMRDON
                sta     RAMWRTON
                bit     LOWSCR
                sta     STOR80ON
                jmp     COLD
.else
RESETV:         sta     ALTZPON
                sta     LCBANK1
                jmp     WARM
.endif

AUXSP:          .byte   0
MAINSP:         .byte   0               ; (the loader sets it)
LCTGT:          .word   0
SLTGT:          .word   0
