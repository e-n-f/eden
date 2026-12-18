; EDEN.SYSTEM: the os and gr packages and more of math, loaded by ProDOS
; (docs/implementation.md, "ProDOS"), for the language ROM it was built with.
;
; ProDOS loads this at $2000 and runs it.  It copies its resident part to
; RUN, below the ProDOS global page, and starts the language (COLDOS) with
; its own package tables (PKGRAM, page 3): os, gr and math here, the rest
; the ROM's.  It lowers the value stack below its memory (VSTOPH), and
; hooks the collector and the printer for its memory blocks (GCHOOK,
; PRHOOK; "Memory blocks", below).  Its pages aren't marked in ProDOS's
; memory map: ProDOS refuses buffers in marked pages.
;
; Memory, from the top of the heap's main region:
;   DBUF  RUN - $600   a directory block (os.cat) or os.save's output
;   FBUF  RUN - $400   ProDOS's buffer for the open file (1K)
;   RUN   up to $BEFF  the resident code (RUN is the lowest page it fits
;                      below ProDOS's global page)
; Below DBUF, the heap grows up from $6000 and the value stack down from
; DBUF (VSTOPH).  The hi-res pages ($2000-$5FFF), where this loader runs,
; are the heap's second region, less any memory blocks there: a block
; (gr.page's, os.bload's) is fixed memory the heap gives up while the
; block is kept (H2LO, H2HI).
;
; How it fits with the ROM.  The file is assembled against the ROM's
; labels (rom.inc, made by tools/romsyms.py from the ROM's ld65 label
; file), and calls into the ROM freely: the argument fetchers (GETARG,
; ARGR0, STRARG0, NUMARG), value makers (ECONST, SETINT, MKSTR, NEWSTR,
; FAC2VAL), the printer (PRVAL), the error code (ERROR's pieces) and the
; floating point.  So it works only with the exact ROM it was built with,
; which the loader checks.  A package function is found by DOMCALL
; (lists.s) in the table PKGRAM points at, which checks the number of
; arguments against the entry's fewest and most and calls the handler
; (through MCALL, pkgs.s: directly, as these handlers are in RAM) with
; the package constant and NARGS arguments on the value stack; GETARG
; fetches argument A into R1.  A handler leaves its result in R0 and
; returns with RTS; DOMCALL then drops the arguments.  An error goes to
; the ROM's ERROR (or, for a ProDOS failure, FAIL below) and never
; returns.
;
; Each os function that uses a file closes any file left open (by an
; error that stopped an earlier call) first, and opens, uses and closes its
; file within the call.  A ProDOS failure is an error ("?file not found
; error"), unless the call was given one more argument than it needs, its
; fallback: then the function gives the fallback in place of the error
; (FAIL).  Either way os.error() then gives the ProDOS error number (it is
; 0 after a success).  Errors that are not ProDOS's (an argument of the
; wrong type, a file too long for a string, a syntax error in what
; os.load reads) are the language's own errors even with a fallback, and
; record no ProDOS error for os.error().

        .setcpu "65C02"
        .include "edasm.inc"
        .include "zp.s"
        .include "defs.s"
        .include "rom.inc"

MLI     = $BF00                         ; ProDOS's entry point
EP      = $C7                           ; os.cat: an entry in DBUF
MP      = $88                           ; a memory block, or the heap walk

RUN     = $A800
DBUF    = RUN - $600
FBUF    = RUN - $400
RUNEND  = $BF00                         ; (ProDOS's global page)

; MLI call numbers
M_QUIT     = $65
M_CREATE   = $C0
M_DESTROY  = $C1
M_GETINFO  = $C4
M_SETPFX   = $C6
M_GETPFX   = $C7
M_OPEN     = $C8
M_READ     = $CA
M_WRITE    = $CB
M_CLOSE    = $CC
M_SETEOF   = $D0
M_GETEOF   = $D1

E_DUP      = $47                        ; duplicate filename
E_BADPATH  = $40                        ; invalid pathname
E_NOFILE   = $46                        ; file not found
E_TYPE     = $4B                        ; wrong file type
; Two errors that are this file's, not ProDOS's, reported the same way
; (FAIL: with a fallback, the fallback; os.error() gives them):
E_INUSE    = $E0                        ; a block's memory isn't free
E_TOOBIG   = $E1                        ; a file too long for its block

; JCS, JNE, JEQ: a branch that may be further than 127 bytes, as the
; opposite short branch over a JMP.
.macro  JCS     addr                    ; long branches
        bcc     :+
        jmp     addr
:
.endmacro
.macro  JNE     addr
        beq     :+
        jmp     addr
:
.endmacro
.macro  JEQ     addr
        bne     :+
        jmp     addr
:
.endmacro

; A ProDOS MLI call: JSR MLI, then the call number and the address of its
; parameter list, which the MLI skips on return.  C set and the error in
; A if it failed; C clear and A = 0 if it worked.
.macro  MLICALL cmd, parms
        jsr     MLI
        .byte   cmd
        .word   parms
.endmacro

        .segment "CODE"
        .org    $2000

; ---------------------------------------------------------------------------
; The loader.  Runs once, at $2000 (hi-res page 1, which gr then has), and
; is not kept.

; Check the ROM, copy the resident part (RESSRC, assembled for RUN) up to
; RUN with the Monitor's MOVE, put this file's package tables, H2LO,
; VSTOPH, H2HI and hooks in PKGRAM, and start the language at COLDOS,
; COLD after the point where COLD copies the ROM's tables.
LOADER:          bit     $C082           ; (the ROM)
                                        ; (read the ROM, not the language
                                        ; card's RAM, which holds ProDOS)
                lda     $E001           ; the ROM this was built for?
                                        ; ($E000 is JMP COLD: its address
                                        ; must be the COLD of rom.inc)
                cmp     #<COLD
                bne     WRONG
                lda     $E002
                cmp     #>COLD
                bne     WRONG
                lda     #<RESSRC        ; the resident part, to RUN
                sta     A1L             ; (MOVE: A1 the first byte, A2
                lda     #>RESSRC        ; the last, A4 the destination)
                sta     A1L + 1
                lda     #<(RESSRC + RESLEN - 1)
                sta     A2L
                lda     #>(RESSRC + RESLEN - 1)
                sta     A2L + 1
                lda     #<RUN
                sta     A4L
                lda     #>RUN
                sta     A4L + 1
                ldy     #0
                jsr     MOVE
                ldx     #PKGLEN - 1     ; the package tables, H2LO,
@tab:           lda     PKGINIT,x       ; VSTOPH, H2HI and the hooks
                sta     PKGRAM,x
                dex
                bpl     @tab
                jmp     COLDOS

; Not the ROM this file was assembled against: say so, and quit to
; ProDOS's launcher.
WRONG:          ldx     #0
@msg:           lda     WRONGMSG,x
                beq     @quit           ; (the 0 at its end)
                ora     #$80            ; (COUT wants the high bit set)
                jsr     COUT
                inx
                bne     @msg
@quit:          MLICALL M_QUIT, QUITP0
                                        ; (QUIT doesn't come back)
; QUIT's parameters: 4 of them, the standard quit (0) and three unused.
QUITP0:         .byte   4, 0, 0, 0, 0, 0, 0

WRONGMSG:       .byte   $0D, "EDEN.SYSTEM WAS BUILT FOR ANOTHER ROM", $0D, 0

; For PKGRAM (defs.s): the tables, gr to con, then the heap's hi-res
; region's first page (all four hi-res pages, to start with: no block
; has any), the value stack's top, the hi-res region's end, and the
; collector's and printer's hooks, and s.indexOf's.
; (The order is that of the packages' constants, C_GR to C_CON; to, hw
; and con are the ROM's own tables.  The value stack's top is DBUF's
; page: everything from DBUF up is this file's or ProDOS's.)
PKGINIT:        .word   GRTAB, OSTAB, MATHTAB2, TOTAB, HWTAB, CONTAB
                .byte   $20, >DBUF, $60
                .word   MEMHOOK, PRMEM
                jmp     SINDEXOF
PKGLEN          = * - PKGINIT
                .assert PKGLEN = PKGRAMEND - PKGRAM, error, "PKGRAM"

; The resident part's bytes, as loaded; the loader copies RESLEN of them
; from here to RUN.
RESSRC:

; ---------------------------------------------------------------------------
; The resident part.  Assembled to run at RUN ($AF00), up to RUNEND.

        .org    RUN

; os's table, as the ROM's package tables are (pkgs.s): name length,
; name, fewest and most arguments, handler.
; Each function that can fail takes one more argument, the fallback, to
; give in place of an error (FAIL).  So the most is one more than the
; function needs; os.error and os.quit can't fail and have none.
; (os.bload's second argument may be left out too, but the fallback is
; always the third.)
OSTAB:          .byte   4, "read", 1, 2
                .word   OREAD
                .byte   5, "write", 2, 3
                .word   OWRITE
                .byte   4, "save", 2, 3
                .word   OSAVE
                .byte   4, "load", 1, 2
                .word   OLOAD
                .byte   5, "bload", 1, 3
                .word   OBLOAD
                .byte   10, "bload_into", 2, 3
                .word   OBINTO
                .byte   5, "bsave", 2, 3
                .word   OBSAVE
                .byte   4, "addr", 1, 1
                .word   OADDR
                .byte   6, "length", 1, 1
                .word   OLENGTH
                .byte   6, "delete", 1, 2
                .word   ODELETE
                .byte   3, "cat", 0, 1
                .word   OCAT
                .byte   6, "prefix", 0, 2
                .word   OPREFIX
                .byte   5, "error", 0, 0
                .word   OERROR
                .byte   4, "quit", 0, 0
                .word   OQUIT
                .byte   0               ; (the end of the table)

; ---------------------------------------------------------------------------
; Results.  Each os handler ends in OTRUE or FAIL, or makes its own
; result and clears OSERR itself.

; Success: true.  os.error() becomes 0, and any file is closed.
OTRUE:          stz     OSERR
                jsr     CLOSEALL
                lda     #C_TRUE
                jmp     ECONST          ; R0 = true, and return

; Failure, with ProDOS error A: the fallback, argument OBASE, if there
; is one; otherwise an error, with a message for the error (OSMSGS).
; In: A = the ProDOS error; OBASE = the argument the fallback would be
; (the handler sets it: the number of arguments the function needs).
; The error is kept for os.error() either way, and any file is closed.
; The error is printed as the ROM's ERROR prints its own ("?", the
; message, " error" and a Return, on a new row if the cursor isn't at
; the left), and then goes on as ERROR does, to EDERR, which never
; returns.  An error without a message here is "?ProDOS nn error", nn in
; decimal.
FAIL:           sta     OSERR
                jsr     CLOSEALL
                lda     OBASE
                cmp     NARGS           ; OBASE >= NARGS: the call has no
                bcs     @error          ; fallback
                jsr     GETARG          ; R0 = the fallback
                jmp     R1TOR0          ; (GETARG puts it in R1)
@error:         jsr     OUTRST          ; as ERROR does
                                        ; (put CSW back if to.str or
                                        ; os.save had taken it)
                lda     CH
                beq     @col0
                jsr     CROUT           ; (start a new row)
@col0:          lda     #'?'
                jsr     PRCH
                ldx     #0
; Look for the error in OSMSGS: X walks the table, entry by entry.
@find:          lda     OSMSGS,x        ; the error's message
                beq     @num            ; (the table's end: none)
                inx
                cmp     OSERR
                beq     @msg            ; X is at its text
@skip:          lda     OSMSGS,x        ; not it: past its text and 0
                inx
                tay                     ; (Z from the character again,
                bne     @skip           ; as INX changed it)
                bra     @find
@msg:           lda     OSMSGS,x        ; print the text
                beq     @end
                jsr     PRCH
                inx
                bra     @msg
@num:           lda     #<PROMSG        ; none: "ProDOS 82"
                ldy     #>PROMSG
                jsr     STROUT
                lda     OSERR
                ldx     #0
                jsr     PRNUM
@end:           ldx     #MSGERROR       ; " error" and a Return (defs.s),
                jsr     PRMSG           ; and on as ERROR does
                jmp     EDERR

; ProDOS errors' messages: the error, then the text, then 0.  A 0 in
; place of an error ends the table.
OSMSGS:         .byte   $27, "I/O", 0
                .byte   $28, "no disk drive", 0
                .byte   $2B, "write protected", 0
                .byte   $2F, "no disk", 0
                .byte   $40, "bad path name", 0
                .byte   $44, "path not found", 0
                .byte   $45, "volume not found", 0
                .byte   $46, "file not found", 0
                .byte   $47, "duplicate file name", 0
                .byte   $48, "disk full", 0
                .byte   $49, "directory full", 0
                .byte   $4A, "not a ProDOS file", 0
                .byte   $4B, "wrong file type", 0
                .byte   $4E, "file locked", 0
                .byte   $50, "file open", 0
                .byte   $52, "not a ProDOS disk", 0
                .byte   E_INUSE, "memory in use", 0
                .byte   E_TOOBIG, "file too big", 0
                .byte   0
PROMSG:         .byte   "ProDOS ", 0

; ---------------------------------------------------------------------------
; The os functions.  Each is a package handler (see the top): the
; arguments are on the value stack, NARGS of them, and the result goes
; in R0.

; os.read(path): the file's contents as a string.
; os.read(path, f): the same, or f if ProDOS fails.
OREAD:          lda     #1              ; (where the fallback would be)
                sta     OBASE
                jsr     READF           ; R0 = the contents
                JCS     FAIL
                stz     OSERR
                rts

; os.load(path): to.val of the file's contents.
; os.load(path, f): the same, or f if ProDOS fails (but a syntax error in
; the file is still an error: that comes from TVAL).
; The string replaces argument 0 on the value stack, so TVAL, which reads
; its string from argument 0, parses the file; and on the stack the
; collector sees the string while TVAL works.
OLOAD:          lda     #1
                sta     OBASE
                jsr     READF           ; R0 = the contents
                JCS     FAIL
                stz     OSERR
                lda     NARGS           ; in place of the path, for TVAL
                dec     a               ; (argument 0 is NARGS - 1 values
                sta     T0              ; from the top, as GETARG finds
                asl     a               ; it: Y = 3 (NARGS - 1) + 2, its
                adc     T0              ; last byte)
                adc     #2
                tay
                ldx     #2
@arg:           lda     R0,x            ; copy R0's 3 bytes over it,
                sta     (VSP),y         ; last first
                dey
                dex
                bpl     @arg
                jmp     TVAL            ; to.val: R0 = the value

; os.bload(path): a block (below) of the file's contents, at the address
; it was saved from (a binary file's aux type, as os.bsave and BSAVE
; write it).  A file that isn't binary (type $06) is a "wrong file type"
; error.
; os.bload(path, a): the same, at address a.
; os.bload(path, null): the contents as a string, which may go anywhere
; in the heap (as os.read gives).
; os.bload(path, where, f): any of these, or f if it fails.
; The block's memory must be free ($0300-$033F, or the hi-res pages
; $2000-$5FFF, not in another block or under the heap's objects), or it
; is a "memory in use" error.  (So where is true, or left out, for the
; file's own address.)  A file of 64K or more is "file too big".
OBLOAD:         lda     #2              ; (the fallback is always third)
                sta     OBASE
                lda     NARGS           ; where:
                cmp     #2
                bcc     @file           ; left out
                lda     #1
                jsr     GETARG          ; R1 = where
                lda     R1
                cmp     #TG_CONST
                bne     @addr
                lda     R1 + 1
                beq     @string         ; null (C_NULL is 0)
                cmp     #C_TRUE
                beq     @file           ; true
                jmp     TYPERR
@string:        jsr     READF           ; a string, as os.read
                JCS     FAIL
                stz     OSERR
                rts
@addr:          ldx     #R1             ; an address: an integer
                jsr     INTX
                lda     R1 + 1
                sta     RS
                lda     R1 + 2
                sta     RS + 1
                jsr     CLOSEALL
                jsr     GETPATH
                JCS     FAIL
                bra     @open
@file:          jsr     CLOSEALL        ; the file's own address
                jsr     GETPATH
                JCS     FAIL
                MLICALL M_GETINFO, INFOP
                JCS     FAIL
                lda     INFOTYPE        ; (binary only)
                cmp     #$06
                beq     @bin
                lda     #E_TYPE
                jmp     FAIL
@bin:           lda     INFOAUX
                sta     RS
                lda     INFOAUX + 1
                sta     RS + 1
@open:          jsr     OPENF
                JCS     FAIL
                MLICALL M_GETEOF, EOFP  ; RL = the length
                JCS     FAIL
                lda     EOF + 2
                bne     TOOBIG          ; (64K or more)
                lda     EOF
                sta     RL
                lda     EOF + 1
                sta     RL + 1
                jsr     MKBLOCK         ; R0 = the block
                JCS     FAIL
                jsr     RDBLK           ; the file into it
                JCS     FAIL
                jsr     CLOSEALL
                stz     OSERR
                rts
TOOBIG:         lda     #E_TOOBIG
                jmp     FAIL

; os.bload_into(b, path): read the file into block b, from its start.  A
; file longer than the block is "file too big"; a shorter one leaves the
; rest of the block as it was.  Gives true.
; os.bload_into(b, path, f): the same, or f if it fails.
; b that isn't a block is a type error, even with a fallback.
OBINTO:         lda     #2
                sta     OBASE
                lda     #0
                jsr     MEMARG          ; RS, RL = b
                jsr     CLOSEALL
                lda     #1
                jsr     GETPATHA
                JCS     FAIL
                jsr     OPENF
                JCS     FAIL
                MLICALL M_GETEOF, EOFP
                JCS     FAIL
                lda     EOF + 2         ; longer than the block?
                bne     TOOBIG
                lda     RL
                cmp     EOF
                lda     RL + 1
                sbc     EOF + 1
                bcc     TOOBIG
                lda     EOF             ; read the whole file
                sta     RL
                lda     EOF + 1
                sta     RL + 1
                jsr     RDBLK
                JCS     FAIL
                jmp     OTRUE

; os.bsave(b, path): the file is block b's bytes, a binary file (type
; $06) whose aux type is the block's address, as BSAVE writes (so
; os.bload reads it back to the same place).  A file that is there is
; replaced.  Gives true.
; os.bsave(b, path, f): the same, or f if ProDOS fails.
; b that isn't a block is a type error, even with a fallback.
OBSAVE:         lda     #2
                sta     OBASE
                lda     #0
                jsr     MEMARG          ; RS, RL = b
                jsr     CLOSEALL
                lda     #1
                jsr     GETPATHA
                JCS     FAIL
                MLICALL M_DESTROY, PATHP ; (the old file, if there is one)
                bcc     @new
                cmp     #E_NOFILE
                JNE     FAIL
@new:           lda     RS              ; a binary file, aux type the
                sta     BINAUX          ; address
                lda     RS + 1
                sta     BINAUX + 1
                MLICALL M_CREATE, BINP
                JCS     FAIL
                jsr     OPENF
                JCS     FAIL
                jsr     RWBLK           ; RWBUF, RWCNT = the block
                JEQ     OTRUE           ; (no bytes: the file stays empty)
                jsr     WRITEBUF
                JCS     FAIL
                jmp     OTRUE

; os.addr(b): block b's address.  os.length(b): its length in bytes.
; b that isn't a block is a type error.
OADDR:          lda     #0
                jsr     MEMARG          ; RS, RL = b
                lda     RS
                ldx     RS + 1
                jmp     SETINT
OLENGTH:        lda     #0
                jsr     MEMARG
                lda     RL
                ldx     RL + 1
                jmp     SETINT

; Read RL bytes of the open file to RS.  C set, with ProDOS error A, if
; it can't.  (None: nothing to read, and C clear.)
RDBLK:          jsr     RWBLK
                beq     @rts            ; (C clear from RWBLK)
                jmp     READBUF
@rts:           rts
; RWBUF = RS, RWCNT = RL.  Z set if RL is 0.  C clear.
RWBLK:          lda     RS
                sta     RWBUF
                lda     RS + 1
                sta     RWBUF + 1
                lda     RL
                sta     RWCNT
                lda     RL + 1
                sta     RWCNT + 1
                ora     RWCNT
                clc
                rts

; os.write(path, s): the file is s (a text file, if it is new).
; os.write(path, s, f): the same, or f if ProDOS fails.  Gives true.
; s that isn't a string is a type error, even with a fallback (checked
; first, so that the file is left alone).
; s is viewed in a copy in R2: CREATEF's GETPATH fetches the path with
; GETARG into R1, and a string of 1 or 2 characters is kept inside the
; value itself, so a view of it in R1 would then see the path (VIEW,
; value.s).  CREATEF leaves R2 alone.  (The fix is PR #3's.)
OWRITE:         lda     #2
                sta     OBASE
                lda     #1
                jsr     GETARG          ; R1 = s
                ldx     #R1
                ldy     #R2
                jsr     MOVR            ; R2 = s
                ldx     #R2
                ldy     #SB - SA
                jsr     VIEW            ; SB, SBL = a view of s
                bcc     @str
                jmp     TYPERR          ; (not a string)
@str:           jsr     CREATEF         ; open the file, emptied
                JCS     FAIL
                lda     SB              ; write SBL bytes from SB
                sta     RWBUF
                lda     SB + 1
                sta     RWBUF + 1
                lda     SBL
                sta     RWCNT
                lda     SBL + 1
                sta     RWCNT + 1
                ora     RWCNT
                JEQ     OTRUE           ; ("": the file stays empty)
                jsr     WRITEBUF
                JCS     FAIL
                jmp     OTRUE

; os.save(path, x): the file is x as to.str would write it (to.val, or
; os.load, reads it back), with a row broken after a ", ", "; " or "{ "
; (outside strings) once it is 200 characters long, and a
; Return at the end.  None of those can end a statement, so a Return
; after one adds no ; when it is read back.
; os.save(path, x, f): the same, or f if ProDOS fails.  Gives true.
; It prints x with the ROM's PRVAL, with CSW (the Monitor's output
; hook) pointed at SAVOUT, which collects the characters in DBUF and
; writes each 256 to the file (WFLUSH).  A failed write is kept in OSERR,
; which stops further writes, and FAIL reports it at the end.  An error
; while printing (such as "too complex") goes to ERROR, whose OUTRST
; puts CSW back, as SAVCSW says where it was; the file is closed by the
; next os call.
OSAVE:          lda     #2
                sta     OBASE
                jsr     CREATEF         ; open the file, emptied
                JCS     FAIL
                lda     #1
                jsr     ARGR0           ; R0 = x
                stz     OSERR           ; (0: no write has failed)
                stz     WPOS            ; DBUF is empty,
                stz     OCOL            ; at the start of a row,
                stz     STATE           ; in code,
                stz     PREV            ; after no character
                lda     CSW             ; print into the file (ERROR puts
                sta     SAVCSW          ; CSW back, as for to.str)
                lda     CSW + 1
                sta     SAVCSW + 1
                lda     #<SAVOUT
                sta     CSW
                lda     #>SAVOUT
                sta     CSW + 1
                jsr     PRVAL           ; x, through SAVOUT
                lda     #$8D            ; and a Return
                jsr     SAVOUT
                jsr     OUTRST          ; CSW back
                lda     WPOS            ; what is left in DBUF, to the
                beq     @done           ; file
                jsr     WFLUSH
@done:          lda     OSERR           ; a write failed?
                JNE     FAIL
                jmp     OTRUE

; os.delete(path): the file is removed.
; os.delete(path, f): the same, or f if ProDOS fails.  Gives true.
ODELETE:        lda     #1
                sta     OBASE
                jsr     CLOSEALL
                jsr     GETPATH
                JCS     FAIL
                MLICALL M_DESTROY, PATHP
                JCS     FAIL
                jmp     OTRUE

; os.prefix(): the prefix, as "/VOLUME/DIR/".  os.prefix(path): set it.
; os.prefix(path, f): set it, or f if ProDOS fails.  Setting it gives
; true.  Getting it with no prefix set gives "".
OPREFIX:        lda     #1              ; (setting it: os.prefix(path, f);
                sta     OBASE           ; getting it has no fallback)
                lda     NARGS
                bne     @set
                MLICALL M_GETPFX, PATHP ; PATH = the prefix (a length,
                JCS     FAIL            ; then the characters)
                stz     OSERR
                lda     #<(PATH + 1)    ; R0 = it, as a string
                sta     SA
                lda     #>(PATH + 1)
                sta     SA + 1
                lda     PATH
                sta     SAL
                stz     SAL + 1
                jmp     MKSTR
@set:           jsr     GETPATH
                JCS     FAIL
                MLICALL M_SETPFX, PATHP
                JCS     FAIL
                jmp     OTRUE

; os.error(): the last os function's ProDOS error, or 0.
OERROR:         lda     OSERR
                ldx     #0
                jmp     SETINT          ; R0 = the integer A (low), X

; os.quit(): leave the language, back to ProDOS.
; (QUIT doesn't come back: ProDOS runs its launcher.)
OQUIT:          jsr     CLOSEALL
                MLICALL M_QUIT, QUITP

; os.cat(): a list of the names of the files in the prefix's directory.
; os.cat(f): the same, or f if ProDOS fails (so OBASE is 0).
; Subdirectories are listed too, as names; deleted entries and the
; directory's own header are not.  The directory is read as a file, a
; 512-byte block at a time into DBUF: each block starts with 4 bytes of
; links to the blocks before and after it, then its entries.  In the
; first block the first entry is the directory's header, which gives the
; size of an entry (at $1F in it) and how many fit in a block, the
; header included (at $20).  Each entry starts with a byte whose high
; nibble is the storage type (0: deleted, $E or $F: a header) and whose
; low nibble is the name's length; the name follows.  The list is kept
; on the value stack while it is built, where the collector sees it (and
; moves it), and PEEK fetches it again for each name.  The read that
; fails at the end of the directory ends the list; any other failed read
; does too, without an error.
OCAT:           stz     OBASE
                jsr     CLOSEALL
                MLICALL M_GETPFX, PATHP ; PATH = the prefix: open it
                JCS     FAIL
                jsr     OPENF
                JCS     FAIL
                stz     CNT
                stz     CNT + 1
                jsr     NEWLIST         ; R0 = a new, empty list
                jsr     PUSH            ; (where the collector sees it)
                lda     #<DBUF          ; read 512 bytes into DBUF at a
                sta     RWBUF           ; time
                lda     #>DBUF
                sta     RWBUF + 1
                stz     RWCNT
                lda     #>512
                sta     RWCNT + 1
@block:         jsr     READBUF
                bcs     @end            ; (the end of the directory)
                lda     DBUF + 4 + $1F  ; (the header's entry length and
                ldx     EPB             ; entries per block, from the
                bne     @entries        ; first block)
                sta     ELEN            ; (EPB is 0 only before the first
                lda     DBUF + 4 + $20  ; block: @end clears it for the
                sta     EPB             ; next call)
@entries:       lda     EPB             ; EP = the block's first entry,
                sta     ECNT            ; ECNT entries to look at
                lda     #<(DBUF + 4)
                sta     EP
                lda     #>(DBUF + 4)
                sta     EP + 1
@entry:         lda     (EP)            ; in use, and not a header?
                and     #$F0            ; (the storage type)
                beq     @next           ; 0: deleted, or never used
                cmp     #$E0
                bcs     @next           ; $E, $F: a header
                lda     (EP)
                and     #$0F
                sta     SAL             ; SA, SAL = a view of the name
                stz     SAL + 1
                lda     EP
                inc     a
                sta     SA
                lda     EP + 1          ; (C is clear from the BCS; the
                adc     #0              ; INC can't wrap, as no entry
                sta     SA + 1          ; starts at $xxFF)
                jsr     MKSTR           ; the name
                ldx     #R0
                ldy     #R2
                jsr     MOVR            ; (to R2, while R0 is the list)
                jsr     PEEK            ; and the list
                jsr     LISTINFO        ; (OBJ, LEN: it, its length)
                jsr     R2TOR0
                jsr     APPEND          ; the name at the list's end
@next:          lda     EP              ; EP += the entry length
                clc
                adc     ELEN
                sta     EP
                bcc     @1
                inc     EP + 1
@1:             dec     ECNT
                bne     @entry
                bra     @block          ; the block is done: the next
@end:           stz     EPB
                jsr     CLOSEALL
                stz     OSERR
                jmp     POP             ; R0 = the list, off the stack

; ---------------------------------------------------------------------------
; Memory blocks.
;
; A block is fixed memory outside the heap that a value stands for: a
; heap object of type TG_MEM (defs.s), 7 bytes, the header and then the
; memory's start and length (2 bytes each).  The object moves, as any
; does, but the memory doesn't; while the object is live, the memory is
; the block's, and no other block or heap object may be there.  gr.page
; and os.bload make blocks.
;
; A block may be in $0300-$033F (page 3's free bytes), or in the hi-res
; pages $2000-$5FFF, which are otherwise the heap's second region.  The
; region is one run of whole pages, H2LO up to H2HI, holding no block;
; a block takes whole pages from it (two blocks can't share a page).
; USED marks each page a block has.  After each collection (MEMHOOK, the
; collector's hook) the live blocks are found again, by walking the
; heap, and the region grows back over pages they gave up: up to the
; next block, or, if the region holds no objects, to the longest run of
; free pages (RECALC).  The region's objects stay where they are
; otherwise: they are never moved out of a block's way, so a block over
; them can't be had.
;
; The heap's objects are all live after a collection, end to end.

; Make a block at RS for RL bytes: R0 = it, with C clear; or C set, with
; A = E_INUSE, if that memory can't be had.
; The object is made first, in R2 (a root) while the collector runs, so
; that its memory is free if any is: a block that is no longer kept goes
; at a collection.  Then the pages must be free, and the region must hold
; no objects in them (its objects are H2LO up to HEAPNX2).  Uses MP.
MKFAIL:         lda     #E_INUSE        ; (for branches)
                sec
                rts
MKBLOCK:        ldx     #0
                jsr     PAGES           ; RSP, REP: its pages
                bcs     MKFAIL           ; (past $FFFF)
                lda     RSP
                cmp     #3
                bne     @hires
                lda     RL + 1          ; in page 3: RS + RL <= $0340
                bne     MKFAIL
                lda     RS
                clc
                adc     RL
                bcs     MKFAIL
                cmp     #$41
                bcs     MKFAIL
                bra     @make
@hires:         cmp     #$20            ; or in $2000-$5FFF
                bcc     MKFAIL
                lda     REP
                cmp     #$61
                bcs     MKFAIL
@make:          lda     #7              ; the object: start and length 0
                sta     T0              ; until it has its memory (a block
                stz     T1              ; of no pages)
                lda     #TG_MEM
                jsr     ALLOCR0
                ldx     #R0
                ldy     #R2
                jsr     MOVR            ; R2 = it
                jsr     COLLECT         ; (MEMHOOK: USED and the region)
                ldx     RSP
@used:          cpx     REP             ; the pages: no block's
                bcs     @objs
                lda     USED,x
                bne     @fail
                inx
                bra     @used
@objs:          lda     HEAPNX2         ; nor the region's objects': their
                cmp     #1              ; pages, H2LO up to HEAPNX2
                lda     HEAPNX2 + 1     ; rounded up (CMP #1: C set if
                adc     #0              ; the low byte isn't 0)
                cmp     H2LO
                beq     @take           ; (none)
                cmp     RSP             ; below the block's pages?
                beq     @take
                bcc     @take
                lda     H2LO            ; or above them?
                cmp     REP
                bcc     @fail
@take:          ldx     RSP             ; the pages are the block's
@mark:          cpx     REP
                bcs     @marked
                lda     #1
                sta     USED,x
                inx
                bra     @mark
@marked:        lda     #1
                sta     MANY
                jsr     RECALC          ; (the region gives them up)
                lda     R2 + 1          ; the start and length into the
                sta     MP              ; object
                lda     R2 + 2
                sta     MP + 1
                ldy     #HDRLEN
                ldx     #0
@fill:          lda     RS,x
                sta     (MP),y
                iny
                inx
                cpx     #4
                bne     @fill
                jsr     R2TOR0          ; R0 = it
                clc
                rts
@fail:          lda     #E_INUSE
                sec
                rts

; The pages of the memory at RS + X for RL + X bytes: RSP + X the first,
; REP + X the one after the last (the end rounded up).  C set if the end
; is past $FFFF.  (X is 0 for MKBLOCK's, 6 for MEMHOOK's.)
PAGES:          lda     RS + 1,x
                sta     RSP,x
                lda     RS,x
                clc
                adc     RL,x
                tay                     ; (the end's low byte)
                lda     RS + 1,x
                adc     RL + 1,x
                bcs     @rts
                cpy     #1              ; C set if the low byte isn't 0
                adc     #0
                sta     REP,x
@rts:           rts

; The collector's hook (GCHOOK, defs.s): after a collection, mark the
; pages of the blocks that are live (if any may be), then let the hi-res
; region grow over the rest (RECALC).  Keeps T0-T3, as COLLECT must.
; Uses MP.  MANY is 0 once a walk has found no block, until one is
; made: the heap isn't walked when there can't be any.
MEMHOOK:        lda     MANY
                beq     RECALC
                stz     MANY
                ldx     #NPAGES - 1     ; no page is a block's
                lda     #0
@clear:         sta     USED,x
                dex
                bpl     @clear
                lda     #<HEAPLO        ; walk the main region,
                sta     MP
                lda     #>HEAPLO
                sta     MP + 1
                ldx     #HEAPNX
                jsr     WALKR
                stz     MP              ; then the hi-res one
                lda     H2LO
                sta     MP + 1
                ldx     #HEAPNX2
                jsr     WALKR
; The hi-res region: if it holds objects, it stays where it is and ends
; at the next block's page, or at $6000; if it holds none, it becomes the
; longest run of pages that no block has (none at all: it is empty, at
; $6000).
RECALC:         lda     HEAPNX2         ; objects in it?
                bne     @objs
                lda     HEAPNX2 + 1
                cmp     H2LO
                bne     @objs
                stz     GLEN            ; none: GBEST, GLEN = the longest
                lda     #$60            ; run so far
                sta     GBEST
                ldx     #$20
@scan:          cpx     #$60
                bcs     @set
                lda     USED,x
                beq     @run
                inx
                bra     @scan
@run:           stx     GRUN            ; a run starts at X
@runx:          inx
                cpx     #$60
                bcs     @end
                lda     USED,x
                beq     @runx
@end:           txa                     ; its length
                sec
                sbc     GRUN
                cmp     GLEN
                bcc     @scan           ; (no longer)
                beq     @scan
                sta     GLEN
                lda     GRUN
                sta     GBEST
                bra     @scan
@set:           lda     GBEST           ; the region: empty, there
                sta     H2LO
                sta     HEAPNX2 + 1     ; (HEAPNX2's low byte is 0)
                clc
                adc     GLEN
                sta     H2HI
                rts
@objs:          ldx     H2LO            ; objects: up to the next block
@up:            cpx     #$60
                bcs     @hi
                lda     USED,x
                bne     @hi
                inx
                bra     @up
@hi:            stx     H2HI
                rts

; Walk the heap from MP up to the end pointer at zero-page X (HEAPNX or
; HEAPNX2), marking each block's pages (MARKMP).
WALKR:
@loop:          lda     MP              ; at the end?
                cmp     0,x
                lda     MP + 1
                sbc     1,x
                bcs     @rts
                lda     (MP)
                cmp     #TG_MEM
                bne     @next
                phx
                jsr     MARKMP
                plx
@next:          ldy     #1              ; MP += the object's size
                lda     (MP),y
                clc
                adc     MP
                pha
                iny
                lda     (MP),y
                adc     MP + 1
                sta     MP + 1
                pla
                sta     MP
                bra     @loop
@rts:           rts

; Mark the pages of the block object at MP as used, and MANY.
MARKMP:         ldx     #6              ; (MEMHOOK's RS, RL)
                jsr     MEMCP
                ldx     #6
                jsr     PAGES
                ldx     RSP + 6
@mark:          cpx     REP + 6
                bcs     @done
                lda     #1
                sta     USED,x
                inx
                bra     @mark
@done:          lda     #1
                sta     MANY
                rts

; RS + X, RL + X = the start and length in the block object at MP.
MEMCP:          ldy     #HDRLEN
@copy:          lda     (MP),y
                sta     RS,x
                inx
                iny
                cpy     #HDRLEN + 4
                bne     @copy
                rts

; R0, a block: RS, RL = its start and length, and C clear (MP the
; object).  C set if R0 isn't a block.
MEMR0:          lda     R0
                cmp     #TG_MEM
                bne     @no
                lda     R0 + 1
                sta     MP
                lda     R0 + 2
                sta     MP + 1
                ldx     #0
                jsr     MEMCP
                clc
                rts
@no:            sec
                rts

; Argument A, a block: R0 = it, and RS, RL its start and length.  A type
; error if it isn't one.
MEMARG:         jsr     ARGR0
                jsr     MEMR0
                bcs     @type
                rts
@type:          jmp     TYPERR

; s.indexOf(t), through SIDXHK (defs.s; the ROM's METHTAB names it):
; where t first appears in s, or -1.  A type error if t
; isn't a string.  At each position of s (the view SA), the next SBL
; characters are compared with t (SB), saving both views in SAVEV
; around STRCMP, which uses them up.
SINDEXOF:       jsr     GETARG0
                ldx     #R1
                ldy     #SB - SA
                jsr     VIEW
                bcs     @type
                stz     IDX
                stz     IDX + 1
@try:           lda     SAL             ; is what's left of s long enough?
                cmp     SBL
                lda     SAL + 1
                sbc     SBL + 1
                bcc     @none
                ldx     #7              ; does it start with t?
@save:          lda     SA,x            ; (SA, SAL, SB and SBL)
                sta     SAVEV,x
                dex
                bpl     @save
                lda     SBL             ; compare only t's length of s
                sta     SAL
                lda     SBL + 1
                sta     SAL + 1
                jsr     STRCMP
                tay                     ; (0: they matched)
                ldx     #7
@restore:       lda     SAVEV,x
                sta     SA,x
                dex
                bpl     @restore
                tya
                beq     @found
                ldx     #0              ; no: one character on
                jsr     GETCH
                inc     IDX
                bne     @try
                inc     IDX + 1
                bra     @try
@none:          jmp     MINUS1
@found:         jmp     RETIDX
@type:          jmp     TYPERR

; The printer's hook (PRHOOK, defs.s): print the block in R0 as
; <length bytes at start>, in decimal; anything else is a function.
PRMEM:          jsr     MEMR0
                bcc     @mem
                jmp     PRFN
@mem:           lda     #'<'
                jsr     PRCH
                lda     RL
                ldx     RL + 1
                jsr     PRNUM
                lda     #<BYTESAT
                ldy     #>BYTESAT
                jsr     STROUT
                lda     RS
                ldx     RS + 1
                jsr     PRNUM
                lda     #'>'
                jmp     PRCH
BYTESAT:        .byte   " bytes at ", 0

; Print A (low), X (high), 0-65535, in decimal.
PRNUM:          stz     IV              ; IV = it as an integer value (tag
                sta     IV + 1          ; 0, low, high), then as decimal
                stx     IV + 2          ; text (FOUT), printed
                ldx     #IV
                jsr     INT2FAC
                jmp     LFOUT

; ---------------------------------------------------------------------------
; Helpers.  Those that call ProDOS return C set, with the ProDOS error in
; A, if it failed, for the handler to pass to FAIL.

; Read the file named by argument 0 into R0, as a string.  C set, with
; ProDOS error A, if it can't.
; A file of 255 bytes or fewer is read into IN (the input buffer, free
; while a line runs) and copied into a string by MKSTR; a longer one is
; read straight into a new heap string (NEWSTR).  A file of 64K or more is
; a "string too long" error (LONGERR), even with a fallback.  The file is
; closed on success; on a failure FAIL closes it.
READF:          jsr     CLOSEALL
                jsr     GETPATH
                bcs     @rts
                jsr     OPENF
                bcs     @rts
                MLICALL M_GETEOF, EOFP  ; EOF = the file's length
                bcs     @rts
                lda     EOF + 2
                bne     @long           ; (64K or more)
                lda     EOF             ; read all of it: RWCNT and CNT
                sta     RWCNT           ; = the length
                sta     CNT
                lda     EOF + 1
                sta     RWCNT + 1
                sta     CNT + 1
                bne     @heap           ; (256 or more)
                lda     CNT             ; 255 or fewer: into IN, then a
                sta     SAL             ; string
                stz     SAL + 1
                beq     @in             ; (nothing to read)
                lda     #<IN
                sta     RWBUF
                lda     #>IN
                sta     RWBUF + 1
                jsr     READBUF
                bcs     @rts
@in:            stz     SA              ; SA = IN (its low byte is 0)
                lda     #>IN
                sta     SA + 1
                jsr     MKSTR           ; R0 = the string
                bra     @done
@heap:          jsr     NEWSTR          ; more: straight into a new string
                                        ; (PTR1: the object, PTR2: where
                                        ; its CNT characters go)
                lda     (PTR1)          ; R0 = it, with the tag its header
                jsr     SETR0           ; has (a long or short string)
                lda     PTR2
                sta     RWBUF
                lda     PTR2 + 1
                sta     RWBUF + 1
                jsr     READBUF
                bcs     @rts
@done:          jsr     CLOSEALL
                clc
@rts:           rts
@long:          jsr     CLOSEALL
                jmp     LONGERR

; Argument 0, a string, as a ProDOS pathname in PATH (in capitals).  C
; set, with ProDOS error A, if it is too long.
; (GETPATHA: argument A.)
; A path that isn't a string is a type error.  PATH is a length, then
; up to 64 characters (ProDOS's limit), with the high bit clear and
; small letters made capitals, since ProDOS wants capitals.  Anything
; else ProDOS doesn't accept it reports itself (bad path name).
; Leaves R0 and SA the path, and R1 too (GETARG).
GETPATH:        lda     #0
GETPATHA:       jsr     ARGR0           ; R0, SA = the argument
                jsr     R0STR
                bcc     @str
                jmp     TYPERR
@str:           lda     SAL + 1
                bne     @bad            ; (256 or more)
                lda     SAL
                cmp     #65
                bcs     @bad            ; (65 or more)
                sta     PATH
                ldy     #0
@char:          cpy     SAL
                beq     @ok
                lda     (SA),y
                and     #$7F
                cmp     #'a'
                bcc     @put
                cmp     #'z' + 1
                bcs     @put
                and     #$DF            ; (a small letter: a capital)
@put:           sta     PATH + 1,y
                iny
                bra     @char
@ok:            clc
                rts
@bad:           lda     #E_BADPATH
                sec
                rts

; Create the file named by argument 0 (as a text file) if it isn't there,
; open it and empty it.  C set, with ProDOS error A, if it can't.
; A file that is there keeps its type.
CREATEF:        jsr     CLOSEALL
                jsr     GETPATH
                bcs     @rts
                MLICALL M_CREATE, CREATEP
                bcc     @open
                cmp     #E_DUP          ; (it is there: use it)
                sec                     ; (keeps Z, for the BNE)
                bne     @rts
@open:          jsr     OPENF
                bcs     @rts
                stz     EOF             ; its length = 0
                stz     EOF + 1
                stz     EOF + 2
                MLICALL M_SETEOF, EOFP
@rts:           rts

; Open PATH.  C set, with ProDOS error A, if it can't.
; Its reference number goes in the parameters of READ, WRITE and the EOF
; calls.  ProDOS keeps the file's buffer at FBUF.
OPENF:          MLICALL M_OPEN, OPENP
                bcs     @rts
                lda     OPENREF
                sta     RWREF
                sta     EOFREF
@rts:           rts

; Read RWCNT bytes of the open file to RWBUF.  C set, with ProDOS error
; A, if it can't (at the file's end too).
READBUF:        MLICALL M_READ, RWP
                rts

; Write RWCNT bytes from RWBUF to the open file.  C set, with ProDOS
; error A, if it can't.
WRITEBUF:       MLICALL M_WRITE, RWP
                rts

; Close every open file.
; (Reference number 0: all of them.  With none open this does nothing,
; and it can't fail in a way that matters.)
CLOSEALL:       MLICALL M_CLOSE, CLOSEP
                rts

; os.save's output routine (CSW): A, into DBUF, and the file when that is
; full.  Keeps A, X and Y.
; It follows what it prints, to know where a row may be broken: STATE is
; 0 in code, 1 in a string, 2 just after a \ in a string (the next
; character is escaped, so a " there doesn't end the string).  OCOL
; counts the row's characters (up to 255), and PREV is the last character.  In code, a
; space after a ",", ";" or "{" becomes a Return once the row is 200
; characters long: none of those can end a statement, so the parser
; reads the rows back as one (and to.val can't read a row of 256
; characters or more, which a function's code could easily make).
SAVOUT:         pha
                phx
                phy
                and     #$7F            ; (as it goes in the file)
                cmp     #$0D
                bne     @notcr
                stz     OCOL            ; a Return: a new row
                bra     @put
@notcr:         inc     OCOL
                bne     @1
                dec     OCOL             ; (stays at 255)
@1:             ldx     STATE           ; 0, 1 or 2: @code, @str or
                beq     @code           ; @esc
                dex
                beq     @str
@esc:           dec     STATE           ; back in the string
                bra     @put
@str:           cmp     #'\'
                bne     @strend
                inc     STATE           ; an escape: skip the next
                bra     @put
@strend:        cmp     #'"'
                bne     @put
                stz     STATE           ; the string ends
                bra     @put
@code:          cmp     #'"'
                bne     @space
                inc     STATE           ; a string starts
                bra     @put
@space:         cmp     #' '            ; ", " in a long row: ",", Return
                bne     @put            ; (and "; " and "{ ", as a
                ldx     PREV            ; function's code may have no
                cpx     #','            ; ", " for long)
                beq     @long
                cpx     #';'
                beq     @long
                cpx     #'{'
                bne     @put
@long:
                ldx     OCOL
                cpx     #200
                bcc     @put            ; (not long yet: the space)
                lda     #$0D            ; the Return in place of the
                stz     OCOL            ; space, and a new row
@put:           sta     PREV
                ldx     WPOS            ; the character into DBUF
                sta     DBUF,x
                inx
                stx     WPOS
                bne     @done
                jsr     WFLUSH          ; 256 bytes
@done:          ply
                plx
                pla
                rts

; Write the WPOS bytes in DBUF (256 if WPOS is 0) to the file, unless a
; write has failed already.
; WPOS becomes 0.  A failed write's error goes in OSERR, for OSAVE.
WFLUSH:         lda     WPOS            ; RWCNT = WPOS, or 256 for 0
                sta     RWCNT
                stz     RWCNT + 1
                bne     @1
                inc     RWCNT + 1
@1:             stz     WPOS
                lda     #<DBUF
                sta     RWBUF
                lda     #>DBUF
                sta     RWBUF + 1
                lda     OSERR
                bne     @rts            ; (a write has failed: no more)
                jsr     WRITEBUF
                bcc     @rts
                sta     OSERR
@rts:           rts

; ---------------------------------------------------------------------------
; Data.

OSERR:          .byte   0               ; the last error (os.error)
OBASE:          .byte   0               ; the fallback's argument (FAIL)
WPOS:           .byte   0               ; os.save: bytes in DBUF,
OCOL:           .byte   0               ; the row's length so far,
STATE:          .byte   0               ; 0 code, 1 string, 2 escape,
PREV:           .byte   0               ; and the last character
ELEN:           .byte   0               ; os.cat: a directory's entry
EPB:            .byte   0               ; length and entries per block,
ECNT:           .byte   0               ; and entries left in the block
; A block's start (2 bytes), length (2), first page and the page after its
; last: MKBLOCK's at RS, MEMHOOK's at RS + 6 (PAGES).
RS:             .word   0
RL:             .word   0
RSP:            .byte   0
REP:            .byte   0
                .res    6
MANY:           .byte   0               ; there may be blocks (MEMHOOK)
GBEST:          .byte   0               ; RECALC: the longest run of free
GLEN:           .byte   0               ; pages so far, its length,
GRUN:           .byte   0               ; and the run being looked at
NPAGES          = $60
USED:           .res    NPAGES          ; nonzero: page X is a block's

; The MLI calls' parameter lists, each starting with its number of
; parameters.
OPENP:          .byte   3               ; OPEN: the path, the buffer,
                .word   PATH, FBUF
OPENREF:        .byte   0               ; and the reference number it gives
RWP:            .byte   4               ; READ and WRITE
RWREF:          .byte   0               ; the file,
RWBUF:          .word   0               ; where the data is,
RWCNT:          .word   0               ; how many bytes,
                .word   0               ; and how many were moved
CLOSEP:         .byte   1, 0            ; (0: all files)
EOFP:           .byte   2               ; GET_EOF and SET_EOF
EOFREF:         .byte   0               ; the file,
EOF:            .byte   0, 0, 0         ; and its length (3 bytes)
CREATEP:        .byte   7
                .word   PATH
                .byte   $C3, $04        ; access, type (text)
                                        ; ($C3: it may be destroyed,
                                        ; renamed, written and read)
                .word   0               ; aux type
                .byte   1               ; storage type
                                        ; (1: a standard file)
                .word   0, 0            ; date and time (ProDOS's clock)
BINP:           .byte   7               ; CREATE, for os.bsave
                .word   PATH
                .byte   $C3, $06        ; access, type (binary)
BINAUX:         .word   0               ; aux type: the address
                .byte   1               ; storage type
                .word   0, 0            ; date and time
INFOP:          .byte   10              ; GET_FILE_INFO, for os.bload
                .word   PATH
                .byte   0               ; access,
INFOTYPE:       .byte   0               ; type,
INFOAUX:        .word   0               ; aux type,
                .byte   0               ; storage type,
                .word   0               ; blocks used,
                .word   0, 0, 0, 0      ; and dates and times
PATHP:          .byte   1               ; DESTROY, SET_ and GET_PREFIX
                .word   PATH
QUITP:          .byte   4, 0            ; QUIT: the standard quit,
                .word   0               ; with nothing else
                .byte   0
                .word   0
PATH:           .res    65              ; a length, then the characters

        .include "gr.s"
        .include "math.s"

RESEND:
RESLEN          = RESEND - RUN
                .assert RESEND <= RUNEND, error, "the resident part is too big"
