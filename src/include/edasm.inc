; Macros standing in for EDASM string directives.
;
;   ASCII   "text"  each character, high bit clear      (EDASM ASC, MSB OFF)
;   ASCIIHI "text"  each character, high bit set        (EDASM ASC, MSB ON)
;   DCI     "text"  like ASCII, last char's high bit set   (EDASM DCI, MSB OFF)
;   DCIHI   "text"  like ASCIIHI, last char's high bit clear (EDASM DCI, MSB ON)

.macro ASCII str
        .byte   str
.endmacro

.macro ASCIIHI str
        .repeat .strlen(str), i
                .byte   .strat(str, i) | $80
        .endrepeat
.endmacro

.macro DCI str
        .repeat .strlen(str) - 1, i
                .byte   .strat(str, i)
        .endrepeat
        .byte   .strat(str, .strlen(str) - 1) | $80
.endmacro

.macro DCIHI str
        .repeat .strlen(str) - 1, i
                .byte   .strat(str, i) | $80
        .endrepeat
        .byte   .strat(str, .strlen(str) - 1)
.endmacro
