; The language's constants: tags, tokens, error numbers, the layouts of
; heap objects, and its places in page 3 (also used by the .system file,
; src/system, which includes this file too).
;
; Like zp.s, this file makes no bytes, and tools/romsyms.py reads it for
; the names it defines, so every definition must stay a plain
; "NAME = value" line.

; ---------------------------------------------------------------------------
; Value tags (docs/values.md).  A value is 3 bytes: this tag, then two
; payload bytes.  Tags $00 and $FF are integers (the tag is the top byte
; of a 24-bit two's complement number, so -65536 to 65535), $04-$08 are
; inline values with no pointer, and $80-$EF are pointers to an object
; in the heap (payload: its address).  $F0-$F3 are heap objects that no
; program ever sees as a value.  The collector also uses $F4/$F5 for its
; threads (gc.s).

TG_STR0  = $04                          ; "" ($05: 1 char, $06: 2 chars,
                                        ; in the payload; length = tag & 3)
TG_CONST = $07                          ; null, false, true, packages
                                        ; (payload: a C_ number, then 0)
TG_NAME  = $08                          ; internal: a name in the code
                                        ; (payload: its address)
TG_FLOAT = $80                          ; float in the main-memory heap
TG_STR   = $90                          ; short string in the main heap
                                        ; (3-255 characters, 1-byte length)
TG_LSTR  = $92                          ; long string (256+ characters,
                                        ; 2-byte length)
TG_LIST  = $A0                          ; list in the main heap
TG_DICT  = $B0                          ; dict in the main heap
TG_FUNC  = $C0                          ; function (a closure)
TG_BLK   = $F0                          ; block of values (internal: a
                                        ; list's elements, a dict's
                                        ; entries, an environment)
TG_BYTES = $F2                          ; block of bytes (internal: a copy
                                        ; of a line's code that has a
                                        ; function in it)
TG_MEM   = $D2                          ; EDEN.SYSTEM's memory block (a
                                        ; heap object holding the start
                                        ; and length of fixed memory
                                        ; outside the heap; bit 1 set, so
                                        ; the collector finds no values
                                        ; in it)

; The constants: the first payload byte of a TG_CONST value.
C_NULL   = 0                            ; constants (payload of TG_CONST)
C_FALSE  = 1
C_TRUE   = 2
; The packages are constants too, numbered so that one EOR turns any
; constant's keyword token into its value: token ^ N_NULL ^ C_NULL gives
; null 0, false 1, true 2, then (N_CON to N_GR, $08-$0D) $0F down to
; $0A (expr.s and ops.s use this).  PKGRAM (below) is indexed by
; C_ - C_GR.
C_GR     = N_GR ^ N_NULL ^ C_NULL       ; packages (from the keywords:
C_OS     = N_OS ^ N_NULL ^ C_NULL       ; $0A to $0F)
C_MATH   = N_MATH ^ N_NULL ^ C_NULL
C_TO     = N_TO ^ N_NULL ^ C_NULL
C_HW     = N_HW ^ N_NULL ^ C_NULL
C_CON    = N_CON ^ N_NULL ^ C_NULL

; Heap object header: type, size low, size high (size includes the header).
; The type is the tag of values that point to the object.
HDRLEN   = 3

; A list: header, length (an integer value), block (a TG_BLK value, or
; null if the list has never had room for anything).  The block is a
; header and then the values; its size gives the capacity.
;
;   +0 TG_LIST, size   +3 length (int value)   +6 block (TG_BLK value)
L_LEN    = 3                            ; offset of the length value
L_BLK    = 6                            ; offset of the block value
LISTSIZE = 9

; A dict: header, count and entries block (docs/values.md), laid out as
; a list is.  The count is of values in the block, two to an entry (the
; key, then the value).  The count and the block are at a list's L_LEN
; and L_BLK, so the list routines work on dicts too.  (There were an
; index and a parent too, from when environments were to be dicts; both
; were always null.)
;
;   +0 TG_DICT, size   +3 count   +6 entries
DICTSIZE = LISTSIZE

; Functions (src/lang/funcs.s): a closure is the environment it was made
; in, the code block and the offset of its T_FUNC token there (an integer
; value, so that the collector can see a closure as three values).  A call's
; environment is a block of values: the parent environment, then the
; local variables, parameters first.
;
;   closure:      +0 TG_FUNC, size  +3 env  +6 code block  +9 0, offset
;   environment:  +0 TG_BLK, size   +3 parent env  +6 slot 0, slot 1...
F_ENV    = 3                            ; closure: environment (a value)
F_CODE   = 6                            ; the code block (a value)
F_OFS    = 10                           ; offset of T_FUNC (after a 0 tag)
FUNCSIZE = 12
E_SLOTS  = 6                            ; environment: the first local
MAXLOC   = 80                           ; locals in one function
MAXFN    = 15                           ; functions inside functions

; A call's frame on the value stack (CALL, funcs.s): its length byte, then
; the 6502 stack as it was: the caller's state as SAVETAB lists it, then
; whatever the caller had on the 6502 stack.  The collector reads these.
; Code runs from its code block, which may move at any collection, so the
; caller's place in its code is kept as an offset from the block's start
; (CODEBLK), as are the loops' places in the saved 6502 stack.
FR_CODEP = 1                            ; the caller's CODEP (an offset),
FR_LOOPD = 3                            ; LOOPD,
FR_CODEB = 4                            ; code block (a value),
FR_FRAMEV = 7                           ; FRAMEV,
FR_FENV  = 9                            ; and FENV (a value)

; ---------------------------------------------------------------------------
; Tokens, as they are kept in the code (docs/programs.md): a byte, then
; the token's operands.  The numbering matters: literals are a range
; (N_INT to N_GR), binary operators are a range in precedence-table
; order (N_ADD to N_OR, indexed from N_ADD), and keywords are a range
; (T_LET to T_CONTINUE).  Tables such as PRECTAB (expr.s), LITTAB
; (expr.s) and LLITTAB (listing.s) are indexed by these numbers.

N_INT    = $01                          ; lo hi: decimal integer 0-65535
N_HEX    = $02                          ; (was $hex literals: unused)
N_FLOAT  = $03                          ; 4 bytes, a float (fp.s)
N_STR    = $04                          ; len chars: string literal
                                        ; (escapes already decoded)
N_TRUE   = $05                          ; the keyword constants: their
N_FALSE  = $06                          ; values are token ^ N_NULL (above)
N_NULL   = $07
N_CON    = $08                          ; the packages
N_HW     = $09
N_TO     = $0A
N_MATH   = $0B
N_OS     = $0C
N_GR     = $0D
N_LITEND = N_GR + 1                     ; (literals are N_INT to N_GR)
N_NOT    = $0E                          ; !e
N_BNOT   = $0F                          ; ~e
N_ADD    = $10                          ; binary operators, in this order
N_SUB    = $11                          ; (and unary minus)
N_MUL    = $12
N_DIV    = $13
N_BAND   = $14                          ; (% was $14: it went for the
N_BOR    = $15                          ; for in list literals)
N_BXOR   = $16
N_EQ     = $17
N_NE     = $18
N_LT     = $19
N_GT     = $1A
N_LE     = $1B
N_GE     = $1C
N_AND    = $1D                          ; these two short-circuit
N_OR     = $1E                          ; (?? was $1F)
N_LAST   = N_OR

; Punctuation and keywords.  T_EOF ends every line of code.
T_EOF    = $00
T_QUEST  = $30                          ; ? of ?:
T_COLON  = $31
T_LP     = $32                          ; (
T_RP     = $33                          ; )
T_SEMI   = $34
T_ASSIGN = $35                          ; =
T_LB     = $36                          ; [
T_RB     = $37                          ; ]
T_COMMA  = $38
T_DOT    = $39
T_NAME   = $3A                          ; len chars: a name, then 2 bytes:
                                        ; a local's slot and how many
                                        ; functions out (RESOLVE), or
                                        ; $FF, 0 for a global, which its
                                        ; first run replaces with its
                                        ; entry in ENV, high byte + $80
                                        ; ($3B was T_COMMENT: unused)
T_LBRACE = $3C                          ; { of a dict
T_RBRACE = $3D                          ; } of a dict
T_LET    = $3E                          ; keywords, T_LET to T_CONTINUE
T_IF     = $3F
T_ELSE   = $41                          ; ($40 is T_OPEQ, a flag: below)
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
T_WITH   = $4C                          ; (a keyword too; not $4B, which
                                        ; the lister would take for the
                                        ; closer of T_FUNC: LOPENS)
T_OPEQ   = $40                          ; ORed with N_ADD-N_BXOR: += … ^=
                                        ; (tokens $50-$56)

; Error numbers: the index of the message in MSGS (main.s), which PRMSG
; prints; ERROR takes one in X.  ERROV and ERRDV0 are the names the
; floating-point code uses.
ERRSYN   = 0                            ; syntax
ERRTYPE  = 1                            ; type
ERROV    = 2                            ; overflow
ERRDV0   = 3                            ; division by zero
ERRFC    = 4                            ; illegal quantity
ERRMEM   = 5                            ; out of memory
ERRCPX   = 6                            ; too complex
ERRLONG  = 7                            ; string too long
ERRRANGE = 8                            ; bad index
ERRMETH  = 9                            ; unknown method
ERRARGS  = 10                           ; argument count
ERRUNDEF = 11                           ; undeclared name
ERRDUP   = 12                           ; duplicate name
ERRBRK   = 13                           ; break: Ctrl-C (CHKBRK, stmt.s)
; Then two messages that aren't errors:
MSGERROR = ERRBRK + 1                   ; " error" and a Return
MSGBANNER = ERRBRK + 2                  ; "EDEN", at a cold start

; ---------------------------------------------------------------------------
; Temporaries for packed floats, and the language's variables in page 3
; ($0340-$035D; math.rnd's state, RNDS, is $034B-$034C, in pkgs.s).
TMPF2    = $6B                          ; a float, for math.pow
                                        ; (zero page, 4 bytes)
SAVEV    = $0340                        ; string views saved by indexOf
                                        ; (SA to SBL, 8 bytes)
SAVCSW   = $0348                        ; CSW while to.str captures output
                                        ; (high byte 0: not capturing)
BBASE    = $034D                        ; parsing: the first of SCOPES's
                                        ; names that are in this block,
SDEPTH   = $034E                        ; and how many blocks deep (at the
                                        ; prompt, a let in one is local)
PKGRAM   = $0350                        ; the packages' tables, gr to con
                                        ; (COLD copies PKGTABS, pkgs.s, and
                                        ; the next two; the .system file
                                        ; puts its own there): 6 words,
                                        ; indexed by 2 * (C_ - C_GR)
VSTOPH   = PKGRAM + 12                  ; the value stack's top page ($C0,
                                        ; or below the .system file's code)
GCHOOK   = PKGRAM + 13                  ; where COLLECT goes when it is
                                        ; done (2 bytes: an RTS, or the
                                        ; .system file's MEMHOOK)
PRHOOK   = PKGRAM + 15                  ; where PRVAL goes for a value that
                                        ; isn't a number, string, constant,
                                        ; list or dict (2 bytes: PRFN, or
                                        ; the .system file's PRMEM)
SIDXHK   = PKGRAM + 17                  ; s.indexOf's handler, which METHTAB
                                        ; names (3 bytes: a JMP to the
                                        ; unknown method error, or to the
                                        ; .system file's SINDEXOF)
HOLEHK   = PKGRAM + 20                  ; ALLOCH's, when an object doesn't
                                        ; fit below HEAPLIM: 3 bytes of
                                        ; code, SEC and RTS (it doesn't
                                        ; fit), or a JMP to the .system
                                        ; file's HOLEHK, which steps the
                                        ; heap over the memory block there
                                        ; and clears C (try again)
PLACEHK  = PKGRAM + 23                  ; the collector's, for each object
                                        ; before it is placed (UNTHR, gc.s):
                                        ; an RTS, or a JMP to the .system
                                        ; file's PLACE, which moves GF past
                                        ; memory blocks the object doesn't
                                        ; fit below
WITHHK   = PKGRAM + 26                  ; with's (WITH, stmt.s): C set,
                                        ; push R2, the value, to close when
                                        ; it is no longer on the value
                                        ; stack; C clear, the value at VSP
                                        ; if it is one is dropped, and
                                        ; those no longer there closed
                                        ; (from WITH, CALL and LOOP).
                                        ; 3 bytes: an RTS (nothing to
                                        ; close, and nothing pushed), or
                                        ; a JMP to the .system file's
                                        ; WITHOP.  Keeps R0
PKGRAMEND = PKGRAM + 29
; to.str's state, after PKGRAM: the row's length so far (up to 255).
; It counts its characters in CNT (zp.s), and where the next goes, CAPP,
; is A4L (zp.s): only the collector and MOVE use it, and neither runs
; while a value is printed.
CAPCOL   = PKGRAMEND
