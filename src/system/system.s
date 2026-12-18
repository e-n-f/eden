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
;
; and below the heap, HGR1 ($2000-$3FFF), hi-res page 1, for gr and for
; os.bsave_hgr and os.bload_hgr: the heap's hi-res region starts above
; it (H2LO).
;
; Each os function closes any file left open (by an error) first, and
; opens, uses and closes its file within the call.  A failure gives null,
; and os.error() the ProDOS error number (0 after a success).

        .setcpu "65C02"
        .include "edasm.inc"
        .include "zp.s"
        .include "defs.s"
        .include "rom.inc"

MLI     = $BF00                         ; ProDOS's entry point
EP      = $C7                           ; os.cat: an entry in DBUF

HGR1    = $2000                         ; hi-res page 1, and its length
HGRLEN  = $2000
DBUF    = $A900
FBUF    = $AB00
RUN     = $AF00
RUNEND  = $BF00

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
E_BADBUF   = $56                        ; bad buffer address

.macro  JCS     addr                    ; long branches
        bcc     :+
        jmp     addr
:
.endmacro
.macro  JEQ     addr
        bne     :+
        jmp     addr
:
.endmacro

.macro  MLICALL cmd, parms
        jsr     MLI
        .byte   cmd
        .word   parms
.endmacro

        .segment "CODE"
        .org    $2000

; ---------------------------------------------------------------------------
; The loader.

LOADER:          bit     $C082           ; (the ROM)
                lda     $E001           ; the ROM this was built for?
                cmp     #<COLD
                bne     WRONG
                lda     $E002
                cmp     #>COLD
                bne     WRONG
                lda     #<RESSRC        ; the resident part, to RUN
                sta     A1L
                lda     #>RESSRC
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
                sta     z:HCOLOR
                jmp     COLDOS

WRONG:          ldx     #0
@msg:           lda     WRONGMSG,x
                beq     @quit
                ora     #$80
                jsr     COUT
                inx
                bne     @msg
@quit:          MLICALL M_QUIT, QUITP0
QUITP0:         .byte   4, 0, 0, 0, 0, 0, 0

WRONGMSG:       .byte   $0D, "EDEN.SYSTEM WAS BUILT FOR ANOTHER ROM", $0D, 0

; For PKGRAM (defs.s): the tables, gr to con, then the first page of the
; heap's hi-res region (page 2: gr has page 1) and the value stack's top.
PKGINIT:        .word   GRTAB, OSTAB, MATHTAB2, TOTAB, HWTAB, CONTAB
                .byte   >(HGR1 + HGRLEN), >DBUF
PKGLEN          = * - PKGINIT
                .assert PKGLEN = VSTOPH + 1 - PKGRAM, error, "PKGRAM"
                .assert <HGRLEN = 0, error, "H2LO: hi-res page 1 is whole pages"

RESSRC:

; ---------------------------------------------------------------------------
; The resident part.

        .org    RUN

; os's table, as the ROM's package tables are (pkgs.s): name length,
; name, fewest and most arguments, handler.
; Each function that can fail takes one more argument, the fallback, to
; give in place of an error (FAIL).
OSTAB:          .byte   4, "read", 1, 2
                .word   OREAD
                .byte   5, "write", 2, 3
                .word   OWRITE
                .byte   4, "save", 2, 3
                .word   OSAVE
                .byte   4, "load", 1, 2
                .word   OLOAD
                .byte   9, "bsave_hgr", 1, 2
                .word   OBSAVE
                .byte   9, "bload_hgr", 1, 2
                .word   OBLOAD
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
                .byte   0

; os.bsave_hgr(path): the file is hi-res page 1, as BSAVE path,A$2000,L$2000
; (a BIN file, with $2000 as its address).
OBSAVE:         jsr     BPRE
                ldx     #$06            ; BIN
                ldy     #>HGR1
                jsr     CREATEX
                bcs     FAIL
                jsr     WRITEBUF
                bra     BEND

; os.bload_hgr(path): the file into hi-res page 1 (at most $2000 bytes), as
; BLOAD path,A$2000, but only if the heap is off that page: if it isn't
; gr's, a failure, "bad buffer address".
OBLOAD:         jsr     BPRE
                lda     H2LO
                cmp     #>(HGR1 + HGRLEN)
                lda     #E_BADBUF
                bcc     FAIL
                jsr     OPENARG
                bcs     FAIL
                jsr     READBUF
BEND:           bcs     FAIL            ; (on to OTRUE)

; Success: true.
OTRUE:          stz     OSERR
                jsr     CLOSEALL
                lda     #C_TRUE
                jmp     ECONST

; Failure, with ProDOS error A: the fallback, argument OBASE, if there
; is one; otherwise an error, with a message for the error (OSMSGS).
FAIL:           sta     OSERR
                jsr     CLOSEALL
                lda     OBASE
                cmp     NARGS
                bcs     @error
                jsr     GETARG          ; R0 = the fallback
                jmp     R1TOR0
@error:         jsr     OUTRST          ; as ERROR does
                lda     CH
                beq     @col0
                jsr     CROUT
@col0:          lda     #'?'
                jsr     PRCH
                ldx     #0
@find:          lda     OSMSGS,x        ; the error's message
                beq     @num
                inx
                cmp     OSERR
                beq     @msg
@skip:          lda     OSMSGS,x
                inx
                tay
                bne     @skip
                bra     @find
@msg:           lda     OSMSGS,x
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
@n:             stz     IV
                lda     OSERR
                sta     IV + 1
                stz     IV + 2
                ldx     #IV
                jsr     INT2FAC
                jsr     FOUT
                jsr     STROUT
@end:           ldx     #ERRDUP + 1     ; " error", and on as ERROR does
                jsr     PRMSG
                jmp     EDERR

; os.read(path): the file's contents as a string.
OREAD:          lda     #1              ; (where the fallback would be)
                sta     OBASE
                jsr     READF
                bcs     FAIL
                stz     OSERR
                rts

; os.load(path): to.val of the file's contents.
OLOAD:          lda     #1
                sta     OBASE
                jsr     READF
                JCS     FAIL
                stz     OSERR
                lda     NARGS           ; in place of the path, for TVAL
                dec     a
                sta     T0
                asl     a
                adc     T0
                adc     #2
                tay
                ldx     #2
@arg:           lda     R0,x
                sta     (VSP),y
                dey
                dex
                bpl     @arg
                jmp     TVAL

; os.write(path, s): the file is s (a text file, if it is new).
OWRITE:         lda     #2
                sta     OBASE
                lda     #1
                jsr     GETARG
                ldx     #R1             ; (a string of 2 or fewer is in
                ldy     #R2             ; the register, and CREATEF's
                jsr     MOVR            ; GETPATH reuses R1: view it in
                ldx     #R2             ; R2, which it leaves alone)
                ldy     #SB - SA
                jsr     VIEW
                bcc     @str
                jmp     TYPERR
@str:           jsr     CREATEF
                bcs     FAILJ
                lda     SB
                sta     RWBUF
                lda     SB + 1
                sta     RWBUF + 1
                lda     SBL
                sta     RWCNT
                lda     SBL + 1
                sta     RWCNT + 1
                ora     RWCNT
                JEQ     OTRUE
                jsr     WRITEBUF
                bcs     FAILJ
                jmp     OTRUE

; os.save(path, x): the file is x as to.str would write it (to.val, or
; os.load, reads it back), with a row broken after a ", ", "; " or "{ "
; (outside strings and comments) once it is 200 characters long, and a
; Return at the end.  None of those can end a statement, so a Return
; after one adds no ; when it is read back.
OSAVE:          lda     #2
                sta     OBASE
                jsr     CREATEF
                bcs     FAILJ
                lda     #1
                jsr     ARGR0           ; R0 = x
                stz     OSERR
                stz     WPOS
                stz     OCOL
                stz     STATE
                stz     PREV
                lda     CSW             ; print into the file (ERROR puts
                sta     SAVCSW          ; CSW back, as for to.str)
                lda     CSW + 1
                sta     SAVCSW + 1
                lda     #<SAVOUT
                sta     CSW
                lda     #>SAVOUT
                sta     CSW + 1
                jsr     PRVAL
                lda     #$8D
                jsr     SAVOUT
                jsr     OUTRST
                lda     WPOS
                beq     @done
                jsr     WFLUSH
@done:          lda     OSERR
                bne     FAILJ
                jmp     OTRUE

FAILJ:          jmp     FAIL            ; (for short branches)

; os.delete(path)
ODELETE:        lda     #1
                sta     OBASE
                jsr     GETPATH
                bcs     FAILJ
                MLICALL M_DESTROY, PATHP
                bcs     FAILJ
                jmp     OTRUE

; os.prefix(): the prefix, as "/VOLUME/DIR/".  os.prefix(path): set it.
OPREFIX:        lda     #1              ; (setting it: os.prefix(path, f);
                sta     OBASE           ; getting it has no fallback)
                lda     NARGS
                bne     @set
                MLICALL M_GETPFX, PATHP
                bcs     FAILJ
                stz     OSERR
                lda     #<(PATH + 1)
                sta     SA
                lda     #>(PATH + 1)
                sta     SA + 1
                lda     PATH
                sta     SAL
                stz     SAL + 1
                jmp     MKSTR
@set:           jsr     GETPATH
                bcs     FAILJ
                MLICALL M_SETPFX, PATHP
                bcs     FAILJ
                jmp     OTRUE

; os.error(): the last os function's ProDOS error, or 0.
OERROR:         lda     OSERR
                ldx     #0
                jmp     SETINT

; os.quit(): leave the language, back to ProDOS.
OQUIT:          jsr     CLOSEALL
                MLICALL M_QUIT, QUITP

; os.cat(): a list of the names of the files in the prefix's directory.
OCAT:           stz     OBASE
                jsr     CLOSEALL
                MLICALL M_GETPFX, PATHP
                bcs     FAILJ
                jsr     OPENF
                bcs     FAILJ
                stz     CNT
                stz     CNT + 1
                jsr     NEWLIST
                jsr     PUSH            ; (where the collector sees it)
                lda     #<DBUF
                sta     RWBUF
                lda     #>DBUF
                sta     RWBUF + 1
                stz     RWCNT
                lda     #>512
                sta     RWCNT + 1
@block:         jsr     READBUF
                bcs     @end
                lda     DBUF + 4 + $1F  ; (the header's entry length and
                ldx     EPB             ; entries per block, from the
                bne     @entries        ; first block)
                sta     ELEN
                lda     DBUF + 4 + $20
                sta     EPB
@entries:       lda     EPB
                sta     ECNT
                lda     #<(DBUF + 4)
                sta     EP
                lda     #>(DBUF + 4)
                sta     EP + 1
@entry:         lda     (EP)            ; in use, and not a header?
                and     #$F0
                beq     @next
                cmp     #$E0
                bcs     @next
                lda     (EP)
                and     #$0F
                sta     SAL
                stz     SAL + 1
                lda     EP
                inc     a
                sta     SA
                lda     EP + 1
                adc     #0
                sta     SA + 1
                jsr     MKSTR           ; the name
                ldx     #R0
                ldy     #R2
                jsr     MOVR
                jsr     PEEK            ; and the list
                jsr     LISTINFO
                jsr     R2TOR0
                jsr     APPEND
@next:          lda     EP
                clc
                adc     ELEN
                sta     EP
                bcc     @1
                inc     EP + 1
@1:             dec     ECNT
                bne     @entry
                bra     @block
@end:           stz     EPB
                jsr     CLOSEALL
                stz     OSERR
                jmp     POP

; ---------------------------------------------------------------------------
; Helpers.

; Read the file named by argument 0 into R0, as a string.  C set, with
; ProDOS error A, if it can't.
READF:          jsr     OPENARG
                bcs     @rts
                MLICALL M_GETEOF, EOFP
                bcs     @rts
                lda     EOF + 2
                bne     @long
                lda     EOF
                sta     RWCNT
                sta     CNT
                lda     EOF + 1
                sta     RWCNT + 1
                sta     CNT + 1
                bne     @heap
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
@in:            stz     SA
                lda     #>IN
                sta     SA + 1
                jsr     MKSTR
                bra     @done
@heap:          jsr     NEWSTR          ; more: straight into a new string
                lda     (PTR1)
                jsr     SETR0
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

; Close any open file, then argument 0, a string, as a ProDOS pathname in
; PATH (in capitals).  C set, with ProDOS error A, if it is too long.
GETPATH:        jsr     CLOSEALL
                jsr     STRARG0
                lda     SAL + 1
                bne     @bad
                lda     SAL
                cmp     #65
                bcs     @bad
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
                and     #$DF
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
; CREATEX: the same, but a new file's type is X and its address (aux
; type) Y * 256.
CREATEF:        ldx     #$04            ; text
                ldy     #0
CREATEX:        stx     CTYPE
                sty     CAUX + 1
                jsr     GETPATH
                bcs     @rts
                MLICALL M_CREATE, CREATEP
                bcc     @open
                cmp     #E_DUP
                sec
                bne     @rts
@open:          jsr     OPENF
                bcs     @rts
                stz     EOF
                stz     EOF + 1
                stz     EOF + 2
                MLICALL M_SETEOF, EOFP
@rts:           rts

; Open the file named by argument 0 (OPENARG), or PATH.  C set, with
; ProDOS error A, if it can't.
OPENARG:        jsr     GETPATH
                bcs     ORTS
OPENF:          MLICALL M_OPEN, OPENP
                bcs     ORTS
                lda     OPENREF
                sta     RWREF
                sta     EOFREF
ORTS:           rts

READBUF:        MLICALL M_READ, RWP
                rts

WRITEBUF:       MLICALL M_WRITE, RWP
                rts

; os.bsave_hgr and os.bload_hgr: the fallback is argument 1, and the
; transfer is hi-res page 1.
BPRE:           lda     #1
                sta     OBASE
                stz     RWBUF
                stz     RWCNT
                lda     #>HGR1
                sta     RWBUF + 1
                lda     #>HGRLEN
                sta     RWCNT + 1
                rts

; Close every open file.
CLOSEALL:       MLICALL M_CLOSE, CLOSEP
                rts

; os.save's output routine (CSW): A, into DBUF, and the file when that is
; full.  Keeps A, X and Y.
SAVOUT:         pha
                phx
                phy
                and     #$7F
                cmp     #$0D
                bne     @notcr
                stz     OCOL
                ldx     STATE           ; (a comment ends here)
                cpx     #3
                bne     @put
                stz     STATE
                bra     @put
@notcr:         inc     OCOL
                bne     @1
                dec     OCOL             ; (stays at 255)
@1:             ldx     STATE
                beq     @code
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
                stz     STATE
                bra     @put
@code:          cmp     #'"'
                bne     @slash
                inc     STATE           ; a string starts
                bra     @put
@slash:         cmp     #'/'
                bne     @space
                cmp     PREV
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
                bcc     @put
                lda     #$0D
                stz     OCOL
@put:           sta     PREV
                ldx     WPOS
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
WFLUSH:         lda     WPOS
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
                bne     @rts
                jsr     WRITEBUF
                bcc     @rts
                sta     OSERR
@rts:           rts

; ---------------------------------------------------------------------------
; Data.

; ProDOS errors' messages: the error, then the text, then 0.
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

OPENP:          .byte   3
                .word   PATH, FBUF
OPENREF:        .byte   0
RWP:            .byte   4               ; READ and WRITE
RWREF:          .byte   0
RWBUF:          .word   0
RWCNT:          .word   0
                .word   0
CLOSEP:         .byte   1, 0            ; (0: all files)
EOFP:           .byte   2               ; GET_EOF and SET_EOF
EOFREF:         .byte   0
EOF:            .byte   0, 0, 0
CREATEP:        .byte   7
                .word   PATH
                .byte   $C3             ; access
CTYPE:          .byte   $04             ; type (CREATEX)
CAUX:           .word   0               ; aux type
                .byte   1               ; storage type
                .word   0, 0            ; date and time (ProDOS's clock)
PATHP:          .byte   1               ; DESTROY, SET_ and GET_PREFIX
                .word   PATH
QUITP:          .byte   4, 0
                .word   0
                .byte   0
                .word   0
PATH:           .res    65              ; a length, then the characters

        .include "gr.s"
        .include "math.s"

RESEND:
RESLEN          = RESEND - RUN
                .assert RESEND <= RUNEND, error, "the resident part is too big"
