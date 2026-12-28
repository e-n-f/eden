; The RAM build's loader (RAMBUILD only; system.s includes this in the
; loader, which isn't kept).  EDEN.SYSTEM carries the language, linked by
; ram.cfg; this checks the machine, disconnects /RAM (whose memory the
; language takes), puts the language in the aux language card and its
; main memory part (ramio.s) at FWT, and starts it with aux zero page and
; stack (ALTZP) and the aux language card's RAM switched in.

MACHID  = $BF98                         ; ProDOS: bits 5-4 = 11 for 128K
DEVCNT  = $BF31                         ; ProDOS: the number of devices - 1
DEVLST  = $BF32                         ; and their unit numbers
NODEV   = $BF10                         ; the "no device" driver
RAMDEV  = $BF26                         ; slot 3, drive 2's driver: /RAM
VERSION = $FBC0                         ; $EA: the 6502 //e; $E0 the
                                        ; enhanced //e; $00 the //c
LCRDROM = $C089                         ; (twice) read the ROM, write the
                                        ; language card's RAM, bank 1
LCRWRAM = $C08B                         ; (twice) read and write it
AUXMOVE = $C311                         ; the firmware's: A1L-A2L to A4L,
                                        ; main to aux if C is set, else
                                        ; aux to main
RAMSAVE = $0800                         ; main memory's copy of aux memory's
                                        ; $0200-$03FF (RAMCHK): /RAM's
                                        ; driver's own part, which the
                                        ; language takes ($0800-$09FF, free
                                        ; in main memory)

; Refuses a machine without 128K, or with the 6502 (the language is
; 65C02 code): WRONG says so and quits.  Then keeps aux memory's
; $0200-$03FF, where /RAM's driver has its part that runs in aux memory,
; at RAMSAVE, for os.quit to put back (RAMQUIT, system.s): the language
; takes those pages (and the loader writes page 3's tables there next).
RAMCHK:         lda     MACHID
                and     #$30
                cmp     #$30
                bne     @wrong
                lda     VERSION
                cmp     #$EA
                beq     @wrong
                ldx     #3              ; A1L, A2L: $0200-$03FF
@arg:           lda     @args,x
                sta     A1L,x
                dex
                bpl     @arg
                lda     #<RAMSAVE       ; A4L: to RAMSAVE
                sta     A4L
                lda     #>RAMSAVE
                sta     A4L + 1
                clc                     ; (from aux memory)
                jmp     AUXMOVE
@args:          .word   $0200, $03FF
@wrong:         pla                     ; (RAMCHK's return)
                pla
                jmp     WRONG

; Disconnect /RAM (as the ProDOS Technical Reference Manual does): take
; slot 3, drive 2 out of the device list, and give it NODEV.  Its driver
; and its entry in the list are kept (RAMVEC, RAMUNIT), for os.quit to
; put back (RAMQUIT, system.s).
RAMGO:          lda     RAMDEV
                cmp     NODEV
                bne     @ram
                lda     RAMDEV + 1
                cmp     NODEV + 1
                beq     @noram
@ram:           lda     RAMDEV
                sta     RAMVEC
                lda     RAMDEV + 1
                sta     RAMVEC + 1
                ldx     DEVCNT
@find:          lda     DEVLST,x
                and     #$F0
                cmp     #$B0            ; slot 3, drive 2
                beq     @found
                dex
                bpl     @find
                bmi     @nodev
@found:         lda     DEVLST,x
                sta     RAMUNIT
@take:          cpx     DEVCNT          ; the rest down a place
                beq     @last
                lda     DEVLST + 1,x
                sta     DEVLST,x
                inx
                bra     @take
@last:          dec     DEVCNT
@nodev:         lda     NODEV
                sta     RAMDEV
                lda     NODEV + 1
                sta     RAMDEV + 1
@noram:
; The main memory part, to FWT.
                ldx     #0
@main:          lda     RAMMAINIMG,x
                sta     FWT,x
                lda     RAMMAINIMG + $100,x
                sta     FWT + $100,x
                lda     RAMMAINIMG + $200,x
                sta     FWT + $200,x
                inx
                bne     @main
                sta     RAMWRTON        ; and the same to aux memory (the
@aux:           lda     RAMMAINIMG,x    ; language's world: ramio.s)
                sta     FWT,x
                lda     RAMMAINIMG + $100,x
                sta     FWT + $100,x
                lda     RAMMAINIMG + $200,x
                sta     FWT + $200,x
                inx
                bne     @aux
                sta     RAMWRTOFF
                ldx     #2              ; (Reset as it was, for os.quit)
@soft:          lda     SOFTEV,x
                sta     SOFTSV,x
                dex
                bpl     @soft
                lda     #<RESETV        ; Reset: main's page 3, which is
                sta     SOFTEV          ; what the Monitor reads after it
                lda     #>RESETV        ; (COLD's goes to aux's)
                sta     SOFTEV + 1
                eor     #$A5
                sta     PWREDUP
                tsx                     ; ProDOS's stack, for MLIX
                stx     MAINSP
; The language, into the aux language card: the ROM read, the card's
; RAM (bank 1) written, and ALTZP on, so that it is the aux card's.
                lda     LCRDROM
                lda     LCRDROM
                sta     ALTZPON         ; (from here the stack is aux's:
                                        ; JSRs are fine, but nothing
                                        ; pushed before)
                lda     #<LC1IMG        ; $D000-$DFFF
                ldx     #>LC1IMG
                ldy     #$10
                jsr     @copy
                lda     #<LCEIMG        ; $E000 up
                ldx     #>LCEIMG
                ldy     #>(LCELEN + $FF)
                jsr     @copy
                ldx     #5              ; the 6502's vectors, the ROM's
@vec:           lda     $FFFA,x         ; (read from the ROM: written to
                sta     $FFFA,x         ; the card)
                dex
                bpl     @vec
; Zero page: main's, as ProDOS and the Monitor left it, but output
; through SCREEN (ramio.s).
                ldx     #0
@zp:            sta     ALTZPOFF
                lda     0,x
                sta     ALTZPON
                sta     0,x
                inx
                bne     @zp
                lda     #<SCREEN
                sta     CSW
                lda     #>SCREEN
                sta     CSW + 1
                sta     LCBANK1         ; the card's RAM, read only
                jmp     AUXGO           ; (ramio.s: aux memory in, and the
                                        ; language started)

; Copy Y pages from A (low), X to @dst's page, which starts at $D000
; and goes on from where the last copy ended.  (Self-modifying, so as to
; use no zero page.)
@copy:          sta     @src + 1
                stx     @src + 2
                ldx     #0
@byte:
@src:           lda     $FFFF,x
@dst:           sta     $D000,x
                inx
                bne     @byte
                inc     @src + 2
                inc     @dst + 2
                dey
                bne     @byte
                rts

; The language, as ram.cfg links it.
LC1IMG:         .incbin "part.lc1"
LCEIMG:         .incbin "part.lce"
LCELEN          = * - LCEIMG
                .assert LCELEN <= $1FFA, error, "LCE"
RAMMAINIMG:     .incbin "part.main"
                .res    $300 - (* - RAMMAINIMG) ; (3 pages: @main copies
                                        ; them all)
