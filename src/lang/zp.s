; Zero page, the input buffer and other fixed memory for the new language.
;
; The floating-point code (fp.s) uses Applesoft's zero page at Applesoft's
; addresses, so those are defined here exactly as in src/applesoft/romsofta.s.
; Everything else of Applesoft's $50-$FF is free for the interpreter.

; ---------------------------------------------------------------------------
; Applesoft locations used by the floating-point code.

INTEGR  = $0D                           ; one-byte integer from QINT
TANSGN  = $16                           ; sign of a tangent

INDEX1  = $5E                           ; pointers
INDEX   = INDEX1
INDEX2  = $60
RESHO   = $62                           ; result of multiply and divide
RESMOH  = $63
RESMO   = $64
RESLO   = $65
VARPNT  = $83
FDECPT  = VARPNT                        ; pointer into FOUT's powers of ten
FORPNT  = $85
DEFPNT  = $8A
TEMPF3  = DEFPNT                        ; a third FAC temporary
JMPER   = $90                           ; (3 bytes)
OLDOV   = JMPER + 2                     ; the old overflow
TEMPF1  = $93                           ; FAC temporaries (5 bytes each)
HIGHDS  = $94
HIGHTR  = $96
TEMPF2  = $98
LOWDS   = $99
LOWTR   = $9B
DECCNT  = LOWDS                         ; places before the decimal point
TENEXP  = LOWDS + 1
DPTFLG  = LOWTR
EXPSGN  = LOWTR + 1
FAC     = $9D
FACEXP  = $9D
FACHO   = $9E
FACMOH  = $9F
FACMO   = $A0
FACLO   = $A1
FACSGN  = $A2
SGNFLG  = $A3
DEGREE  = SGNFLG
BITS    = $A4
ARGEXP  = $A5
ARGHO   = $A6
ARGMOH  = $A7
ARGMO   = $A8
ARGLO   = $A9
ARGSGN  = $AA
ARISGN  = $AB
FACOV   = $AC
FBUFPT  = $AD
POLYPT  = FBUFPT
CHRGET  = $B1                           ; copied from CHRIMG at startup
CHRGOT  = $B7
TXTPTR  = CHRGOT + 1
RNDX    = $C9                           ; random number seed (5 bytes)
FBUFFR  = $0100                         ; FOUT builds its text here

; ---------------------------------------------------------------------------
; Monitor locations.

CH      = $24                           ; cursor column
PROMPT  = $33                           ; prompt character for GETLN
SOFTEV  = $03F2                         ; Reset vector
PWREDUP = $03F4                         ; Reset vector check byte
IN      = $0200                         ; GETLN's input buffer

GETLN   = $FD6A
COUT    = $FDED
CROUT   = $FD8E
PRBYTE  = $FDDA

; ---------------------------------------------------------------------------
; The interpreter's own zero page: $CE-$FE.

R0      = $CE                           ; value registers: tag, low, high
R1      = $D1
R2      = $D4
VSP     = $D7                           ; value stack pointer (grows down)
HEAPNX  = $D9                           ; next free byte of the heap
CODEP   = $DB                           ; reading code: eval, print, skip
CODEW   = $DD                           ; writing code: the parser
LEXP    = $DF                           ; lexer position in IN
TOK     = $E0                           ; current token
TOKV    = $E1                           ; its value (2 bytes)
TOKX    = $E3                           ; hex digit count, string length
TOKS    = $E4                           ; where the token started in IN
PTR1    = $E5                           ; scratch pointers
PTR2    = $E7
SA      = $E9                           ; string views: pointer, length
SAL     = $EB                           ; (2 bytes)
SB      = $ED
SBL     = $EF
T0      = $F1                           ; scratch bytes
T1      = $F2
T2      = $F3
T3      = $F4
INLEN   = $F5                           ; length of the line in IN
PARSING = $F6                           ; nonzero while parsing (for ^)
ECHO    = $F7                           ; nonzero: list each input back
IV      = $F8                           ; integer scratch (3 bytes)

; Scratch in Applesoft's old TXTTAB...VARNAM ($67-$82), which the
; floating-point code doesn't use.  TMPF2 (lang.s) is $6B-$6F.
MANT    = $67                           ; mantissa copy (4 bytes)
LEN     = $70                           ; length of a list or string
IDX     = $72                           ; an index into it
OBJ     = $74                           ; the list being worked on
START   = $76                           ; start of a slice
CNT     = $78                           ; a count of elements or bytes
DST     = $7A                           ; a new list's block
MNAME   = $7C                           ; a method call: the name,
MLEN    = $7E                           ; its length,
NARGS   = $7F                           ; the number of arguments,
COL     = $80                           ; the receiver's kind (METHTAB),
MH      = $81                           ; and the handler (2 bytes)

; ---------------------------------------------------------------------------
; Memory.

CODEBUF = $0800                         ; parsed code for the prompt
CODEEND = $1000
HEAPLO  = $6000                         ; the heap, upwards from here
VSTOP   = $C000                         ; value stack, downwards from here
