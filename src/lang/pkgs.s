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

                                        ; (math.rnd's state is RNDS, in
                                        ; zero page: zp.s)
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
.ifdef RAMBUILD                         ; (the ROM's: EDEN.SYSTEM's)
                .byte   2, "at", 0, 2
                .word   CAT
.endif
                .byte   4, "home", 0, 0
                .word   CHOME
                .byte   3, "get", 0, 0
                .word   CGET
                .byte   7, "inverse", 1, 1
                .word   CINV
                .byte   4, "text", 0, 1
                .word   CTEXT
                .byte   0
; os without EDEN.SYSTEM: os.new() only (EDEN.SYSTEM's OSTAB has it too).
OSTABR:         .byte   3, "new", 0, 0
                .word   CCLEAR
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
; (EDEN.SYSTEM's TOTAB2, src/system/system.s, has these and to.val.)
TOTAB:          .byte   3, "str", 1, 2
                .word   TSTRP
                .byte   3, "chr", 1, 1
                .word   TCHR
                .byte   4, "code", 1, 1
                .word   TCODE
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
;
; (In the internal $Cxxx ROM, all but the table: below.)

; ---------------------------------------------------------------------------
; dict
;
; (Empty: the dict package that was here was taken out to make room;
; see step 8 in docs/history.md.)


; ---------------------------------------------------------------------------
; con

; os.new(): forget every global variable, and go back to the prompt
; at once (the rest of the entry isn't run), as BASIC's NEW forgets the
; program: here the globals hold it.  (os's, but here, among con's, as
; it works without EDEN.SYSTEM too.)  The global dict is a new,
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
        .segment "LANGCX"               ; (for room: a handler there runs
                                        ; with the $Cxxx ROM switched in)
; to.keys(d): a list of the dict d's keys, in the order they were added
; (until one was removed: DDEL); to.keys(): of the global dict, so the
; names of the global variables, as strings, in the order they were
; declared.  The keys are every other value of the dict's entries block,
; copied from there (SA) to the new list's block (PTR2).  SA is a view,
; so it keeps the first key's place while NEWLIST allocates (the
; collector moves it with the block).  Nothing allocates while they are
; copied.
TKEYS:          jsr     ENVTOR0         ; R0 = the global dict, or d
                lda     NARGS
                beq     @dict
                jsr     ARG0R0
                lda     R0
                cmp     #TG_DICT
                beq     @dict
                jmp     TYPERR          ; (d isn't a dict)
@dict:          jsr     LISTINFO        ; LEN = 2 * the number of keys
                jsr     BLKSA           ; SA = key 0 (meaningless, but
                                        ; never read, with no block)
                lda     LEN + 1         ; CNT = LEN / 2
                lsr     a
                sta     CNT + 1
                lda     LEN
                ror     a
                sta     CNT
                jsr     NEWLIST         ; R0 = the list: LEN = CNT, PTR2
                                        ; its first element (none: LEN
                                        ; is already 0)
; (COPYV0 copies each key, moving SA and PTR2 on, and SAIDX skips its
; value: IDX = 3.  So it is slow, but to.keys is rare.)
                stz     IDX + 1
                stz     SAL + 1
@key:           lda     LEN             ; one key for each element: LEN
                bne     @1              ; counts them down
                lda     LEN + 1
                beq     TKRTS
                dec     LEN + 1
@1:             dec     LEN
                lda     #3              ; key, to element
                sta     SAL
                sta     IDX
                jsr     COPYV0
                jsr     SAIDX           ; the next key: past its value
                bra     @key
TKRTS:          rts                     ; (MSQRT's too)
        .popseg

; (con.write, CWRITE, is with hw, by HNULL.)

; con.input(): a line typed at the keyboard, as a string.  (It takes no
; arguments: a prompt is printed with con.write first.)  GETLN1 reads the
; line into IN, with X its length; STRIP ends it with a zero and clears
; the characters' top bits.
CINPUT:         jsr     GETLN1
.ifdef RAMBUILD
                jsr     INMAIN          ; (GETLN1's IN is main memory's)
.endif
                jsr     STRIP
                txa                     ; (X: the length)
.ifdef RAMBUILD
; IN = main memory's IN (the language runs with aux memory in; this code
; is in the language card, which RAMRD doesn't change).  Keeps A and X.
        .pushseg
        .segment "LANGM3"
INMAIN:         pha
                phx
                ldx     #0
@c:             sta     RAMRDOFF
                lda     IN,x
                sta     RAMRDON
                sta     IN,x
                inx
                bne     @c
                plx
                pla
                rts
        .popseg
.endif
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
                bcc     PRSA
PRVALJ:         jmp     PRVAL
; Print the rest of the view SA, as it is (also the lister's, for a
; name).  Ctrl-C stops it (a break error), as it does PRVAL.
PRSA:           jsr     CHKBRK
                jsr     GETCH0          ; each character, until none are
                bcs     PRSRTS          ; left
                jsr     PRCH
                bra     PRSA
PRSRTS:         rts
; For a.join: print R0, a string with all 8 bits of each character (to
; COUT with the top bit flipped; CAPT flips it back, where PRCH would
; lose it), another value as PRVAL does.  (In the $Cxxx ROM, for room:
; only JALL, within join's handler, comes here.)
        .pushseg
        .segment "LANGCF"
PRJOIN:         jsr     R0STR
                bcc     @ch
                jmp     PRVAL
@ch:            jsr     CHKBRK          ; (Ctrl-C stops it, as PRSA)
                jsr     GETCH0
                bcs     @rts
                eor     #$80
                jsr     COUT
                bra     @ch
@rts:           rts
        .popseg

        .segment "LANG2"

; The packages' tables, copied to PKGRAM by COLD, with the value stack's
; top (VSTOPH) and the hooks (defs.s).  gr is empty here (NOTAB, lex.s),
; and os has only os.new (OSTABR): the .system file has the rest.
; One word for each package, gr ($0A, C_GR) to con ($0F, C_CON), as
; DOMCALL indexes them: (constant - C_GR) * 2.  Without EDEN.SYSTEM, any
; gr.f, or os.f but os.new, is an unknown method.  Then
; VSTOPH's starting value, $C0 (the value stack ends at $C000), and the
; hooks' (defs.s): COLLECT ends in an RTS, PRVAL prints anything else as
; a function, s.indexOf and any method METHTAB hasn't are no method
; errors (SIDXHK, METHHK), and with no memory blocks
; there is nothing for the heap to step over: HOLEHK and PLACEHK are
; code in page 3 that does nothing (an object that doesn't fit below
; HEAPLIM, $FF, doesn't fit at all).
PKGTABS:        .word   NOTAB, OSTABR, MATHTAB, TOTAB, HWTAB, CONTAB ; C_GR …
                .byte   >VSTOP
                .word   ISRTS, PRFN
                jmp     NOMETH          ; (SIDXHK)
                sec                     ; (HOLEHK: it doesn't fit)
                rts
                .byte   0
                jmp     NOMETH          ; (METHHK)
                rts                     ; (PLACEHK)
                .byte   0, 0
PKGEND:
                .assert C_OS = C_GR + 1 && C_CON = C_GR + 5, error, "PKGTABS order"
                .assert PKGEND - PKGTABS = PKGRAMEND - PKGRAM, error, "PKGRAM"

; A table of the lexer's (lex.s), here for room: BLKTOKS, the tokens
; after which a { starts a block rather than a dict (T_EOF: at the start
; of an entry).  The lexer searches all 7.  The first, T_EOF (0), is
; PKGTABS's last byte.
BLKTOKS         = PKGEND - 1
                .assert T_EOF = 0, error, "BLKTOKS"
                .byte   T_RP, T_ARROW, T_ELSE, T_SEMI, T_LBRACE, T_RBRACE

; ---------------------------------------------------------------------------
; to

; to.str(x, plain): x as the prompt would print it (so a string is
; quoted, with its escapes), as a string (of any length); with
; plain true, a string x is itself instead (what con.print shows), and
; anything else as without it.
;
; A second argument is popped (NARGS goes down with it, so DOMCALL still
; drops the rest), and must be false or true (BOOLR0: else a type error;
; A is 1 or 2, so LSR sets C for false).  Plain, a string x is the result
; as it is: R0 (R0STR clears C for a string).
; TSTRP and LJOIN are in free bytes of the internal $Cxxx ROM, for room:
; MCALL switches it in for them, as handlers there, and TSTR then runs
; with it in.  That is safe as TSTR's output only goes to its capture
; (CAPCNT and CAPT), never to a card's ROM, which the internal one hides;
; an error, such as Ctrl-C, switches it out again (ERROR).
        .pushseg
        .segment "LANGC8"
TSTRP:          stz     JOINF           ; (to.str, not a.join)
                lda     NARGS           ; one argument: as the prompt
                lsr     a               ; prints it
                bcs     TSTRJ
                dec     NARGS
                jsr     POP             ; R0 = plain
                jsr     BOOLR0
                lsr     a
                bcs     TSTRJ           ; (false)
                jsr     ARG0R0
                jsr     R0STR
                bcs     TSTRJ           ; not a string: as the prompt
                rts                     ; prints it
; a.join(): the list's elements one after another, as a string: each
; string as it is, anything else as to.str(x, true) gives it, so
; ["a", 1].join() is "a1" ("" for none).  It is to.str's capture, two
; passes and all (TSTR), printing each element (JALL) in place of one
; value.  (Here, to share TSTRP's JMP TSTR.)
LJOIN:          sec                     ; (JOINF's bit 7: a.join)
                ror     JOINF
TSTRJ:          jmp     TSTR
        .popseg

; to.str(x), and to.str(x, plain) but for a plain string.
; The first argument is printed twice with PRVAL, with the output (CSW,
; which COUT jumps through) sent here; SAVCSW keeps the real CSW
; meanwhile (and is nonzero while capturing, so that ERROR can put it
; back with OUTRST).  The first time CAPCNT only counts the characters,
; in CNT (which printing doesn't use); then the string is made, that long
; (in IN for 255 or fewer, else a new heap string, kept in R2, which
; printing doesn't use either), and the second time CAPT puts them in it,
; at CAPP.  Printing allocates nothing, so nothing moves between the
; passes, and the second gives what the first counted (CAPT counts CNT
; down, and stops at 0, whatever happens).  65536 or more is "string too
; long".
TSTR:           stz     CNT             ; (none counted yet)
                stz     CNT + 1
                lda     #<CAPCNT        ; count them
                ldx     #>CAPCNT
                jsr     @print
                lda     CNT + 1         ; 256 or more: a heap string
                bne     @heap
                stz     CAPP            ; (<IN is 0)
                lda     #>IN
                sta     CAPP + 1
                jsr     @fill
                lda     CAPP            ; R0 = them, in IN (CAPP's low
                jmp     INSTR           ; byte is how many)
@heap:          jsr     NEWSTR          ; a string of CNT characters
                sta     CAPP            ; CAPP = where they go (PTR2: A
                lda     PTR2 + 1        ; is its low byte, from ADDP2)
                sta     CAPP + 1
                lda     (PTR1)          ; R0 = it, with its header's tag,
                jsr     SETR0           ; and R2
                jsr     R0TOR2
                jsr     @fill
                jmp     R2TOR0
@fill:          lda     #<CAPT          ; put them in
                ldx     #>CAPT
; Print argument 0 with CSW = A (low), X; or for a.join (JOINF's bit 7),
; each of the list's elements (JALL, which ends with OUTRST too).
@print:         jsr     SETCSW
                bit     JOINF
                bmi     JALL
                jsr     ARG0R0
                jsr     PRVAL
                bra     OUTRST

; Print each element of the list on top of the value stack (the object,
; a.join's), as con.print does, then put the output back (OUTRST: TSTR's
; @print jumps here).  The position is kept on the 6502 stack (low on
; top), as printing may use IDX; the list is found afresh each time (TSTR
; may have collected between its passes).
JALL:           ldx     #0              ; position 0
                phx
                phx
@loop:          jsr     PEEK            ; the list
                jsr     LISTINFO
                pla                     ; IDX = the position
                sta     IDX
                pla
                sta     IDX + 1
                jsr     IDXGE
                bcs     OUTRST          ; (past the end)
                lda     IDX             ; the next position, kept
                adc     #1              ; (C clear)
                tax
                lda     IDX + 1
                adc     #0
                pha
                phx
                jsr     GETELEM
                jsr     PRJOIN
                bra     @loop

        .pushseg
        .segment "LANG"                 ; (for room)
; Output while to.str counts it (from COUT): CNT goes up.  Keeps A, X
; and Y.
CAPCNT:         inc     CNT
                bne     CAPROW
                inc     CNT + 1
                bne     CAPROW
LONGERR2:       jmp     LONGERR         ; (65536)

; Output while to.str captures it (from COUT): keeps A, X and Y.  The
; character A, with its top bit flipped (cleared, but for PRJOIN's), goes
; at CAPP, which goes up, while
; CNT counts down from what was counted (and it stops at 0).
CAPT:           pha
                lda     CNT
                bne     @1
                lda     CNT + 1
                beq     @done           ; (all there: no more)
                dec     CNT + 1
@1:             dec     CNT
                pla
                pha
                eor     #$80
                sta     (CAPP)
                inc     CAPP
                bne     @done
                inc     CAPP + 1
@done:          pla
; Both passes: CAPCOL = the row's length so far, for COMMA (0 after a
; Return; past 255 it wraps, but such a row can't be read back anyway).
; Everything printed reaches COUT with its top bit set (PRCH, and the
; Monitor's CROUT, PRBYTE and PRBL2), so a Return is $8D.  Keeps A, X
; and Y.
CAPROW:         inc     CAPCOL
                cmp     #$8D
                bne     @rts
                stz     CAPCOL
@rts:           rts
        .popseg

        .pushseg
        .segment "LANG"                 ; (for room)
; Send output to A (low), X: CSW = A, X, with SAVCSW keeping where it
; went, for OUTRST to put back (and ERROR, if one stops it).  (For
; to.str, and EDEN.SYSTEM's os.save and os.write.)  Uses Y.
SETCSW:         ldy     CSW
                sty     SAVCSW
                ldy     CSW + 1
                sty     SAVCSW + 1
.ifdef RAMBUILD
                jsr     CSWWRAP         ; (what CSW points at for it)
.endif
                sta     CSW
                stx     CSW + 1
                rts
        .popseg

; NORMAL: text back to normal (con.inverse(false)), at each prompt (LOOP)
; and for each error message, which would be garbled otherwise; then
; OUTRST.
NORMAL:         lda     #$FF
                sta     INVFLG
; Put output back where it was, if to.str was capturing it (and an error
; may have stopped it).  SAVCSW's high byte is 0 when nothing is captured
; (no output routine is in page 0).  CAPCOL goes back to 0.  Keeps X
; and Y, but after an error while MEASURE measured (listing.s): then
; the output goes to its counter, so it goes back to the screen
; (SETVID), and LMEAS's bit 7 is cleared (LOOP clears the rest).
OUTRST:         stz     CAPCOL          ; (no row is being captured)
                lsr     LMEAS           ; (C set: measuring)
                bcc     @cap
                jsr     SETVID
@cap:           lda     SAVCSW + 1
                beq     @rts
                sta     CSW + 1
                lda     SAVCSW
                sta     CSW
                stz     SAVCSW + 1
@rts:           rts

.ifdef RAMBUILD
; SETVID: output to the screen, as the Monitor's SETVID does, but with
; CSW at SCREEN (ramio.s), which works with either the ROM or the
; language in.  Keeps X and Y.
SETVID:         lda     #<SCREEN
                sta     CSW
                lda     #>SCREEN
                sta     CSW + 1
                rts
.endif

        .pushseg
        .segment "LANG"                 ; (for room)
; The next row for the lexer: the entry's (ENEXTL), or to.val's string's,
; up to a return.  C clear at the end.
; PARSING's bit 6 (set only by to.val, $40, which is EDEN.SYSTEM's) says
; which.  The lexer calls this when it reaches the zero at the end of the
; row in IN.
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
        .popseg

; ---------------------------------------------------------------------------
; The screen and keyboard: con.at, con.home, con.get, con.inverse.

; A = argument A, which must be an integer from 0 to X - 1 (an illegal
; quantity error if not), with Z set if it is 0.  X = 0 is 256: any
; byte.  ARGLT0: the first argument.
ARGLT0:         lda     #0
ARGLT:          dex                     ; (the most it may be)
                phx
                jsr     ARGINT          ; R1 + 1, R1 + 2: 16 bits unsigned
                pla
                ldx     R1 + 2
                bne     FCERR1
                cmp     R1 + 1          ; C clear: the argument is more
                bcc     FCERR1
                lda     R1 + 1
                rts

.ifdef RAMBUILD
; (In the ROM, con.at is EDEN.SYSTEM's, for room: system.s has the same
; code.  The 128K build has room for it here.)
; con.at(x, y): the cursor to column x (0 to 39, or 79 in 80 columns:
; WNDWDTH - 1) of row y (0 to 23), for
; the next output; con.at(x): to column x of its row.  Gives null.
; con.at(): where the cursor is, as a list [x, y].
; (Both are checked before the cursor moves.)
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
                bra     HNULL           ; (HCALL's JMP ENULL)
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

        .pushseg
        .segment "LANGCF"               ; (for room: a handler there runs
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
; con.home(): clear the screen, with the cursor at the top left.  Gives
; null.  (con.home, con.text and con.inverse share con.inverse's JMP
; ENULL.)
CHOME:          jsr     HOME
                bra     CNULL

; con.inverse(b): print what follows in inverse (true) or normal (false)
; text.  Gives null.  Inverse switches the //e's alternate character set
; on (ALTCHARSET), which has inverse lowercase where the primary set has
; flashing characters (PRCH, main.s, prints lowercase so); it stays on.
; NORMAL puts INVFLG back at each prompt.
CINV:           jsr     BOOLARG0        ; C_FALSE or C_TRUE
                ldx     #$FF            ; normal
                cmp     #C_TRUE
                bne     @set
                sta     SETALT
                ldx     #$3F            ; inverse
@set:           stx     INVFLG
CNULL:          jmp     ENULL

        .popseg

        .pushseg
        .segment "LANG"                 ; (for room)
; con.text(): text on the whole screen, page 1, with the cursor on the
; bottom row (Applesoft's TEXT, after gr's graphics), in the width the
; last con.text(w) chose (40 at first).  con.text(40) and con.text(80):
; that width from now on, and the screen cleared.  Gives null.
; 80 columns is the //e's 80-column firmware's: 80-column video, and
; 80STORE on, so that HIPAGE switches in aux memory's half of the text
; page (the even columns), the window 80 wide (SETTXT sees the video),
; and its mode byte as its own start (PR#3) leaves it, so that each of
; its routines takes CH as its own OURCH when CH has changed.  CV is its
; OURCV.  The editor (edit.s, SCOL) and the rest read the width from the
; window (WNDWDTH).  gr's graphics switch 80STORE and the video off
; again (EDEN.SYSTEM).
CTEXT:          lda     NARGS
                beq     @text
                ldx     #81
                jsr     ARGLT0          ; 40 or 80
                cmp     #80
                beq     @w              ; (C set: 80)
                cmp     #40
                bne     @fcerr
                clc
@w:             ror     E80             ; (bit 7: 80)
@text:          bit     LOWSCR
                sta     STOR80OFF
                sta     CLR80VID
.ifdef RAMBUILD
                sta     DHIRESOFF       ; (not double hi-res: EDEN.SYSTEM's
.endif                                  ; dhgr.s)
                bit     E80
                bpl     @40
                sta     STOR80ON
                sta     SET80VID
                sta     SETALT          ; (the alternate set, as PR#3: the
                                        ; firmware's cursor is its
                                        ; character in inverse, lowercase
                                        ; too, which the primary set has
                                        ; as flashing)
                lda     #1
                sta     MODE80
@40:            jsr     SETTXT          ; (the window: all 24 rows)
                lda     NARGS
                beq     @null
                jsr     HOME
@null:          jmp     ENULL
@fcerr:         jmp     FCERR
        .popseg

FCERR1:         jmp     FCERR

; The first argument (STRARG: argument A), which must be a string, in R0,
; and its view SA.  (SAL its length; a type error if it isn't a string.)
; STRR0: the same for R0 itself (FORIN, stmt.s).
STRARG0:        lda     #0
STRARG:         jsr     ARGR0
STRR0:          jsr     R0STR
                bcc     MCRTS           ; (MCALL's RTS, just after)
                jmp     TYPERR

; Call the method or package handler at MH, switching in the internal
; $Cxxx ROM if it is there (math), but not for one in RAM (os).
; A handler at $C000-$CFFF is in the internal ROM: RDCXROM's bit 7 says
; whether it was already switched in (as it is when the collector or
; another handler calls), and it is switched back out after only if it
; wasn't.  ($D000 up is always the ROM; below $C000 is EDEN.SYSTEM's
; code in RAM, which may call ProDOS, whose drivers need the slots'
; ROMs.)  ERROR switches the internal ROM out too.  DOMCALL (lists.s)
; calls this.
.ifdef RAMBUILD
; (RAMBUILD: a handler from $0400 up to MIRLO is EDEN.SYSTEM's, in main
; memory: it runs with main memory switched in, ramio.s.  One in MIRROR
; (MIRLO up: the string methods) runs with aux memory in, as the
; language's own do.  Page 3's,
; SIDXHK, goes to EDEN.SYSTEM's code in both memories.)
MCALL:          lda     MH + 1
                cmp     #>MIRLO
                bcs     MHJMP           ; (the language's own, or MIRROR's)
                cmp     #>SIDXHK + 1
                bcc     MHJMP           ; (page 3: SIDXHK)
                jsr     TOMAIN
                jsr     MHJMP
                jmp     TOAUX
.else
MCALL:          lda     MH + 1
                and     #$F0
                cmp     #$C0
                bne     MHJMP
.endif
; Call the routine at MH with the internal $Cxxx ROM switched in (and
; out again after, if it wasn't in before).  (COLLECT, value.s, too.)
CXCALL:
.ifndef RAMBUILD
                lda     RDCXROM
                pha
                sta     SETCXROM
                jsr     MHJMP
                pla
                bmi     MCRTS
                sta     CLRCXROM
MCRTS:          rts                     ; (STRR0's too)
.endif                                  ; (RAMBUILD: no $Cxxx ROM of
MHJMP:          jmp     (MH)            ; ours to switch in)
.ifdef RAMBUILD
; COUT: print A through CSW, as the Monitor's COUT does.  (The Monitor's
; is in the ROM, and CSW is reachable from either: ramio.s.)
; With double hi-res shown (80-column video on), the firmware would take
; the screen as 80 columns, and switch 80STORE on, which the language's
; memory switching needs off (ramio.s): video is 40 columns while it
; prints.  (FWMAIN does the same for the firmware's routines: DFWIN,
; EDEN.SYSTEM's dhgr.s.)
COUT:           bit     RD80VID
                bpl     @go
                bit     RD80COL         ; (but not for 80-column text, with
                bmi     @go             ; 80STORE: con.text(80))
                sta     CLR80VID
                jsr     @go
                sta     SET80VID
                rts
@go:            jmp     (CSW)
MCRTS:          rts                     ; (STRR0's)
.endif

; ---------------------------------------------------------------------------
; hw

; hw.peek(address): the byte there.  (The address is an integer, taken as
; 16 bits unsigned, so -1 is $FFFF; it is in R1 + 1, a pointer in zero
; page.)
HPEEK:          jsr     ARGINT0
.ifdef RAMBUILD
                jsr     ROMPEEK         ; (the ROM's $D000-$FFFF, not the
                                        ; language: ramio.s)
.else
                lda     (R1 + 1)
.endif
BYTER0:         ldx     #0              ; R0 = the byte A
                jmp     SETINT

; hw.poke(address, byte).  Gives null.  A byte over 255 (or negative) is
; an illegal quantity error.
HPOKE:          lda     #1              ; the byte
                ldx     #0
                jsr     ARGLT
                pha
                jsr     ARGINT0         ; R1 = the address
                pla
.ifdef RAMBUILD
                sta     RAMWRTOFF       ; (main memory: ramio.s)
                sta     (R1 + 1)
                sta     RAMWRTON
.else
                sta     (R1 + 1)
.endif
                bra     HNULL           ; (HCALL's JMP ENULL)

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
; (HCGO jumps through the address in R1 + 1, so the machine code's RTS
; comes back after the JSR HCGO.)
HCALL:          jsr     ARGINT0
.ifdef RAMBUILD
                jsr     ROMCALL         ; (with the ROM in, as under
.else                                   ; Applesoft: ramio.s)
                jsr     HCGO            ; (in the Monitor's block, for room)
.endif
HNULL:          jmp     ENULL

; con.write(a, b, …): strings as they are, anything else as the prompt
; would print it.  Gives null.  (With A the argument's number, 0 up,
; kept on the 6502 stack while it is printed.)  (Here, by HNULL.)
CWRITE:         lda     #0
@loop:          cmp     NARGS
                beq     HNULL
                pha
                jsr     ARGR0           ; R0 = argument A
                jsr     PRRAW
                pla
                inc     a
                bra     @loop

; ---------------------------------------------------------------------------
; math (and to.code and to.chr), in the internal $Cxxx ROM: MCALL,
; called by DOMCALL, switches it in for handlers in $C000-$CFFF, and
; ERROR switches it out.

        .segment "LANGCX"

; to.code(s): the code of the first character of s ("" is an error).
; (Here for room.)
TCODE:          jsr     STRARG0
                jsr     GETCH0
                bcs     CXFCERR         ; ("": illegal quantity)
                jmp     BYTER0
CXFCERR:        jmp     FCERR

; to.chr(code): the 1-character string.  (Here, by to.code, for room.)
; The code must be 0 to 255 (a negative one is 16 bits unsigned, over
; 255): otherwise an illegal quantity error.
TCHR:           ldx     #0              ; (0: up to 255)
                jsr     ARGLT0
                jmp     CHR1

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
                beq     TKRTS           ; (0; TKEYS's RTS, in LANGCX)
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



        .segment "LANGC8"               ; (for room)

; math.ceil(x): -floor(-x).
MCEIL:          jsr     NUMARG
                jsr     NEGR0
                jsr     FLOOR
                jmp     NEGR0

        .segment "LANGCF"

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
; n - 1.
;
; First, the next state of the generator, in RNDS.  It is a 16-bit
; xorshift (x ^= x << 7, x ^= x >> 9, x ^= x << 8), which goes through
; every number from 1 to 65535 before it repeats.  A state of 0 would
; stay 0, so it means "not seeded yet" (as zero page may be at a cold
; start): then the state starts from the Monitor's count of the time
; spent waiting for keys, made odd so that it isn't 0.  (Any other
; state at power-on is as good a seed.)
;
; The state, 1 to 65535, as an integer, made a float and divided by
; 65536 (16 off the exponent): so never exactly 0 or 1.  The integer is
; read where it is, as a value whose tag is SKIPN, just before RNDS in
; zero page: 0, a positive integer's, as a handler runs only when
; evaluating (DOMCALL's IFRUN).  With n, it is
; floor(that * n); n isn't checked otherwise (a negative n gives n to -1,
; and a float works too).
                .assert RNDS = SKIPN + 1, error, "MRND"
MRND:           lda     RNDS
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
                ldx     #SKIPN          ; (tag 0, then RNDS)
                jsr     INT2FAC
                lda     X1              ; / 65536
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

; hw.call's JSR (HCALL) goes here, to jump to the address in R1 + 1.
HCGO:           jmp     (R1 + 1)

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


; A table of the lexer's (lex.s), here for room (BLKTOKS is with
; PKGTABS).
; Escapes: the character after '\', and what it stands for.  (PRQSTR
; prints the last that fits, so \n for $0D.)
; Pairs, searched from the last down, by NEXTP (lex.s) for the
; character and by PRQSTR (ops.s) for the code.  \xHH is handled apart.
ESCTAB:         .byte   'r', $0D, 'n', $0D, 't', $09, 'a', $07
                .byte   'e', $1B, '0', $00, '\', '\', '"', '"'
ESCEND:

.ifdef RAMBUILD
        .pushseg
        .segment "LANG"                 ; (for room)
; For SETCSW (pkgs.s, LANG): A (low), X = an output routine; gives what CSW
; points at for it: a routine in the language card through LCWRAP, a
; card's through SLOTW, one in main memory through MAINW (but this
; code's own as it is): ramio.s's.
CSWWRAP:        cpx     #$D0
                bcs     @lc
                cpx     #$C1
                bcs     @slot
                cpx     #>FWT
                bcs     @rts            ; (this code's)
                ldy     #MNTGT - TGTS
                jsr     SETTGT
                lda     #<MAINW
                ldx     #>MAINW
                rts
@slot:          ldy     #SLTGT - TGTS
                jsr     SETTGT
                lda     #<SLOTW
                ldx     #>SLOTW
                rts
@lc:            sta     LCTGT
                stx     LCTGT + 1
                lda     #<LCWRAP
                ldx     #>LCWRAP
@rts:           rts
        .popseg
.endif
