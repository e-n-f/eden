; Macros standing in for EDASM string directives.
;
; EDASM was Apple's 6502 assembler for the Apple II; these macros give
; ca65 its string directives.  They came with Eden from the apple2-altrom
; project (README.md, "Where the code came from").  Both lang.s and
; EDEN.SYSTEM's system.s include this file, but nothing in Eden uses the
; macros now: main.s has its own MSG, which is DCI under another name.
; The file makes no bytes unless a macro is used.
;
; The Apple II prints characters with the high bit set as normal text,
; and DCI ("dextral character inverted") marks the end of a string by
; flipping the last character's high bit, so a loop can stop on it with
; no length or terminator (see PRMSG in main.s).
;
;   ASCII   "text"  each character, high bit clear      (EDASM ASC, MSB OFF)
;   ASCIIHI "text"  each character, high bit set        (EDASM ASC, MSB ON)
;   DCI     "text"  like ASCII, last char's high bit set   (EDASM DCI, MSB OFF)
;   DCIHI   "text"  like ASCIIHI, last char's high bit clear (EDASM DCI, MSB ON)

; The characters as they are.
.macro ASCII str
        .byte   str
.endmacro

; Each character with bit 7 set.
.macro ASCIIHI str
        .repeat .strlen(str), i
                .byte   .strat(str, i) | $80
        .endrepeat
.endmacro

; All but the last as they are, then the last with bit 7 set.
.macro DCI str
        .repeat .strlen(str) - 1, i
                .byte   .strat(str, i)
        .endrepeat
        .byte   .strat(str, .strlen(str) - 1) | $80
.endmacro

; All but the last with bit 7 set, then the last with it clear.
.macro DCIHI str
        .repeat .strlen(str) - 1, i
                .byte   .strat(str, i) | $80
        .endrepeat
        .byte   .strat(str, .strlen(str) - 1)
.endmacro
