; Zero page, the input buffer and other fixed memory for the new language.
;
; The floating-point code's own zero page is defined in fp.s ($90-$B0).

INDEX   = $5E                           ; a pointer for the floating point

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
CLRCXROM = $C006                        ; slot ROMs at $C100-$CFFF
SETCXROM = $C007                        ; the internal $Cxxx ROM there
RDCXROM = $C015                         ; bit 7 set: the internal ROM
MOVE    = $FE2C                         ; copy A1 through A2 to A4 (Y = 0)
A1L     = $3C
A2L     = $3E
A4L     = $42

; ---------------------------------------------------------------------------
; The interpreter's own zero page.  The Monitor only uses $00-$01 (while
; it boots) and $20-$4F.

R0      = $02                           ; value registers: tag, low, high
R1      = $05
R2      = $08
SKIPN   = $0B                           ; nonzero: check, don't evaluate
TOKP    = $0E                           ; the current token's operands
IV      = $12                           ; a scratch value (3 bytes)

; Pointers and counts.
CODEP   = $D0                           ; reading code
CODEW   = $D2                           ; writing code
PTR1    = $D4                           ; scratch pointers
PTR2    = $D6
SA      = $D8                           ; string views: pointer, length
SAL     = $DA                           ; (SAL = SA + 2, SB = SA + 4)
SB      = $DC
SBL     = $DE
LEN     = $E0                           ; length of a list or string
IDX     = $E2                           ; an index into it
OBJ     = $E4                           ; the list being worked on
CNT     = $E6                           ; a count of elements or bytes
START   = $E8                           ; start of a slice
TOKV    = $EC                           ; the token's value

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
LASTT   = $B1                           ; parsing: the last token but comments
NESTN   = $B2                           ; parsing: brackets open, and a bit
NEST    = $B3                           ; for each (1: a block's {), 2 bytes
ETOPR   = $B5                           ; the editor (edit.s): its rows,
ELAST   = $B6                           ; the first and the last;
ELS     = $B7                           ; the next to run;
ERUN    = $B8                           ; nonzero: run the entry;
ETMP    = $B9                           ; scratch;
EEND    = $BA                           ; the row after an error message
ELEND   = $BB                           ; editing: one past a row's text;
EQ      = $BC                           ; in a string, or a column;
ER      = $BD                           ; a row, or a column;
EF      = $BE                           ; the first column to move
CSW     = $36                           ; the output routine
EDITF   = $BF                           ; Ctrl-E: $85, then halved by LOOP
LTOK    = $C0                           ; the lister: the last token,
LMEAS   = $C1                           ; $FF while measuring,
LCOL    = $C2                           ; and the column measured to
VSRC    = $C3                           ; to.val: the rest of its string
VLEN    = $C5                           ; (a view, as SA and SAL are)
PARSING = $FD                           ; nonzero while parsing (for ^)

; Scratch in Applesoft's old TXTTAB...VARNAM ($67-$82), which the
; floating-point code doesn't use.  TMPF2 (lang.s) is $6B-$6F.
MNAME   = $70                           ; a method call: the name,
MLEN    = $72                           ; its length,
NARGS   = $73                           ; the number of arguments,
COL     = $74                           ; the receiver's kind (METHTAB),
MH      = $75                           ; and the handler (2 bytes)
MSTEP   = $6A                           ; the size of a table entry, less
                                        ; the name
ENV     = $77                           ; the environment (a dict value)
STMTOK  = $7A                           ; set at the start of a statement
QUIET   = $7B                           ; set if a line has nothing to print
LOOPD   = $7C                           ; how many loops deep
LOOPF   = $7D                           ; T_BREAK or T_CONTINUE: on the way out
LETBASE = $7E                           ; ENV's count when the line started
LISTV   = $83                           ; for in a list literal: where the
                                        ; list is on the value stack (2)
LISTK   = $87                           ; and its closing token: T_RB for a
                                        ; list, T_RBRACE for a dict
FENV    = $80                           ; the running function's environment
                                        ; (a value: null at the prompt)
TOKF    = $50                           ; a float literal from the lexer
TMPF    = $55                           ; left operand of a float operation
FRAMEV  = $5A                           ; the value stack when the running
                                        ; function was called
NNAMES  = $5C                           ; parsing: names in SCOPES,
FDEPTH  = $5D                           ; and how many functions deep
CODEBLK = $EA                           ; the code block being run
LEND    = $EE                           ; where the lister stops
HASFN   = $FC                           ; parsing: the line has a function

; The collector's zero page.  The Monitor's A1-A4 are free except while
; the Monitor itself runs, and MOVE uses A1, A2 and A4.
GCPIN   = $0C                           ; nonzero: code blocks stay put
GSP     = $00                           ; the mark stack's top (2 bytes;
                                        ; the Monitor uses $00-$01 only
                                        ; while it boots)
GOVF    = $FF                           ; nonzero: the mark stack overflowed
GV      = $10                           ; walking the heap or value stack
GP      = A1L                           ; an object
GE      = A2L                           ; its end
GR      = $40                           ; the object a value points to
GF      = A4L                           ; where the next live object goes
GTAG    = $67                           ; a thread: the tag, then
GQ      = $68                           ; the value being looked at
HEAPNX2 = $85                           ; next free byte of the hi-res
                                        ; heap region (not in $3A-$4F,
                                        ; which ProDOS uses)
NEWA    = $4C                           ; where the object at GV goes

; ---------------------------------------------------------------------------
; Memory.

CODEBUF = $0800                         ; tokenized code for the prompt
CODEEND = $1000
SCOPES  = $1000                         ; parsing: the names of the locals
                                        ; (their addresses in the code,
                                        ; low bytes, then high at +$80),
FBASE   = $1100                         ; and where each function's start
MSTK    = $1200                         ; the collector's mark stack
MSTKEND = $2000                         ; (1,792 object addresses);
DSLOT   = $1180                         ; OBJ, SA and SB as values
DOFLO   = DSLOT + 9                     ; (the objects they point into)
DOFHI   = DOFLO + 3                     ; and offsets into them;
GS      = DOFHI + 3                     ; an object's size;
GVEC    = GS + 2                        ; what to do with each value
RVEC    = GVEC + 2                      ; of an object, of the roots,
WVEC    = RVEC + 2                      ; and each object in the heap;
GCFLAG  = WVEC + 2                      ; collected while running a line;
GT      = GCFLAG + 1                    ; scratch (2 bytes);
GEND    = GT + 2                        ; the end of the region walked,
GREG    = GEND + 2                      ; which (0: the main one),
R1END   = GREG + 1                      ; and the main one's new end
HIRES   = $2000                         ; the heap's second region, the
                                        ; hi-res pages (up to HEAPLO),
                                        ; used when the first is full
HEAPLO  = $6000                         ; the heap, upwards from here
VSTOP   = $C000                         ; value stack, downwards from here
                                        ; (VSTOPH: under the .system file)
