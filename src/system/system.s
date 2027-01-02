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
; Memory, from the top of the heap:
;   RUN   up to $BEFF  the resident code (RUN is the lowest page it fits
;                      below ProDOS's global page)
; Below RUN, the heap grows up from $1F00 (over this loader, which runs
; at $2000) and the value stack down from RUN (VSTOPH).  Every file's
; buffer is in the heap, a one-shot function's too (OPENF).  A memory block
; (gr.page's, os.bload's) is fixed memory, which the heap goes round
; while the block is kept ("Memory blocks", below).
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
; Each os function that uses a file closes any file it left open (by an
; error that stopped an earlier call) first, and opens, uses and closes its
; file within the call, but for os.open and os.creat, which give a handle
; on a file that stays open ("File handles", below).  A ProDOS failure is
; an error ("?file not found error"), unless the call was given one more
; argument than it needs, its fallback: then the function gives the
; fallback in place of the error (FAIL).  Either way os.error() then gives the ProDOS error number (it is
; 0 after a success).  Errors that are not ProDOS's (an argument of the
; wrong type, a file too long for a string, a syntax error in what
; os.load reads) are the language's own errors even with a fallback, and
; record no ProDOS error for os.error().

        .setcpu "65C02"
        .include "edasm.inc"
        .include "zp.s"
        .include "defs.s"
        .include "rom.inc"

.ifdef RAMBUILD
MLI     = MLIX                          ; ProDOS, through main zero page
                                        ; and stack (ramio.s)
.else
MLI     = $BF00                         ; ProDOS's entry point
.endif
; In the RAM build, what the language reads or runs of EDEN.SYSTEM's goes in
; MIRROR (systemx.cfg), in both main and aux memory.
.macro  MIRROR_ON seg
.ifdef RAMBUILD
.if .const(*)                           ; (after an .org, the resident
        MIRPC   .set    *               ; part's: back to it after,
        MIRABS  .set    1               ; MIRROR_OFF)
.else
        MIRABS  .set    0
.endif
        .pushseg
.ifblank seg
        .segment "MIRROR"
.else
        .segment seg
.endif
        .reloc                          ; (not the .org of the code)
.endif
.endmacro
.macro  MIRROR_OFF
.ifdef RAMBUILD
        .popseg
.if MIRABS
        .org    MIRPC
.endif
.endif
.endmacro

; The heap from main memory: lda (P),Y and sta (P),Y for each pointer P
; (RAMBUILD: with aux memory switched in, for reading through auxcalls.s).
.macro  AUXLDA  ptr, rd
.ifdef RAMBUILD
                jsr     rd
.else
                lda     (ptr),y
.endif
.endmacro
.macro  AUXSTA  ptr
.ifdef RAMBUILD
                sta     RAMWRTON
                sta     (ptr),y
                sta     RAMWRTOFF
.else
                sta     (ptr),y
.endif
.endmacro
.define LDAMP   AUXLDA MP, RDMP
.define STAMP   AUXSTA MP
.define LDASA   AUXLDA SA, RDSA
.define LDAVSP  AUXLDA VSP, RDVSP
.define STAVSP  AUXSTA VSP
; A = (PTR1) (RAMBUILD: and Y = 0).
.macro  LDAPTR1
.ifdef RAMBUILD
                ldy     #0
                jsr     RDPTR1
.else
                lda     (PTR1)
.endif
.endmacro

MP      = $88                           ; a memory block, or the heap walk
HP      = $8A                           ; the heap's hooks' pointer
RP      = $8C                           ; a run or a gap (or XCOPY's
                                        ; destination)
.ifdef RAMBUILD
        .include "auxcalls.s"           ; (EDEN.SYSTEM's calls into the
.endif                                  ; language)

.ifdef RAMBUILD
RUN     = $8A00
RUNEND  = MIRLO                         ; (MIRROR's memory, systemram.cfg)
.else
RUN     = $9700
RUNEND  = $BF00                         ; (ProDOS's global page)
.endif
                .assert <IN = 0, error, "IN"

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
M_SETMARK  = $CE
M_GETMARK  = $CF
M_NEWLINE  = $C9
M_SETBUF   = $D2
BITMAP     = $BF58                      ; ProDOS's memory bitmap: a bit
                                        ; for each page, set if used ($80
                                        ; of the first byte is page 0)
HSIZE      = 8                          ; a file handle's object
HALLOC     = HSIZE + 3 + 255 + $400     ; and with its buffer, made

E_DUP      = $47                        ; duplicate filename
E_BADPATH  = $40                        ; invalid pathname
E_NOFILE   = $46                        ; file not found
E_TYPE     = $4B                        ; wrong file type
E_NOTOPEN  = $43                        ; invalid reference number
E_FULL     = $42                        ; too many files open
E_FOPEN    = $50                        ; file open (already)
E_EOF      = $4C                        ; end of file
E_RANGE    = $4D                        ; position out of range
; Two errors that are this file's, not ProDOS's, reported the same way
; (FAIL: with a fallback, the fallback; os.error() gives them):
E_INUSE    = $E0                        ; a block's memory isn't free
E_TOOBIG   = $E1                        ; a file too long for its block

; JCS: a branch that may be further than 127 bytes, as the opposite
; short branch over a JMP.
.macro  JCS     addr                    ; a long branch
        bcc     :+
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
; RUN with the Monitor's MOVE, put this file's package tables, VSTOPH
; and hooks in PKGRAM, zero the variables at LOWV, and start the language at COLDOS, COLD after the
; point where COLD copies the ROM's tables (which makes the heap, empty,
; over this loader).
LOADER:          bit     $C082           ; (the ROM)
                                        ; (read the ROM, not the language
                                        ; card's RAM, which holds ProDOS)
.ifdef RAMBUILD
                jsr     RAMCHK          ; a machine the RAM build runs on?
.else
                lda     $E001           ; the ROM this was built for?
                                        ; ($E000 is JMP COLD: its address
                                        ; must be the COLD of rom.inc)
                cmp     #<COLD
                bne     WRONG
                lda     $E002
                cmp     #>COLD
                bne     WRONG
.endif
.ifdef RAMBUILD
; MIRROR, to both main and aux memory (first: its bytes are the file's
; last, which the resident part's copy could reach).
                .import __MIRFLT_LOAD__, __MIRFLT_RUN__
                .import __MIRFLT_SIZE__, __MIRROR_SIZE__
                sec                     ; aux, then main
                jsr     @mirror
                clc
                jsr     @mirror
.endif
                ldx     #MOVELEN - 1    ; the resident part, to RUN
@mv:            lda     MOVEP,x         ; (MOVE: A1 the first byte, A2
                sta     A1L,x           ; the last, A4 the destination)
                dex
                bpl     @mv
                ldy     #0
                jsr     FW_MOVE         ; (the Monitor's own)
.ifdef RAMBUILD
                sta     RAMWRTON        ; (the language's page 3: aux's)
.endif
                ldx     #PKGLEN - 1     ; the package tables, VSTOPH
@tab:           lda     PKGINIT,x       ; and the hooks
                sta     PKGRAM,x
                dex
                bpl     @tab
.ifdef RAMBUILD
                sta     RAMWRTOFF
.endif
                ldx     #LOWLEN - 1     ; the variables at LOWV: 0
@low:           stz     LOWV,x
                dex
                bpl     @low
.ifdef RAMBUILD
                jmp     RAMGO           ; the language into the aux
                                        ; language card, and start it
.else
                jmp     COLDOS
.endif
.ifdef RAMBUILD
; Copy MIRROR's pages (all its memory's: past its end too, harmlessly)
; from where it was loaded to where it runs, in aux memory if C is set.
; Self-modifying: so aux memory is written only once that is done.
@mirror:        lda     #<__MIRFLT_LOAD__
                sta     @src + 1
                lda     #>__MIRFLT_LOAD__
                sta     @src + 2
                lda     #>__MIRFLT_RUN__
                sta     @dst + 2
                ldy     #>(__MIRFLT_SIZE__ + __MIRROR_SIZE__ + $FF)
                ldx     #0
                bcc     @src
                sta     RAMWRTON
@src:           lda     $FFFF,x
@dst:           sta     $FF00,x
                inx
                bne     @src
                sta     RAMWRTOFF       ; (for the INCs; on again after)
                inc     @src + 2
                inc     @dst + 2
                bcc     @more
                sta     RAMWRTON
@more:          dey
                bne     @src
                sta     RAMWRTOFF
                rts
.endif

; Not the ROM this file was assembled against: say so, and quit to
; ProDOS's launcher.
WRONG:          ldx     #0
@msg:           lda     WRONGMSG,x
                beq     @quit           ; (the 0 at its end)
                ora     #$80            ; (COUT wants the high bit set)
                jsr     $FDED           ; (the Monitor's COUT)
                inx
                bne     @msg
@quit:          jsr     $BF00           ; (ProDOS itself: in the RAM
                .byte   M_QUIT          ; build, MLIX isn't there yet)
                .word   QUITP0
                                        ; (QUIT doesn't come back)
; QUIT's parameters: 4 of them, the standard quit (0) and three unused.
QUITP0:         .byte   4, 0, 0, 0, 0, 0, 0

; MOVE's A1, A2, A3 (unused) and A4, for the loader.
MOVEP:          .word   RESSRC, RESSRC + RESLEN - 1, 0, RUN
MOVELEN         = * - MOVEP
                .assert A4L = A1L + 6, error, "MOVEP"

.ifdef RAMBUILD
WRONGMSG:       .byte   $0D, "EDEN NEEDS AN ENHANCED //E OR A //C,"
                .byte   $0D, "WITH 128K", $0D, 0
                .include "ramload.s"
.else
WRONGMSG:       .byte   $0D, "EDEN.SYSTEM WAS BUILT FOR ANOTHER ROM", $0D, 0
.endif

; For PKGRAM (defs.s): the tables, gr to con, then the value stack's top,
; and the hooks: the collector's and printer's, s.indexOf's, the heap's,
; for stepping over memory blocks (STEPBLK and PLACE), and the string
; methods' (METHX).
; (The order is that of the packages' constants, C_GR to C_CON; hw and
; con are the ROM's own tables, and to is the ROM's with to.val.  The value stack's top is RUN's
; page: everything from RUN up is this file's or ProDOS's.)
.ifdef RAMBUILD
; (RAMBUILD: the value stack is below MIRROR, in aux memory, and the
; hooks go to main memory (auxcalls.s).  The blocks are never in the
; heap, so the heap's hooks are the ROM's.)
                .import __MIRFLT_RUN__
                .assert __MIRFLT_RUN__ = MIRLO, error, "MIRLO"
PKGINIT:        .word   GRTAB, OSTAB, MATHTAB2, TOTAB2, HWTAB2, CONTAB2
                .byte   >__MIRFLT_RUN__
                .word   MHOOK, PHOOK
                jmp     SINDEXOF
                sec                     ; (HOLEHK: it doesn't fit)
                rts
                .byte   0
                jmp     METHX           ; (METHHK: in MIRROR)
                rts                     ; (PLACEHK)
                .byte   0, 0
.else
PKGINIT:        .word   GRTAB, OSTAB, MATHTAB2, TOTAB2, HWTAB2, CONTAB2
                .byte   >RUN
                .word   MEMHOOK, PRMEM
                jmp     SINDEXOF
                jmp     STEPBLK
                jmp     METHX
                jmp     PLACE
.endif
PKGLEN          = * - PKGINIT
                .assert PKGLEN = PKGRAMEND - PKGRAM, error, "PKGRAM"

; The resident part's bytes, as loaded; the loader copies RESLEN of them
; from here to RUN.
RESSRC:

; ---------------------------------------------------------------------------
; The resident part.  Assembled to run at RUN, up to RUNEND.

        .org    RUN

        .include "math.s"               ; (first: its floats are in RUN's
                                        ; page, FPAGE)

; os's table, as the ROM's package tables are (pkgs.s): name length,
; name, fewest and most arguments, handler.
; Each function that can fail takes one more argument, the fallback, to
; give in place of an error (FAIL).  So the most is one more than the
; function needs; os.error, os.quit and os.new can't fail and have
; none.
; (os.bload's second argument may be left out too, but the fallback is
; always the third.)
        MIRROR_ON
OSTAB:          .byte   4, "read", 1, 3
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
                .byte   4, "copy", 3, 5
                .word   OCOPY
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
                .byte   3, "new", 0, 0      ; (the ROM's, as without this
                .word   CCLEAR              ; file: OSTABR, pkgs.s)
                .byte   4, "open", 1, 2
                .word   OOPEN
                .byte   5, "creat", 1, 2
                .word   OCREAT
                .byte   4, "gets", 1, 2
                .word   OGETS
                .byte   5, "lseek", 3, 4
                .word   OLSEEK
                .byte   5, "close", 1, 2
                .word   OCLOSE
                .byte   8, "readfile", 1, 2
                .word   OREADF
                .byte   9, "writefile", 2, 3
                .word   OWFILE
                .byte   0               ; (the end of the table)
        MIRROR_OFF

; ---------------------------------------------------------------------------
; Results.  Each os handler ends in OTRUE or FAIL, or makes its own
; result and clears OSERR itself.

; ProDOS errors' messages: the error, then the text, with bit 7 set on its
; last byte.  A 0 in place of an error ends the table.  The words that
; come more than once (OSWORDS) are written as their offsets.
OSWORDS:
W_PRODOS        = * - OSWORDS
                DCI     "ProDOS "
W_FILE          = * - OSWORDS
                DCI     "file"
W_NOTF          = * - OSWORDS
                DCI     " not found"
W_DISK          = * - OSWORDS
                DCI     "disk"
W_NOTA          = * - OSWORDS
                DCI     "not a "
                .assert * - OSWORDS <= ' ', error, "OSWORDS"
OSMSGS:         .byte   $27
                DCI     "I/O"
                .byte   $28, "no ", W_DISK      ; no disk drive
                DCI     " drive"
                .byte   $2B
                DCI     "write protected"
                .byte   $2F, "no ", W_DISK | $80 ; no disk
                .byte   $40
                DCI     "bad path name"
                .byte   $42, "too many ", W_FILE ; too many files
                DCI     "s"
                .byte   E_NOTOPEN, W_FILE        ; file not open
                DCI     " not open"
                .byte   $44, "path", W_NOTF | $80 ; path not found
                .byte   $45, "volume", W_NOTF | $80 ; volume not found
                .byte   $46, W_FILE, W_NOTF | $80 ; file not found
                .byte   $47, "duplicate ", W_FILE ; duplicate file name
                DCI     " name"
                .byte   $48, W_DISK             ; disk full
                DCI     " full"
                .byte   $49
                DCI     "directory full"
                .byte   $4A, W_NOTA, W_PRODOS, W_FILE | $80
                                                ; not a ProDOS file
                .byte   $4B, "wrong ", W_FILE   ; wrong file type
                DCI     " type"
                .byte   E_RANGE
                DCI     "position out of range"
                .byte   $4E, W_FILE             ; file locked
                DCI     " locked"
                .byte   $50, W_FILE             ; file open
                DCI     " open"
                .byte   $52, W_NOTA, W_PRODOS, W_DISK | $80
                                                ; not a ProDOS disk
                .byte   E_INUSE
                DCI     "memory in use"
                .byte   E_TOOBIG, W_FILE        ; file too big
                DCI     " too big"
                .byte   0
                .assert * - OSWORDS <= 256, error, "OSMSGS"

; FAIL's error: printed as the ROM's ERROR prints its own ("?", the
; message, " error" and a Return, on a new row if the cursor isn't at
; the left), and then on as ERROR does, to EDERR, which never returns.
; An error without a message here is "?ProDOS nn error", nn in decimal.
FAILMSG:        jsr     OUTRST          ; as ERROR does
                                        ; (put CSW back if to.str or
                                        ; os.save had taken it)
                lda     CH              ; (in 80 columns the firmware
                bne     @cr             ; leaves CH 0, and the column in
                bit     RD80COL         ; its OURCH: con.text, pkgs.s)
                bpl     @col0
                lda     OURCH
                beq     @col0
@cr:            jsr     CROUT           ; (start a new row)
@col0:          lda     #'?'
                jsr     PRCH
                ldx     #OSMSGS - OSWORDS
; Look for the error in OSMSGS: X walks the table, entry by entry.
@find:          lda     OSWORDS,x       ; the error's message
                beq     @num            ; (the table's end: none)
                inx
                cmp     OSERR
                beq     @msg            ; X is at its text
@skip:          lda     OSWORDS,x       ; not it: past its text (bit 7
                inx                     ; set on its last byte)
                asl     a
                bcc     @skip
                bra     @find
@num:           ldx     #W_PRODOS       ; none: "ProDOS 82"
                jsr     @text
                lda     OSERR
                ldx     #0
                jsr     PRNUM
                bra     @end
@msg:           jsr     @text           ; the message
@end:           ldx     #MSGERROR       ; " error" and a Return (defs.s),
                jsr     PRMSG           ; and on as ERROR does
                jmp     EDERR
; Print the text at OSWORDS + X: characters and words, up to the byte
; with bit 7 set.  A byte below $20 (with bit 7 clear) is the word at
; OSWORDS + it, printed in its place.
@text:          lda     OSWORDS,x
                pha
                and     #$7F
                cmp     #' '
                bcs     @char
                phx                     ; a word
                tax
                jsr     @text
                plx
                bra     @next
@char:          jsr     PRCH
@next:          inx
                pla
                bpl     @text           ; (bit 7: its last)
                rts

; Success: true.  os.error() becomes 0, and the call's own file is closed.
; (OKFAIL: OTRUE if C is clear, FAIL with ProDOS error A if it is set.)
OKFAIL:         bcs     FAIL
OTRUE:          jsr     OKEND
                lda     #C_TRUE         ; R0 = true, and return
                jmp     ECONST

; Failure, with ProDOS error A: the fallback, argument OBASE, if there
; is one; otherwise an error, with a message for the error (OSMSGS).
; In: A = the ProDOS error; OBASE = the argument the fallback would be
; (the handler sets it: the number of arguments the function needs).
; The error is kept for os.error() either way, and the call's own file
; (not a handle's) is closed.
; (FAIL is after the message's code and before the handlers, for their
; branches: FAILB and the like, further on, are JMPs to it, or to OKFAIL
; or OKR0, which are FAIL with C set, for theirs.)
FAIL:           sta     OSERR
                jsr     CLOSE1
                lda     OBASE
                cmp     NARGS           ; OBASE >= NARGS: the call has no
                bcs     FAILMSG         ; fallback
                jsr     GETARG          ; R0 = the fallback
                jmp     R1TOR0          ; (GETARG puts it in R1)

; ---------------------------------------------------------------------------
; The os functions.  Each is a package handler (see the top): the
; arguments are on the value stack, NARGS of them, and the result goes
; in R0.

; OBASE = 2 (OBASE2) or 1 (OBASE1), for FAIL: where the fallback would be.
OBASE2:         lda     #2
                .byte   $2C             ; (skip the LDA: a BIT of $01A9)
OBASE1:         lda     #1
                sta     OBASE
                rts

; For os.bload_into(b, path) and os.bsave(b, path): OBASE = 2, RS, RL =
; b's start and length (MEMARG), and PATH = path (GETPATHA: C set, with
; ProDOS error A, if it is too long).
BLKPATH:        jsr     OBASE2
                lda     #0
                jsr     MEMARG
                lda     #1
                jmp     GETPATHA

; SLOTARG: for os.read, os.gets and os.write, whose argument 0 may be a
; slot, 0 to 7, in place of a path or a handle.  C clear and A = $Cn for
; slot n ($C0 for slot 0, the keyboard and screen); C set if argument 0
; isn't an integer.  Slot 3 (the //e's 80-column firmware, which would
; take the screen from the editor) or more than 7 is an illegal quantity
; error.
SLOTARG:        jsr     GETARG0         ; R1 = argument 0
                lda     R1
                jsr     ISINT
                bcs     @rts            ; a path
                ldx     #8
                jsr     ARGLT0          ; A = n, 0 to 7
                cmp     #3
                beq     @fc
                ora     #$C0            ; $Cn
                sta     SLOTN
                clc
@rts:           rts
@fc:            jmp     FCERR

; Input from slot SLOTN ($Cn): KSW, the Monitor's input hook, points at
; $Cn00 (as IN# points it) until RESKSW puts it back, so that the card's
; firmware starts afresh each time; for slot 0 ($C0) it is left alone,
; on the keyboard.  (No error can come while a slot has KSW: Ctrl-C is
; only looked for on the keyboard.)  Keeps A and X.  (RESKSW: and
; os.error() becomes 0, as these can't fail.)
SETKSW:         ldy     KSW
                sty     KSAVE
                ldy     KSW + 1
                sty     KSAVE + 1
                ldy     SLOTN
                cpy     #$C0
                beq     @rts
                stz     KSW
                sty     KSW + 1
@rts:           rts
RESKSW:         stz     OSERR
                ldy     KSAVE
                sty     KSW
                ldy     KSAVE + 1
                sty     KSW + 1
ORTS:           rts

; os.readfile(path) (OREADF): the file's contents as a string.
; os.readfile(path, f): the same, or f if ProDOS fails.  (And os.load's
; file.)
OREADF:         jsr     OBASE1          ; (where the fallback would be)
                jsr     READF           ; R0 = the contents
; The result made, R0 (OKR0): os.error() becomes 0 and the call's own
; file is closed (OKEND); or FAIL, with ProDOS error A, if C is set.
OKR0:           bcs     FAIL
                jmp     OKEND

; os.load(path): to.val of the file's contents.
; os.load(path, f): the same, or f if ProDOS fails (but a syntax error in
; the file is still an error: that comes from TVAL).
; The string replaces argument 0 on the value stack, so TVAL, which reads
; its string from argument 0, parses the file; and on the stack the
; collector sees the string while TVAL works.
OLOAD:          jsr     OREADF          ; R0 = the contents (a path, never
                                        ; a slot)
                lda     OSERR           ; (failed: R0 is the fallback)
                bne     ORTS
                jsr     NARGY           ; in place of the path, for TVAL
                sbc     #2              ; (argument 0 is NARGS - 1 values
                tay                     ; from the top, as GETARG finds
                                        ; it: Y = 3 (NARGS - 1) + 2, its
                                        ; last byte: NARGY's 3 NARGS + 2,
                                        ; less 3, as C is clear)
                ldx     #2
@arg:           lda     R0,x            ; copy R0's 3 bytes over it,
                STAVSP          ; last first
                dey
                dex
                bpl     @arg
                jmp     TVAL            ; to.val: R0 = the value

; os.bload(path): a block (below) of the file's contents, at the address
; it was saved from (a binary file's aux type, as os.bsave and BSAVE
; write it).  A file that isn't binary (type $06) has no such address:
; a "wrong file type" error.
; os.bload(path, a): the same, at address a, for a file of any type.
; os.bload(path, where, f): either, or f if it fails.  (os.readfile gives a
; file of any type as a string, which may go anywhere in the heap.)
; The block's memory must be free ($0300-$033F, or the hi-res pages
; $2000-$5FFF, not in another block or under the heap's objects), or it
; is a "memory in use" error.  (So where is true, or left out, for the
; file's own address.)  A file of 64K or more is "file too big".
OBLOAD:         jsr     OBASE2          ; (the fallback is always third)
                lda     NARGS           ; where:
                cmp     #2
                bcc     @file           ; left out
                lda     #1
                jsr     GETARG          ; R1 = where
                lda     R1
                cmp     #TG_CONST
                bne     @addr
                lda     R1 + 1
                cmp     #C_TRUE
                beq     @file           ; true
                jmp     TYPERR
@addr:          ldx     #R1             ; an address: an integer
                jsr     INTX
                lda     R1 + 1
                sta     RS
                lda     R1 + 2
                sta     RS + 1
                jsr     GETPATH
                bcs     FAILB
                bra     @open
@file:          jsr     GETPATH         ; the file's own address
                bcs     FAILB
                MLICALL M_GETINFO, INFOP
                bcs     FAILB
                lda     INFOTYPE        ; (binary only)
                cmp     #$06
                beq     @bin
                lda     #E_TYPE
                bra     FAILB
@bin:           ldx     #1
@aux:           lda     INFOAUX,x
                sta     RS,x
                dex
                bpl     @aux
@open:          jsr     OPENEOF         ; RL = the length
                bcs     FAILB
                bne     TOOBIG          ; (64K or more)
                jsr     MKBLOCK         ; R0 = the block
                bcs     FAILB
                jsr     RDBLK           ; the file into it
                jmp     OKR0
TOOBIG:         lda     #E_TOOBIG
FAILB:          jmp     FAIL            ; (for branches)

; os.bload_into(b, path): read the file into block b, from its start.  A
; file longer than the block is "file too big"; a shorter one leaves the
; rest of the block as it was.  Gives true.
; os.bload_into(b, path, f): the same, or f if it fails.
; b that isn't a block (or is a file handle) is a type error, even with a
; fallback.
OBINTO:         jsr     BLKPATH         ; RS, RL = b, and the path
                bcs     FAILB
                jsr     RWBLK           ; (RWCNT = b's length)
                jsr     OPENEOF         ; RL = the file's
                bcs     FAILB
                bne     TOOBIG          ; longer than the block?
                lda     RWCNT
                cmp     RL
                lda     RWCNT + 1
                sbc     RL + 1
                bcc     TOOBIG
                jsr     RDBLK           ; read the whole file
                jmp     OKFAIL

; os.bsave(b, path): the file is block b's bytes, a binary file (type
; $06) whose aux type is the block's address, as BSAVE writes (so
; os.bload reads it back to the same place).  A file that is there is
; replaced.  Gives true.
; os.bsave(b, path, f): the same, or f if ProDOS fails.
; b that isn't a block (or is a file handle) is a type error, even with a
; fallback.
OBSAVE:         jsr     BLKPATH         ; RS, RL = b, and the path
                bcs     FAILB
                MLICALL M_DESTROY, PATHP ; (the old file, if there is one)
                bcc     @new
                cmp     #E_NOFILE
                bne     FAILB
@new:           ldx     #1              ; a binary file, aux type the
@aux:           lda     RS,x            ; address
                sta     BINAUX,x
                dex
                bpl     @aux
                MLICALL M_CREATE, BINP
                bcs     FAILB
                jsr     OPENF
                bcs     FAILB
; Write RL bytes from RS to the open file, and OTRUE, or FAIL.
WRBLK:          jsr     RWBLK           ; RWBUF, RWCNT = the block
                beq     @ok             ; (no bytes: the file stays empty;
                jsr     WRITEBUF        ; C clear from RWBLK)
@ok:            jmp     OKFAIL

; os.addr(b): block b's address.  os.length(b): its length in bytes.
; b that isn't a block, or is a file handle, is a type error.
OADDR:          ldy     #0              ; (RS)
                .byte   $2C             ; (skip the LDY: a BIT of $02A0)
OLENGTH:        ldy     #2              ; (RL)
                phy
                lda     #0
                jsr     MEMARG          ; RS, RL = b
                ply
                lda     RS,y
                ldx     RS + 1,y
                jmp     SETINT

; A = (PTR1),Y, src's byte, for os.copy.  (RAMBUILD: with CPAUX
; nonzero, src is a string, in the heap, aux memory: read through CPRD,
; in MIRROR.)
.macro  CPLDA
.ifdef RAMBUILD
                jsr     CPRD
.else
                lda     (PTR1),y
.endif
.endmacro
.ifdef RAMBUILD
        MIRROR_ON
CPRD:           bit     CPAUX
                bpl     @main           ; (CPAUX: 0 or $FF)
                sta     RAMRDON
                lda     (PTR1),y
                sta     RAMRDOFF
                rts
@main:          lda     (PTR1),y
                rts
        MIRROR_OFF
.endif

; os.copy(b, at, src), os.copy(b, at, src, from),
; os.copy(b, at, src, from, n): copies n bytes of src, a block or a
; string, from its position from (0 if not given), into block b at its
; position at (n: all of src from from, if not given).  Both must be
; wholly inside b and src: a bad quantity error if not (a negative one
; too), and nothing is copied.  The two may overlap (b and src the same
; block): the bytes are copied backwards if b's part is above src's, so
; each is copied before it is written over.  Gives null.  Nothing here
; allocates, so the raw pointers (RS, PTR1, PTR2) stay good.
OCOPY:          lda     #0
                jsr     MEMARG          ; RS, RL = b's: to CPB, CPBL
                ldx     #3
@b:             lda     RS,x
                sta     CPB,x
                dex
                bpl     @b
                lda     #2
                jsr     ARGBYTES        ; RS, RL = src's
.ifdef RAMBUILD
                lda     RWAUX           ; (a string: in the heap, aux
                stz     RWAUX           ; memory, CPRD)
                sta     CPAUX
.endif
                lda     #3              ; CNT = from (0 if not given)
                jsr     @arg0
                clc                     ; PTR1 = src + from
                lda     RS
                adc     CNT
                sta     PTR1
                lda     RS + 1
                adc     CNT + 1
                sta     PTR1 + 1
                ldx     #<RL            ; RL = RL - from: what is left
                jsr     @less           ; (from past the end: an error)
                lda     #4              ; CNT = n (or all that is left)
                ldx     RL
                ldy     RL + 1
                jsr     @arg
                ldx     #<RL            ; n fits in what is left?
                jsr     @less
                ldx     #3              ; (CNT = n, while RS = at)
@save:          lda     CNT,x
                pha
                dex
                bpl     @save
                lda     #1              ; CNT = at
                jsr     @arg0
                clc                     ; PTR2 = b + at
                lda     CPB
                adc     CNT
                sta     PTR2
                lda     CPB + 1
                adc     CNT + 1
                sta     PTR2 + 1
                ldx     #<CPBL          ; CPBL = what is left of b from at
                jsr     @less
                ldx     #0
@rest:          pla
                sta     CNT,x
                inx
                cpx     #4
                bcc     @rest
                ldx     #<CPBL          ; n fits there?
                jsr     @less
                lda     PTR1            ; backwards if PTR2 > PTR1
                cmp     PTR2
                lda     PTR1 + 1
                sbc     PTR2 + 1
                bcc     @back
                ldy     #0              ; forwards: whole pages, then the
                ldx     CNT + 1         ; rest
                beq     @fpart
@fpage:         CPLDA
                sta     (PTR2),y
                iny
                bne     @fpage
                inc     PTR1 + 1
                inc     PTR2 + 1
                dex
                bne     @fpage
@fpart:         ldx     CNT
                beq     @done
@fbyte:         CPLDA
                sta     (PTR2),y
                iny
                dex
                bne     @fbyte
@done:          jmp     ENULL
@back:          clc                     ; backwards: the part page last
                lda     PTR1 + 1        ; (from the page after the whole
                adc     CNT + 1         ; pages), then each whole page
                sta     PTR1 + 1
                clc
                lda     PTR2 + 1
                adc     CNT + 1
                sta     PTR2 + 1
                ldy     CNT
                beq     @bpages
@bbyte:         dey
                CPLDA
                sta     (PTR2),y
                tya
                bne     @bbyte
@bpages:        ldx     CNT + 1
                beq     @done
@bpage:         dec     PTR1 + 1
                dec     PTR2 + 1
@bb:            dey                     ; (Y is 0: 255 down to 0)
                CPLDA
                sta     (PTR2),y
                tya
                bne     @bb
                dex
                bne     @bpage
                bra     @done
; CNT = argument A, an integer from 0 to 65,535: a bad quantity error
; if it is negative.  If it isn't given, X, Y (@arg0: 0).
@arg0:          ldx     #0
                ldy     #0
@arg:           cmp     NARGS
                bcs     @set            ; (not given)
                jsr     SARGINT
                bit     R1
                bmi     @fce
                ldx     R1 + 1
                ldy     R1 + 2
@set:           stx     CNT
                sty     CNT + 1
                rts
; The two bytes at $1100 + X (RL or CPBL) -= CNT: a bad quantity error
; if CNT is more.
                .assert >RL = $11 && >CPBL = $11 && >(CPBL + 1) = $11, error, "@less"
@less:          sec
                lda     $1100,x
                sbc     CNT
                sta     $1100,x
                lda     $1101,x
                sbc     CNT + 1
                sta     $1101,x
                bcc     @fce
                rts
@fce:           jmp     FCERR

; Read RL bytes of the open file to RS.  C set, with ProDOS error A, if
; it can't.  (None: nothing to read, and C clear.)
RDBLK:          jsr     RWBLK
                beq     @rts            ; (C clear from RWBLK)
                jmp     READBUF
@rts:           rts
; RWBUF = RS, RWCNT = RL.  Z set if RL is 0.  C clear.
RWBLK:          ldx     #3
@copy:          lda     RS,x
                sta     RWBUF,x
                dex
                bpl     @copy
                lda     RL
                ora     RL + 1
                clc
                rts
                .assert RL = RS + 2 && RWCNT = RWBUF + 2, error, "RS, RWBUF"

; os.writefile(path, x) (OWFILE): the file is x, a string or a memory
; block's bytes (a text file, if it is new).
; os.writefile(path, x, f): the same, or f if ProDOS fails.  Gives true.
; (os.write is with the file handles, below.)
; For os.writefile, x that is neither a string nor a block is a type error,
; even with a fallback (checked first, so that the file is left alone).
; os.writefile(path, s), os.writefile(path, s, f).
OWFILE:         jsr     OBASE2
                jsr     ARG1BYTES       ; (s: a type error first)
                jsr     CREATEF         ; open the file, emptied
                bcs     FAILC
                jsr     ARG1BYTES       ; RS, RL = s's bytes (again: the
                jmp     WRBLK           ; open may have moved s), and
                                        ; write them

; os.save(path, x): the file is x as to.str would write it (to.val, or
; os.load, reads it back), with its rows broken as to.str breaks them,
; and a Return at the end.
; os.save(path, x, f): the same, or f if ProDOS fails.  Gives true.
; It prints x with the ROM's PRVAL, with CSW (the Monitor's output
; hook) pointed at SAVOUT, which collects the characters in IN (free
; while it prints: the printer doesn't use it) and
; writes each 256 to the file (WFLUSH).  A failed write is kept in OSERR,
; which stops further writes, and FAIL reports it at the end.  An error
; while printing (such as "too complex") goes to ERROR, whose OUTRST
; puts CSW back, as SAVCSW says where it was; the file is closed by the
; next os call.
OSAVE:          jsr     OBASE2
                jsr     CREATEF         ; open the file, emptied
                bcs     FAILC
                lda     #1
                jsr     ARGR0           ; R0 = x
                stz     OSERR           ; (0: no write has failed)
                stz     WPOS            ; IN is empty, at the start of
                stz     OCOL            ; a row
.ifdef RAMBUILD
                sta     RAMWRTON        ; (and the language's own, in
                stz     CAPCOL          ; aux memory)
                sta     RAMWRTOFF
.endif
                lda     #<SAVOUT        ; print into the file
                ldx     #>SAVOUT
                jsr     SETCSW
                jsr     PRVAL           ; x, through SAVOUT
                lda     #$8D            ; and a Return
                jsr     SAVOUT
                jsr     OUTRST          ; CSW back
                lda     WPOS            ; what is left in IN, to the
                beq     @done           ; file
                jsr     WFLUSH
@done:          lda     OSERR           ; a write failed?
                cmp     #1              ; (C set if so)
FAILC:          jmp     OKFAIL          ; (FAILC: with C set, FAIL, for
                                        ; branches)

; os.delete(path): the file is removed.
; os.delete(path, f): the same, or f if ProDOS fails.  Gives true.
ODELETE:        jsr     OBASE1
                jsr     GETPATH
                bcs     FAILC
                MLICALL M_DESTROY, PATHP
                jmp     OKFAIL

; os.prefix(): the prefix, as "/VOLUME/DIR/".  os.prefix(path): set it.
; os.prefix(path, f): set it, or f if ProDOS fails.  Setting it gives
; true.  Getting it with no prefix set gives "".
OPREFIX:        jsr     OBASE1          ; (setting it: os.prefix(path, f);
                                        ; getting it has no fallback)
                lda     NARGS
                bne     @set
                MLICALL M_GETPFX, PATHP ; PATH = the prefix (a length,
                bcs     FAILC           ; then the characters)
                stz     OSERR
                lda     #<(PATH + 1)    ; R0 = it, as a string
                ldx     #>(PATH + 1)
                ldy     PATH
                jmp     YSTR
@set:           jsr     GETPATH
                bcs     FAILC
                MLICALL M_SETPFX, PATHP
                jmp     OKFAIL

; os.error(): the last os function's ProDOS error, or 0.
OERROR:         lda     OSERR
                ldx     #0
                jmp     SETINT          ; R0 = the integer A (low), X

; os.quit(): leave the language, back to ProDOS.
; (QUIT doesn't come back: ProDOS runs its launcher.)
OQUIT:          stz     ONEREF          ; every file, handles' too
                MLICALL M_CLOSE, CLOSEP
.ifdef RAMBUILD
                jmp     RAMQUIT
.else
                MLICALL M_QUIT, QUITP
.endif

; os.cat(): a list of the names of the files in the prefix's directory.
; os.cat(f): the same, or f if ProDOS fails (so OBASE is 0).
; Subdirectories are listed too, as names; deleted entries and the
; directory's own header are not.  The directory is read as a file, of
; 512-byte blocks: each starts with 4 bytes of links to the blocks
; before and after it, then its entries, then what is left over.  In the
; first block the first entry is the directory's header, which gives the
; size of an entry (at $1F in it) and how many fit in a block, the
; header included (at $20).  Each entry starts with a byte whose high
; nibble is the storage type (0: deleted, $E or $F: a header) and whose
; low nibble is the name's length; the name follows.  Each piece is read
; into IN by itself (the links, an entry, the rest of the block), so no
; block-sized buffer is needed.  The list is kept on the value stack
; while it is built, where the collector sees it (and moves it), and
; PEEK fetches it again for each name.  The read that fails at the end
; of the directory ends the list; any other failed read does too,
; without an error.
OCAT:           stz     OBASE
                jsr     CLOSE1
                MLICALL M_GETPFX, PATHP ; PATH = the prefix: open it
                bcs     FAILC
                jsr     OPENF
                bcs     FAILC
                stz     CNT
                stz     CNT + 1
                jsr     NEWLIST         ; R0 = a new, empty list
                jsr     PUSH            ; (where the collector sees it)
                stz     EPB             ; (0: before the first block)
                jsr     INBUF           ; every read into IN
@block:         lda     #4              ; a block: its links
                sta     BUSED
                stz     BUSED + 1
                jsr     @read
                bcs     @end            ; (the end of the directory)
                lda     EPB             ; ECNT entries to look at
                sta     ECNT
                bne     @entry
                lda     #$21            ; the first: the header, to its
                jsr     @read           ; entry length and entries per
                bcs     @end            ; block
                lda     IN + $1F
                sta     ELEN
                lda     IN + $20
                sta     EPB
                dec     a               ; (the entries after it)
                sta     ECNT
                lda     ELEN            ; and the rest of it
                sec
                sbc     #$21
                jsr     @read
                bcs     @end
                jsr     @used
@entry:         lda     ECNT            ; the block's entries
                beq     @skip
                dec     ECNT
                lda     ELEN
                jsr     @read
                bcs     @end
                jsr     @used
                lda     IN              ; in use, and not a header?
                cmp     #$10            ; (the storage type, the high
                bcc     @entry          ; nibble) 0: deleted, or never used
                cmp     #$E0
                bcs     @entry          ; $E, $F: a header
                and     #$0F
                tay                     ; the name, its length
                lda     #<(IN + 1)
                ldx     #>(IN + 1)
                jsr     YSTR
                jsr     R0TOR2          ; (to R2, while R0 is the list)
                jsr     PEEK            ; and the list
                jsr     ADDLIST         ; the name at the list's end
                bra     @entry
@skip:          lda     #0              ; the rest of the block: 512 -
                sec                     ; BUSED bytes
                sbc     BUSED
                sta     RWCNT
                lda     #>512
                sbc     BUSED + 1
                sta     RWCNT + 1
                ora     RWCNT
                beq     @next
                jsr     READBUF
                bcs     @end
@next:          jmp     @block
@end:           jsr     OKEND
                jmp     POP             ; R0 = the list, off the stack
; Read A bytes (0 to 255) into IN: C set, with ProDOS error A, if it
; can't.  (@used: BUSED += ELEN.)
@read:          sta     RWCNT
                stz     RWCNT + 1
                tax
                bne     @rd
                clc                     ; (none)
                rts
@rd:            jmp     READBUF
@used:          lda     ELEN
                clc
                adc     BUSED
                sta     BUSED
                bcc     @u1
                inc     BUSED + 1
@u1:            rts

; ---------------------------------------------------------------------------
; File handles: a file held open for many reads and writes.
;
; os.open(path) opens a file that is there, and os.creat(path) one that is
; made (as a text file) or emptied; each gives a handle, h.  A handle is a
; block object of 8 bytes, with no memory of its own (start and length
; 0) and the file's reference number last (0 once it is closed), so it is
; told from a block by its size:
;
;   +0 D2, size (8)   +3 start (0)   +5 length (0)   +7 reference
;
; After it in the heap is a dead object (a block of bytes) with ProDOS's
; 1K buffer for the file in it, page-aligned, which moves with the
; handle: ProDOS is told where (SET_BUF) by the collector's PLACE and by
; SHIFT, which also keep the dead object after the handle (HMAKE).
; Its methods are os's functions, as any block's are (MEMCLS, lists.s):
; h.read(n) is os.read(h, n), h.gets() os.gets(h), and so on.  Each
; takes a fallback, one more argument, as the other os functions do.
; The one-shot functions close only their own file (ONEREF), so a
; handle stays open through them, and through errors.  HADDR has the
; open handles' addresses; a handle that is no longer kept has its file
; closed by the collector (PLACE, in pass 1), while its buffer is still
; where ProDOS left it.

; os.open(path): a handle on the file, which must be there.
; os.open(path, f): the same, or f if ProDOS fails.
OOPEN:          jsr     OBASE1
                jsr     GETPATH
                bcs     FAILH
                jsr     HMAKE           ; R0 = the handle
                jmp     OKR0

; os.creat(path): a handle on the file, made (a text file) if it isn't
; there and emptied if it is.
; os.creat(path, f): the same, or f if ProDOS fails.
; It is made as a one-shot function's file is (CREATEF), and then kept
; as a handle: no longer the one-shot file.
OCREAT:         jsr     OBASE1
                jsr     CREATEF         ; R0 = the handle
                stz     ONEREF          ; (kept, even if it failed)
FAILH:          jmp     OKR0            ; (FAILH: with C set, FAIL, for
                                        ; branches)

; h.read(): the rest of the file, as a string ("" at its end).
; h.read(n): the next n bytes, or as many as are left.
; h.read(n, f): the same, or f if ProDOS fails.
; More than 65535 bytes (the rest of a file that long) is "string too
; long", even with a fallback.  The string is read as os.readfile reads a
; file (READN); n is at most what is left, from GET_EOF less GET_MARK.
HREAD:          jsr     OBASE2
                jsr     HREF
                bcs     FAILH
                jsr     HLEFT           ; EOF = the bytes left
                bcs     FAILH
                lda     NARGS
                cmp     #2
                bcc     @all
                lda     #1              ; n, if it is less
                jsr     ARGINT          ; (R1 + 1, + 2: n)
                lda     EOF + 2
                bne     @n              ; (64K or more left)
                lda     R1 + 1
                cmp     EOF
                lda     R1 + 2
                sbc     EOF + 1
                bcs     @all
@n:             lda     R1 + 1
                ldx     R1 + 2
                bra     @read
@all:           lda     EOF + 2         ; (64K or more: too long)
                beq     @1
                jmp     LONGERR
@1:             lda     EOF
                ldx     EOF + 1
@read:          jsr     READN           ; R0 = the string
                jmp     OKR0

; os.read(slot, n): the next n characters (up to 255) from slot 0 (keys,
; as con.get reads them, not shown, Ctrl-C stopping the program) or from
; the card in slot 1 to 7 (through its firmware, as IN# reads), with
; their top bits clear.
; os.read(slot, n) is SREAD; os.read(h, ...) is h.read(...), above.  A
; path is a type error: that is os.readfile.
OREAD:          jsr     SLOTARG         ; a slot?
                bcs     HREAD           ; (a type error if not a handle)
SREAD:          lda     NARGS           ; (n must be given)
                cmp     #2
                bcs     @n
                jmp     ARGSERR
@n:             lda     #1              ; n, 0 to 255
                ldx     #0
                jsr     ARGLT
                sta     CNT
                jsr     SETKSW
                ldx     #0
@char:          cpx     CNT
                beq     @done
                phx
                jsr     RDKEY           ; (with the cursor shown)
                plx
                ldy     SLOTN           ; the keyboard's Ctrl-C (bit 7
                cpy     #$C0            ; set) stops the program
                bne     @put
                cmp     #$83
                bne     @put
                jmp     BRKERR
@put:           and     #$7F
                sta     IN,x
                inx
                bra     @char
@done:          jsr     RESKSW
                bra     XSTR

; os.gets(slot): a line read from slot 0 (the keyboard, as con.input reads
; one) or from the card in slot 1 to 7 (as IN# reads one), shown on the
; screen as it comes, without the Return.
SGETS:          jsr     SETKSW
                jsr     GETLN1          ; IN, X long
                jsr     RESKSW
                jsr     STRIP           ; as con.input does
; R0 = the first X characters of IN, as a string.
XSTR:           txa                     ; (the length, for INSTR)
                jmp     INSTR

; h.gets(): the next line, to a Return, without the Return; null at the
; end of the file.  A line of more than 255 characters comes in pieces of
; 255.
; h.gets(f): the same, or f if ProDOS fails.
; ProDOS reads to the Return itself in newline mode (NEWLINE), which is
; on only for this read, into IN.
OGETS:          jsr     SLOTARG         ; a slot?
                bcc     SGETS
                jsr     OBASE1
                jsr     HREF
                bcs     FAILH2
                lda     #$7F            ; newline mode: to a Return
                sta     NLMASK          ; (either high bit)
                MLICALL M_NEWLINE, NLP
                bcs     FAILH2
                ldx     #255            ; up to 255 bytes into IN
                ldy     #0
                jsr     SETRW
                jsr     READBUF
                php                     ; newline mode off again
                pha
                stz     NLMASK
                MLICALL M_NEWLINE, NLP
                pla
                plp
                stz     OSERR           ; (FAIL sets it again)
                bcc     @line
                cmp     #E_EOF          ; at the end: null
                bne     FAILH2
                jmp     ENULL
@line:          ldx     RWDONE          ; the bytes read (255 at most)
                beq     XSTR
                lda     IN - 1,x        ; without the Return
                and     #$7F
                cmp     #$0D
                bne     XSTR
                dex
                bra     XSTR

FAILH2:         jmp     FAIL            ; (for branches)

; os.write(slot, x): x printed to the screen (slot 0, as con.write
; prints it) or to the card in slot 1 to 7 (as PR# would print it, and
; as con.write prints any value).  Gives true.
; os.write(h, ...) is h.write(...), below; a path is a type error.
OWRITE:         jsr     SLOTARG         ; a slot?
                bcs     HWRITE          ; (a type error if not a handle)
                cmp     #$C0            ; slot 0: to the screen, as
                beq     @print          ; con.write prints (CSW as it is)
                tax                     ; print into the slot: CSW at
                lda     #0              ; $Cn00, so that the card's
                jsr     SETCSW          ; firmware starts afresh, as PR#
                                        ; does
@print:         lda     #1
                jsr     ARGR0           ; R0 = s
                jsr     PRRAW           ; (as con.write prints it)
                jsr     OUTRST          ; CSW back (if it was taken)
                jmp     OTRUE
; h.write(x): x, a string or a memory block's bytes, written to the file
; where it is, at the mark.  Gives true.
; h.write(x, f): the same, or f if ProDOS fails.
; x that is neither is a type error, even with a fallback.
HWRITE:         jsr     OBASE2
                jsr     HREF            ; (RWREF)
                bcs     FAILH2
                jsr     ARG1BYTES       ; RS, RL = x's bytes
                jmp     WRBLK

; h.lseek(off, whence): move the file's mark, the place the next read or
; write is at, to off bytes from the start (whence 0), from where it is
; (1) or from the end (2), and give where that is.  So h.lseek(0, 1) is
; where it is, and h.lseek(0, 2) the file's length.  Before the start
; or past the end is "position out of range".
; h.lseek(off, whence, f): the same, or f if ProDOS fails.
; off may be any whole number; a place of 65536 or more is given as a
; float (exact: ProDOS's files are under 16M).
OLSEEK:         lda     #3
                sta     OBASE
                jsr     HREF
                bcs     FAILH2
                lda     #2              ; whence, 0 to 2
                ldx     #3
                jsr     ARGLT
                jsr     EOF0            ; 0: from 0
                tax
                beq     @off
                dex
                beq     @mark
                MLICALL M_GETEOF, EOFP  ; 2: from the end
                bra     @got
@mark:          MLICALL M_GETMARK, EOFP ; 1: from the mark
@got:           bcs     FAILH3
@off:           lda     #1              ; off, as a 24-bit integer
                jsr     ARGR0           ; (M1: its top byte, then the
                ldx     #R0             ; middle and the low)
                jsr     VAL2FAC
                jsr     TOINT
                bcs     @range
                beq     @add
                jmp     FCERR           ; (a fraction)
@add:           ldx     #0              ; EOF += off (X up EOF's bytes, Y
                ldy     #2              ; down M1's)
                clc
@byte:          lda     EOF,x
                adc     M1,y
                sta     EOF,x
                inx
                dey
                bpl     @byte
                ror     a               ; the carry must be off's sign:
                eor     M1              ; negative and no carry is before
                bmi     @range          ; 0, positive and a carry past 16M
                MLICALL M_SETMARK, EOFP ; (past the end: ProDOS's
                bcs     FAILH3          ; "position out of range")
                stz     OSERR
                lda     EOF + 2         ; R0 = where it is (IV: its top
                sta     IV              ; byte, then the low and the
                lda     EOF             ; middle, as INT2FAC wants)
                sta     IV + 1
                lda     EOF + 1
                sta     IV + 2
                ldx     #IV
                jsr     INT2FAC
                jmp     FAC2VAL
@range:         lda     #E_RANGE
FAILH3:         jmp     FAIL

; h.close(): close the file.  Gives true; again, after it is closed, too.
; h.close(f): the same, or f if ProDOS fails (as it may, writing out what
; it hadn't yet).  If it fails, ProDOS keeps the file open, and so the
; handle stays open too (its buffer with it), to be closed again later.
OCLOSE:         jsr     OBASE1
                jsr     HREF
                bcs     @ok             ; (closed already: true)
                sta     GCLOSEP + 1
                MLICALL M_CLOSE, GCLOSEP
                bcs     FAILH3          ; (still open)
                ldx     GCLOSEP + 1     ; closed: the handle too (A = 0,
                ldy     #HDRLEN + 4     ; from the MLI)
                STAMP
.ifdef RAMBUILD
                jsr     HFREE           ; (and its buffer)
.else
                stz     HADDRL,x
                stz     HADDRH,x
.endif
@ok:            jmp     OTRUE

; Argument 0, a file handle that is open: its reference number in A, and
; into the MLI calls' parameters (SETREF: A's), C clear, with MP the
; handle.  C set, with A = E_NOTOPEN, if it is closed; a type error if it
; isn't a handle.  (SETREF keeps A, X and Y.)
HREF:           jsr     ARG0R0
                jsr     MEMR0           ; (C set: not a block)
                bcs     @type
                ldy     #1              ; a block, 8 bytes?
                LDAMP  
                cmp     #8
                bne     @type
                ldy     #HDRLEN + 4     ; its reference number
                LDAMP  
                bne     SETREF
                lda     #E_NOTOPEN      ; (0: closed)
                sec
                rts
@type:          jmp     TYPERR
SETREF:         sta     RWREF
                sta     EOFREF
                sta     NLREF
                clc
                rts

; EOF = the bytes left in the handle's file, its length less the mark
; (kept in IV, a scratch value in zero page).  C set, with ProDOS error A,
; if it can't.
HLEFT:          MLICALL M_GETMARK, EOFP
                bcs     @rts
                ldx     #2
@mark:          lda     EOF,x
                sta     IV,x
                dex
                bpl     @mark
                MLICALL M_GETEOF, EOFP
                bcs     @rts
                ldx     #$FD            ; (X = $FD to $FF: bytes 0 to 2;
                sec                     ; IV + 3,x wraps in zero page)
@sub:           lda     EOF - $FD,x
                sbc     IV + 3,x
                sta     EOF - $FD,x
                inx
                bne     @sub
                clc
@rts:           rts

.ifndef RAMBUILD
; Make a handle on PATH: R0 = it, open, with C clear; or C set, with
; ProDOS error A.  The handle is an 8-byte block object (its start and
; length 0, its reference number last), and after it a dead object (a
; block of bytes) with ProDOS's 1K buffer in it, at the first page that
; leaves room for the dead object's header (BUFPG).  The collector and
; SHIFT keep the dead object after the handle while the file is open,
; and tell ProDOS where the buffer goes when it moves (PLACE, SHIFT);
; HADDR has the handles' addresses, by reference number.
; If ProDOS says the file is open already, or too many are, a handle
; that is no longer kept may hold it: so collect (PLACE closes their
; files) and try once more.
HMAKE:          stz     HTRY
@make:          lda     #<HALLOC        ; the handle and its buffer
                sta     T0
                lda     #>HALLOC
                sta     T1
                lda     #TG_MEM
                jsr     ALLOCR0         ; R0 = it (zeroed)
                lda     R0 + 1
                sta     MP
                ldx     R0 + 2
                stx     MP + 1
                ldy     #HSIZE + 2      ; the handle's size and the dead
@hdr:           lda     HINIT - 1,y     ; object's header
                sta     (MP),y
                dey
                bne     @hdr
                lda     MP              ; ProDOS's buffer
                jsr     BUFPG
                sta     OPENP + 4
                MLICALL M_OPEN, OPENP
                bcc     @open
                cmp     #E_FOPEN        ; open, or too many: collect and
                beq     @again          ; try again, once
                cmp     #E_FULL
                bne     @fail
@again:         ldx     HTRY
                bne     @fail
                inc     HTRY
                jsr     COLLECT
                bra     @make
@fail:          sec
                rts
@open:          lda     OPENREF
                jsr     SETREF          ; (C clear)
                ldy     #HDRLEN + 4
                sta     (MP),y
                tax
                lda     MP
                sta     HADDRL,x
                lda     MP + 1
                sta     HADDRH,x
                clc
                rts

.else
; (RAMBUILD: the handle alone is in the heap, and ProDOS's 1K buffer is
; 4 free pages of main memory (BUFFIND), $40 in USED, its first page in
; HADDRL by reference number, until the file is closed (HFREE).  If none
; are free, or ProDOS says the file is open already or too many are, a
; handle no longer kept may hold them: so collect (MEMHOOK closes their
; files) and try once more.)
HMAKE:          stz     HTRY
@make:          lda     #HSIZE          ; the handle (zeroed: closed)
                sta     T0
                stz     T1
                lda     #TG_MEM
                jsr     ALLOCR0         ; R0 = it
                lda     R0 + 1
                sta     MP
                lda     R0 + 2
                sta     MP + 1
                jsr     BUFFIND         ; A = the buffer's page
                bcc     @buf
                lda     #E_FULL         ; (no room for a buffer: as if
                bra     @again          ; too many files were open)
@buf:           sta     OPENP + 4
                MLICALL M_OPEN, OPENP
                bcc     @open
                cmp     #E_FOPEN        ; open, or too many: collect and
                beq     @again          ; try again, once
                cmp     #E_FULL
                bne     @fail
@again:         ldx     HTRY
                bne     @fail
                inc     HTRY
                jsr     COLLECT
                bra     @make
@fail:          sec
                rts
@open:          lda     OPENREF
                jsr     SETREF          ; (C clear)
                ldy     #HDRLEN + 4
                STAMP
                tax
                lda     OPENP + 4       ; its buffer's pages
                sta     HADDRL,x
                tax
                lda     #$40
                sta     USED,x
                sta     USED + 1,x
                sta     USED + 2,x
                sta     USED + 3,x
                sta     MANY            ; (nonzero: MEMHOOK walks)
                clc
                rts

; A = the first of 4 free pages of main memory for a file's buffer, as
; high as they can be (leaving the low pages for gr's), C clear; or C
; set if there are none.
BUFFIND:        ldx     #NPAGES - 4
@try:           lda     USED,x
                ora     USED + 1,x
                ora     USED + 2,x
                ora     USED + 3,x
                beq     @ok
                dex
                cpx     #>BLKLO
                bcs     @try
                rts                     ; (C set)
@ok:            txa
                clc
                rts
.endif

; HMAKE's bytes 1 to 10 of the handle: its size, 8 bytes (its start,
; length and reference number are 0); then the dead object's header, a
; block of bytes, the rest.
HINIT:          .word   HSIZE, 0, 0
                .byte   0
                .byte   TG_BYTES
                .word   HALLOC - HSIZE
                .assert * - HINIT = HSIZE + 2, error, "HINIT"

; The file with reference number X is closed: no longer a handle's (and,
; in the RAM build, its buffer's pages are free).  Keeps X.
.ifdef RAMBUILD
HFREE:          lda     HADDRL,x
                beq     @none
                phx
                tax
                stz     USED,x
                stz     USED + 1,x
                stz     USED + 2,x
                stz     USED + 3,x
                plx
@none:          stz     HADDRL,x
                stz     HADDRH,x
                rts
.endif

; A = the page of the buffer of a handle at A (low byte), X (high): the
; first page that starts at least 11 bytes after it (its 8 bytes and a
; dead object's header), so the page of the address + 266.  Keeps X, Y.
BUFPG:          clc
                adc     #<266
                txa
                adc     #>266
                rts

.ifndef RAMBUILD
; File PREF's buffer, at page OWP, goes to page NWP (from the
; collector's PLACE, or SHIFT).  ProDOS's SET_BUF copies the old buffer
; to the new, from the first byte up, so the new may overlap the old if
; it is below it; but ProDOS refuses a buffer over pages its memory
; bitmap has as used, as the old buffer's are, so they are freed first.
; ProDOS marks the new pages and then frees the old, so the new are
; marked again after.  With the internal $Cxxx ROM switched out around
; the call (CXOFF).
BUFMOVE:        lda     OWP
                cmp     NWP
                beq     @rts            ; (it stays)
                ldx     #0              ; the old pages: free
                jsr     BITMAP4
                jsr     CXOFF
                MLICALL M_SETBUF, SBUFP
                jsr     CXON
                lda     NWP             ; the new: used
                ldx     #$FF
                jmp     BITMAP4
@rts:           rts

; ProDOS's memory bitmap: pages A to A + 3 used (X = $FF) or free (X = 0).
; (The page's bit in its byte B becomes BMSET's: B EOR ((B EOR BMSET)
; AND the bit).)
BITMAP4:        stx     BMSET
                ldy     #4
@page:          pha
                lsr     a               ; the page's byte
                lsr     a
                lsr     a
                tax
                pla
                pha
                phy
                and     #7              ; and its bit
                tay
                lda     BITMAP,x
                eor     BMSET
                and     BITS,y
                eor     BITMAP,x
                sta     BITMAP,x
                ply
                pla
                inc     a
                dey
                bne     @page
                rts
BITS:           .byte   $80, $40, $20, $10, $08, $04, $02, $01

.endif

; The internal $Cxxx ROM off (CXOFF) for an MLI call from the collector,
; which runs with it in: ProDOS may call a card's firmware there.  Then
; back as it was (CXON).  Keep A, X and Y (CXON keeps the carry too).
CXOFF:          pha
                lda     RDCXROM
                sta     CXSAVE
                sta     CLRCXROM
                pla
                rts
CXON:           bit     CXSAVE
                bpl     @rts
                sta     SETCXROM
@rts:           rts

.ifndef RAMBUILD
; C set, with X the reference number, if a handle is at HA (HADDR).
HLOOK:          ldx     #8
@loop:          lda     HADDRL,x
                cmp     HA
                bne     @next
                lda     HADDRH,x
                cmp     HA + 1
                beq     @rts            ; (C set: equal)
@next:          dex
                bne     @loop
                clc
@rts:           rts
.endif

; ---------------------------------------------------------------------------
; to.val.

; to's table: the ROM's (TOTAB, pkgs.s), and to.val.
        MIRROR_ON
TOTAB2:         .byte   3, "str", 1, 2
                .word   TSTRP
                .byte   3, "chr", 1, 1
                .word   TCHR
                .byte   4, "code", 1, 1
                .word   TCODE
                .byte   3, "val", 1, 1
                .word   TVAL
                .byte   4, "keys", 0, 1
                .word   TKEYS
                .byte   0

; hw's table: the ROM's functions, and sleep.
HWTAB2:         .byte   4, "peek", 1, 1
                .word   HPEEK
                .byte   4, "poke", 2, 2
                .word   HPOKE
                .byte   4, "call", 1, 1
                .word   HCALL
                .byte   3, "pdl", 1, 1
                .word   HPDL
                .byte   5, "sleep", 1, 1
                .word   HSLEEP
                .byte   4, "beep", 2, 2
                .word   HBEEP
                .byte   6, "button", 1, 1
                .word   HBUTTON
                .byte   0
        MIRROR_OFF

; con's table: the ROM's (CONTAB, pkgs.s), but get, which may have a
; timeout here (CGETT), and clreol and clreop.
; (RAMBUILD: in MIRROR, as the other tables, with the language's
; handlers by their own names, L_.)
        MIRROR_ON
.ifdef RAMBUILD
CPRINT  = L_CPRINT
CWRITE  = L_CWRITE
CINPUT  = L_CINPUT
CAT     = L_CAT
CHOME   = L_CHOME
CINV    = L_CINV
CTEXT   = L_CTEXT
.endif
CONTAB2:        .byte   5, "print", 0, 255
                .word   CPRINT
                .byte   5, "write", 0, 255
                .word   CWRITE
                .byte   5, "input", 0, 0
                .word   CINPUT
                .byte   2, "at", 0, 2
                .word   CAT
                .byte   4, "home", 0, 0
                .word   CHOME
                .byte   3, "get", 0, 1
                .word   CGETT
                .byte   7, "inverse", 1, 1
                .word   CINV
                .byte   4, "text", 0, 1
                .word   CTEXT
                .byte   6, "clreol", 0, 0
                .word   CCLREOL
                .byte   6, "clreop", 0, 0
                .word   CCLREOP
                .byte   0
        MIRROR_OFF

; con.clreol(): clears the row from the cursor to its end (the Monitor's
; CLREOL); the cursor stays.  Gives null.
CLREOL  = $FC9C
.ifdef RAMBUILD
CCLREOL:        sta     ROMIN           ; (no trampoline: the Monitor's,
                jsr     CLREOL          ; with the ROM in)
                sta     LCBANK1
.else
CCLREOL:        jsr     CLREOL
.endif
                jmp     ENULL
; con.clreop(): clears the screen from the cursor to its end: the rest
; of the row, and every row below it (the Monitor's CLREOP, CALL -958);
; the cursor stays.  Gives null.
; (CLREOP: zp.s)
CCLREOP:        jsr     CLREOP
                jmp     ENULL

.ifndef RAMBUILD
; con.at(x, y): the cursor to column x (0 to 39, or 79 in 80 columns:
; WNDWDTH - 1) of row y (0 to 23), for the next output; con.at(x): to
; column x of its row.  Gives null.  con.at(): where the cursor is, as a
; list [x, y].  (Both are checked before the cursor moves.)
; (Here for the ROM's room; the 128K build's language has it, as CAT in
; pkgs.s, and this table lists that one.)
CAT:            jsr     ECOL            ; (CH: the cursor's column)
                lda     NARGS
                beq     @pos
                ldx     WNDWDTH         ; (40, or 80)
                jsr     ARGLT0          ; x
                pha
                lda     NARGS
                dec     a               ; (A = 1, for y, if not 0)
                beq     @x              ; only x
                ldx     #24
                jsr     ARGLT
                sta     CV
                jsr     VTAB            ; (BASL for the row)
@x:             pla
                sta     CH
                jmp     ENULL
@pos:           lda     #2              ; a list of two integers (0 until
                sta     CNT             ; set: tag 0 and a 0 payload)
                stz     CNT + 1
                jsr     NEWLIST
                lda     CH
                ldy     #1              ; element 0's low byte
                sta     (PTR2),y
                lda     CV
                ldy     #4              ; element 1's
                sta     (PTR2),y
                rts
.endif

; hw.sleep(n): wait about n seconds, to a hundredth (n 0 to 655.35; a
; negative n is an illegal quantity error, and a bigger one a type error,
; from GINTR0), or until Ctrl-C, a break error (CHKBRK).  Gives null.
; Each hundredth is the Monitor's WAIT with A = 61, (26 + 27 A + 5 A^2)
; / 2 = 10,139 cycles, and the loop's 45 or so: 10,184 cycles, 9.98 ms
; at the //e's 1.0205 MHz (on average, with its long cycles).
; (WAIT: the Monitor's delay, zp.s)
; (HWAIT: the same for con.get(t), CGETT, with C set: a key waiting
; ends it, read by the ROM's con.get, CGET, which gives it.  The key is
; looked for before each hundredth, so con.get(0) looks once.)
HSLEEP:         clc
HWAIT:          ror     HKEYQ           ; (bit 7: a key ends it)
                jsr     NUMARG          ; FAC = n
                lda     M1
                bmi     @fcerr          ; (negative)
                lda     #<HUNDRED
                jsr     FMULA
                jsr     FAC2VAL         ; R0 = 100 n
                jsr     GINTR0          ; floored: hundredths, in R0 + 1
@loop:          bit     HKEYQ           ; con.get, with a key waiting?
                bpl     @n
                bit     KBD
                bpl     @n
                jmp     CGET            ; (R0 = it)
@n:             lda     R0 + 1          ; and R0 + 2: one fewer, or done
                bne     @low
                lda     R0 + 2
                beq     @done
                dec     R0 + 2
@low:           dec     R0 + 1
                jsr     CHKBRK
                lda     #61
                jsr     WAIT
                bra     @loop
@done:          jmp     ENULL
@fcerr:         jmp     FCERR
HKEYQ:          .byte   0               ; (HWAIT's: bit 7, con.get)

; con.get(t): as the ROM's con.get (CGET), but given t, it waits at most
; t seconds (0 to 655.35, to a hundredth, as hw.sleep) for a key, and
; gives null if none comes; con.get(0) only looks.  Ctrl-C stops it.
CGETT:          lda     NARGS
                bne     @t
                jmp     CGET            ; (no timeout)
@t:             sec
                bra     HWAIT

; hw.beep(f, s): a tone of f hertz (about 1.6 to 9448) for s seconds (0 or
; more), on the speaker.  Gives null.  Ctrl-C stops it.
; Each half period reads SPKR (a click), then waits: X and Y count 5n
; cycles in all, n = 256 (Y - 1) + X (X 0 is 256), and 4 more for each
; time round the Y loop after the first.  With the rest of the loop
; (45 cycles), a half period is 5n + 4Y + 45, and 5 more when BA, which
; gains BF (n's fraction, in 256ths) each time, carries.  So on average
; it is 5x + 4Y + 45 cycles, x = n + BF / 256, which is
; CLK / 2f at the //e's average clock, CLK = 1,020,484 Hz: x is
; CLK / 10f - 9.8 - 0.8 (Y - 1) (BEEPK, BEEPC and MFOUR5, math.s; the
; Y loop's part is taken off once Y is known).  The number of half
; periods, 2fs, is counted down in BN.  (n first, as s's argument is
; got into R1.)  Interrupts are off meanwhile,
; and a IIgs runs at 1 MHz (its CYAREG's bit 7 clear), as its ID routine,
; IDROUT, tells it from a //e or //c.
BN      = M1                            ; the half periods left (3 bytes,
                                        ; high first, as TOINT leaves them)
BX      = R2                            ; n, low (X)
BY      = R2 + 1                        ; Y
BF      = R2 + 2                        ; n's fraction, in 256ths
BA      = R0                            ; the fractions, added up
SPKR    = $C030                         ; (reading it clicks the speaker)
CYAREG  = $C036                         ; the IIgs's speed: bit 7 fast
IDROUT  = $FE1F                         ; the Monitor's: an RTS, but a
                                        ; IIgs's clears C
HBEEP:          jsr     NUMARG          ; FAC = f
                lda     X1
                beq     @fcerr          ; (0)
                lda     M1
                bmi     @fcerr          ; (negative)
                jsr     STFX            ; FX = f
                lda     #<BEEPK
                jsr     FDIVA
                lda     #<BEEPC
                jsr     FADDA           ; x, for Y = 1
                jsr     STFT            ; (FT = it)
                jsr     @steps
                ldx     BY              ; Y - 1 (BY 0: 256)
                dex
                beq     @s
                stx     IV + 1          ; FAC = Y - 1
                stz     IV
                stz     IV + 2
                ldx     #IV
                jsr     INT2FAC
                lda     #<MFOUR5
                jsr     FMULA
                lda     #<FT
                jsr     FADDA           ; x - 0.8 (Y - 1)
                jsr     @steps
@s:             jsr     ARG1FAC         ; FAC = s
                lda     M1
                bmi     @fcerr          ; (negative)
                jsr     FMULFX
                inc     X1              ; 2fs, the half periods (its
                beq     @fcerr          ; exponent + 1: too big at 0)
                jsr     TOINT           ; (a whole number, 24 bits, in M1:
                bcc     @go             ; BN)
                lda     X1              ; under 1/2: none
                bmi     @fcerr          ; (2^23 or more: too long)
                jmp     ENULL
@fcerr:         jmp     FCERR
@go:            php
                sei
.ifdef RAMBUILD
                sta     ROMIN           ; (the Monitor's, with the ROM in)
.endif
                sec                     ; a IIgs?
                jsr     IDROUT
.ifdef RAMBUILD
                sta     LCBANK1         ; (C is kept)
.endif
                ror     BGSQ            ; (bit 7 clear if so)
                bmi     @half
                lda     CYAREG          ; 1 MHz
                sta     BSPD
                and     #$7F
                sta     CYAREG
; A half period: 45 cycles, and the wait, X and Y (and 5 more when the
; fractions carry).  (Each 256th time, BN's low byte is 0, and the borrow
; takes 10 cycles more.)
@half:          lda     BN + 2          ; 3   BN = 0: the end
                bne     @lo             ; 3
                lda     BN + 1
                bne     @mid
                lda     BN
                beq     @end
                dec     BN
@mid:           dec     BN + 1
@lo:            dec     BN + 2          ; 5
                lda     SPKR            ; 4   a click
                lda     KBD             ; 4   Ctrl-C?
                cmp     #$83            ; 2
                beq     @brk            ; 2
                clc                     ; 2   the fractions
                lda     BA              ; 3
                adc     BF              ; 3
                sta     BA              ; 3
                bcc     @wait           ; 3   (2 and 6: 5 more)
                nop
                nop
                nop
@wait:          ldx     BX              ; 3
                ldy     BY              ; 3
@d:             dex                     ; 5 X - 1, and 5 for each 256
                bne     @d              ; more, 5 more for each 256 more
                dey                     ; with Y, then 4 for each Y but
                bne     @d              ; the last
                bra     @half           ; 3
; (A branch to another page takes a cycle more: none may.)
                .assert >@half = >*, error, "hw.beep's loop crosses a page"
@brk:           sta     KBDSTRB         ; (take the Ctrl-C)
                jsr     @undo
                plp                     ; (interrupts as they were)
                jmp     BRKERR
@end:           jsr     @undo
                plp
                jmp     ENULL
@undo:          bit     BGSQ            ; the IIgs's speed back
                bmi     @1
                lda     BSPD
                sta     CYAREG
@1:             rts
; n (BX, BY) and BF from the FAC, x: n 1 to 65535.
@steps:         jsr     TOINT
                bcs     @fce2
                lda     M1
                bne     @fce2          ; (65536 or more, or negative)
                lda     M1 + 2
                sta     BX
                cmp     #1              ; (C set if not 0)
                lda     M1 + 1
                adc     #0              ; Y: the high byte, + 1 if the
                bne     @y              ; low one isn't 0 (65535: 0, which
                bcc     @fce2          ; is 256; n = 0: too high)
@y:             sta     BY
                lda     FE              ; (the fraction's top byte)
                sta     BF
                stz     BA
                rts
@fce2:         jmp     FCERR
BGSQ:           .byte   0               ; (bit 7 clear: a IIgs)
BSPD:           .byte   0               ; (its speed, before)

; to.val(s) (here, not in the ROM, for room): the value of the expression
; written in s, which may take
; several rows (each ending with a return), as to.str writes them.  It is
; parsed at the end of the code (CODEW) and run there, as an entry is, but
; with every name global.  PARSING is $40 while it is parsed: no ^ under
; an error, and the rows come from s (NEXTL), not the editor.
;
; It runs in the middle of the expression that called it, and may be
; called from deep in a program, so it does what a call does (CALL,
; funcs.s): it saves what the caller still needs on the 6502 stack
; (TVTAB: the state a call saves, then CODEW, TOK, TOKP, NARGS, NNAMES
; and CODEPG), moves the 6502 stack in use to the value stack as a
; frame, laid out as a call's, and parses and runs s with the 6502 stack
; empty; then it puts the 6502 stack and the caller's state back.  So s
; may nest as deeply as an entry at the prompt, wherever to.val is
; called from.  The collector sees the caller's code block and FENV in
; the frame, and moves them there, so CODEP and TOKP are saved as
; offsets in the code block (UNBASE), and made addresses again after
; (REBASE); the code it parsed at CODEW is then forgotten.  s's code gets
; an environment of its own for its locals (PENV), as an entry does, so
; that a let in it (as a comprehension's for has) doesn't write over the
; caller's.  While it is parsed there is no code block (CODEBV and
; CODEBLK 0), as for an entry.
; The expression is gone through
; twice, as an entry is: parsed (and checked) with PSTART ... PEND, then
; run from the tokens.  Each time it must be one expression and then the
; end (T_EOF): anything more is a syntax error.  The value is left in R0.
TVAL:           jsr     STRARG0
                jsr     TVROOM          ; pages free past the heap's end
                sec
                sbc     HEAPNX + 1
                bcc     @gc
                sbc     SAL + 1         ; less s's (its code is usually
                bcc     @gc             ; shorter than its text, which has
                cmp     #4              ; spaces and indents: XTYPER's 12K
                bcs     @roomy          ; is 10K; a collection when there
                                        ; is room is half a second wasted;
                                        ; and a page for the frame, below)
@gc:            jsr     COLLECT         ; too few: make room first
                jsr     STRARG0         ; (s may have moved)
@roomy:         ldx     #3              ; s's view: VSRC, VLEN
@src:           lda     SA,x
                sta     VSRC,x
                dex
                bpl     @src
                jsr     UNBASE          ; CODEP and TOKP as offsets
; The frame, as CALL (funcs.s) makes it: TVTAB's bytes, last first, so
; that its first ones, the state a call saves (SAVETAB), end on top in
; the same order, which the collector relies on (FR_CODEP... in defs.s).
; Nothing may collect until the frame is on the value stack.
                ldx     #TVEND - TVTAB - 1
@save:          ldy     TVTAB,x         ; save what the caller still needs
                lda     a:0,y
                pha
                dex
                bpl     @save
                tsx                     ; move the 6502 stack in use to
                txa                     ; the value stack: $FF - S bytes,
                eor     #$FF            ; and a length byte before them
                sta     T0
                inc     a
                jsr     VALLOC
                ldy     #0
                lda     T0
                STAVSP
                tsx
@spill:         inx
                iny
                lda     $0100,x
                STAVSP
                cpx     #$FF
                bne     @spill
                lda     VSP
                sta     FRAMEV
                lda     VSP + 1
                sta     FRAMEV + 1
                ldx     #$FF            ; and parse and run s on an empty
                txs                     ; one
                jsr     @run
                lda     FRAMEV          ; (anything left above the frame
                sta     VSP             ; is dropped)
                lda     FRAMEV + 1
                sta     VSP + 1
                ldy     #0              ; put the 6502 stack back
                LDAVSP
                eor     #$FF
                tax
                txs                     ; (S as it was first, so that a
                                        ; JSR while it is put back, as
                                        ; the RAM build's LDAVSP is, pushes below
                                        ; it, not over what is put back)
@unspill:       inx
                iny
                LDAVSP
                sta     $0100,x
                cpx     #$FF
                bne     @unspill
                ldy     #0              ; S as it was
                LDAVSP
                tay
                eor     #$FF
                tax
                txs
                tya                     ; and drop the frame
                inc     a
                jsr     DROP
                ldx     #0
@rest:          ldy     TVTAB,x         ; the caller's state again (the
                pla                     ; code block and FENV as the
                sta     a:0,y           ; collector may have moved them)
                inx
                cpx     #TVEND - TVTAB
                bne     @rest
                jmp     REBASE          ; CODEP and TOKP in it again
; Parse s at the end of the heap, as a block of bytes, and run it.
@run:           stz     NNAMES          ; s's locals count from 0, as an
                                        ; entry's do (LOOP clears it)
                stz     CODEBV          ; no code block while parsing
                stz     CODEBLK
                stz     CODEBLK + 1
; The code goes in the heap, past its end, as a block of bytes made
; there once it is parsed: nothing is allocated while it is parsed, so
; it is still the end then.  It may fill what is free up to the next
; memory block, or a page below the value stack (TVROOM).
                clc                     ; CODEW = HEAPNX + HDRLEN, after
                lda     HEAPNX          ; the block's header
                adc     #HDRLEN
                sta     CODEW
                lda     HEAPNX + 1
                adc     #0
                sta     CODEW + 1
                jsr     TVROOM          ; the pages it may start: up to
                sec                     ; the limit's page
                sbc     CODEW + 1
                beq     @mem            ; none
                bcs     @pages
@mem:           jmp     MEMERR
@pages:         sta     CODEPG
                jsr     NEXTLS          ; its first row
                ldx     #$FF            ; (X is no token: a { is a dict's)
                lda     #$40
                jsr     PSTART
                jsr     @expr
                stz     PARSING         ; now run it (as PEND does)
                stz     SKIPN
                lda     HEAPNX          ; the code block: at HEAPNX, as
                sta     PTR1            ; long as the code (and the byte
                sta     CODEBLK         ; at CODEW: PEND copies that too)
                lda     HEAPNX + 1
                sta     PTR1 + 1
                sta     CODEBLK + 1
                lda     #TG_BYTES
                sta     CODEBV
                ldy     #0
                AUXSTA  PTR1
                sec                     ; T0, T1 = CODEW + 1 - HEAPNX
                lda     CODEW
                sbc     HEAPNX
                sta     T0
                lda     CODEW + 1
                sbc     HEAPNX + 1
                sta     T1
                inc     T0
                bne     @size
                inc     T1
@size:          ldy     #1
                lda     T0
                AUXSTA  PTR1
                iny
                lda     T1
                AUXSTA  PTR1
                clc                     ; HEAPNX past it
                lda     HEAPNX
                adc     T0
                sta     HEAPNX
                lda     HEAPNX + 1
                adc     T1
                sta     HEAPNX + 1
                jsr     NEXT            ; its first token (CODEP is at
                                        ; its start, from PSTART)
                jsr     PENV            ; its locals (a for's let in a
                                        ; comprehension), not the caller's
@expr:          jsr     EXPR1           ; one expression, then the end
                lda     #T_EOF
                jmp     EXPECT

; TVTAB: what to.val saves in its frame, each a zero-page address.  It
; starts as SAVETAB (listing.s) does, the state a call saves, in the same
; order, so that the frame looks like a call's to the collector (ROOTS,
; gc.s), which finds the caller's code block, FRAMEV and FENV at their
; places (FR_CODEB... in defs.s); then the rest that the caller still
; needs: CODEW, TOK, TOKP, NARGS, NNAMES and CODEPG.
TVTAB:          .byte   CODEP, CODEP + 1, LOOPD, CODEBV, CODEBLK
                .byte   CODEBLK + 1, FRAMEV, FRAMEV + 1, FENV, FENV + 1
                .byte   FENV + 2, QUIET
                .byte   CODEW, CODEW + 1, TOK, TOKP, TOKP + 1, NARGS
                .byte   NNAMES, CODEPG
TVEND:
                .assert FR_CODEP = 1 && FR_LOOPD = 3 && FR_CODEB = 4, error, "TVTAB"
                .assert FR_FRAMEV = 7 && FR_FENV = 9, error, "TVTAB"

; A = the page to.val's code must end below: the next memory block's
; (HEAPLIM), or a page below the value stack's (the heap's RESERVE), if
; that is lower.
TVROOM:         lda     VSP + 1
                dec     a
                cmp     HEAPLIM
                bcc     @low
                lda     HEAPLIM
@low:           rts

; ---------------------------------------------------------------------------
; Memory blocks.
;
; A block is fixed memory that a value stands for: a heap object of type
; TG_MEM (defs.s), 7 bytes, the header and then the memory's start and
; length (2 bytes each).  The object moves, as any does, but the memory
; doesn't; while the object is live, the memory is the block's, and no
; other block or heap object may be there.  gr.page and os.bload make
; blocks.
;
; A block may be in $0300-$033F (page 3's free bytes), or in the heap's
; memory, from $2000 up to a page below the value stack.  It takes whole
; pages (two blocks can't share a page); USED marks each page a block
; has.  After each collection (MEMHOOK, the collector's hook) the live
; blocks are found again by walking the heap, and USED marked afresh.
;
; The heap goes round the blocks in its memory (docs/values.md, "Memory
; blocks"):
; - Allocating, it stops before the next block above HEAPNX (HEAPLIM, the
;   page before it, so that there are always 3 bytes free there).  An
;   object that doesn't fit there goes past it: STEPBLK makes the rest of
;   the memory up to the block's end a dead object (a block of bytes, as
;   a dead string would be), which the heap's walks step over.
; - Compacting, PLACE puts each live object at the next place where it
;   fits below the next block, making such a dead object over each block
;   it passes (in the collector's pass 2, when objects move).  So objects
;   from above a block move down below it when there is room.
; - The value stack stays above the highest block (VSFLR).
; - Making a block where there are objects (MKBLOCK, after a collection,
;   when the live objects are end to end): the objects from the first one
;   in its way to the heap's end are moved up past it, each to the next
;   place where it fits, stepping over the other blocks, and everything
;   that points to them is moved with them (SHIFT).  If there is no room
;   for them, that fails.
;
; After a collection every object in the heap is live, but for the dead
; objects over blocks.

; Make a block at RS for RL bytes: R0 = it, with C clear; or C set, with
; A = E_INUSE, if that memory can't be had.
; The object is made first, in R2 (a root) while the collector runs, so
; that its memory is free if any is: a block that is no longer kept goes
; at a collection.  Then no block may have its pages, and objects in its
; way are moved past it (SHIFT).  In the heap's memory it must start at
; $2000 or above (the heap starts a page below, so there is room for a
; dead object before it) and end a page below the value stack.  Uses MP.
MKFAIL:         lda     #E_INUSE        ; (for branches)
                sec
                rts
MKBLOCK:        ldx     #0
                jsr     PAGES           ; RSP, REP: its pages
                bcs     MKFAIL          ; (past $FFFF)
                lda     RSP
                cmp     #3
                bne     @heap
                lda     RL + 1          ; in page 3: RS + RL <= $0340
                bne     MKFAIL
                lda     RS
                clc
                adc     RL
                bcs     MKFAIL
                cmp     #$41
                bcs     MKFAIL
                bra     @make
.ifdef RAMBUILD
@heap:          cmp     #>BLKLO         ; or main memory's free pages
                bcc     MKFAIL
                lda     REP
                cmp     #NPAGES + 1
                bcs     MKFAIL
.else
@heap:          cmp     #>HEAPLO + 1    ; or in the heap's memory
                bcc     MKFAIL
                lda     REP             ; (a page below the value stack:
                cmp     VSP + 1         ; RESERVE)
                bcs     MKFAIL
.endif
@make:          lda     #7              ; the object: start and length 0
                sta     T0              ; until it has its memory (a block
                stz     T1              ; of no pages)
                lda     #TG_MEM
                jsr     ALLOCR0
                ldx     #R0
                ldy     #R2
                jsr     MOVR            ; R2 = it
                stz     FREED
                jsr     COLLECT         ; (MEMHOOK: USED)
                lda     FREED           ; a block given up: again, so that
                beq     @kept           ; the heap no longer steps over it
                jsr     COLLECT
@kept:          ldx     RSP
@used:          cpx     REP             ; the pages: no block's
                bcs     @objs
                lda     USED,x
                bne     MKFAIL
                inx
                bra     @used
@objs:
.ifndef RAMBUILD
                lda     RSP             ; in the heap's memory: out of
                cmp     #3              ; the way, the objects in it
                beq     @take
                jsr     INWAY           ; (and SHIFT)
                bcs     MKFAIL
.endif
@take:          lda     #1              ; the pages are the block's
                jsr     MARKRS
                sta     MANY
                jsr     SETLIM          ; (HEAPLIM and VSFLR with it)
                lda     R2 + 1          ; the start and length into the
                sta     MP              ; object
                lda     R2 + 2
                sta     MP + 1
                ldy     #HDRLEN + 3
@fill:          lda     RS - HDRLEN,y
                STAMP
                dey
                cpy     #HDRLEN
                bcs     @fill
                jsr     R2TOR0          ; R0 = it
                clc
                rts

; USED = A for each of the new block's pages, RSP up to REP (MARKRS),
; or RSP + Y up to REP + Y (MARKY).  Keeps A.
MARKRS:         ldy     #0
MARKY:          ldx     RSP,y
@mark:          pha
                txa
                cmp     REP,y
                pla
                bcs     @rts
                sta     USED,x
                inx
                bra     @mark
@rts:           rts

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

.ifndef RAMBUILD
; Move the objects in the way of a block at pages RSP up to REP out of
; it (SHIFT), if there are any: the first object (walking the heap, after
; a collection) that ends after RSP * 256 - 3 (those 3 bytes are for the
; dead object that will step over the block), or the handle before it if
; it is an open file's buffer, and those after it.  C clear if there are
; none, or they moved; C set if they can't.  Uses MP, HP, RP and HA.
INWAY:          jsr     MPFIRST         ; MP = HEAPLO
@loop:          bcs     @none           ; (at the end)
                ldy     #1              ; in the way if end + 3 > RSP *
                lda     (MP),y          ; 256: if end + 2 is in page RSP
                clc                     ; or above
                adc     MP
                tax
                iny
                lda     (MP),y
                adc     MP + 1
                cpx     #$FE            ; (+ 2: one more page if the low
                adc     #0              ; byte is $FE or $FF)
                cmp     RSP
                bcs     @way
                jsr     MPNEXT          ; no: the next
                bra     @loop
@none:          clc
                rts
@way:           lda     MP              ; an open file's buffer, after its
                sec                     ; handle (HSIZE bytes before it)?
                sbc     #HSIZE          ; The handle is in the way too
                sta     HA
                lda     MP + 1
                sbc     #0
                sta     HA + 1
                jsr     HLOOK
                bcc     SHIFT
                lda     HA
                sta     MP
                lda     HA + 1
                sta     MP + 1          ; (and on into SHIFT)

; Move the objects from MP (INWAY's) up to HEAPNX out of the way of the
; block at pages RSP up to REP (SHIFT), stepping over the other blocks.
; First the plan, walking them in order with SPC where the next one goes
; (MP at first): each live object goes at SPC, or past the next block if
; it doesn't fit below it with 3 bytes to spare, and so on (the new
; block's pages are marked, as 2, so that it is one of them).  An object
; never moves down, so the bytes can be copied from the last down.  The
; dead objects over the old blocks are dropped: the space an object skips
; becomes a gap, which will be a dead object (a block of bytes) again,
; at least 3 bytes long.  An open file's handle moves with its buffer
; after it (OBJEND), or stays; its old buffer is dropped too.  The plan
; is two tables in MSTK's memory, which is free outside a collection:
; - RUNS: the runs of objects that move, each from its start to its end
;   (the old addresses) and how far, 6 bytes each; objects next to each
;   other that move as far are one run.  HP points to the last.
; - GAPS: the gaps, from their start to their end (the new addresses), 4
;   bytes each, up to RP while planning, and then MP (SHPTR uses RP).
; Then everything that points into a run is moved by as much (SHMOVE),
; and HEAPNX goes to where the last object ends; it must be a page below
; the value stack (RESERVE).  C set if it can't be done (no room, or a
; table full): then nothing has moved.  Uses MP, HP and RP.
RUNS    = MSTK
RUNSEND = MSTK + $600                   ; (an entry may start below it)
GAPS    = MSTK + $700
                .assert <GAPS = 0, error, "GAPS"
GAPSEND = MSTKEND                       ; (a whole number of entries)
                                        ; (RP: a run or a gap)

SHIFT:          lda     #2              ; the new block's pages: 2
                jsr     MARKRS
                lda     MP              ; SPC = MP
                sta     SPC
                lda     MP + 1
                sta     SPC + 1
                lda     #<(RUNS - 6)    ; no runs
                sta     HP
                lda     #>(RUNS - 6)
                sta     HP + 1
                lda     #<GAPS          ; no gaps
                sta     RP
                lda     #>GAPS
                sta     RP + 1
                jsr     MPEND           ; at the end?
                bra     @item
@next:          jsr     MPNEXT          ; MP = the next (by SPS)
@item:          bcc     @size
                jmp     @done
@size:          ldy     #1              ; SPS = its size
                lda     (MP),y
                sta     SPS
                iny
                lda     (MP),y
                sta     SPS + 1
                lda     MP              ; a dead object over an old block
                clc                     ; ends at the start of a page
                adc     SPS             ; after one of that block's (1:
                bne     @live           ; an old block's); a live one
                lda     MP + 1          ; doesn't end in a block's page
                adc     SPS + 1
                tax
                lda     USED - 1,x
                dec     a
                beq     @next           ; (dead: dropped)
@live:          lda     MP              ; an open file's handle?
                sta     HA
                lda     MP + 1
                sta     HA + 1
                jsr     HLOOK
                lda     #0
                rol     a
                sta     HFLAG
                lda     SPC             ; SPP = where it goes: from SPC
                sta     SPP
                lda     SPC + 1
                sta     SPP + 1
@place:         lda     SPP             ; SPE = the page of its end + 2
                ldx     SPP + 1         ; (a handle's: the page after its
                jsr     OBJEND          ; buffer)
                bcs     @full
                sta     SPE
                ldx     SPP + 1         ; it fits below the next block
                jsr     NEXTUSED        ; (or there is none) if SPE is
                cpx     #NPAGES         ; below the block's page
                bcs     @fits
                cpx     SPE
                beq     @step
                bcs     @fits
@step:          jsr     ENDUSED         ; no: try past that block
                stz     SPP
                stx     SPP + 1
                bra     @place
@full:          jmp     @fail           ; (for branches)
@fits:          lda     SPP             ; SHO = how far: SPP - MP
                sec
                sbc     MP
                sta     SHO
                lda     SPP + 1
                sbc     MP + 1
                sta     SHO + 1
                ldx     HFLAG           ; a handle that moves goes $500
                beq     @fits1          ; up at least, so that its new
                cmp     #5              ; buffer is past the old one
                bcs     @fits1          ; (ProDOS copies it from the
                ora     SHO             ; first byte up)
                beq     @fits1          ; (it stays)
                lda     MP
                sta     SPP
                lda     MP + 1
                clc
                adc     #5
                sta     SPP + 1
                bcs     @full
                bra     @place
@fits1:         lda     SPP             ; a gap from SPC to SPP?
                cmp     SPC
                bne     @gap
                lda     SPP + 1
                cmp     SPC + 1
                beq     @far
@gap:           jsr     PUSHGAP
                bcs     @full
@far:           lda     SHO             ; not moving at all: no run
                ora     SHO + 1
                beq     @adv
                lda     HFLAG           ; (a handle: a run of its own)
                bne     @new
                lda     HP + 1          ; the last run, if there is one,
                cmp     #>RUNS          ; ends at MP and moves as far:
                bcc     @new            ; this one is in it too
                ldy     #2
                lda     (HP),y
                cmp     MP
                bne     @new
                iny
                lda     (HP),y
                cmp     MP + 1
                bne     @new
                iny
                lda     (HP),y
                cmp     SHO
                bne     @new
                iny
                lda     (HP),y
                cmp     SHO + 1
                beq     @end
@new:           lda     HP              ; or a new run, from MP
                clc
                adc     #6
                sta     HP
                bcc     @new1
                inc     HP + 1
@new1:          lda     HP + 1          ; (the table full)
                cmp     #>RUNSEND
                bcs     @fail
                ldy     #0
                lda     MP
                sta     (HP),y
                iny
                lda     MP + 1
                sta     (HP),y
                ldy     #4
                lda     SHO
                sta     (HP),y
                iny
                lda     SHO + 1
                sta     (HP),y
@end:           ldy     #2              ; the run ends at this one's end
                lda     MP
                clc
                adc     SPS
                sta     (HP),y
                iny
                lda     MP + 1
                adc     SPS + 1
                sta     (HP),y
@adv:           lda     SPP             ; SPC = where it will end
                clc
                adc     SPS
                sta     SPC
                lda     SPP + 1
                adc     SPS + 1
                sta     SPC + 1
                lda     HFLAG           ; a handle: a gap to its buffer's
                beq     @adv1           ; end (SPE; to be a dead object),
                stz     SPP             ; and its old buffer is dropped
                lda     SPE
                sta     SPP + 1
                jsr     PUSHGAP
                bcs     @fail
                stz     SPC
                lda     SPE
                sta     SPC + 1
                jsr     MPNEXT          ; (MP = the old buffer)
@adv1:          jmp     @next
@fail:          lda     #0              ; the new block's pages: not yet
                jsr     MARKRS
                sec
                rts
@done:          lda     VSP             ; a page below the value stack:
                cmp     SPC             ; VSP - SPC at least a page (C
                lda     VSP + 1         ; set and a high byte of 1 or
                sbc     SPC + 1         ; more)
                bcc     @fail
                beq     @fail
                lda     RP              ; MP = the gaps' end
                sta     MP
                lda     RP + 1
                sta     MP + 1
                jsr     SHMOVE
                lda     SPC             ; HEAPNX = where the last ends
                sta     HEAPNX
                lda     SPC + 1
                sta     HEAPNX + 1
                clc
                rts

.endif

; MP = HEAPLO, the heap's first object (MPFIRST), or the object after
; MP's (MPNEXT); then C set if MP is at the heap's end, HEAPNX (MPEND).
; Uses Y.
MPFIRST:        stz     MP              ; (HEAPLO is a page start)
                lda     #>HEAPLO
                sta     MP + 1
                bra     MPEND
MPNEXT:         ldy     #1              ; MP += the object's size
                LDAMP
                clc
                adc     MP
                pha
                iny
                LDAMP
                adc     MP + 1
                sta     MP + 1
                pla
                sta     MP
MPEND:          lda     MP
                cmp     HEAPNX
                lda     MP + 1
                sbc     HEAPNX + 1
                rts

.ifdef RAMBUILD
                .include "auxblk.s"     ; (aux blocks: gr.dpage)
.endif

.ifndef RAMBUILD
; Carry out SHIFT's plan.  First every value that points into a run, in
; the roots and in the heap's objects, is moved as far as the run (SHVAL,
; through the collector's ROOTS, WALK and FIELDS, in the internal $Cxxx
; ROM), and the raw pointers OBJ, SA and SB; CODEP and TOKP, in the
; running code block, are offsets in it meanwhile (UNBASE, REBASE, as in
; COLLECT).  Then the runs' bytes, from the last run's last byte down;
; then the gaps' dead objects (from MP down to GAPS).
SHMOVE:         jsr     UNBASE
                sta     SETCXROM        ; (the collector's routines)
                lda     #<SHVAL         ; the roots (and GVEC = SHVAL
                ldx     #>SHVAL         ; for each object's values)
                jsr     ROOTS
                lda     #<SHOBJ
                ldx     #>SHOBJ
                jsr     WALK
                sta     CLRCXROM
                ldx     #OBJ            ; the raw pointers
                jsr     SHPTR
                ldx     #SA
                jsr     SHPTR
                ldx     #SB
                jsr     SHPTR
                jsr     REBASE          ; (CODEBLK may have moved)
@run:           lda     HP + 1          ; each run, from the last
                cmp     #>RUNS
                bcc     @gaps
                ldy     #2              ; A1 = its end, A4 = where that
                lda     (HP),y          ; goes
                sta     A1L
                ldy     #4
                clc
                adc     (HP),y
                sta     A4L
                ldy     #3
                lda     (HP),y
                sta     A1L + 1
                ldy     #5
                adc     (HP),y
                sta     A4L + 1
@copy:          ldy     #0              ; down to its start
                lda     A1L
                cmp     (HP),y
                bne     @byte
                iny
                lda     A1L + 1
                cmp     (HP),y
                beq     @prev
@byte:          lda     A1L             ; A1 -= 1, A4 -= 1
                bne     @1
                dec     A1L + 1
@1:             dec     A1L
                lda     A4L
                bne     @2
                dec     A4L + 1
@2:             dec     A4L
                lda     (A1L)
                sta     (A4L)
                bra     @copy
@prev:          jsr     SHHAND          ; (a handle's buffer)
                lda     HP
                sec
                sbc     #6
                sta     HP
                bcs     @run
                dec     HP + 1
                bra     @run
@gaps:          lda     MP              ; each gap, from the last: a dead
                bne     @dead           ; object
                lda     MP + 1
                cmp     #>GAPS
                beq     @rts
@dead:          lda     MP              ; MP -= 4: the gap
                sec
                sbc     #4
                sta     MP
                bcs     @dead1
                dec     MP + 1
@dead1:         ldy     #0              ; from its start (HP) to its end
                lda     (MP),y
                sta     HP
                iny
                lda     (MP),y
                sta     HP + 1
                iny
                lda     (MP),y
                pha
                iny
                lda     (MP),y
                tax
                pla
                jsr     DEAD
                bra     @gaps
@rts:           rts

; For WALK: the values of the object at GV (FIELDS calls SHVAL for each).
SHOBJ:          lda     GV
                sta     GP
                lda     GV + 1
                sta     GP + 1
                jsr     SETGE
                jmp     FIELDS

; For ROOTS and FIELDS: if the value at GQ points into a run (HEAPV: an
; object in the heap), move its address as far as the run (SHPTR on GR,
; which is put back, moved or not).
SHVAL:          jsr     HEAPV           ; GR = where it points
                bcc     @rts
                ldx     #GR
                jsr     SHPTR
                ldy     #1
                lda     GR
                sta     (GQ),y
                iny
                lda     GR + 1
                sta     (GQ),y
@rts:           rts

; The same for the raw pointer at zero-page X: if the address there is
; in a run (from its start to its end), move it as far as the run.  Keeps
; X.  Uses RP.  The runs are in order, so the search stops at one that
; starts after it.
SHPTR:          lda     #<RUNS
                sta     RP
                lda     #>RUNS
                sta     RP + 1
@loop:          lda     HP              ; past the last run: no
                cmp     RP
                lda     HP + 1
                sbc     RP + 1
                bcc     @rts
                ldy     #0              ; before this one's start: no
                lda     0,x
                cmp     (RP),y
                iny
                lda     1,x
                sbc     (RP),y
                bcc     @rts
                iny                     ; before its end: in it
                lda     0,x
                cmp     (RP),y
                iny
                lda     1,x
                sbc     (RP),y
                bcc     @yes
                lda     #6              ; the next
                jsr     ADDRP
                bra     @loop
@yes:           iny                     ; as far as it moves
                lda     0,x
                clc
                adc     (RP),y
                sta     0,x
                iny
                lda     1,x
                adc     (RP),y
                sta     1,x
@rts:           rts

; A gap from SPC to SPP into GAPS; C set if the table is full.
PUSHGAP:        lda     RP + 1
                cmp     #>GAPSEND
                bcs     @rts
                ldy     #3
@copy:          lda     SPC,y
                sta     (RP),y
                dey
                bpl     @copy
                .assert SPP = SPC + 2, error, "SPC"
                lda     #4
                jsr     ADDRP
                clc
@rts:           rts

; After SHMOVE copied the run at HP: if it is an open file's handle (its
; old start in HADDR), its buffer moves now, while the old one is intact
; (nothing below it has been copied yet) and the new one free (what was
; there has been copied already); and HADDR has its new address.
SHHAND:         ldy     #0
                lda     (HP),y
                sta     HA
                iny
                lda     (HP),y
                sta     HA + 1
                jsr     HLOOK
                bcc     @rts
                stx     PREF
                ldy     #4              ; HADDR = its new start
                lda     HA
                clc
                adc     (HP),y
                sta     HADDRL,x
                pha
                iny
                lda     HA + 1
                adc     (HP),y
                sta     HADDRH,x
                tax
                pla
                jsr     BUFPG
                sta     NWP
                lda     HA              ; (HA: the old start)
                ldx     HA + 1
                jsr     BUFPG
                sta     OWP
                jmp     BUFMOVE
@rts:           rts

; RP += A.
ADDRP:          clc
                adc     RP
                sta     RP
                bcc     @rts
                inc     RP + 1
@rts:           rts

; X = the first page from page X up that a block has (NPAGES if none).
NEXTUSED:       cpx     #NPAGES
                bcs     @rts
                lda     USED,x
                bne     @rts
                inx
                bra     NEXTUSED
@rts:           rts

; X = the first page after page X (a block's) that no block has.
ENDUSED:        inx
                cpx     #NPAGES
                bcs     @rts
                lda     USED,x
                bne     ENDUSED
@rts:           rts

; A = the page of the end + 2 of an object of SPS bytes at A (low), X
; (high), or for an open file's handle (HFLAG) the page after its buffer
; (BUFPG): the page that must be below the next block for it to fit
; there.  C set if that is past $FFFF.  Keeps X.
OBJEND:         ldy     HFLAG
                bne     BUFEND
                clc
                adc     SPS
                tay
                txa
                adc     SPS + 1
                bcs     @rts
                cpy     #$FE            ; (+ 2: one more page if the low
                adc     #0              ; byte is $FE or $FF)
@rts:           rts
; A = the page after the buffer of a handle at A (low), X (high): BUFPG
; + 4.  C clear.  Keeps X, Y.
BUFEND:         jsr     BUFPG
                clc
                adc     #4
                rts

; A dead object (a block of bytes) at HP, up to page X's start (DEADX),
; or up to A (low), X (high) (DEAD).  Keeps X.
DEADX:          lda     #0
DEAD:           sec                     ; its size: the end - HP
                sbc     HP
                ldy     #1
                sta     (HP),y
                txa
                sbc     HP + 1
                iny
                sta     (HP),y
                lda     #TG_BYTES
                sta     (HP)
                rts

; ALLOCH's hook (HOLEHK, defs.s), STEPBLK: the object doesn't fit below
; HEAPLIM.
; If there is a block above HEAPNX, step over it: a dead object (a block
; of bytes) from HEAPNX to the block's end, HEAPNX there, HEAPLIM the
; next; C clear, to try again.  C set if there is none.  Keeps T0-T3.
STEPBLK:        ldx     HEAPLIM         ; the block's first page
                inx
                sec                     ; (none: HEAPLIM is $FF; C set)
                beq     @rts
                jsr     ENDUSED         ; and X = its end
                lda     HEAPNX          ; the dead object, at HEAPNX
                sta     HP
                lda     HEAPNX + 1
                sta     HP + 1
                jsr     DEADX
                stz     HEAPNX          ; HEAPNX at the block's end
                stx     HEAPNX + 1
                jsr     SETLIM
                clc
@rts:           rts

; The collector's hook (PLACEHK, defs.s), from UNTHR for each object at
; GV, with GF where the next live object goes: if the object is live and
; doesn't fit below the next block above GF (with 3 bytes to spare), move
; GF past that block, and so on.  In pass 2, when objects move, the space
; GF passes becomes a dead object, as STEPBLK makes.
; Each pass starts with GV at HEAPLO: then BNEXT = the first block's page
; (NPAGES: none), and GPASS goes from 1 to 0 (pass 1) or 0 to 1 (pass 2;
; MEMHOOK sets it back to 1 after each collection).  With no block above
; GF, nothing more is done.
; An open file's handle (at an address in HADDR; NEXTH is the next to
; come) is followed by a dead object with ProDOS's buffer in it.  If the
; handle is no longer kept, its file is closed in pass 1, before anything
; moves (if ProDOS can't, the handle is kept, as if live, to try again
; at the next collection).  If it is, its buffer goes with it: at the first page after it
; that leaves room for a dead object's header (BUFPG), and it must fit
; below the next block too.  Once GV is past the old buffer (BPEND), GF
; goes to the new buffer's end, and in pass 2 the space from the handle
; to there becomes a dead object and ProDOS moves the buffer (PENDGO):
; everything before has moved by then, and nothing after has, so the old
; buffer is intact and the new one free.  The ROM moves only the handle.
; A live object's header may be threaded (gc.s): then its size is at the
; end of the chain.  Uses HP; must keep GV, GT and the collector's other
; state but GF.
PLACE:          lda     GV              ; at the start of a pass?
                bne     @pend
                lda     GV + 1
                cmp     #>HEAPLO
                bne     @pend
                lda     GPASS
                eor     #1
                sta     GPASS
                ldx     #>HEAPLO
                jsr     NEXTUSED
                stx     BNEXT
                stz     BPEND
                stz     HFLAG           ; (SHIFT may have left it set, if
                                        ; it failed at a handle: then the
                                        ; first object would be taken
                                        ; for one, in pass 1 only)
                lda     #<(HEAPLO - 1)  ; NEXTH: the first handle, from
                sta     HA              ; HEAPLO
                lda     #>(HEAPLO - 1)
                sta     HA + 1
                jsr     FINDH
@pend:          lda     BPEND           ; past a handle's old buffer?
                beq     @h
                lda     GV + 1
                cmp     BPENDE
                bcc     @h
                jsr     PENDGO
@h:             lda     GV              ; a handle?
                cmp     NEXTH
                bne     @mid
                lda     GV + 1
                cmp     NEXTH + 1
                bne     @mid
                lda     GV              ; NEXTH: the next after it
                sta     HA
                lda     GV + 1
                sta     HA + 1
                lda     NEXTR
                sta     PREF
                jsr     FINDH
                lda     (GV)            ; live?
                bpl     @hlive
                lsr     a
                bcs     @hlive
                ldx     PREF            ; the one-shot file's: kept until
                cpx     ONEREF          ; CLOSE1
                beq     @keep
                stx     GCLOSEP + 1     ; no (pass 1): close its file now,
                                        ; while its buffer is as ProDOS
                lda     GF              ; left it.  (GF is A4L, $42:
                pha                     ; ProDOS's driver call puts its
                lda     GF + 1          ; command and unit there, as CLOSE
                pha                     ; writes out a file that was
                jsr     CXOFF           ; written.)
                MLICALL M_CLOSE, GCLOSEP
                jsr     CXON            ; (keeps C)
                pla
                sta     GF + 1
                pla
                sta     GF
                bcs     @keep
                ldx     PREF            ; closed: no longer a handle
                stz     HADDRL,x
                stz     HADDRH,x
                rts
@keep:          lda     (GV)            ; ProDOS keeps the file open (a
                ora     #1              ; disk gone, say): so the handle
                sta     (GV)            ; and its buffer are kept, marked
                                        ; live, until a later collection
                                        ; closes it (or os.quit does)
@hlive:         lda     GV              ; the old buffer's end (BPENDE)
                sta     POLD
                ldx     GV + 1
                stx     POLD + 1
                jsr     BUFEND
                sta     BPENDE
                lda     #1
                sta     BPEND
                sta     HFLAG
@mid:           lda     BNEXT           ; no block above GF: done
                cmp     #NPAGES
                beq     @rts
                lda     (GV)            ; live: threaded (top bit clear),
                bpl     @live           ; or marked
                lsr     a
                bcc     @rts
@live:          lda     GV              ; HP = the end of the chain: its
                sta     HP              ; header
                lda     GV + 1
                sta     HP + 1
@chain:         lda     (HP)
                bmi     @size
                ldy     #1
                lda     (HP),y
                tax
                iny
                lda     (HP),y
                sta     HP + 1
                stx     HP
                bra     @chain
@size:          ldy     #1              ; SPS = its size
                lda     (HP),y
                sta     SPS
                iny
                lda     (HP),y
                sta     SPS + 1
@fit:           lda     GF              ; it fits if the page of its end
                ldx     GF + 1          ; + 2 (OBJEND) is below page BNEXT
                jsr     OBJEND
                bcs     @past
                cmp     BNEXT
                bcc     @rts
@past:          ldx     BNEXT           ; no: past the block, to X
                jsr     ENDUSED
                lda     GPASS           ; (pass 2: the dead object)
                beq     @moved
                lda     GF
                sta     HP
                lda     GF + 1
                sta     HP + 1
                jsr     DEADX
@moved:         stz     GF
                stx     GF + 1
                jsr     NEXTUSED        ; the next block
                stx     BNEXT
                cpx     #NPAGES
                bne     @fit
@rts:           lsr     HFLAG           ; a handle: where it goes
                bcc     @rts1
                lda     GF
                sta     PNEW
                ldx     GF + 1
                stx     PNEW + 1
                lda     GPASS           ; (pass 2: its new address)
                beq     @rts1
                ldy     PREF
                lda     GF
                sta     HADDRL,y
                txa
                sta     HADDRH,y
@rts1:          rts

; NEXTH = the lowest address in HADDR above HA ($FFFF if none), and
; NEXTR its reference number.
FINDH:          lda     #$FF
                sta     NEXTH
                sta     NEXTH + 1
                ldx     #8
@loop:          lda     HA              ; above HA?
                cmp     HADDRL,x
                lda     HA + 1
                sbc     HADDRH,x
                bcs     @next
                lda     HADDRL,x        ; and below NEXTH?
                cmp     NEXTH
                lda     HADDRH,x
                sbc     NEXTH + 1
                bcs     @next
                lda     HADDRL,x
                sta     NEXTH
                lda     HADDRH,x
                sta     NEXTH + 1
                stx     NEXTR
@next:          dex
                bne     @loop
                rts

; The handle PLACE saw last went to PNEW: GF = the end of its new buffer
; (at the first page after it, BUFPG, 1K).  In pass 2, the space from
; the handle's end to there becomes a dead object, and ProDOS moves the
; buffer from where it was, after the handle's old place (POLD), to
; there (BUFMOVE).
PENDGO:         stz     BPEND
                lda     PNEW
                ldx     PNEW + 1
                jsr     BUFPG
                sta     NWP
                clc                     ; ENDPG: the page after it
                adc     #4
                sta     ENDPG
                lda     GPASS
                beq     @gf
                lda     PNEW            ; HP = the handle's end
                clc
                adc     #HSIZE
                sta     HP
                lda     PNEW + 1
                adc     #0
                sta     HP + 1
                ldx     ENDPG           ; the dead object, to the buffer's
                jsr     DEADX           ; end
                lda     POLD
                ldx     POLD + 1
                jsr     BUFPG
                sta     OWP
                jsr     BUFMOVE
@gf:            stz     GF
                lda     ENDPG
                sta     GF + 1
                rts

.endif

.ifndef RAMBUILD
; The collector's hook (GCHOOK, defs.s): after a collection, mark the
; pages of the blocks that are live (if any may be), then HEAPLIM and
; VSFLR from them (SETLIM).  Keeps T0-T3, as COLLECT must.  Uses MP.
; MANY is 0 once a walk has found no block, until one is made: the heap
; isn't walked when there can't be any.
; The pages that were a block's are $80 while the heap is walked, and
; MARKMP sets those still a block's to 1; any left at $80 were given up
; in this collection (FREED), which still stepped over them.
; If the heap's last objects were a handle and its buffer, PLACE wasn't
; called after them: the buffer moves now (PENDGO), and the heap ends
; after it.
MEMHOOK:        lda     BPEND
                beq     @gpass
                jsr     PENDGO          ; (in pass 2 still: GPASS is 1)
                stz     HEAPNX          ; (GF is a page start)
                lda     GF + 1
                sta     HEAPNX + 1
@gpass:         lda     #1              ; (PLACE: the next pass is 1)
                sta     GPASS
                lda     MANY
                beq     SETLIM
                stz     MANY
                ldx     #0              ; a block's pages: $80
@clear:         lda     USED,x
                beq     @c1
                lda     #$80
@c1:            sta     USED,x
                inx
                cpx     #NPAGES
                bne     @clear
                jsr     MPFIRST         ; walk the heap, from HEAPLO
@loop:          bcs     @freed          ; (at the end)
                lda     (MP)
                cmp     #TG_MEM
                bne     @next
                jsr     MARKMP
@next:          jsr     MPNEXT
                bra     @loop
@freed:         ldx     #0              ; pages still $80: no block's now
@page:          lda     USED,x
                bpl     @p1
                sta     FREED           ; (nonzero)
                stz     USED,x
@p1:            inx
                cpx     #NPAGES
                bne     @page           ; (and on into SETLIM)
; HEAPLIM = the page before the first block above HEAPNX ($FF if none),
; and VSFLR = the page after the highest block in the heap's memory (0
; if none), from USED.
SETLIM:         ldx     HEAPNX + 1
                jsr     NEXTUSED
                dex
                cpx     #NPAGES - 1     ; (none: $FF)
                bne     @lim
                ldx     #$FF
@lim:           stx     HEAPLIM
                ldx     #NPAGES - 1
@high:          lda     USED,x
                bne     @flr
                dex
                cpx     #>HEAPLO
                bcs     @high
                ldx     #$FF            ; (none: 0)
@flr:           inx
                stx     VSFLR
                rts

.else
; (RAMBUILD: the heap is aux memory and the blocks main memory, so they
; never meet, and HEAPLIM and VSFLR stay as COLDOS set them.  A file's
; buffer is 4 pages of main memory, its pages $40 in USED.)
; The collector's hook (GCHOOK, through MHOOK): after a collection, mark
; the pages of the blocks that are live as 1 in USED (those given up
; become 0, and FREED nonzero), and see which open files' handles are
; live (HADDRH, by reference number): the others are closed (but the
; one-shot file's, which CLOSE1 closes), and their buffers freed.  A
; file ProDOS can't close (a disk taken out) stays open, to be closed at
; a later collection, or by os.quit.  MANY is 0 once a walk has found no
; block and no file is open: then the heap isn't walked.
MEMHOOK:        lda     #1              ; (APLACE: the next pass is 1)
                sta     GPASS
                lda     MANY
                bne     @walk
                rts
@walk:          stz     MANY
                ldx     #0              ; a block's pages: $80
@clear:         lda     USED,x
                cmp     #1
                bne     @c1
                lda     #$80
                sta     USED,x
@c1:            inx
                cpx     #NPAGES
                bne     @clear
                ldx     #0              ; and an aux block's
@aclear:        lda     AUSED,x
                beq     @a1
                lda     #$80
                sta     AUSED,x
@a1:            inx
                cpx     #HNP
                bne     @aclear
                ldx     #8              ; no handle seen
@unseen:        stz     HADDRH,x
                dex
                bne     @unseen
                jsr     MPFIRST         ; walk the heap, from HEAPLO
@loop:          bcs     @walked         ; (at the end)
                ldy     #0
                LDAMP
                cmp     #TG_MEM
                bne     @next
                ldy     #1              ; a handle (8 bytes)?
                LDAMP
                cmp     #HSIZE
                bne     @block
                ldy     #HDRLEN + 4     ; its file, if it is open
                LDAMP
                tax
                lda     #1
                sta     HADDRH,x        ; (X 0, closed: harmless)
                bra     @next
@block:         jsr     MARKMP
@next:          jsr     MPNEXT
                bra     @loop
@walked:        ldx     #0              ; pages still $80: no block's now
@page:          lda     USED,x
                bpl     @p1
                sta     FREED           ; (nonzero)
                stz     USED,x
@p1:            inx
                cpx     #NPAGES
                bne     @page
                ldx     #0              ; (and aux)
@apage:         lda     AUSED,x
                bpl     @ap1
                sta     FREED
                stz     AUSED,x
@ap1:           inx
                cpx     #HNP
                bne     @apage
                jsr     ASETLIM         ; (HEAPLIM, VSFLR, the hooks)
                ldx     #8              ; the open files
@file:          lda     HADDRL,x
                beq     @fnext          ; (none)
                lda     #1
                sta     MANY
                lda     HADDRH,x
                bne     @fnext          ; (its handle is kept)
                cpx     ONEREF
                beq     @fnext
                stx     GCLOSEP + 1
                phx
                MLICALL M_CLOSE, GCLOSEP
                plx
                bcs     @fnext          ; (still open)
                jsr     HFREE
@fnext:         dex
                bne     @file
SETLIM:         rts
.endif

; Mark the pages of the block object at MP as used, and MANY.  (A file
; handle's object has none: its start and length are 0.)
MARKMP:         ldx     #6              ; (MEMHOOK's RS, RL)
                jsr     MEMCP
.ifdef RAMBUILD
                lda     RL + 7          ; an aux block (auxblk.s): AUSED
                bpl     @main
                and     #$7F
                sta     RL + 7
                ldx     #6
                jsr     PAGES
                lda     #1
                sta     MANY
                ldy     #6
                jmp     AMARKY
@main:
.endif
                ldx     #6
                jsr     PAGES
                lda     #1
                sta     MANY
                ldy     #6
                jmp     MARKY

; RS + X, RL + X = the start and length in the block object at MP.
MEMCP:          ldy     #HDRLEN
@copy:          LDAMP  
                sta     RS,x
                inx
                iny
                cpy     #HDRLEN + 4
                bne     @copy
                rts

; R0, a block: RS, RL = its start and length, and C clear (MP the
; object), with Z set if it is a file handle (8 bytes long, not 7).  C
; set if R0 isn't a block.
MEMR0:          lda     R0
                cmp     #TG_MEM
                sec
                bne     @rts
                lda     R0 + 1
                sta     MP
                lda     R0 + 2
                sta     MP + 1
                ldx     #0
                jsr     MEMCP
.ifdef RAMBUILD
                sec                     ; an aux block isn't one here
                bit     RL + 1          ; (auxblk.s; PRMEM: RL's top bit)
                bmi     @rts
.endif
                ldy     #1              ; a handle?
                LDAMP  
                cmp     #8
                clc
@rts:           rts

; Argument A, a block: R0 = it, and RS, RL its start and length.  A type
; error if it isn't one, or is a file handle (whose memory is ProDOS's).
MEMARG:         jsr     ARGR0
                jsr     MEMR0
                bcs     MTYPE
                beq     MTYPE
                rts
; R1 = argument A (SARGINT0: the first), which must be an integer: a
; type error if not.  (Its tag, R1, is 0, or $FF if it is negative.)
SARGINT0:       lda     #0
SARGINT:        jsr     GETARG
                lda     R1
                jsr     ISINT
                bcs     MTYPE
                rts
MTYPE:          jmp     TYPERR

; The string methods (s.indexOf, and METHTAB2's, through METHX).
; (RAMBUILD: in MIRROR, and run with aux memory in, as the language's
; own code is, MCALL running a handler from MIRLO up there: so the
; language's routines by their own names, L_, and a copy of SARGINT.)
        MIRROR_ON
.ifdef RAMBUILD
.scope  STRM
GETARG0 = L_GETARG0
GETARG  = L_GETARG
VIEW    = L_VIEW
STRCMP  = L_STRCMP
GETCH   = L_GETCH
MINUS1  = L_MINUS1
RETIDX  = L_RETIDX
TYPERR  = L_TYPERR
DMFIND  = L_DMFIND
NOMETH  = L_NOMETH
MKSTR   = L_MKSTR
VIEWR0  = L_VIEWR0
VIEWR1B = L_VIEWR1B
FCERR   = L_FCERR
LONGERR = L_LONGERR
NEWSTR  = L_NEWSTR
SETR0   = L_SETR0
IVTOR0  = L_IVTOR0
STRARG  = L_STRARG
CONCAT  = L_CONCAT
NEWLIST = L_NEWLIST
PUSH    = L_PUSH
POP     = L_POP
ADDLIST = L_ADDLIST
R0TOR2  = L_R0TOR2
PEEK    = L_PEEK
ARGR0   = L_ARGR0
ISINT   = L_ISINT
SARGINT0:       lda     #0
SARGINT:        jsr     GETARG
                lda     R1
                jsr     ISINT
                bcs     MTYPE
                rts
MTYPE:          jmp     TYPERR
.endif
; s.indexOf(t), through SIDXHK (defs.s; the ROM's METHTAB names it):
; where t first appears in s, or -1.  A type error if t
; isn't a string.  At each position of s (the view SA), the next SBL
; characters are compared with t (SB), saving both views in SAVEV
; around STRCMP, which uses them up.
SINDEXOF:       jsr     GETARG0
                ldx     #R1
                ldy     #SB - SA
                jsr     VIEW
                bcs     MTYPE
                jsr     SFIND
                bcs     @found
                jmp     MINUS1
@found:         jmp     RETIDX
; C set if t (SB) is in s (SA), at IDX; C clear if not.  SA ends where
; the search did.
SFIND:          stz     IDX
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
@found:         sec
@none:          rts                     ; (C clear from the BCC)

; Methods METHTAB (lists.s) hasn't, through METHHK (defs.s): looked for
; in METHTAB2, as METHTAB is (DMFIND, with COL still the receiver's
; column).  PTR1 is at the end of the table searched: METHTAB's, in the
; language, $C000 up, the first time; METHTAB2's, below it, the second:
; no method.  (Not by METHTAB2's own page, which its end may be past.)
METHX:          lda     PTR1 + 1
                cmp     #$C0
                bcc     @no
                lda     #<METHTAB2
                ldx     #>METHTAB2
                ldy     #7              ; (entries: length + 7 bytes)
                jmp     DMFIND
@no:            jmp     NOMETH

; As METHTAB: name length, name, fewest and most arguments, then the
; handler for a list (none) and for a string.  Each string handler has
; the string in R0, viewed by SA, and its length in LEN (DOMCALL).
METHTAB2:       .byte   11, "toUpperCase", 0, 0
                .word   0, SUPPER
                .byte   11, "toLowerCase", 0, 0
                .word   0, SLOWER
                .byte   6, "repeat", 1, 1
                .word   0, SREPEAT
                .byte   8, "padStart", 1, 2
                .word   0, SPADST
                .byte   6, "padEnd", 1, 2
                .word   0, SPADEND
                .byte   5, "slice", 0, 2
                .word   0, SSLICE
                .byte   5, "split", 1, 1
                .word   0, SSPLIT
                .byte   0
                .assert >* < $C0, error, "METHX: METHTAB2 in the ROM's range"

SQ      = MSTEP                         ; the string methods' (DMFIND's
PADQ    = MSTEP                         ; MSTEP is done with once a
                                        ; handler runs)
; s.toUpperCase(), s.toLowerCase(): a copy of s with a-z as A-Z, or A-Z
; as a-z; anything else as it is.
SLOWER:         lda     #'A'
                .byte   $2C             ; (skip the LDA)
SUPPER:         lda     #'a'
                sta     SQ              ; (the first letter to change)
                jsr     MKSTR           ; R0 = a copy
                jsr     VIEWR0          ; (SA: its characters)
@loop:          lda     SAL
                ora     SAL + 1
                beq     @rts
                lda     (SA)
                sec
                sbc     SQ
                cmp     #26
                bcs     @next           ; (not one to change)
                lda     (SA)
                eor     #$20            ; (the other case)
                sta     (SA)
@next:          ldx     #0              ; one on
                jsr     GETCH
                bra     @loop
@rts:           rts

; s.repeat(n): s n times over, as one string: a too long error if that
; is more than 65,535 characters.  n negative is a bad quantity error.
SREPEAT:        jsr     SARGINT0        ; R1 = n
                lda     R1
                bne     SFCERR          ; (negative)
                lda     R1 + 1          ; CNT = n * LEN, from n's top
                sta     T0              ; bit down
                lda     R1 + 2
                sta     T1
                stz     CNT
                stz     CNT + 1
                ldx     #16
@bit:           asl     CNT
                rol     CNT + 1
                bcs     @long
                asl     T0
                rol     T1
                bcc     @next
                clc
                lda     CNT
                adc     LEN
                sta     CNT
                lda     CNT + 1
                adc     LEN + 1
                sta     CNT + 1
                bcs     @long
@next:          dex
                bne     @bit
                bra     MKREP           ; (SA: s)
@long:          jmp     LONGERR
SFCERR:         jmp     FCERR

; s.padStart(n, f), s.padEnd(n, f): s with copies of f (" " if not
; given) before or after it, to make it n long, the last copy cut short
; if need be: s itself if it is n long or more already, or f is "".
SPADEND:        lda     #$80
                .byte   $2C             ; (skip the LDA)
SPADST:         lda     #0
                sta     PADQ            ; (bit 7: after)
                jsr     SARGINT0        ; R1 = n
                lda     R1              ; (negative: s)
                bne     @rts
                sec                     ; CNT = n - LEN, the padding
                lda     R1 + 1
                sbc     LEN
                sta     CNT
                lda     R1 + 2
                sbc     LEN + 1
                sta     CNT + 1
                bcc     @rts            ; (s is longer: s)
                ora     CNT
                beq     @rts            ; (as long: s)
                lda     #<SPACE         ; SA = f: " "
                sta     SA
                lda     #>SPACE
                sta     SA + 1
                lda     #1
                sta     SAL
                stz     SAL + 1
                lda     NARGS
                dec     a
                beq     @pad
                lda     #1              ; or argument 1 (in R0: s is
                jsr     STRARG          ; got again below)
                lda     SAL
                ora     SAL + 1
                bne     @pad
                stz     CNT             ; ("": no padding)
                stz     CNT + 1
@pad:           jsr     MKREP           ; R0 = the padding
                lda     #$FF            ; R1 = s again: the object, under
                jsr     GETARG          ; the arguments
                ldx     #R0             ; R0 = the padding and s, as +
                ldy     #0              ; joins them (MKREP has used SA
                bit     PADQ            ; and SB)
                bpl     @first
                ldx     #R1
@first:         phx
                jsr     VIEW            ; SA = the first,
                pla
                eor     #R0 ^ R1
                tax
                ldy     #SB - SA
                jsr     VIEW            ; SB = the second
                jmp     CONCAT
@rts:           rts

; R0 = a string of CNT characters (0 to 65,535): SA's, over and over
; (SA isn't empty unless CNT is 0).  Uses SB.  May allocate (SA is moved
; with its object, if the collector moves it).
MKREP:          lda     CNT + 1
                bne     @heap
                lda     CNT
                cmp     #3
                bcs     @heap
                adc     #TG_STR0        ; 0-2: inline, in IV, then R0
                sta     IV
                stz     IV + 1
                stz     IV + 2
                lda     #IV + 1
                sta     PTR2
                stz     PTR2 + 1
                jsr     @fill
                jmp     IVTOR0
@heap:          jsr     NEWSTR          ; PTR1 the string, PTR2 its
                jsr     @fill           ; characters
                lda     (PTR1)          ; (its tag)
                jmp     SETR0
@again:         ldx     #3              ; SB = SA: from its start again
@sb:            lda     SA,x
                sta     SB,x
                dex
                bpl     @sb
@fill:          lda     CNT             ; CNT more
                ora     CNT + 1
                beq     @rts
                ldx     #SB - SA
                jsr     GETCH
                bcs     @again          ; (SB used up)
                sta     (PTR2)
                inc     PTR2
                bne     @1
                inc     PTR2 + 1
@1:             lda     CNT
                bne     @2
                dec     CNT + 1
@2:             dec     CNT
                bra     @fill
@rts:           rts

; s.slice(b, e): the characters of s from position b up to, not
; including, e (b 0 and e s's length if not given); either counts from
; the end if it is negative, as an index does, and is kept within s.
; "" if e isn't after b.
SSLICE:         lda     NARGS
                beq     @copy           ; (all of s)
                lda     #0
                jsr     SPOS            ; b
                stx     IDX
                sty     IDX + 1
                ldx     LEN             ; e: s's length
                ldy     LEN + 1
                lda     NARGS
                dec     a
                beq     @e
                lda     #1
                jsr     SPOS
@e:             txa                     ; SAL = e - b
                sec
                sbc     IDX
                sta     SAL
                tya
                sbc     IDX + 1
                sta     SAL + 1
                bcs     @1
                stz     SAL             ; (e before b: "")
                stz     SAL + 1
@1:             clc                     ; SA on b characters
                lda     SA
                adc     IDX
                sta     SA
                lda     SA + 1
                adc     IDX + 1
                sta     SA + 1
@copy:          jmp     MKSTR
; Argument A, an integer, as a position in s (LEN long), in X (low), Y:
; from the end if it is negative, then kept within 0 to LEN.
SPOS:           jsr     SARGINT
                lda     R1 + 1
                ldy     R1 + 2
                bit     R1
                bpl     @pos
                clc                     ; negative: LEN more
                adc     LEN
                tax
                tya
                adc     LEN + 1
                tay
                bcs     @rts            ; (0 or more)
                ldx     #0              ; (still negative: 0)
                ldy     #0
@rts:           rts
@pos:           tax
                cpx     LEN             ; past the end: LEN
                tya
                sbc     LEN + 1
                bcc     @rts
                ldx     LEN
                ldy     LEN + 1
                rts
SPACE:          .byte   ' '             ; (padStart's and padEnd's f)

; s.split(t): a list of the pieces of s that the copies of t separate,
; in order: one more piece than there are copies of t, so "a,,b" gives
; ["a", "", "b"] and "" gives [""].  If t is "", each character of s is
; a piece ("" gives []).  A type error if t isn't a string.  The list is
; on the value stack while it is built (so the arguments are one deeper:
; NARGS is one more until the end), and s and t are fetched and viewed
; again for each piece, as a string of 0-2 characters is inline in a
; register (R0 and R1 here), which making a piece changes.  SPLITP is
; where the next piece starts in s.
SSPLIT:         jsr     GETARG0         ; t, which must be a string
                ldx     #R1
                ldy     #SB - SA
                jsr     VIEW
                bcs     @type
                stz     SPLITP
                stz     SPLITP + 1
                stz     CNT             ; the list, empty, on the stack
                stz     CNT + 1
                jsr     NEWLIST
                jsr     PUSH
                inc     NARGS
@piece:         jsr     @views
                lda     SBL             ; t "": one character, if any
                ora     SBL + 1
                bne     @find
                lda     SAL
                ora     SAL + 1
                beq     @done
                lda     #1
                sta     IDX
                stz     IDX + 1
                bra     @found
@find:          jsr     SFIND           ; the next t
                bcs     @found
                jsr     @views          ; none: the rest is the last piece
                jsr     @add
@done:          dec     NARGS
                jmp     POP             ; R0 = the list
@type:          jmp     TYPERR
@found:         jsr     @views          ; the piece: IDX characters, and
                lda     IDX             ; the next starts after the t
                sta     SAL             ; after it
                clc
                adc     SPLITP
                tax
                lda     IDX + 1
                sta     SAL + 1
                adc     SPLITP + 1
                tay
                txa
                clc
                adc     SBL
                sta     SPLITP
                tya
                adc     SBL + 1
                sta     SPLITP + 1
                jsr     @add
                bra     @piece
; R0 = a string of the view SA, added to the list on the stack.
@add:           jsr     MKSTR
                jsr     R0TOR2
                jsr     PEEK
                jmp     ADDLIST
; SA = s from SPLITP on (in R0), SB = t (in R1).
@views:         lda     #$FF
                jsr     ARGR0
                jsr     VIEWR0
                clc
                lda     SA
                adc     SPLITP
                sta     SA
                lda     SA + 1
                adc     SPLITP + 1
                sta     SA + 1
                sec
                lda     SAL
                sbc     SPLITP
                sta     SAL
                lda     SAL + 1
                sbc     SPLITP + 1
                sta     SAL + 1
                jsr     GETARG0
                jmp     VIEWR1B
SPLITP:         .word   0

.ifdef RAMBUILD
.endscope
SINDEXOF        = STRM::SINDEXOF
METHX           = STRM::METHX
.endif
        MIRROR_OFF

; hw.button(n): true while button n (0 to 2) is down, false if not: bit
; 7 of $C061 + n (PEEK(-16287) and on).  On a //e, button 0 is also the
; Open-Apple key and button 1 the Solid-Apple; on a //c, Open-Apple and
; Option.
BUTN0   = $C061
HBUTTON:        ldx     #3
                jsr     ARGLT0          ; X = n
                tax
                lda     BUTN0,x
                asl     a               ; (C: down)
                lda     #C_FALSE        ; false, or (C_TRUE) true
                adc     #0
                jmp     ECONST

; The printer's hook (PRHOOK, defs.s): print the block in R0 as
; <length bytes at start>, in decimal; anything else is a function.
PRMEM:          jsr     MEMR0
                bcc     @mem
.ifdef RAMBUILD
                lda     R0              ; an aux block: <n aux bytes at a>
                cmp     #TG_MEM
                bne     @fn
                lda     RL + 1
                and     #$7F
                sta     RL + 1
                lda     #<AUXAT
                ldy     #>AUXAT
                bra     @msg
@fn:
.endif
                jmp     PRFN
@mem:           bne     @block          ; a file handle: <file n>, or
                lda     #<FILEMSG       ; <file closed>
                ldy     #>FILEMSG
                jsr     STROUT
                ldx     #0              ; (its reference number, or 0)
                ldy     #HDRLEN + 4
                LDAMP  
                bne     @num
                lda     #<CLOSEDMSG
                ldy     #>CLOSEDMSG
                jsr     STROUT
                bra     @end
@block:         lda     #<BYTESAT
                ldy     #>BYTESAT
@msg:           pha
                phy
                lda     #'<'
                jsr     PRCH
                lda     RL
                ldx     RL + 1
                jsr     PRNUM
                ply
                pla
                jsr     STROUT
                lda     RS
                ldx     RS + 1
@num:           jsr     PRNUM
@end:           lda     #'>'
                jmp     PRCH
        MIRROR_ON                       ; (STROUT reads them)
BYTESAT:        .byte   " bytes at ", 0
.ifdef RAMBUILD
AUXAT:          .byte   " aux bytes at ", 0
.endif
FILEMSG:        .byte   "<file ", 0
CLOSEDMSG:      .byte   "closed", 0
        MIRROR_OFF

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
; left open, for OKR0 or FAIL to close.
READF:          jsr     GETPATH
                bcs     @rts
                jsr     OPENEOF         ; EOF = the file's length
                bcs     @rts
                bne     @long           ; (64K or more)
                lda     EOF             ; read all of it
                ldx     EOF + 1
                bra     READN
@rts:           rts
@long:          jsr     CLOSE1
                jmp     LONGERR

; Read A (low), X bytes of the open file (RWREF) into R0, a new string,
; C clear; or C set, with ProDOS error A, if it can't.
READN:          sta     RWCNT           ; RWCNT and CNT = the length
                sta     CNT
                stx     RWCNT + 1
                stx     CNT + 1
                txa
                bne     @heap           ; (256 or more)
                lda     CNT             ; 255 or fewer: into IN, then a
                beq     @in             ; string (nothing to read)
                jsr     INBUF
                jsr     READBUF
                bcs     @rts2
@in:            lda     CNT
                jsr     INSTR           ; R0 = the string
                clc
@rts2:          rts
@heap:          jsr     NEWSTR          ; more: straight into a new string
                                        ; (PTR1: the object, PTR2: where
                                        ; its CNT characters go)
                LDAPTR1         ; R0 = it, with the tag its header
                jsr     SETR0           ; has (a long or short string)
                lda     PTR2
                sta     RWBUF
                lda     PTR2 + 1
                sta     RWBUF + 1
.ifdef RAMBUILD
                sta     RWAUX           ; (in the heap: nonzero)
.endif
                jmp     READBUF

; Close the one-shot file, if one is open, then argument 0, a string, as a ProDOS pathname in
; PATH (in capitals).  C set, with ProDOS error A, if it is too long.
; (GETPATHA: argument A.)
; A path that isn't a string is a type error.  PATH is a length, then
; up to 64 characters (ProDOS's limit), with the high bit clear and
; small letters made capitals, since ProDOS wants capitals.  Anything
; else ProDOS doesn't accept it reports itself (bad path name).
; Leaves R0 and SA the path, and R1 too (GETARG).
GETPATH:        lda     #0
GETPATHA:       pha
                jsr     CLOSE1
                pla
                jsr     STRARG          ; R0, SA = the argument (a string)
                lda     SAL + 1
                bne     @bad            ; (256 or more)
                lda     SAL
                cmp     #65
                bcs     @bad            ; (65 or more)
                sta     PATH
                tay
@char:          dey                     ; (from the last: Y is 64 or less)
                bmi     @ok
                LDASA  
                and     #$7F
                cmp     #'a'
                bcc     @put
                cmp     #'z' + 1
                bcs     @put
                and     #$DF            ; (a small letter: a capital)
@put:           sta     PATH + 1,y
                bra     @char
@ok:            clc
                rts
@bad:           lda     #E_BADPATH
                sec
                rts
PTYPE:          jmp     TYPERR          ; (for branches)

; RS, RL = argument 1's bytes, for os.writefile and h.write: a memory
; block's, or a string's, a view of it.  A type error if it is neither.
ARG1BYTES:      lda     #1
; (ARGBYTES: argument A's, for os.copy.)
ARGBYTES:       jsr     ARGR0
                jsr     MEMR0           ; a block: RS, RL
                bcc     ARG1RTS
; A string is viewed in a copy in R2: GETPATH fetches the path with
; GETARG into R1 and R0, and a string of 1 or 2 characters is kept inside
; the value itself, so a view of it in R0 or R1 would then see the path
; (VIEW, value.s).  Opening the file leaves R2 alone.  (The fix is PR
; #3's.)
                jsr     R0TOR2          ; R2 = s (MEMR0 left R0 alone)
                ldx     #R2
                ldy     #SB - SA
                jsr     VIEW            ; SB, SBL = a view of s
                bcs     PTYPE           ; (not a string)
                ldx     #3              ; as a block's (RS, RL)
@rs:            lda     SB,x
                sta     RS,x
                dex
                bpl     @rs
.ifdef RAMBUILD
                dec     RWAUX           ; (in the heap: nonzero)
.endif
ARG1RTS:        rts
                .assert SBL = SB + 2, error, "SB"

; Create the file named by argument 0 (as a text file) if it isn't there,
; open it and empty it.  C set, with ProDOS error A, if it can't.
; A file that is there keeps its type.
CREATEF:        jsr     GETPATH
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

; EOF = 0.  Keeps A, X and Y.
EOF0:           stz     EOF
                stz     EOF + 1
                stz     EOF + 2
                rts

; Open PATH (OPENF), and EOF = its length (OPENEOF), and RL its low 16
; bits.  C set, with ProDOS error A, if it can't; for OPENEOF, Z clear if
; the file is 64K or more.
OPENEOF:        jsr     OPENF
                bcs     @rts
                MLICALL M_GETEOF, EOFP
                bcs     @rts
                ldx     #1
@rl:            lda     EOF,x
                sta     RL,x
                dex
                bpl     @rl
                lda     EOF + 2
@rts:           rts
; OPENF: its reference number goes in the other calls' parameters
; (HMAKE's SETREF), and in ONEREF.  The file has a handle, as os.open's (HMAKE), with its
; buffer in the heap after it; nothing keeps the handle, but while it is
; the one-shot file (ONEREF) the collector keeps it as if it were kept
; (PLACE), until CLOSE1.  (So the heap may move: a raw pointer into it
; must be fetched again after OPENF.)
OPENF:          jsr     HMAKE           ; (R0 = the handle)
                bcs     @rts
                lda     OPENREF
                sta     ONEREF          ; (for CLOSE1)
@rts:           rts

; R0 = a string of the Y characters at A (low), X (MKSTR).
.ifdef RAMBUILD
; (RAMBUILD: the language makes strings from aux memory, so the bytes go
; to aux memory's IN first; INSTR, the same from main memory's IN.)
YSTR:           sta     HP
                stx     HP + 1
                tya
                bra     TOIN
INSTR:          ldx     #<IN
                stx     HP
                ldx     #>IN
                stx     HP + 1
TOIN:           pha
                tay
                beq     @make
                lda     #<IN
                sta     RP
                lda     #>IN
                sta     RP + 1
                ldx     #$40            ; (to aux memory)
                jsr     XCOPY
@make:          pla
                jmp     AINSTR          ; R0 = the A characters of IN
.else
YSTR:           sta     SA
                stx     SA + 1
                sty     SAL
                stz     SAL + 1
                jmp     MKSTR
.endif

; RWBUF = IN (INBUF), and RWCNT = X (low), Y (SETRW): for READBUF or
; WRITEBUF.
SETRW:          stx     RWCNT
                sty     RWCNT + 1
INBUF:          stz     RWBUF           ; (<IN is 0)
                lda     #>IN
                sta     RWBUF + 1
                rts

; Read RWCNT bytes of the open file to RWBUF.  C set, with ProDOS error
; A, if it can't (at the file's end too).
READBUF:
.ifdef RAMBUILD
                lda     RWAUX
                bne     AUXREAD
.endif
                MLICALL M_READ, RWP
                rts
.ifdef RAMBUILD
; (RAMBUILD: with RWAUX nonzero, RWBUF is in the heap, aux memory, where
; ProDOS can't reach: the bytes go through main memory's BOUNCE, up to
; BOUNCEL at a time.  A read that gives fewer than it asked for ends there.
; RWDONE is the total.  RWAUX is 0 after, as after CLOSE1.)
AUXREAD:        jsr     RWSTART
@loop:          jsr     RWCHUNK
                beq     RWEND
                MLICALL M_READ, RWP
                bcs     RWERR
                lda     RWDONE          ; nothing read: the end
                ora     RWDONE + 1
                beq     RWEND
                lda     #<BOUNCE        ; to the heap
                sta     HP
                lda     #>BOUNCE
                sta     HP + 1
                lda     RWPOS
                sta     RP
                lda     RWPOS + 1
                sta     RP + 1
                lda     RWDONE
                ldy     RWDONE + 1
                ldx     #$40
                jsr     COPYN
                lda     RWDONE          ; all it asked for?
                cmp     RWCNT
                lda     RWDONE + 1
                sbc     RWCNT + 1
                php
                jsr     RWNEXT
                plp
                bcs     @loop
                bra     RWEND
AUXWRITE:       jsr     RWSTART
@loop:          jsr     RWCHUNK
                beq     RWEND
                lda     RWPOS           ; from the heap
                sta     HP
                lda     RWPOS + 1
                sta     HP + 1
                lda     #<BOUNCE
                sta     RP
                lda     #>BOUNCE
                sta     RP + 1
                lda     RWCNT
                ldy     RWCNT + 1
                ldx     #$80
                jsr     COPYN
                MLICALL M_WRITE, RWP
                bcs     RWERR
                jsr     RWNEXT
                bra     @loop
RWEND:          lda     RWTOT           ; RWDONE = the total
                sta     RWDONE
                lda     RWTOT + 1
                sta     RWDONE + 1
                clc
RWERR:          stz     RWAUX
                rts
; RWPOS = RWBUF, RWLEFT = RWCNT, RWTOT = 0, RWBUF = BOUNCE.
RWSTART:        ldx     #1
@copy:          lda     RWBUF,x
                sta     RWPOS,x
                lda     RWCNT,x
                sta     RWLEFT,x
                stz     RWTOT,x
                dex
                bpl     @copy
                stz     RWBUF           ; (<BOUNCE is 0)
                lda     #>BOUNCE
                sta     RWBUF + 1
                rts
; RWCNT = what is left, but at most BOUNCEL; Z set if nothing is.
RWCHUNK:        lda     RWLEFT
                cmp     #<BOUNCEL
                lda     RWLEFT + 1
                sbc     #>BOUNCEL
                bcc     @left
                stz     RWCNT           ; (<BOUNCEL is 0)
                lda     #>BOUNCEL
                sta     RWCNT + 1       ; (Z clear)
                rts
@left:          lda     RWLEFT + 1
                sta     RWCNT + 1
                lda     RWLEFT
                sta     RWCNT
                ora     RWCNT + 1
                rts
; Copy A (low), Y bytes from (HP) to (RP), X as for XCOPY.  HP and RP
; move on.
COPYN:          sta     T0
                sty     T1
@page:          lda     T1
                beq     @last
                ldy     #0              ; (256)
                jsr     XCOPY           ; (keeps X)
                inc     HP + 1
                inc     RP + 1
                dec     T1
                bra     @page
@last:          ldy     T0
                beq     @rts
                jmp     XCOPY
@rts:           rts
; RWDONE bytes moved: on that far.
RWNEXT:         ldx     #0
                jsr     @add            ; RWPOS
                ldx     #RWTOT - RWPOS
                jsr     @add            ; RWTOT
                sec                     ; RWLEFT
                lda     RWLEFT
                sbc     RWDONE
                sta     RWLEFT
                lda     RWLEFT + 1
                sbc     RWDONE + 1
                sta     RWLEFT + 1
                rts
@add:           clc
                lda     RWPOS,x
                adc     RWDONE
                sta     RWPOS,x
                lda     RWPOS + 1,x
                adc     RWDONE + 1
                sta     RWPOS + 1,x
                rts
RWPOS:          .word   0               ; where in the heap
RWTOT:          .word   0               ; how many moved so far
RWLEFT:         .word   0               ; and how many are left
RWAUX:          .byte   0               ; nonzero: RWBUF is in the heap
.endif

; Write RWCNT bytes from RWBUF to the open file.  C set, with ProDOS
; error A, if it can't.
WRITEBUF:
.ifdef RAMBUILD
                lda     RWAUX
                beq     @main
                jmp     AUXWRITE
@main:
.endif
.ifdef RAMBUILD
                lda     RWBUF + 1       ; a 1- or 2-character string, in
                bne     @write          ; the value itself (R0), is in
                ldx     RWBUF           ; aux zero page in the RAM build,
                lda     0,x             ; where ProDOS can't see it: copy
                sta     ZPCOPY          ; it to main memory
                lda     1,x
                sta     ZPCOPY + 1
                lda     #<ZPCOPY
                sta     RWBUF
                lda     #>ZPCOPY
                sta     RWBUF + 1
@write:
.endif
                MLICALL M_WRITE, RWP
                rts
.ifdef RAMBUILD
ZPCOPY:         .word   0
.endif

; Close the one-shot file, if one is open (OKEND: and os.error() is 0,
; as after a success).  Handles' files stay open.  Its handle is no
; longer kept: if ProDOS can't close the file (the disk taken out), the
; handle stays in HADDR, as a dropped one does, for the collector to
; close (PLACE); otherwise it is forgotten.
OKEND:          stz     OSERR
CLOSE1:
.ifdef RAMBUILD
                stz     RWAUX           ; (and RWBUF isn't the heap's)
.endif
                ldx     ONEREF
                beq     @rts
                MLICALL M_CLOSE, CLOSEP
                ldx     ONEREF          ; (no longer the one-shot file,
                stz     ONEREF          ; either way)
                bcs     @rts
.ifdef RAMBUILD
                jsr     HFREE           ; (and its buffer)
.else
                stz     HADDRL,x
                stz     HADDRH,x
.endif
@rts:           rts

; os.save's output routine (CSW): A, into IN, and the file when that is
; full.  Keeps A, X and Y.
; OCOL, the row's length so far, is the ROM's CAPCOL, as to.str's: the
; ROM's printer breaks the rows by it, as it does to.str's (ROWROOM,
; edit.s), so that to.val can read them back.  OUTRST sets it back to 0.
; (RAMBUILD: CAPCOL is in aux memory, and this runs with main memory in:
; OCOL is main memory's count, which it copies to CAPCOL.)
SAVOUT:         pha
                phx
                phy
                and     #$7F            ; (as it goes in the file)
                cmp     #$0D
                bne     @col
                stz     OCOL            ; a Return: a new row
                dec     OCOL            ; (which the INC makes 0)
@col:           inc     OCOL
.ifdef RAMBUILD
                ldx     OCOL            ; (the language's own: aux
                sta     RAMWRTON        ; memory's)
                stx     CAPCOL
                sta     RAMWRTOFF
.endif
                ldx     WPOS            ; the character into IN
                sta     IN,x
                inx
                stx     WPOS
                bne     @done
                jsr     WFLUSH          ; 256 bytes
@done:          ply
                plx
                pla
                rts

; Write the WPOS bytes in IN (256 if WPOS is 0) to the file, unless a
; write has failed already.
; WPOS becomes 0.  A failed write's error goes in OSERR, for OSAVE.
WFLUSH:         ldy     #0              ; WPOS bytes, or 256 for 0
                ldx     WPOS
                bne     @1
                iny
@1:             stz     WPOS
                jsr     SETRW
                lda     OSERR
                bne     @rts            ; (a write has failed: no more)
                jsr     WRITEBUF
                bcc     @rts
                sta     OSERR
@rts:           rts

; ---------------------------------------------------------------------------
; Data.

; Variables in the free memory at $1110-$117F (below the collector's,
; outside the heap), which the loader zeroes: they need no room here.
LOWV    = $1110
OSERR   = LOWV + 0                      ; the last error (os.error)
OBASE   = LOWV + 1                      ; the fallback's argument (FAIL)
WPOS    = LOWV + 2                      ; os.save: bytes in IN,
.ifdef RAMBUILD
OCOL    = LOWV + 3                      ; (the row's length so far, and
                                        ; the ROM's CAPCOL, in aux memory,
                                        ; with it: SAVOUT)
.else
OCOL    = CAPCOL                        ; (the row's length so far: the
.endif
                                        ; ROM's, which breaks rows by it)
ELEN    = LOWV + 6                      ; os.cat: a directory's entry
EPB     = LOWV + 7                      ; length and entries per block,
ECNT    = LOWV + 8                      ; entries left in the block,
BUSED   = LOWV + 9                      ; and its bytes read so far
; A block's start (2 bytes), length (2), first page and the page after its
; last: MKBLOCK's at RS, MEMHOOK's at RS + 6 (PAGES).
RS      = LOWV + 11
RL      = LOWV + 13
RSP     = LOWV + 15
REP     = LOWV + 16
                                        ; (6 more bytes)
MANY    = LOWV + 23                     ; there may be blocks (MEMHOOK)
                                        ; (LOWV + 24 is free: ONEREF is
                                        ; in CLOSEP)
HADDRL  = LOWV + 25                     ; HADDR + r: the address of the
HADDRH  = LOWV + 34                     ; handle with reference number r
                                        ; (1 to 8; 0 if none)
HTRY    = LOWV + 43                     ; HMAKE: collected once already
HA      = LOWV + 44                     ; an address, for FINDH and HLOOK
NEXTH   = LOWV + 46                     ; PLACE: the next handle, its
NEXTR   = LOWV + 48                     ; reference number,
HFLAG   = LOWV + 49                     ; this object is one,
BPEND   = LOWV + 50                     ; one's buffer is to move: once
BPENDE  = LOWV + 51                     ; past this page, where it was
POLD    = LOWV + 52                     ; and where it went (also SHIFT's
PNEW    = LOWV + 54                     ; flags)
                                        ; (LOWV + 56 and + 58 are free:
                                        ; PREF and NWP are in SBUFP)
OWP     = LOWV + 57                     ; BUFMOVE: the old buffer's page
ENDPG   = LOWV + 59                     ; and the page after the new one
BMSET   = LOWV + 60                     ; BITMAP4: set or clear
CXSAVE  = LOWV + 62                     ; CXOFF: RDCXROM
SLOTN   = LOWV + 67                     ; SLOTARG: $Cn for slot n
KSAVE   = LOWV + 68                     ; SETKSW: the input hook it had
FREED   = LOWV + 70                     ; MEMHOOK: a block was given up
GPASS:          .byte   1               ; PLACE: 0 in the collector's pass
                                        ; 1, 1 in pass 2
BNEXT   = LOWV + 71                     ; PLACE: the next block's page
SPC     = LOWV + 74                     ; SHIFT: where the next object
SPP     = LOWV + 76                     ; goes, where this one goes, its
SPS     = LOWV + 78                     ; size, the page of its end + 2,
SPE     = LOWV + 80
SHO     = LOWV + 81                     ; and how far it moves
CPAUX   = LOWV + 4                      ; (RAMBUILD) os.copy: src in aux
CPB     = LOWV + 63                     ; os.copy: b's part's start
CPBL    = LOWV + 65                     ; and length
LOWLEN  = 83                            ; (LOWV + 3 (RAMBUILD: OCOL), 4 (CPAUX), 24, 56, 58,
                                        ; 61, 72 and 73 are free)
                .assert LOWV + LOWLEN <= DSLOT, error, "LOWV"
NPAGES          = >RUN                  ; (no block is at RUN or above)
BLKLO           = $2000                 ; (RAMBUILD) the lowest block's
BOUNCE          = $1400                 ; (RAMBUILD) main memory for the
BOUNCEL         = $0C00                 ; heap's bytes on their way to or
                                        ; from ProDOS, and gr's string
                                        ; shapes (up to $1FFF, below the
                                        ; blocks)
USED:           .res    NPAGES          ; nonzero: page X is a block's
.ifdef RAMBUILD
AUSED:          .res    HNP             ; and aux page X an aux block's
.endif                                  ; (auxblk.s)

; The MLI calls' parameter lists, each starting with its number of
; parameters.
OPENP:          .byte   3               ; OPEN: the path, the buffer,
                .word   PATH, 0         ; (the buffer: HMAKE's)
OPENREF:        .byte   0               ; and the reference number it gives
RWP:            .byte   4               ; READ and WRITE
RWREF:          .byte   0               ; the file,
RWBUF:          .word   0               ; where the data is,
RWCNT:          .word   0               ; how many bytes,
RWDONE:         .word   0               ; and how many were moved
CLOSEP:         .byte   1               ; CLOSE: the one-shot file, if
ONEREF:         .byte   0               ; one is open (0: none; and all
                                        ; files, for os.quit)
GCLOSEP:        .byte   1, 0            ; CLOSE: a handle's file
SBUFP:          .byte   2               ; SET_BUF (BUFMOVE): the file,
PREF:           .byte   0               ; and the new buffer, at page NWP
                .byte   0
NWP:            .byte   0
NLP:            .byte   3               ; NEWLINE: the file,
NLREF:          .byte   0
NLMASK:         .byte   0               ; the mask (0: off),
                .byte   $0D             ; and the character
EOFP:           .byte   2               ; GET_EOF, SET_EOF and SET_MARK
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
.ifdef RAMBUILD
; os.quit's end in the RAM build: put back what the loader took
; (ramload.s): main memory's zero page, stack and language card,
; ProDOS's in all; Reset; and /RAM, whose aux memory was the language's,
; so it is formatted afresh, as the ProDOS Technical Reference Manual
; says.  Then QUIT.  (In MIRROR, for room: it runs from main memory's
; copy, which is in.)
        MIRROR_ON
RAMQUIT:        sta     ALTZPOFF        ; ProDOS's zero page and stack
                ldx     MAINSP
                txs
                ldx     #2              ; Reset
@soft:          lda     SOFTSV,x
                sta     SOFTEV,x
                dex
                bpl     @soft
                lda     RAMVEC + 1      ; /RAM's driver, if it had one
                beq     @quit
                sta     RAMDEV + 1
                lda     RAMVEC
                sta     RAMDEV
                lda     RAMUNIT         ; and its place in the device
                beq     @quit           ; list, if it had one
                ldx     #3              ; its own part in aux memory, as
@arg:           lda     @args,x         ; the loader kept it (RAMCHK):
                sta     A1L,x           ; RAMSAVE's 512 bytes (A1L, A2L)
                dex                     ; to $0200 (A4L)
                bpl     @arg
                stz     A4L
                lda     #2
                sta     A4L + 1
                sec                     ; (to aux memory)
                jsr     AUXMOVE
                lda     RAMUNIT
                inc     DEVCNT
                ldx     DEVCNT
                sta     DEVLST,x
                and     #$F0            ; then FORMAT, to the driver, with
                sta     $43             ; the language card's RAM in for
                lda     #3              ; reading and writing, as ProDOS
                sta     $42             ; calls it (the buffer: BOUNCE,
                lda     #<BOUNCE        ; free now)
                sta     $44
                lda     #>BOUNCE
                sta     $45
                lda     LCRWRAM
                lda     LCRWRAM
                jsr     @drv
                bit     ROMIN
@quit:          jsr     $BF00           ; (ProDOS itself, not MLIX)
                .byte   M_QUIT
                .word   QUITP
@drv:           jmp     (RAMDEV)
@args:          .word   RAMSAVE, RAMSAVE + $1FF

; What RAMGO (ramload.s) took, for os.quit to put back: /RAM's driver
; (0 if none) and its entry in ProDOS's device list (0 if none), and
; the Reset vector and its check byte.
RAMVEC:         .word   0
RAMUNIT:        .byte   0
SOFTSV:         .res    3
        MIRROR_OFF
.endif

QUITP:          .byte   4, 0            ; QUIT: the standard quit,
                .word   0               ; with nothing else
                .byte   0
                .word   0
PATH:           .res    65              ; a length, then the characters

        .include "gr.s"

RESEND:
RESLEN          = RESEND - RUN
                .assert RESEND <= RUNEND, error, "the resident part is too big"
