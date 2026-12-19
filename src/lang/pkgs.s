; The built-in packages (docs/syntax.md): con, hw, to and math.  A package name
; is a keyword whose value is a constant, and its functions are found the
; way methods are (DOMCALL, lists.s), in the package's own table.  So
; con.print(x) is a method call on the constant con.
;
; (docs/reference.md, "Packages", lists them as they are.)  The keyword
; con is the token N_CON, and its value is the constant C_CON (TG_CONST
; with payload N_CON ^ N_NULL ^ C_NULL); likewise gr, os, math, to and
; hw, C_GR to C_CON, $0A to $0F.  DOMCALL looks the constant up in
; PKGRAM, a copy in page 3 of PKGTABS (below) or EDEN.SYSTEM's version of
; it, to find the package's table, then the name in that table.
;
; A handler is called (by MCALL, below) with R0 the package constant,
; NARGS the number of arguments, already checked against the table, and
; the arguments on the value stack (GETARG and the ARG... routines below
; fetch them).  It leaves its result in R0, and DOMCALL drops the
; arguments.  It may raise an error with ERROR (main.s) at any point.
;
; The code is spread over whichever blocks of the ROM had room
; (lang.cfg): the tables and con in $D000-$DFFF (LANG), most of to and hw
; in $E000-$F7FF (LANG2), floor, ceil and rnd in the internal $Cxxx ROM,
; and a few small routines in the Monitor's free blocks.

RNDS    = $034B                         ; math.rnd's state (2 bytes)
RNDL    = $4E                           ; counted by the Monitor's KEYIN
                                        ; (RNDL, RNDH: it counts up while
                                        ; it waits for a key)

        .segment "LANG"             ; (the tables and con, for room)

; The tables: name length, name, fewest and most arguments, handler.
; Each entry is the name's length + 5 bytes; a length of 0 ends the
; table.  (METHTAB, lists.s, is the same with two handlers.)
CONTAB:         .byte   5, "print", 0, 255
                .word   CPRINT
                .byte   5, "write", 0, 255
                .word   CWRITE
                .byte   5, "input", 0, 0
                .word   CINPUT
                .byte   5, "clear", 0, 0
                .word   CCLEAR
                .byte   2, "at", 0, 2
                .word   CAT
                .byte   4, "home", 0, 0
                .word   CHOME
                .byte   3, "get", 0, 0
                .word   CGET
                .byte   7, "inverse", 1, 1
                .word   CINV
                .byte   4, "text", 0, 0
                .word   CTEXT
                .byte   0
HWTAB:          .byte   4, "peek", 1, 1
                .word   HPEEK
                .byte   4, "poke", 2, 2
                .word   HPOKE
                .byte   4, "call", 1, 1
                .word   HCALL
                .byte   3, "pdl", 1, 1
                .word   HPDL
                .byte   0
TOTAB:          .byte   3, "str", 1, 1
                .word   TSTR
                .byte   3, "chr", 1, 1
                .word   TCHR
                .byte   4, "code", 1, 1
                .word   TCODE
                .byte   3, "val", 1, 1
                .word   TVAL
                .byte   4, "keys", 0, 1
                .word   TKEYS
                .byte   0

; The ROM's math: EDEN.SYSTEM's table (src/system/math.s) lists these
; four handlers too, with its own functions.
MATHTAB:        .byte   5, "floor", 1, 1
                .word   MFLOOR
                .byte   4, "ceil", 1, 1
                .word   MCEIL
                .byte   3, "rnd", 0, 1
                .word   MRND
                .byte   4, "sqrt", 1, 1
                .word   MSQRT
                .byte   0

; ---------------------------------------------------------------------------
; math

; The next state of math.rnd's generator, in RNDS and A (the high byte).
;
; It is a 16-bit xorshift (x ^= x << 7, x ^= x >> 9, x ^= x << 8), which
; goes through every number from 1 to 65535 before it repeats.  A state
; of 0 would stay 0, so it means "not seeded yet" (as page 3 may be at a
; cold start): then the state starts from the Monitor's count of the
; time spent waiting for keys, made odd so that it isn't 0.  Keeps X and
; Y.
RNDNEXT:        lda     RNDS
                ora     RNDS + 1
                bne     @next
                lda     RNDL            ; seed it
                ora     #1
                sta     RNDS
                lda     RNDL + 1
                sta     RNDS + 1
@next:          lda     RNDS + 1        ; the high byte of x ^= x << 7
                lsr     a               ; (x << 7's high byte is x >> 1's
                lda     RNDS            ; low byte)
                ror     a
                eor     RNDS + 1
                sta     RNDS + 1
                ror     a               ; x ^= x >> 9, and the low byte of
                eor     RNDS            ; x ^= x << 7
                sta     RNDS
                eor     RNDS + 1        ; x ^= x << 8
                sta     RNDS + 1
                rts

; ---------------------------------------------------------------------------
; dict
;
; (Empty: the dict package that was here was taken out to make room;
; see step 8 in docs/history.md.)


; ---------------------------------------------------------------------------
; con

; con.clear(): forget every global variable, and go back to the prompt
; at once (the rest of the entry isn't run).  The global dict is a new,
; empty one, as at a cold start; nothing else reaches the old one's
; values, so the next collection frees them.  It must be a new dict, not
; the old one emptied: the code of functions (and of the entry) keeps
; the entry number of each global it has used (GLOBAL, funcs.s), and none
; of that code is run again, as no global holds it.
CCLEAR:         jsr     NEWENV
                jmp     LOOP
; ENV = a new, empty global dict (COLD, main.s, too).
NEWENV:         jsr     NEWDICT
                ldx     #R0
                ldy     #ENV
                jmp     MOVR

        .pushseg
        .segment "LANGCF"               ; (for room: a handler there runs
                                        ; with the $Cxxx ROM switched in)
; to.keys(d): a list of the dict d's keys, in the order they were added
; (until one was removed: DDEL); to.keys(): of the global dict, so the
; names of the global variables, as strings, in the order they were
; declared.  The keys are every other value of the dict's entries block,
; copied from there (SA) to the new list's block (PTR2).  SA is a view,
; so it keeps the first key's place while NEWLIST allocates (the
; collector moves it with the block).  Nothing allocates while they are
; copied.
TKEYS:          jsr     TKARG           ; R0 = the global dict, or d
                beq     @dict
                jmp     TYPERR          ; (d isn't a dict)
@dict:          jsr     LISTINFO        ; LEN = 2 * the number of keys
                jsr     BLKPTR          ; SA = key 0 (meaningless, but
                ldx     #PTR1 - 1       ; never read, with no block)
                jsr     PAYLD
                sta     SA
                sty     SA + 1
                lda     LEN + 1         ; CNT = LEN / 2
                lsr     a
                sta     CNT + 1
                lda     LEN
                ror     a
                sta     CNT
                jsr     NEWLIST         ; R0 = the list: LEN = CNT, PTR2
                jmp     GLOBKEY         ; its first element (none: LEN
                                        ; is already 0)
        .segment "LANGC8"               ; (the rest, where there is room)
; R0 = to.keys's dict: the global dict, or the argument.  Z set if it
; is a dict.
TKARG:          jsr     ENVTOR0
                lda     NARGS
                beq     @rts            ; (Z set)
                jsr     ARG0R0
                lda     R0
                cmp     #TG_DICT
@rts:           rts
        .segment "LANGCX"
GLOBKEY:        lda     LEN             ; one key for each element
                ora     LEN + 1
                beq     @done
                ldy     #2
@copy:          lda     (SA),y          ; key, to element
                sta     (PTR2),y
                dey
                bpl     @copy
                lda     #3              ; the next element
                jsr     ADDP2
                lda     SA              ; the next key: past its value
                clc
                adc     #6
                sta     SA
                bcc     @1
                inc     SA + 1
@1:             lda     LEN
                bne     @2
                dec     LEN + 1
@2:             dec     LEN
                bra     GLOBKEY
@done:          rts
        .popseg

; con.write(a, b, …): strings as they are, anything else as the prompt
; would print it.  Gives null.  (With A the argument's number, 0 up,
; kept on the 6502 stack while it is printed.)
CWRITE:         lda     #0
@loop:          cmp     NARGS
                beq     @done
                pha
                jsr     ARGR0           ; R0 = argument A
                jsr     PRRAW
                pla
                inc     a
                bra     @loop
@done:          jmp     ENULL

; con.input(): a line typed at the keyboard, as a string.  (It takes no
; arguments: a prompt is printed with con.write first.)  GETLN1 reads the
; line into IN, with X its length; STRIP ends it with a zero and clears
; the characters' top bits.
CINPUT:         jsr     GETLN1
                jsr     STRIP
                txa                     ; (X: the length)
; R0 = a string of the first A characters of IN.  (IN is $0200, a page
; start.)  MKSTR copies them to the heap, or inline.
INSTR:          sta     SAL
                stz     SAL + 1
                stz     SA              ; R0 = the string in IN
                lda     #>IN
                sta     SA + 1
                jmp     MKSTR

; Print R0, a string as it is or another value as PRVAL does.
PRRAW:          jsr     R0STR           ; a string: SA, SAL its view
                bcc     @str
                jmp     PRVAL
@str:           jsr     GETCH0          ; each character, until none are
                bcs     @rts            ; left
                jsr     PRCH
                bra     @str
@rts:           rts

        .segment "LANG2"

; The packages' tables, copied to PKGRAM by COLD, with the value stack's
; top (VSTOPH) and the hooks (defs.s).  gr and os are empty here: the
; .system file has them.
; One word for each package, gr ($0A, C_GR) to con ($0F, C_CON), as
; DOMCALL indexes them: (constant - C_GR) * 2.  NOTAB (lex.s) is an empty
; table, so gr.f and os.f are unknown methods without EDEN.SYSTEM.  Then
; VSTOPH's starting value, $C0 (the value stack ends at $C000), and the
; hooks' (defs.s): COLLECT ends in an RTS, PRVAL prints anything else as
; a function, s.indexOf is an unknown method, and with no memory blocks
; there is nothing for the heap to step over: HOLEHK and PLACEHK are
; code in page 3 that does nothing (an object that doesn't fit below
; HEAPLIM, $FF, doesn't fit at all).
PKGTABS:        .word   NOTAB, NOTAB, MATHTAB, TOTAB, HWTAB, CONTAB ; C_GR …
                .byte   >VSTOP
                .word   ISRTS, PRFN
                jmp     NOMETH          ; (SIDXHK)
                sec                     ; (HOLEHK: it doesn't fit)
                rts
                .byte   0
                rts                     ; (PLACEHK)
                .byte   0, 0
PKGEND:
                .assert C_OS = C_GR + 1 && C_CON = C_GR + 5, error, "PKGTABS order"
                .assert PKGEND - PKGTABS = PKGRAMEND - PKGRAM, error, "PKGRAM"

; ---------------------------------------------------------------------------
; to

; to.str(x): x as the prompt would print it (so a string is quoted, with
; its escapes), as a string of at most 255 characters.
;
; R0 = the first argument.  It is printed with PRVAL, with the output
; (CSW, which COUT jumps through) sent to CAPT, which collects it in IN;
; SAVCSW keeps the real CSW meanwhile (and is nonzero while capturing, so
; that ERROR can put it back with OUTRST).  Then the text in IN is made a
; string.
TSTR:           jsr     ARG0R0
                lda     CSW             ; print into IN
                sta     SAVCSW
                lda     CSW + 1
                sta     SAVCSW + 1
                lda     #<CAPT
                sta     CSW
                lda     #>CAPT
                sta     CSW + 1
                stz     CAPN            ; (nothing captured yet)
                jsr     PRVAL
                jsr     OUTRST
                lda     CAPN            ; R0 = the CAPN characters in IN
                jmp     INSTR

; Output while to.str captures it (from COUT): keeps X and Y.
; (And A.)  The character A, without its top bit, goes in IN at CAPN,
; and CAPN goes up; a 256th character is a "string too long" error.
CAPT:           phx
                ldx     CAPN
                inx
                beq     @long           ; (already 255)
                stx     CAPN
                pha
                and     #$7F
                sta     IN - 1,x        ; (at the old CAPN)
                pla
                plx
                rts
@long:
LONGERR2:       jmp     LONGERR

; NORMAL: text back to normal (con.inverse(false)), at each prompt (LOOP)
; and for each error message, which would be garbled otherwise; then
; OUTRST.
NORMAL:         lda     #$FF
                sta     INVFLG
; Put output back where it was, if to.str was capturing it (and an error
; may have stopped it).  SAVCSW's high byte is 0 when nothing is captured
; (no output routine is in page 0).  Keeps X and Y.
OUTRST:         lda     SAVCSW + 1
                beq     @rts
                sta     CSW + 1
                lda     SAVCSW
                sta     CSW
                stz     SAVCSW + 1
@rts:           rts

; The next row for the lexer: the entry's (ENEXTL), or to.val's string's,
; up to a return.  C clear at the end.
; PARSING's bit 6 (set only by to.val, $40) says which.  The lexer calls
; this when it reaches the zero at the end of the row in IN.
NEXTL:          bit     PARSING
                bvs     NEXTLS
                jmp     ENEXTL
; to.val's next row: the characters of the view VSRC, VLEN up to a
; return ($0D, left out) or the end, copied to IN and ended with a zero,
; LEXP = 0.  C set if there was a row; C clear if the string was used up
; already.  A row of 256 or more characters is a "string too long" error.
NEXTLS:         ldy     #0
                ldx     #<(VSRC - SA)   ; (GETCH's view X)
                                        ; (GETCH reads the view at SA + X
                                        ; and SAL + X: this X wraps round
                                        ; zero page to VSRC and VLEN)
@c:             jsr     GETCH
                bcs     @end
                cmp     #$0D
                beq     @row            ; (C set)
                sta     IN,y
                iny
                bne     @c
                bra     LONGERR2
@end:           cpy     #1              ; (C clear if nothing is left)
@row:           lda     #0
                sta     IN,y
                stz     LEXP
                rts

; to.val(s): the value of the expression written in s, which may take
; several rows (each ending with a return), as to.str writes them.  It is
; parsed at the end of the code (CODEW) and run there, as an entry is, but
; with every name global.  PARSING is $40 while it is parsed: no ^ under
; an error, and the rows come from s (NEXTL), not the editor.
;
; It runs in the middle of the expression that called it, so it saves
; what that still needs on the 6502 stack (VALTAB, funcs.s: CODEW, TOK,
; TOKP, NARGS, CODEP and the code block) and puts it back after; the code
; it parsed at CODEW is then forgotten.  The code block is also pushed on
; the value stack, and taken back from there, since a collection while
; to.val's code runs may move it; so TOKP and CODEP are saved as offsets
; in it (UNBASE), and made addresses again after (REBASE).  While it is
; parsed there is no code block (CODEBV and CODEBLK 0), as for an entry.
; The expression is gone through
; twice, as an entry is: parsed (and checked) with PSTART ... PEND, then
; run from the tokens.  Each time it must be one expression and then the
; end (T_EOF): anything more is a syntax error.  The value is left in R0.
TVAL:           jsr     STRARG0
                ldx     #3              ; the rest of it: VSRC, VLEN
@src:           lda     SA,x
                sta     VSRC,x
                dex
                bpl     @src
                jsr     UNBASE          ; CODEP and TOKP as offsets
                ldx     #VALEND - VALTAB - 1
@save:          ldy     VALTAB,x        ; save what the caller still needs
                lda     a:0,y
                pha
                dex
                bpl     @save
                lda     #3              ; the code block again, as a value
                jsr     VALLOC          ; on the value stack, where the
                ldy     #2              ; collector moves it (a raw copy
@blk:           lda     CODEBV,y        ; on the 6502 stack wouldn't be;
                sta     (VSP),y         ; and not through R0, which SA
                dey                     ; may point into: a short string
                bpl     @blk            ; is in the value itself)
                stz     CODEBV          ; no code block while parsing
                stz     CODEBLK
                stz     CODEBLK + 1
                stz     HASFN           ; (set if it makes a function:
                                        ; then PEND copies the code to the
                                        ; heap, for the closure)
                jsr     NEXTLS          ; its first row
                ldx     #$FF            ; (X is no token: a { is a dict's)
                lda     #$40
                jsr     PSTART
                jsr     @expr
                jsr     PEND
                jsr     @expr
                ldx     #0
@rest:          ldy     VALTAB,x
                pla
                sta     a:0,y
                inx
                cpx     #VALEND - VALTAB
                bne     @rest
                ldy     #2              ; the code block, as it is now
@back:          lda     (VSP),y
                sta     CODEBV,y
                dey
                bpl     @back
                jsr     REBASE          ; CODEP and TOKP in it again
                lda     #3
                jmp     DROP
@expr:          jsr     EXPR1           ; one expression, then the end
                lda     #T_EOF
                jmp     EXPECT

; ---------------------------------------------------------------------------
; The screen and keyboard: con.at, con.home, con.get, con.inverse.

; A = argument A, which must be an integer from 0 to X - 1 (an illegal
; quantity error if not).  ARGLT0: the first argument.
ARGLT0:         lda     #0
ARGLT:          phx
                jsr     ARGINT          ; R1 + 1, R1 + 2: 16 bits unsigned
                pla
                ldx     R1 + 2
                bne     FCERR1
                cmp     R1 + 1          ; C clear or Z: X <= the argument
                beq     FCERR1
                bcc     FCERR1
                lda     R1 + 1
                rts

; con.at(x, y): the cursor to column x (0 to 39) of row y (0 to 23), for
; the next output; con.at(x): to column x of its row.  Gives null.
; con.at(): where the cursor is, as a list [x, y].
; (Both are checked before the cursor moves.)
CAT:            lda     NARGS
                beq     @pos
                ldx     #40
                jsr     ARGLT0          ; x
                pha
                lda     NARGS
                dec     a
                beq     @x              ; only x
                lda     #1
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

        .pushseg
        .segment "LANGCF"               ; (for room: a handler there runs
                                        ; with the $Cxxx ROM switched in)
; con.home(): clear the screen, with the cursor at the top left.  Gives
; null.
CHOME:          jsr     HOME
                jmp     ENULL

        .popseg

        .pushseg
        .segment "LANGC8"               ; (for room: a handler there runs
                                        ; with the $Cxxx ROM switched in)
; con.text(): text on the whole screen, page 1, with the cursor on the
; bottom row (Applesoft's TEXT, after gr's graphics).  Gives null.
CTEXT:          bit     LOWSCR
                jsr     SETTXT          ; (the window: all 24 rows)
                jmp     ENULL

        .popseg

        .pushseg
        .segment "LANGCX"               ; (for room: a handler there runs
                                        ; with the $Cxxx ROM switched in)
; con.get(): the next key, as a 1-character string, without waiting for
; a Return or showing it.  Ctrl-C stops the program, as it does while
; one runs (CHKBRK).
CGET:           jsr     RDKEY           ; (with the cursor shown)
                cmp     #$83            ; Ctrl-C (bit 7 set)
                bne     @key
                jmp     BRKERR
@key:           and     #$7F
                jmp     CHR1

        .popseg

        .pushseg
        .segment "LANGCF"               ; (for room: a handler there runs
                                        ; with the $Cxxx ROM switched in)
; con.inverse(b): print what follows in inverse (true) or normal (false)
; text.  Gives null.  Inverse switches the //e's alternate character set
; on (ALTCHARSET), which has inverse lowercase where the primary set has
; flashing characters (PRCH, main.s, prints lowercase so); it stays on.
; NORMAL puts INVFLG back at each prompt.
CINV:           jsr     ARG0R0
                jsr     BOOLR0          ; C_FALSE or C_TRUE
                ldx     #$FF            ; normal
                cmp     #C_TRUE
                bne     @set
                sta     SETALT
                ldx     #$3F            ; inverse
@set:           stx     INVFLG
                jmp     ENULL

        .popseg

FCERR1:         jmp     FCERR

; The first argument, which must be a string, in R0, and its view SA.
; (SAL its length; a type error if it isn't a string.)
STRARG0:        jsr     ARG0R0
                jsr     R0STR
                bcs     TYPERR1
                rts
TYPERR1:        jmp     TYPERR

; Call the method or package handler at MH, switching in the internal
; $Cxxx ROM if it is there (math), but not for one in RAM (os).
; A handler at $C000-$CFFF is in the internal ROM: RDCXROM's bit 7 says
; whether it was already switched in (as it is when the collector or
; another handler calls), and it is switched back out after only if it
; wasn't.  ($D000 up is always the ROM; below $C000 is EDEN.SYSTEM's
; code in RAM, which may call ProDOS, whose drivers need the slots'
; ROMs.)  ERROR switches the internal ROM out too.  DOMCALL (lists.s)
; calls this.
MCALL:          lda     MH + 1
                cmp     #$D0
                bcs     @direct
                cmp     #$C0
                bcc     @direct
                lda     RDCXROM
                pha
                sta     SETCXROM
                jsr     @direct
                pla
                bmi     @in
                sta     CLRCXROM
@in:            rts
@direct:        jmp     (MH)

; ---------------------------------------------------------------------------
; hw

; hw.peek(address): the byte there.  (The address is an integer, taken as
; 16 bits unsigned, so -1 is $FFFF; it is in R1 + 1, a pointer in zero
; page.)
HPEEK:          jsr     ARGINT0
                lda     (R1 + 1)
BYTER0:         ldx     #0              ; R0 = the byte A
                jmp     SETINT

; hw.poke(address, byte).  Gives null.  A byte over 255 (or negative) is
; an illegal quantity error.
HPOKE:          lda     #1
                jsr     ARGINT          ; R1 = the byte
                lda     R1 + 2
                bne     FCERR1
                lda     R1 + 1
                pha
                jsr     ARGINT0         ; R1 = the address
                pla
                sta     (R1 + 1)
                jmp     ENULL

        .pushseg
        .segment "LANGCE"               ; (for room: a handler there runs
                                        ; with the $Cxxx ROM switched in)
; hw.pdl(n): paddle n (0 to 3), 0 to 255.  (Reading one right after
; another, the second may need a moment for the timer to run down.)
HPDL:           ldx     #4
                jsr     ARGLT0
                tax
                jsr     PREAD           ; Y = the paddle
                tya
                jmp     BYTER0

        .popseg

; hw.call(address): JSR there.  Gives null.
; (@go jumps through the address in R1 + 1, so the machine code's RTS
; comes back after the JSR @go.)
HCALL:          jsr     ARGINT0
                jsr     @go
                jmp     ENULL
@go:            jmp     (R1 + 1)

; ---------------------------------------------------------------------------
; math (and to.chr, to.code), in the internal $Cxxx ROM: MCALL, called by
; DOMCALL, switches it in for handlers in $C000-$CFFF, and ERROR switches
; it out.

        .segment "LANGCX"

; to.chr(code): the 1-character string.  (Here for room.)
; The code must be 0 to 255 (a negative one is 16 bits unsigned, over
; 255): otherwise an illegal quantity error.
TCHR:           jsr     ARGINT0
                lda     R1 + 2
                bne     CXFCERR
                lda     R1 + 1
                jmp     CHR1

; to.code(s): the code of the first character of s ("" is an error).
; (Here for room.)
TCODE:          jsr     STRARG0
                jsr     GETCH0
                bcs     CXFCERR         ; ("": illegal quantity)
                jmp     BYTER0
CXFCERR:        jmp     FCERR

; math.sqrt(x), by Newton's method: g = (g + x / g) / 2, five times,
; starting from x with its exponent halved.
; R0 is x (NUMARG); 0 gives itself, and a negative x is an illegal
; quantity error.  x is kept in TMPF and each guess in TMPF2.  The
; exponent is biased by $80, so halving the power of two it stands for
; is (X1 + $80) / 2, with the carry of the addition as a ninth bit.  Five
; steps are enough from a first guess within a factor of 2 or so; as
; division rounds, the root of a perfect square comes out exact.
; (In the internal ROM, as the rest of math, for room.)
MSQRT:          jsr     NUMARG
                lda     M1              ; (negative)
                bmi     CXFCERR
                lda     X1
                beq     @rts            ; (0)
                ldx     #TMPF           ; x
                jsr     MOVMFZ
                lda     X1
                clc
                adc     #$80
                ror     a
                sta     X1
                lda     #5              ; (the count, on the 6502 stack)
@loop:          pha
                ldx     #TMPF2          ; g
                jsr     MOVMFZ
                lda     #TMPF
                jsr     LOADZ           ; (ARG = x)
                jsr     DIVIDE          ; x / g
                lda     #TMPF2
                jsr     LOADZ           ; (ARG = g)
                jsr     WFADD           ; + g
                dec     X1              ; / 2
                pla
                dec     a
                bne     @loop
                jmp     FAC2VAL
@rts:           rts



        .segment "LANGCF"

; math.ceil(x): -floor(-x).
MCEIL:          jsr     NUMARG
                jsr     NEGR0
                jsr     FLOOR
                jmp     NEGR0

; math.floor(x)
MFLOOR:         jsr     NUMARG
; R0 = floor(R0), a number.
; An integer is already whole.  A float is truncated towards zero (TRUNC)
; and made a value again (FAC2VAL: an integer if it is in range); if x
; was negative and that changed it, 1 less.  (EDEN.SYSTEM's gr calls this
; too, switching the internal ROM in itself.)
FLOOR:          lda     R0
                cmp     #TG_FLOAT
                bne     MRTS            ; (an integer)
                jsr     R0TOR1          ; (R1 = x, to compare)
                ldx     #R0
                jsr     VAL2FAC
                lda     M1              ; (x's sign, kept on the stack)
                php
                jsr     TRUNC
                jsr     FAC2VAL         ; R0 = trunc(x)
                plp
                bpl     MRTS
                jsr     EQUAL           ; negative and not whole: one less
                beq     MRTS
                stz     R1              ; R0 - 1
                lda     #1
                sta     R1 + 1
                stz     R1 + 2
                jmp     OPSUB
MRTS:           rts

; math.rnd(): a float from 0 to 1; math.rnd(n): a whole number from 0 to
; n - 1.  A 16-bit xorshift, seeded from the Monitor's keyboard count.
; The state, 1 to 65535, as an integer in IV, made a float and divided by
; 65536 (16 off the exponent): so never exactly 0 or 1.  With n, it is
; floor(that * n); n isn't checked otherwise (a negative n gives n to -1,
; and a float works too).
MRND:           jsr     RNDNEXT
                stz     IV              ; / 65536
                sta     IV + 2
                lda     RNDS
                sta     IV + 1
                ldx     #IV
                jsr     INT2FAC
                lda     X1
                sec
                sbc     #16
                sta     X1
                jsr     FAC2VAL
                lda     NARGS
                beq     MRTS
                jsr     GETARG0         ; R1 = n
                jsr     OPMUL
                bra     FLOOR


        .segment "LANG2"

; ---------------------------------------------------------------------------
; In the Monitor's free blocks (lang.cfg), and back.

        .segment "LANGM1"

; Forget raw pointers into objects, which would keep them from being
; collected (gc.s): none is used from one statement to the next.
; (A high byte of 0 is page 0, which the collector sees isn't in the
; heap.)  Called at the start of each statement, and at the prompt.
FORGET:         stz     OBJ + 1
                stz     SA + 1
                stz     SB + 1
                rts

; COUT while the lister measures.
; (CSW points here: it counts the column, and prints nothing.)
LCOUNT:         inc     LCOL
                rts


; The first argument, which must be a number, in R0 and the FAC.
; (VAL2FAC: a type error if it isn't a number.)
NUMARG:         jsr     ARG0R0
                ldx     #R0
                jmp     VAL2FAC

; R0 = argument A (ARG0R0: the first).
; (Fetched into R1 by GETARG, then copied, so R1 is the argument too.)
ARG0R0:         lda     #0
ARGR0:          jsr     GETARG
                jmp     R1TOR0

        .segment "LANGM2"

; R1 = argument A (ARGINT0: the first), as an unsigned 16-bit integer.
; (INTX: a type error if it isn't an integer; a negative one becomes its
; low 16 bits, so -1 is 65535.)
ARGINT0:        lda     #0
ARGINT:         jsr     GETARG
                ldx     #R1
                jmp     INTX

        .segment "LANGM3"

; con.print(a, b, …): each value as con.write does, then a return.
CPRINT:         jsr     CWRITE
                jmp     CROUT

        .segment "LANG2"


; Tables of the lexer's (lex.s), here for room.
; BLKTOKS: the tokens after which a { starts a block rather than a dict
; (T_EOF: at the start of an entry).  The lexer searches all 7.
BLKTOKS:        .byte   T_EOF, T_RP, T_ARROW, T_ELSE, T_SEMI, T_LBRACE, T_RBRACE

; Escapes: the character after '\', and what it stands for.  (PRQSTR
; prints the last that fits, so \n for $0D.)
; Pairs, searched from the last down, by EMITSTR (lex.s) for the
; character and by PRQSTR (ops.s) for the code.  \xHH is handled apart.
ESCTAB:         .byte   'r', $0D, 'n', $0D, 't', $09, 'a', $07
                .byte   'e', $1B, '0', $00, '\', '\', '"', '"'
ESCEND:
