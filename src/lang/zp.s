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
; The interpreter's own zero page.  The floating-point code only uses
; INTEGR and TANSGN below $20, and the Monitor only $00-$01 (while it boots)
; and $20-$4F, so $02-$0C and $0E-$15 are ours.

R0      = $02                           ; value registers: tag, low, high
R1      = $05
R2      = $08
VZ      = $0B                           ; VM: zero if the last result was 0
VC      = $0C                           ; VM: carry in bit 0
VPC     = $0E                           ; VM: program counter
VP      = $10                           ; VM: scratch pointer
IV      = $12                           ; integer scratch (3 bytes)

; The VM's registers (docs/vm.md): 16 words, which are also the
; interpreter's own variables, so 6502 code and VM code share them.
REGS    = $D0
ACC     = REGS + 2 * 0                  ; the VM's accumulator
CODEP   = REGS + 2 * 1                  ; reading code: eval, print, skip
CODEW   = REGS + 2 * 2                  ; writing code: the parser
PTR1    = REGS + 2 * 3                  ; scratch pointers
PTR2    = REGS + 2 * 4
SA      = REGS + 2 * 5                  ; string views: pointer, length
SAL     = REGS + 2 * 6                  ; (SAL = SA + 2, SB = SA + 4)
SB      = REGS + 2 * 7
SBL     = REGS + 2 * 8
LEN     = REGS + 2 * 9                  ; length of a list or string
IDX     = REGS + 2 * 10                 ; an index into it
OBJ     = REGS + 2 * 11                 ; the list being worked on
CNT     = REGS + 2 * 12                 ; a count of elements or bytes
START   = REGS + 2 * 13                 ; start of a slice
DST     = REGS + 2 * 14                 ; a new list's block
TOKV    = REGS + 2 * 15                 ; the token's value

; Register numbers, for VM code.
rACC    = 0
rCODEP  = 1
rCODEW  = 2
rPTR1   = 3
rPTR2   = 4
rSA     = 5
rSAL    = 6
rSB     = 7
rSBL    = 8
rLEN    = 9
rIDX    = 10
rOBJ    = 11
rCNT    = 12
rSTART  = 13
rDST    = 14
rTOKV   = 15

VSP     = $F0                           ; value stack pointer (grows down)
HEAPNX  = $F2                           ; next free byte of the heap
LEXP    = $F4                           ; lexer position in IN
TOK     = $F5                           ; current token
TOKX    = $F6                           ; hex digit count, string length
TOKS    = $F7                           ; where the token started in IN
T0      = $F8                           ; scratch bytes
T1      = $F9
T2      = $FA
T3      = $FB
INLEN   = $FC                           ; length of the line in IN
PARSING = $FD                           ; nonzero while parsing (for ^)
ECHO    = $FE                           ; nonzero: list each input back

; Scratch in Applesoft's old TXTTAB...VARNAM ($67-$82), which the
; floating-point code doesn't use.  TMPF2 (lang.s) is $6B-$6F.
MANT    = $67                           ; mantissa copy (4 bytes)
MNAME   = $70                           ; a method call: the name,
MLEN    = $72                           ; its length,
NARGS   = $73                           ; the number of arguments,
COL     = $74                           ; the receiver's kind (METHTAB),
MH      = $75                           ; and the handler (2 bytes)

; ---------------------------------------------------------------------------
; Memory.

CODEBUF = $0800                         ; parsed code for the prompt
CODEEND = $1000
HEAPLO  = $6000                         ; the heap, upwards from here
VSTOP   = $C000                         ; value stack, downwards from here
