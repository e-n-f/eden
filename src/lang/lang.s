; The new language: replaces Applesoft at $D000-$F7FF.
;
; Design: docs/values.md, docs/programs.md, docs/syntax.md and
; docs/implementation.md.  This is step 2 of docs/implementation.md: a
; prompt that parses an expression, lists it back, evaluates it and prints
; the result, with lists, indexing and methods.  There are no variables
; yet, and no garbage collector: the heap is emptied before each line.

        .setcpu "65C02"
        .include "edasm.inc"

        .include "zp.s"
        .include "vmmac.s"

; ---------------------------------------------------------------------------
; Value tags (docs/values.md).

TG_STR0  = $04                          ; "" ($05: 1 char, $06: 2 chars)
TG_CONST = $07                          ; null, false, true
TG_FLOAT = $80                          ; float in the main-memory heap
TG_STR   = $90                          ; short string in the main heap
TG_LSTR  = $92                          ; long string (256+ characters)
TG_LIST  = $A0                          ; list in the main heap
TG_BLK   = $F0                          ; block of values (internal)

C_NULL   = 0                            ; constants (payload of TG_CONST)
C_FALSE  = 1
C_TRUE   = 2

; Heap object header: type, size low, size high (size includes the header).
; The type is the tag of values that point to the object.
HDRLEN   = 3

; A list: header, length (an integer value), block (a TG_BLK value, or
; null if the list has never had room for anything).  The block is a
; header and then the values; its size gives the capacity.
L_LEN    = 3                            ; offset of the length value
L_BLK    = 6                            ; offset of the block value
LISTSIZE = 9

; ---------------------------------------------------------------------------
; Node kinds in the code (docs/programs.md).  Tokens use the same numbers
; for literals and operators, plus the T_ tokens below.

N_INT    = $01                          ; lo hi: decimal integer 0-65535
N_HEX    = $02                          ; digits lo hi: $hex literal
N_FLOAT  = $03                          ; 5 bytes, packed float
N_STR    = $04                          ; len bytes…: string literal
N_TRUE   = $05
N_FALSE  = $06
N_NULL   = $07
N_PAREN  = $08                          ; (e)
N_NEG    = $09                          ; -e
N_NOT    = $0A                          ; !e
N_BNOT   = $0B                          ; ~e
N_COND   = $0C                          ; c ? a : b
N_LIST   = $0D                          ; n items…: [a, b, …]
N_INDEX  = $0E                          ; a[i]
N_MCALL  = $0F                          ; n len name… obj args…: obj.name(args)
N_ADD    = $10                          ; binary operators, in this order
N_SUB    = $11
N_MUL    = $12
N_DIV    = $13
N_MOD    = $14
N_SHL    = $15
N_SHR    = $16
N_BAND   = $17
N_BOR    = $18
N_BXOR   = $19
N_EQ     = $1A
N_NE     = $1B
N_LT     = $1C
N_GT     = $1D
N_LE     = $1E
N_GE     = $1F
N_AND    = $20                          ; these three short-circuit
N_OR     = $21
N_NULLC  = $22                          ; ??
N_LAST   = N_NULLC

T_EOF    = $00
T_QUEST  = $30
T_COLON  = $31
T_LP     = $32
T_RP     = $33
T_SEMI   = $34
T_ASSIGN = $35
T_LB     = $36                          ; [
T_RB     = $37                          ; ]
T_COMMA  = $38
T_DOT    = $39
T_NAME   = $3A                          ; a name: at TOKS, up to LEXP

; Error numbers: index into ERRTAB (main.s).  ERROV and ERRDV0 are the
; names the floating-point code uses.
ERRSYN   = 0
ERRTYPE  = 1
ERROV    = 2
ERRDV0   = 3
ERRFC    = 4
ERRMEM   = 5
ERRCPX   = 6
ERRLONG  = 7
ERRRANGE = 8
ERRMETH  = 9
ERRARGS  = 10

; Temporaries for packed floats.
TOKF     = $50                          ; a float literal from the lexer
TMPF     = $55                          ; left operand of a float operation
TMPF2    = $6B                          ; right operand, for %
NUMBUF   = $0300                        ; a number's text, for FIN
SAVEV    = $0340                        ; string views saved by indexOf

; ---------------------------------------------------------------------------

        .segment "LANGV"
; Applesoft's entry points: the Monitor's Ctrl-B and Ctrl-C, and the
; autostart ROM when there is no disk, come here.  $E006 is the checksum
; byte that tools/romsum.py fills in.
        jmp     COLD                    ; $E000
        jmp     WARM                    ; $E003
        .byte   0                       ; $E006

        .segment "LANG"
        .include "fp.s"
        .include "main.s"
        .include "lex.s"

        .segment "LANG2"
        .include "parse.s"
        .include "listing.s"
        .include "eval.s"
        .include "value.s"
        .include "ops.s"
        .include "lists.s"
        .include "vm.s"
