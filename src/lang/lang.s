; The new language: replaces Applesoft at $D000-$F7FF.
;
; Design: docs/values.md, docs/programs.md, docs/syntax.md and
; docs/implementation.md.  This is step 3 of docs/implementation.md: a
; prompt that tokenizes a line, lists it back and runs it, with lists,
; dicts, methods and global variables.  There is no garbage collector yet.

        .setcpu "65C02"
        .include "edasm.inc"

        .include "zp.s"

; ---------------------------------------------------------------------------
; Value tags (docs/values.md).

TG_STR0  = $04                          ; "" ($05: 1 char, $06: 2 chars)
TG_CONST = $07                          ; null, false, true
TG_NAME  = $08                          ; internal: a name in the code
TG_FLOAT = $80                          ; float in the main-memory heap
TG_STR   = $90                          ; short string in the main heap
TG_LSTR  = $92                          ; long string (256+ characters)
TG_LIST  = $A0                          ; list in the main heap
TG_DICT  = $B0                          ; dict in the main heap
TG_FUNC  = $C0                          ; function (a closure)
TG_BLK   = $F0                          ; block of values (internal)
TG_BYTES = $F2                          ; block of bytes (internal)

C_NULL   = 0                            ; constants (payload of TG_CONST)
C_FALSE  = 1
C_TRUE   = 2
C_MATH   = N_MATH ^ N_NULL ^ C_NULL     ; packages (from the keywords:
C_DICT   = N_DICT ^ N_NULL ^ C_NULL     ; $0B to $0F; dict is unused)
C_TO     = N_TO ^ N_NULL ^ C_NULL
C_HW     = N_HW ^ N_NULL ^ C_NULL
C_CON    = N_CON ^ N_NULL ^ C_NULL

; Heap object header: type, size low, size high (size includes the header).
; The type is the tag of values that point to the object.
HDRLEN   = 3

; A list: header, length (an integer value), block (a TG_BLK value, or
; null if the list has never had room for anything).  The block is a
; header and then the values; its size gives the capacity.
L_LEN    = 3                            ; offset of the length value
L_BLK    = 6                            ; offset of the block value
LISTSIZE = 9

; A dict: header, count, entries block, index and parent (docs/values.md).
; The count is of values in the block, two to an entry.
D_PARENT = 12
DICTSIZE = 15

; Functions (src/lang/funcs.s): a closure is the environment it was made
; in, the code block and the offset of its T_FUNC token there (an integer
; value, so that the collector can see a closure as three values).  A call's
; environment is a block of values: the parent environment, then the
; local variables, parameters first.
F_ENV    = 3                            ; closure: environment (a value)
F_CODE   = 6                            ; the code block (a value)
F_OFS    = 10                           ; offset of T_FUNC (after a 0 tag)
FUNCSIZE = 12
E_SLOTS  = 6                            ; environment: the first local
MAXLOC   = 80                           ; locals in one function
MAXFN    = 15                           ; functions inside functions

; ---------------------------------------------------------------------------
; Tokens, as they are kept in the code (docs/programs.md): a byte, then
; the token's operands.

N_INT    = $01                          ; lo hi: decimal integer 0-65535
N_HEX    = $02                          ; digits lo hi: $hex literal
N_FLOAT  = $03                          ; 4 bytes, a float (fp.s)
N_STR    = $04                          ; len chars: string literal
N_TRUE   = $05
N_FALSE  = $06
N_NULL   = $07
N_CON    = $08                          ; the packages
N_HW     = $09
N_TO     = $0A
N_DICT   = $0B
N_MATH   = $0C
N_LITEND = N_MATH + 1                   ; (literals are N_INT to N_MATH)
N_NOT    = $0D                          ; !e
N_BNOT   = $0E                          ; ~e
N_ADD    = $10                          ; binary operators, in this order
N_SUB    = $11                          ; (and unary minus)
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
T_NAME   = $3A                          ; len chars: a name
T_COMMENT = $3B                         ; len chars: // and the text
T_LBRACE = $3C
T_RBRACE = $3D
T_LET    = $3E                          ; keywords, T_LET to T_CONTINUE
T_IF     = $3F
T_ELSE   = $41
T_FOR    = $42
T_IN     = $43
T_BREAK  = $44
T_CONTINUE = $45
T_BLOCK  = $46                          ; { and } of a block (the lexer
T_ENDBLK = $47                          ; gives T_LBRACE and T_RBRACE)
T_RETURN = $48                          ; (a keyword too)
T_ARROW  = $49                          ; =>
T_FUNC   = $4A                          ; the ( of a function: locals,
                                        ; parameters, length (2 bytes)
T_OPEQ   = $40                          ; ORed with N_ADD-N_BXOR: += … ^=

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
ERRUNDEF = 11
ERRDUP   = 12

; Temporaries for packed floats.
TMPF2    = $6B                          ; right operand, for %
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
        .include "listing.s"

        .segment "LANG2"
        .include "stmt.s"
        .include "funcs.s"
        .include "expr.s"
        .include "value.s"
        .include "ops.s"
        .include "lists.s"
        .include "dicts.s"
        .include "pkgs.s"

        .segment "LANGCX"
        .include "gc.s"

        .include "edit.s"
