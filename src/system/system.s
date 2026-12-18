; EDEN.SYSTEM: the os and gr packages and more of math, loaded by ProDOS
; (docs/implementation.md, "ProDOS"), for the language ROM it was built with.
;
; ProDOS loads this at $2000 and runs it.  It copies its resident part to
; RUN, below the ProDOS global page, and starts the language (COLDOS) with
; its own package tables (PKGRAM, page 3): os, gr and math here, the rest
; the ROM's.  It lowers the value stack below its memory (VSTOPH), and keeps
; the heap off hi-res page 1, for gr (H2LO).  Its pages aren't marked in
; ProDOS's memory map: ProDOS refuses buffers in marked pages.
;
; Memory, from the top of the heap's main region:
;   DBUF  $A900-$AAFF  a directory block (os.cat), os.save's output, or
;                      a shape (gr.draw)
;   FBUF  $AB00-$AEFF  ProDOS's buffer for the open file
;   RUN   $AF00-$BEFF  the resident code
; Below DBUF, the heap grows up from $6000 and the value stack down from
; $A900 (VSTOPH = $A9); hi-res page 2 ($4000-$5FFF) is the heap's second
; region (H2LO = $40), and page 1 ($2000-$3FFF), where this loader runs,
; is gr's once the language has started.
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

DBUF    = $A900
FBUF    = $AB00
RUN     = $AF00
RUNEND  = $BF00                         ; (ProDOS's global page)

; MLI call numbers
M_QUIT     = $65
M_CREATE   = $C0
M_DESTROY  = $C1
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
; RUN with the Monitor's MOVE, put this file's package tables, H2LO and
; VSTOPH in PKGRAM, make the hi-res colour white, and start the language
; at COLDOS, COLD after the point where COLD copies the ROM's tables.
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
                ldx     #PKGLEN - 1     ; the package tables, H2LO and
@tab:           lda     PKGINIT,x       ; VSTOPH
                sta     PKGRAM,x
                dex
                bpl     @tab
                lda     #$7F            ; gr.hcolor(3)
                sta     z:HCOLOR        ; (white: COLRTAB's entry 3)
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

; For PKGRAM (defs.s): the tables, gr to con, then the first page of the
; heap's hi-res region (page 2: gr has page 1) and the value stack's top.
; (The order is that of the packages' constants, C_GR to C_CON; to, hw
; and con are the ROM's own tables.  The value stack's top is DBUF's
; page, $A9: everything from DBUF up is this file's or ProDOS's.)
PKGINIT:        .word   GRTAB, OSTAB, MATHTAB2, TOTAB, HWTAB, CONTAB
                .byte   $40, >DBUF
PKGLEN          = * - PKGINIT
                .assert PKGLEN = VSTOPH + 1 - PKGRAM, error, "PKGRAM"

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
OSTAB:          .byte   4, "read", 1, 2
                .word   OREAD
                .byte   5, "write", 2, 3
                .word   OWRITE
                .byte   4, "save", 2, 3
                .word   OSAVE
                .byte   4, "load", 1, 2
                .word   OLOAD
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
@num:           ldx     #0              ; none: "ProDOS 82"
@pro:           lda     PROMSG,x
                beq     @n
                jsr     PRCH
                inx
                bra     @pro
@n:             stz     IV              ; IV = the error as an integer
                lda     OSERR           ; value (tag 0, low, high), then
                sta     IV + 1          ; as decimal text (FOUT) printed
                stz     IV + 2
                ldx     #IV
                jsr     INT2FAC
                jsr     FOUT            ; (A, Y: the text)
                jsr     STROUT
@end:           ldx     #ERRDUP + 1     ; " error", and on as ERROR does
                jsr     PRMSG           ; (the message after the last
                                        ; error's, MSGERROR in main.s,
                                        ; is " error" and a Return)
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

; os.write(path, s): the file is s (a text file, if it is new).
; os.write(path, s, f): the same, or f if ProDOS fails.  Gives true.
; s that isn't a string is a type error, even with a fallback (checked
; first, so that the file is left alone).
; The view of s is made again after CREATEF, whose GETPATH fetches the
; path with GETARG, into R1: a string of 1 or 2 characters is kept
; inside the value itself, so its view points into R1 (VIEW, value.s).
OWRITE:         lda     #2
                sta     OBASE
                jsr     @view           ; a string?
                bcc     @str
                jmp     TYPERR          ; (not a string)
@str:           jsr     CREATEF         ; open the file, emptied
                JCS     FAIL
                jsr     @view           ; (R1 is the path now: again)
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
; SB, SBL = a view of s, from R1 (SA is for the path, GETPATH).  C set
; if s isn't a string.
@view:          lda     #1
                jsr     GETARG          ; R1 = s
                ldx     #R1
                ldy     #SB - SA
                jmp     VIEW

; os.save(path, x): the file is x as to.str would write it (to.val, or
; os.load, reads it back), with a row broken after a ", ", "; " or "{ "
; (outside strings and comments) once it is 200 characters long, and a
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
; A path that isn't a string is a type error (STRARG0).  PATH is a length,
; then up to 64 characters (ProDOS's limit), with the high bit clear and
; small letters made capitals, since ProDOS wants capitals.  Anything
; else ProDOS doesn't accept it reports itself (bad path name).
; Leaves R0 and SA the path (STRARG0), and R1 too (GETARG).
GETPATH:        jsr     STRARG0         ; R0, SA = argument 0
                lda     SAL + 1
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
; character is escaped, so a " there doesn't end the string), and 3 in a
; // comment (which ends at the row's end).  OCOL counts the row's
; characters (up to 255), and PREV is the last character.  In code, a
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
                ldx     STATE           ; (a comment ends here)
                cpx     #3
                bne     @put
                stz     STATE
                bra     @put
@notcr:         inc     OCOL
                bne     @1
                dec     OCOL             ; (stays at 255)
@1:             ldx     STATE           ; 0, 1, 2 or 3: @code, @str,
                beq     @code           ; @esc or the comment
                dex
                beq     @str
                dex
                beq     @esc
                bra     @put            ; (in a comment)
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
                bne     @slash
                inc     STATE           ; a string starts
                bra     @put
@slash:         cmp     #'/'
                bne     @space
                cmp     PREV            ; (a second /)
                bne     @put
                ldx     #3              ; a comment, to the end of the row
                stx     STATE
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
                                        ; 3 comment,
PREV:           .byte   0               ; and the last character
ELEN:           .byte   0               ; os.cat: a directory's entry
EPB:            .byte   0               ; length and entries per block,
ECNT:           .byte   0               ; and entries left in the block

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
