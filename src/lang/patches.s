; Patches to Apple's Enhanced //e ROM.
;
; Eden does not build the //e's firmware.  The Makefile starts from the
; stock ROM image (342-0304-A and 342-0303-A, $C000-$FFFF, downloaded by
; scripts/fetch-support-roms.sh) and tools/overlay.py lays what ld65
; makes from src/lang on top of it (lang.cfg): the language at
; $D000-$F7FF, where Applesoft was, more of it in parts of the internal
; $Cxxx ROM and the Monitor that it no longer needs, and the few bytes
; below, which keep the firmware that stays from reaching the parts that
; are gone.  Each address and stock byte here can be checked against the
; stock ROM.
;
; What the language takes over:
;
;   $C34A-$C368  the 80-column firmware's Pascal 1.1 entries (JPINIT,
;                JPREAD, JPWRITE, JPSTAT)
;   $C4C8-$C7FF  the mini-assembler's first part, the cassette routines
;                and the self-test
;   $C800-$C802  the Pascal 1.0 entry
;   $C84A-$C84F  the Pascal 1.0 input hook
;   $C9A8-$CA70  the Pascal 1.0 output hook and the Pascal 1.1 protocol
;   $CE1F-$CE25  PASINV (Pascal's cursor)
;   $CED4-$CEF3  PSETUP (Pascal's zero page)
;   $CF37-$CFFE  the mini-assembler's second part
;   $D000-$F7FF  Applesoft
;   $F882-$FA3F  most of the Monitor's disassembler (L), in three parts
;                that leave the 80-column firmware's TSTROM ($F8B7) and
;                PRNTYX..PRBL3 ($F940), which stay
;   $FCC9-$FCFC  the cassette's HEADR and the mini-assembler's glue
;   $FE5E-$FE74  LIST (L)
;   $FED0-$FED6  the rest of WRITE (cassette)
;   $FF00-$FF09  the rest of READ (cassette)
;   $FF13-$FF1A  NNBL (the mini-assembler's)
;
; Each block above is a memory area in lang.cfg, filled by the language's
; segments (lang.s and the files that switch segments for room).  The
; patches below are the other way round: each is a segment of its own,
; in a lang.cfg memory area exactly as big as the bytes it replaces, so
; ld65 complains if a patch grows.  Nothing else in the stock ROM
; changes; tools/overlay.py refuses parts that overlap or fall outside
; $C000-$FFFF.

PRERR   = $FF2D                         ; the Monitor's "ERR" and bell
A1PCRTS = $FE7F                         ; an RTS in the Monitor's A1PC
                                        ; (a command that does nothing)

; The video firmware's reset handler (B_RESETX) runs the self-test when
; both Apple keys are down: "lda BUTN1; bpl NODIAGS; jmp DIAGS".  The
; BPL ($10) becomes BRA, so a reset with both keys down is just a cold
; start (Open-Apple alone).
        .segment "PATCH_C2BE"
        .byte   $80                     ; was $10

; Function $D and $19 of the video firmware (GOMINI) ran the
; mini-assembler: "jsr MINI; txa; sta YSAV; rts".  They return at once.
        .segment "PATCH_C1E2"
        rts                             ; was $20 (JSR)

; The Pascal 1.1 protocol's entry table, after the signature at $C30B and
; $C30C, which stays: ProDOS and other programs look for it to find the
; 80-column firmware.  All four entries now point at PSTERR ($C369: "ldx
; #3; clc; rts"), error 3, bad request.
        .segment "PATCH_C30D"
        .byte   $69, $69, $69, $69      ; were $4A, $50, $56, $5C

; The Monitor's BRK handler prints the PC with the disassembler's INSDS1,
; which src/lang/edit.s now provides.  These are the two bytes of the
; address it calls: the stock INSDS1 at $F882 is now the language's
; (lang.cfg, LANGD1).
        .segment "PATCH_FA5A"
        .word   INSDS1                  ; was $F882

; The cassette's WRITE and READ: errors.  The Monitor's W and R commands
; come here.
        .segment "PATCH_FECD"
        jmp     PRERR                   ; WRITE (was "lda #$40; sta ...")
        .segment "PATCH_FEFD"
        jmp     PRERR                   ; READ (was "sta SETINTCXROM; ...")

; The Monitor's command table (SUBTBL, $FFE3): "!" (the mini-assembler,
; MINI at $FEF1) goes to WRITE, so is an error too, and L (LIST) does
; nothing.
;
; Each SUBTBL entry is only the low byte of a handler's address less one:
; the Monitor pushes the page, $FE, and then the entry, and RTS goes to
; the handler.  So the new targets must be in page $FE too: $FECD (WRITE,
; now a JMP PRERR) and $FE7F (an RTS), as the stock ones were.
        .segment "PATCH_FFE6"
        .byte   <($FECD - 1)            ; was <(MINI - 1), $F0
        .segment "PATCH_FFF2"
        .byte   <(A1PCRTS - 1)          ; was <(LIST - 1), $5D
