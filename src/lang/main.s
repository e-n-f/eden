; Startup, the prompt, errors and output.
;
; This is the top of the interpreter: COLD and WARM (the entry points at
; $E000 and $E003, lang.s) and LOOP, the prompt loop that every entry,
; error and Ctrl-Reset comes back to.  It also has the routines that
; start parsing a line (PSTART), switch from parsing to running it (PEND,
; CODERUN, PENV), report errors (ERROR and the xxxERR stubs) and print
; messages (PRMSG, STROUT; PRCH and PRSP, for characters, are in
; listing.s).
;
; How an entry is handled.  An entry is parsed twice over, from the same
; routine (LINE, stmt.s), first to check it and then to run it
; (docs/programs.md):
;
;   1. EGETLN (edit.s) runs the screen editor.  When Return asks for the
;      entry to run, the editor sets ERUN and jumps back to LOOP, which
;      calls EGETLN again; this time it loads the entry's first row into
;      IN and returns with A = $81 (the PARSING value for an entry).
;   2. PSTART sets up parsing: the lexer reads IN, and NEXT writes each
;      token to CODEBUF as it goes, while SKIPN = 1 keeps the statement
;      and expression routines from evaluating anything.  LINE checks the
;      whole entry this way (asking the editor for more rows as needed),
;      so a syntax error is found before anything has run.
;   3. PEND clears PARSING and SKIPN, and points CODEP back at the start
;      of the tokens (copying them to the heap first if the entry makes
;      a function, so that closures can point into them, and running
;      them from there).  PENV gives the
;      entry's block-local variables an environment.  LINE runs again,
;      now reading the tokens from the code and evaluating.
;   4. The last statement's value, left in R0, is printed unless it is
;      null or the statement has nothing to print (QUIET).
;
; An error at any point (ERROR) prints its message and goes back to the
; prompt (LOOP), or for a syntax error in an entry back to the editor
; (EDERR, edit.s), by resetting the 6502 stack, so nothing has to unwind.

; ---------------------------------------------------------------------------
; Cold start: set up zero page and the Reset vector, then the prompt.
; The .system file (src/system) starts at COLDOS, having put its own
; tables' addresses in PKGRAM, VSTOPH below its memory, and its hooks.
;
; COLD copies the ROM's PKGTABS (pkgs.s: the six package tables'
; addresses, then VSTOPH and the hooks) to PKGRAM in page 3, so that
; EDEN.SYSTEM can put its own there instead.  Then both: reset the 6502 stack, point Reset at
; WARM, make an empty heap and value stack, and a new, empty global
; environment (ENV), print the banner, and fall into WARM.  Variables made
; before a cold start are lost; WARM keeps them.
SETPWRC         = $FB6F                 ; the Monitor's: PWREDUP =
                                        ; SOFTEV's high byte EOR $A5
COLD:           ldx     #PKGEND - PKGTABS - 1
@pkg:           lda     PKGTABS,x       ; the ROM's tables, VSTOPH and
                                        ; the hooks
                sta     PKGRAM,x
                dex
                bpl     @pkg
COLDOS:         cld
                ldx     #$FF            ; an empty 6502 stack
                txs
.ifdef RAMBUILD
RESETTO         = RESETV                ; (ramio.s: the language card
.else                                   ; first)
RESETTO         = WARM
.endif
                lda     #<RESETTO       ; Reset comes back to the prompt
                sta     SOFTEV
                lda     #>RESETTO
                sta     SOFTEV + 1
.ifdef RAMBUILD
                eor     #$A5            ; (the check byte the Monitor wants
                sta     PWREDUP         ; for a warm Reset: the Monitor's
.else                                   ; SETPWRC isn't in)
                jsr     SETPWRC         ; (the check byte the Monitor wants
                                        ; for a warm Reset, PWREDUP)
.endif
                stz     SAVCSW + 1      ; (to.str isn't capturing output)
                stz     ERUN            ; (nor is the editor running)
                stz     E80             ; (con.text(): 40 columns)
                                        ; (EDITF may hold anything at
                                        ; power-on: harmless.  LOOP
                                        ; halves it twice before the
                                        ; first entry runs, so it is $3F
                                        ; or less, never $42 or $43)
                jsr     EMPTY           ; an empty value stack
                stz     HEAPNX          ; and heap, with no memory blocks:
                lda     #>HEAPLO        ; HEAPNX = HEAPLO (a page start),
                sta     HEAPNX + 1      ; HEAPLIM = $FF and VSFLR = 0
                stx     HEAPLIM         ; (X is still $FF, from the TXS;
                                        ; EDEN.SYSTEM keeps them after)
                stz     VSFLR
                jsr     NEWENV          ; and the global environment
                ldx     #MSGBANNER      ; the banner: "EDEN" on a row of
                jsr     PRMSG           ; its own

; ---------------------------------------------------------------------------
; Warm start, and the prompt loop.
;
; WARM is where Reset (SOFTEV), the Monitor's Ctrl-C and $E003 come in;
; LOOP is where every entry, Ctrl-X and error ends (a syntax error in an
; entry goes back to the editor first, and comes here once the entry is
; run or abandoned).  Both start afresh
; from an empty 6502 stack and value stack, and clear all the state of
; the last entry; only the global variables (ENV) and the heap objects
; they reach survive.
WARM:           cld
LOOP:           ldx     #$FF            ; drop whatever was on the 6502
                txs                     ; stack (an error may come here
                                        ; from deep in a call)
                jsr     EMPTY           ; and on the value stack
                jsr     NORMAL          ; (normal text, to the screen)
                ldy     #LOOPZN - 1     ; the zero-page bytes in LOOPZ = 0
@zero:          ldx     LOOPZ,y
                stz     0,x
                dey
                bpl     @zero
                stz     BBASE           ; (in no block,
                stz     SDEPTH
                stz     FBASE           ; the entry's names start at 0)
                lsr     EDITF           ; ($42 for an entry from Ctrl-E)
                lda     #TG_CONST       ; at the prompt, not in a function
                sta     FENV            ; (FENV = null: LOOPZ clears its
                                        ; payload)
                jsr     FORGET          ; (nor OBJ, SA and SB: pkgs.s)
; Room for the editor: it keeps an entry's rows that are off the screen
; in the heap's free memory, at HEAPNX (edit.s), and nothing may collect
; while they are kept, so if the free memory is short of 4 pages or so
; (ECHK's test, for an address 4 pages past HEAPNX: a dozen rows above
; and below), collect now, while nothing refers to anything but the
; variables.  (A heap that full of live objects is then collected at
; each prompt, a pause, but it would be at most allocations anyway.)
; Only for a new entry (ERUN clear): this LOOP also comes before an
; entry is parsed, while its rows are kept.  And always before Ctrl-E's
; run (EDITF $42): its entry is one row, with none kept, and the listing
; after it may need room for many (EROOM, for Return in it), which
; garbage, as of a file os.load read, may be taking.
                lda     EDITF
                cmp     #$42
                beq     @gc             ; (Ctrl-E)
                lda     ERUN
                bne     @edit
                lda     HEAPNX + 1
                adc     #4
                jsr     ECHKA
                bcc     @edit           ; (room)
@gc:            jsr     COLLECT
@edit:          jsr     ECOL            ; (CH: the cursor's column)
                ldx     WNDWDTH         ; (the editor's rows: as wide as
                dex                     ; the window, 40 or 80, less 1)
                stx     EMAX
                jsr     EGETLN          ; edit an entry (edit.s), then
; check it as it is tokenized into CODEBUF, then evaluate it from the
; tokens.  PARSING is $81 for an entry from the editor.  (EGETLN only
; returns once the entry is to run: while it is being edited, Return
; goes through ERUNIT, edit.s, back to LOOP, and the next EGETLN returns
; with the entry's first row in IN.)
                .assert <CODEBUF = 0, error, "CODEBUF: not a page start"
                stz     CODEW           ; the code goes at the start of
                ldx     #>CODEBUF       ; CODEBUF
                stx     CODEW + 1
                ldx     #>(CODEEND - CODEBUF) ; (its pages: EMIT)
                stx     CODEPG
                ldx     #T_SEMI         ; (as at the start of a statement)
                jsr     PSTART
                beq     LOOP            ; nothing on the line
                jsr     LINE            ; check all of it (SKIPN = 1)
                ldy     #L_LEN + 1      ; what let may set again
                lda     (ENV + 1),y     ; LETBASE = the global dict's
                sta     LETBASE         ; count (its L_LEN value's low and
                iny                     ; high bytes) before the entry
                lda     (ENV + 1),y     ; runs: globals added after that
                sta     LETBASE + 1     ; were made by this entry
                jsr     PEND            ; switch to running, at the start,
                                        ; with an environment for its
                                        ; locals (PENV)
                jsr     LINE            ; and run it
                lda     EDITF           ; from Ctrl-E: the editor shows the
                cmp     #$42            ; value after the entry instead
                bne     @print
                jmp     EPRE            ; (edit.s)
@print:
                lda     QUIET           ; (an assignment, a let, a loop...)
                bne     @quiet
                jsr     NULLR0          ; null isn't printed either
                beq     @quiet          ; (lists.s)
                jsr     PRVAL           ; print the value (ops.s)
                jsr     CROUT
@quiet:         jmp     LOOP

; The zero-page bytes LOOP clears.
LOOPZ:          .byte   PARSING         ; (running, not parsing)
                .byte   LOOPD           ; (in no loop,
                .byte   LOOPF           ; not on the way out of one,
                .byte   NNAMES          ; with no locals)
                .byte   LISTV + 1       ; (not in a list's for)
                .byte   FDEPTH          ; (in no function,
                .byte   HASFN           ; and none made yet)
                .byte   LMEAS           ; (the lister is printing, not
                                        ; measuring)
                .byte   LDEP, LHB       ; (in no list or dict, and no
                                        ; header: an error may stop a
                                        ; print)
                .byte   FENV + 1, FENV + 2
                .byte   R0, R1, R2      ; nothing is kept from the last
                                        ; line but variables (tag 0: each
                                        ; is an integer, which the
                                        ; collector doesn't follow;
                .byte   CODEBV          ; nor the last entry's code block,
                .byte   CODEBLK, CODEBLK + 1 ; and code is at its addresses)
LOOPZN          = * - LOOPZ

; ---------------------------------------------------------------------------
; Parse (PARSING = A) to code at CODEW, which is to run from CODEP: the
; first token, as if after token X (LASTT: whether a { starts a block).
;
; In: A = the PARSING value ($81 for an entry, $40 for to.val's string),
; X = the token to pretend came before (T_SEMI: a { then starts a block;
; anything else, as to.val passes, makes it a dict), CODEW = where the
; tokens go, and IN/LEXP = the first row.  Sets SKIPN to 1, so that the
; routines only check, and CODEP = CODEW, the start of the code, for PEND.
; Out: the first token read (NEXT): A = TOK, Z set if the line is empty
; (T_EOF is 0).  Callers: LOOP, and TVAL (pkgs.s).
PSTART:         sta     PARSING
                stx     LASTT
                lda     #1              ; only check while parsing
                sta     SKIPN
                lda     CODEW           ; the code will run from here
                sta     CODEP
                lda     CODEW + 1
                sta     CODEP + 1
                jmp     NEXT

; Run the code just parsed, from CODEP to CODEW.  Read the first token.
;
; PEND clears PARSING and SKIPN (now evaluate, and read the tokens from
; the code), then falls into CODERUN.  If HASFN says the code makes a
; function, it is copied to a TG_BYTES heap object, the code block, which
; lives as long as a closure points into it, and runs from there
; (CODEBV, CODEBLK, and CODEP at its first token); otherwise it runs
; where it is, in CODEBUF, with no code block (CODEBV and CODEBLK 0, as
; LOOP and TVAL leave them while parsing).  CODEBUF is reused by the next
; entry.  Then, having read the first token, it falls into PENV: an
; environment for the entry's locals.
; Caller: LOOP.
; Out: the first token in TOK (A is PENV's).
PEND:           stz     PARSING
                stz     SKIPN
CODERUN:        lda     HASFN
                beq     @rts            ; no function: no block is needed
                lda     CODEW           ; its length + HDRLEN + 1 (MOVE
                sec                     ; copies one byte more)
                sbc     CODEP
                tax                     ; (X = the length's low byte)
                lda     CODEW + 1
                sbc     CODEP + 1
                sta     T1              ; T1 = its high byte
                txa
                adc     #HDRLEN         ; (C set: + 1)
                sta     T0
                bcc     @1
                inc     T1
                .assert CODEBLK = CODEBV + 1, error, "CODERUN: CODEBV"
@1:             lda     #TG_BYTES       ; (the collector uses A1)
                jsr     ALLOCH          ; PTR1 = the new block
                ldy     #CODEBV         ; the code block: CODEBV, and
                jsr     SETVY           ; CODEBLK its address (through R0,
                                        ; which the entry's run sets again)
; MOVE's pointers are set only now, after ALLOCH, since a collection
; there would use A1-A4 itself.  CODEP and CODEW are not in the heap, so
; they are still right.
                ldx     #3
@a:             lda     CODEP,x         ; A1, A2 = CODEP, CODEW
                sta     A1L,x           ; (relies on CODEW = CODEP + 2,
                dex                     ; and A2L = A1L + 2)
                bpl     @a
                ldx     #CODEBV         ; A4 = CODEP = its first byte
                jsr     PAYLD           ; after the header, where the
                sta     A4L             ; code goes
                sta     CODEP
                sty     A4L + 1
                sty     CODEP + 1
                ldy     #0              ; (MOVE wants Y = 0)
                jsr     MOVE            ; copy CODEP..CODEW, inclusive
@rts:           jsr     NEXT
                                        ; (on into PENV)

; If the entry just parsed has locals (lets in its blocks, NNAMES of
; them), an environment for them, as a call makes (funcs.s): FENV.  Its
; parent and slots are 0 until set.
;
; The block is TG_BLK, with E_SLOTS bytes of header and parent and then
; 3 bytes a local: SLOTOF (funcs.s) gives that size for NNAMES locals.
; ALLOCH zeroes it, so its parent and slots read as the integer 0 (a
; let sets its slot when it runs).  With no locals FENV stays null.
; ALLOCH may collect or fail with out of memory.
PENV:           lda     NNAMES
                beq     PENVRTS         ; no locals: FENV stays null
                jsr     SLOTOF          ; A = the block's size,
                sta     T0              ; less than a page
                stz     T1
                lda     #TG_BLK
                jsr     ALLOCH          ; PTR1 = the block (A kept)
; FENV = the block of type A at PTR1.  Goes through R0, so R0 is lost.
; (SETVY: the same for the value register at Y, for CODERUN.)  It ends
; as R0TOR1 does, below, skipping R0TOR2's and R0TOR1's LDYs.
SETFENV:        ldy     #FENV
SETVY:          jsr     SETR0           ; R0 = the value: tag A, PTR1
                .byte   $2C             ; (skip R0TOR2's LDY)

; Copy R0 to R2 or R1 (in LANG for room).
;
; R0TOR2 skips the "ldy #R1" with a $2C (BIT absolute), whose operand is
; then $xxA0 with xx = R1: page 5, the text screen, so reading it does
; nothing (the .assert checks it isn't the I/O page; SETVY's $2C reads
; $xxA0 with xx = R2).  Both end in MOVR (value.s), X = from, Y = to.
                .assert R1 < $C0 && R2 < $C0, error, "BIT of I/O" ; (the $2Cs)
R0TOR2:         ldy     #R2
                .byte   $2C             ; (skip the LDY)
R0TOR1:         ldy     #R1
                ldx     #R0
                jmp     MOVR

; Leave room on the 6502 stack for the operators, ERROR and the firmware
; (as at least $40 free at the call), or a "too complex" error.  While
; parsing, $28 is enough: then no operator runs (SKIPN is 1) and no
; number is printed (FOUT, whose text is at the stack page's bottom), and
; only the lexer and ERROR go deeper.  So a program loaded (os.load,
; to.val) from deep in a running one may nest more deeply.  (Below $40
; is the slow path; above it, the same cycles as with one limit.)
;
; The 6502 stack is $0100-$01FF and S counts down from $FF, so S is
; how many bytes are free.  Called by STMT and UNARY, which recurse for
; nested statements and expressions.  Keeps A and Y.
; (Its RTS is PENVRTS's; STKLOW is below, near CPXERR.)
STKCHK:         tsx
                cpx     #$40 - 2        ; (with this call's return address)
                bcc     STKLOW
PENVRTS:        rts

; End the line GETLN read (X long) with a zero, and clear the high bits.
; Keeps X; A is 0.
;
; GETLN leaves the characters with their high bit set, as the screen
; has them; the lexer wants plain ASCII.  Used by con.input (pkgs.s).
; (An empty line goes all round IN's page, from IN[255] down: harmless,
; as nothing past the line is kept there.)
STRIP:          stz     IN,x            ; the terminator
                phx
@loop:          dex                     ; from the end down to IN[0]:
                asl     IN,x            ; bit 7 out, and a 0 in
                lsr     IN,x
                txa                     ; (lines can be over 128, so not
                bne     @loop           ; BPL)
                plx
                rts

        .segment "LANGM1"               ; (for room)
; Empty the value stack.
;
; VSP = FRAMEV = VSTOPH's page, $00: the stack's top ($C000, or lower
; under EDEN.SYSTEM), with no values and no call frames.  Called by COLD
; and LOOP.
EMPTY:          stz     VSP
                stz     FRAMEV          ; (no calls)
                lda     VSTOPH
                sta     VSP + 1
                sta     FRAMEV + 1
                rts
        .segment "LANG"

; ---------------------------------------------------------------------------
; Report error X and go back to the prompt (or to the editor: EDERR).  A
; syntax error while parsing also shows where it was found.
;
; In: X = the error number (ERRSYN... in defs.s).  Reached by JMP from
; anywhere, at any depth: it never returns, and EDERR (edit.s) resets the
; 6502 stack.  It first undoes what may be in effect: the internal $Cxxx
; ROM switched in (by DOMCALL or COLLECT) and to.str's capture of the
; output.  Then, on a fresh row, for an entry from the editor (PARSING
; bit 7), a ^ under the token where parsing stopped: IN[0] is shown in
; column 1, after the '>' or '+' in column 0, so the ^ goes TOKS + 1
; columns in, then a Return (MSGCARET has the ^, the Return and the "?").
; Then "?" (MSGQ, unless MSGCARET printed it), the message and " error".
;
; (EDEN.SYSTEM's FAIL, system.s, does the same for ProDOS's errors,
; ending with MSGERROR and EDERR as this does.)
ERROR:          cld
.ifdef RAMBUILD
                jsr     TOAUX           ; (the language's memory: ramio.s)
.else
                sta     CLRCXROM        ; (a math handler may have been
                                        ; running from the $Cxxx ROM)
.endif
                phx                     ; (keep the error number)
                jsr     NORMAL          ; (normal text; to.str may have
                                        ; been printing)
                jsr     ECOL            ; start a new row if the cursor
                beq     @col0           ; isn't at its start (CH)
                jsr     CROUT
@col0:          ldy     #MSGQ - MSGS    ; "?"
                bit     PARSING         ; (not for to.val's string)
                bpl     @msg
                ldx     TOKS            ; the prompt is column 0
                inx
                jsr     PRBL2           ; TOKS + 1 spaces,
                ldy     #MSGCARET - MSGS ; then the ^, a Return and the "?"
@msg:           jsr     PRMSGY
                plx
                jsr     PRMSG           ; the message,
                ldx     #MSGERROR       ; " error" and a Return
                jsr     PRMSG
                jmp     EDERR           ; (edit.s: back to the editor or
                                        ; to LOOP)

; STKCHK's slow path (above, before PENVRTS), under $40 free.
STKLOW:         cpx     #$28 - 2        ; under $28 free: too deep
                bcc     CPXERR
                ldx     PARSING         ; under $40 and running: too deep
                beq     CPXERR
STKRTS:         rts

; PRVAL's checks (ops.s), for each value it prints: at least $50 free on
; the 6502 stack at PRVAL (it recurses for each level of lists in lists),
; or a "too complex" error, and then CHKBRK.
PRVCHK:         tsx
                cpx     #$50 - 2        ; (with this call's return address)
                bcc     CPXERR
                                        ; (on into CHKBRK)

; CHKBRK: a Ctrl-C waiting at the keyboard is a "break" error, which
; stops the program and goes back to the editor as any error does.
;
; A program that runs for ever loops or recurses, so this is checked on
; each pass of a loop (RUNBODY) and in each call (CALL, funcs.s).  With
; no key waiting it costs 19 cycles with the JSR and RTS, against thousands
; for a pass or a call.  Another key is left waiting, for the editor or
; con.input to read, and the Ctrl-C itself is taken, so that the editor
; doesn't see it.  Uses A.
CHKBRK:         lda     KBD
                bpl     STKRTS          ; no key waiting
                cmp     #$83            ; Ctrl-C (bit 7 set)
                bne     STKRTS          ; (another: leave it)
                sta     KBDSTRB         ; take it
BRKERR:         ldx     #ERRBRK
                .byte   $2C             ; (skip the LDX)

; Errors raised by the floating-point code.
; (Each $2C skips the next LDX, as a BIT of an address in pages 0-12.)
;
; So "ldx #n" followed by $2C reads as "bit $mmA2" for the next stub's
; number mm, which only changes the flags: entering at any of these
; loads its own error number and falls through to "bra ERROR".  The
; rest of the interpreter uses them too (as jmp or branch targets).
FCERR:          ldx     #ERRFC          ; illegal quantity
                .byte   $2C
SYNERR:         ldx     #ERRSYN         ; syntax
                .byte   $2C
TYPERR:         ldx     #ERRTYPE        ; type
                .byte   $2C
CPXERR:         ldx     #ERRCPX         ; too complex
                .byte   $2C
LONGERR:        ldx     #ERRLONG        ; string too long
                bra     ERROR

; Print the zero-terminated string at A (low), Y (high).
;
; It stops after 256 characters at most (when Y wraps).  Uses PTR2.
; Callers: the lister (listing.s), and EDEN.SYSTEM for FOUT's text.
STROUT:         sta     PTR2
                sty     PTR2 + 1
                ldy     #0
@loop:          lda     (PTR2),y
                beq     @done           ; the zero ends it
                jsr     PRCH
                iny
                bne     @loop
@done:          rts

; (PRCH and PRSP, which print a character, are in listing.s.)

; Print message X of MSGS.
;
; The messages are packed one after another, each ending with a
; character whose high bit is set (as DCI makes them), so message X is
; found by skipping X such ends.  Y is the index into MSGS (so MSGS must
; be under 256 bytes).  Keeps nothing.
; PRMSGY: print the message at MSGS + Y, with no search (for the messages
; after MSGBANNER, which have labels: MSGQ and so on).
PRMSG:          ldy     #0
@skip:          dex                     ; skipped enough?
                bmi     PRMSGY
@find:          iny                     ; skip one message: up to and
                lda     MSGS - 1,y      ; including the byte with bit 7
                bpl     @find           ; set
                bra     @skip
PRMSGY:         lda     MSGS,y
                pha                     ; (PRCH sets bit 7: keep the byte
                jsr     PRCH            ; to see if it was the last)
                iny
                pla
                bpl     PRMSGY          ; bit 7 clear: more to come
                rts

; The messages, each with the high bit set on its last character: the
; errors (in the order of their numbers in defs.s), then MSGERROR and
; MSGBANNER (defs.s too); and, printed with PRMSGY, MSGCARET and MSGQ
; (for ERROR, above) and MSGCR and MSGCRPLUS (for the lister's LBREAK),
; some of them the end of another.

; The same as edasm.inc's DCI: the last character with its high bit set.
.macro MSG s
        .repeat .strlen(s) - 1, i
                .byte   .strat(s, i)
        .endrepeat
                .byte   .strat(s, .strlen(s) - 1) | $80
.endmacro

MSGS:           MSG     "syntax"                ; ERRSYN, 0
                MSG     "type"                  ; ERRTYPE
                MSG     "overflow"              ; ERROV
                MSG     "div by zero"           ; ERRDV0
                MSG     "bad quantity"          ; ERRFC
                MSG     "out of memory"         ; ERRMEM
                MSG     "too complex"           ; ERRCPX
                MSG     "too long"              ; ERRLONG
                MSG     "bad index"             ; ERRRANGE
                MSG     "no method"             ; ERRMETH
                MSG     "arg count"             ; ERRARGS
                MSG     "unknown name"          ; ERRUNDEF
                MSG     "dup name"              ; ERRDUP, 12
                MSG     "break"                 ; ERRBRK, 13
                .byte   " error"        ; (and a Return: MSGCR, below)
MSGCR:          .byte   $0D | $80
                .byte   $0D, "EDEN", $0D | $80  ; MSGBANNER, on a row of
                                        ; its own
; "^", a Return and "?", after the spaces up to where a syntax error was
; found; and "?" alone (MSGQ, its end), which starts an error's message.
MSGCARET:       .byte   "^", $0D
MSGQ:           .byte   '?' | $80
; A Return and "+", which end a row of a listing in the editor (LBREAK,
; listing.s), or a Return alone (MSGCR, the end of " error", above).
MSGCRPLUS:      .byte   $0D, '+' | $80
                .assert * - MSGS <= 256, error, "PRMSG indexes MSGS with Y"
                .assert MSGCR - MSGS <> $C0, error, "LBREAK's BIT of I/O"
