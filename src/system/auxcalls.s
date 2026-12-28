; The RAM build's calls from EDEN.SYSTEM into the language (RAMBUILD
; only; system.s includes this): EDEN.SYSTEM runs in main memory, and the
; language with aux memory switched in (src/lang/ramio.s).
;
; rom.inc names the language's routines with L_ before them (romsyms.py
; --prefix).  Each that EDEN.SYSTEM calls from main memory gets a thunk
; here, with its plain name: aux memory in (TOAUX), the routine, and main
; memory back (TOMAIN).  The thunks are in MIRROR, in both memories, as
; switching changes where the next instruction is read from.  They keep
; A, X, Y and the flags both ways.  A routine that ends in an error (or
; jumps to LOOP) never comes back: the error, LOOP and Reset all start
; afresh with aux memory in.
;
; Names that EDEN.SYSTEM only takes the address of (the language's
; handlers in its tables, its hooks) are the language's own (ALIAS).

.macro  THUNK   name
        .ident(.string(name)):
                jsr     TOAUX
                jsr     .ident(.concat("L_", .string(name)))
                jmp     TOMAIN
.endmacro
; A thunk under another name, for a routine EDEN.SYSTEM wraps (YSTR).
.macro  THUNKAS name, target
        .ident(.string(name)):
                jsr     TOAUX
                jsr     target
                jmp     TOMAIN
.endmacro
.macro  ALIAS   name
        .ident(.string(name)) = .ident(.concat("L_", .string(name)))
.endmacro

; The language's routines EDEN.SYSTEM calls from main memory.
        MIRROR_ON
        THUNK   ADDLIST
        THUNK   ALLOCR0
        THUNK   ARG0R0
        THUNK   ARGINT
        THUNK   ARGLT
        THUNK   ARGLT0
        THUNK   ARGR0
        THUNK   ARGSERR
        THUNK   BRKERR
        THUNK   BYTER0
        THUNK   CGET
        THUNK   CHKBRK
        THUNK   COLLECT
        THUNK   DIVIDE
        THUNK   DROP
        THUNK   ECONST
        THUNK   EDERR
        THUNK   ENULL
        THUNK   EXPECT
        THUNK   EXPR1
        THUNK   FAC2VAL
        THUNK   FCERR
        THUNK   FCOMPL
        THUNK   FIELDS
        THUNK   FLOOR
        THUNK   GETARG
        THUNK   GETARG0
        THUNK   GETC
        THUNK   GETCH
        THUNK   HEAPV
        THUNK   INT2FAC
        THUNK   INTX
        THUNK   ISINT
        THUNK   LFOUT
        THUNK   LOADF
        THUNK   LONGERR
        THUNK   MEMERR
        THUNK   MKSTR
        THUNK   MOVFM
        THUNK   MOVMF
        THUNK   MOVR
        THUNK   NARGY
        THUNK   NEGR0
        THUNK   NEWDICT
        THUNK   NEWLIST
        THUNK   NEWSTR
        THUNK   NEXT
        THUNK   NEXTLS
        THUNK   NUMARG
        THUNK   OUTRST
        THUNK   OVFL
        THUNK   PEEK
        THUNK   PEND
        THUNK   PENV
        THUNK   POP
        THUNK   PRCH
        THUNK   PRFN
        THUNK   PRMSG
        THUNK   PRRAW
        THUNK   PRVAL
        THUNK   PSTART
        THUNK   PUSH
        THUNK   R0TOR2
        THUNK   R1TOR0
        THUNK   R2TOR0
        THUNK   RDSET
        THUNK   REBASE
        THUNK   ROOTS
        THUNK   SETCSW
        THUNK   SETGE
        THUNK   SETINT
        THUNK   SETR0
        THUNK   STRARG
        THUNK   STRARG0
        THUNK   STRCMP
        THUNK   STROUT
        THUNK   TOINT
        THUNK   TRUNC
        THUNK   TYPERR
        THUNK   UNBASE
        THUNK   VAL2FAC
        THUNK   VALLOC
        THUNK   VIEW
        THUNK   VIEWR0
        THUNK   WALK
        THUNK   WFADD
        THUNK   WFMUL
        THUNK   WFSUB
        THUNK   ZEROF
        THUNKAS AINSTR, L_INSTR
        MIRROR_OFF

; Addresses only: the language's handlers in EDEN.SYSTEM's tables, its
; tables, and STRIP, which EDEN.SYSTEM calls on its own IN in main memory
; (all it touches: system.s, SGETS).
        ALIAS   CCLEAR
        ALIAS   CLASSN
        ALIAS   CONTAB
        ALIAS   HCALL
        ALIAS   HPDL
        ALIAS   HPEEK
        ALIAS   HPOKE
        ALIAS   MCEIL
        ALIAS   MFLOOR
        ALIAS   MRND
        ALIAS   MSQRT
        ALIAS   STRIP
        ALIAS   TCHR
        ALIAS   TCODE
        ALIAS   TKEYS
        ALIAS   TSTRP

; Reading the heap (aux memory) from main memory: A = (P),Y for each
; pointer P, with the flags LDA gives.  (Writing it needs no help: RAMWRT
; doesn't change where code is read from, so STAUX, system.s, is inline.)
.macro  AUXRD   name, ptr
        .ident(.string(name)):
                sta     RAMRDON
                lda     (ptr),y
                sta     RAMRDOFF
                rts
.endmacro
        MIRROR_ON
        AUXRD   RDMP, MP
        AUXRD   RDSA, SA
        AUXRD   RDPTR1, PTR1
        AUXRD   RDVSP, VSP
        AUXRD   RDHP, HP                ; (auxblk.s)
        AUXRD   RDGV, GV

; Copy Y bytes (0: 256) from (HP) to (RP), reading aux memory if X's bit
; 7 is set (else main), and writing aux memory if its bit 6 is (else
; main); then main memory is in again.  From the last byte down.
XCOPY:          txa
                bpl     @wr
                sta     RAMRDON         ; (on from here in the aux copy)
@wr:            asl     a
                bpl     @loop
                sta     RAMWRTON
@loop:          dey
                lda     (HP),y
                sta     (RP),y
                tya
                bne     @loop
                sta     RAMRDOFF
                sta     RAMWRTOFF
                rts

; The language's hooks into EDEN.SYSTEM (PKGINIT): with main memory in.
MHOOK:          jsr     TOMAIN
                jsr     MEMHOOK
                jmp     TOAUX
PHOOK:          jsr     TOMAIN
                jsr     PRMEM
                jmp     TOAUX
        MIRROR_OFF
