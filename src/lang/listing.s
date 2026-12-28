; ---------------------------------------------------------------------------
; Listing: print the tokenized code back as text.  The tokens are already
; in order; all the lister adds is spacing.  Binary operators, ?, : and =
; have a space on each side; a - after something that isn't an operand is
; unary, and has none.
; (So do => and the op= operators; a : in a dict has a space only after
; it.  A , ; or keyword has a space after it, unless what follows is
; ) ] } ; or the end, or a block's } (on the next row).  Keywords have a
; space before them after an operand.)
;
; A new row starts after a block's { (unless the block is empty) and in
; place of a ; between a block's statements, where the end of the row
; ends the statement as the ; did.  Otherwise a row is broken only after
; a token that can't end a statement, so that the lexer puts no ; there
; when the text is read back (edit.s), and only when what comes before
; the next such place doesn't fit in it.  Each row after the first is
; indented two spaces for each bracket open, as the editor indents (LDEP,
; with LBLK a stack of bits, 1 for a block's {).
;
; Used to print a function as its own text (PRFN, funcs.s, for PRVAL,
; and so for the prompt, con.write and con.print, to.str, Ctrl-E's EPRE
; and EDEN.SYSTEM's os.save).  Output goes through PRCH and COUT, so it
; follows CSW: to.str captures it, and the lister itself points CSW at a
; counter (LCOUNT, MEASURE) to measure.
;
; The lister reads the code with RDTOK, so it moves CODEP, TOK and TOKP:
; PRFN puts them back afterwards (GOTO).  Its state: LTOK, the last token
; listed; LMEAS, $FF while measuring (MEASURE); T3,
; nonzero after an operand; T2, a stack of bits for ? and a dict's {;
; LDEP and LBLK, the brackets open (@nest).

; LISTFROM (@nosp, below): list from CODEP up to LEND, the last byte.  T2 (a bit for
; each ? and {) and LBLK must be 0 (PRFN, its one caller, clears them;
; LDEP is the lists and dicts it is in, PRLIST, ops.s).  LTOK is the token
; taken as coming before (it is not set here: it is the last token of the
; last listing), which decides whether the start is a place to break.
; Clobbers A, X, Y, T0, T2, T3, R0, SA, SAL and the FAC (for numbers).
; (The code is a function's, so it ends with an operand or a ) ] or }:
; the lister reads the token after a , ; or keyword without checking for
; LEND.)
LISTER:
; An empty block's }: " }", popped as a dict's } is, as @close does
; with X under 3 and T_LBRACE (+ 1 is T_RBRACE), but with no new row.
@empty:         jsr     RDTOK           ; (its }, here: no new row)
                sta     LTOK
                jsr     PRSP
                lda     #T_LBRACE
                ldx     #0
                bra     @close
; An opener: push its bit (C set for a block's {).
@open:          cpx     #4
                rol     LBLK
                asl     LHF             ; (1 for an if's or for's ()
                rol     LHB
                inc     LDEP
                cpx     #3
                beq     @dict
                bcc     @plain          ; ( [, and a function's ( (PROP
                                        ; has T_FUNC as "(" too)
; A block's "{", and a new row, or "{ }" if it is empty.
                jsr     OPSP            ; a space after an operand
                lda     #'{'
                jsr     PRCH
                lda     (CODEP)         ; (the next token, not read yet)
                cmp     #T_ENDBLK
                beq     @empty
@brk:           jsr     LBREAK          ; (T3 = 0 after it)
                bra     @nosp
@dict:          asl     T2              ; push a 0 for a dict's {
@plain:         jsr     PROP            ; ( [ { . and unary operators
                bra     @nosp
; A closer: pop its bit.  A block's "}" is on a row of its own, indented
; as the row its { is on; then as after an operand ("} else", "}, 3").
; (Ending a statement there, the row before reads back with a ; before
; the }, which the lister leaves out again.)
@close:         lsr     LBLK
                dec     LDEP
                inc     a
                lsr     LHB             ; an if's or for's (: its ) is
                bcs     @comma          ; ") ", and an expression follows
                cpx     #3
                bcc     @closer         ; ) ]
                beq     @rbrace
                jsr     LBREAK          ; a block's }
                lda     #T_RBRACE
                .byte   $2C             ; (skip the LSR: a BIT of $xx46,
                .assert T2 >= $D0, error, "BIT of I/O" ; xx = T2: the ROM)
@rbrace:        lsr     T2              ; pop the dict's 0
@closer:        jsr     PROP            ; ) ] }: then as after an operand
                bra     @drop
; The token read (@tok): a literal or a name (@opnd), or else
; brackets, then the rest.
@1:             cmp     #N_LITEND
                bcc     @opnd
                cmp     #T_NAME
                beq     @opnd
; Brackets: LDEP counts them open, with a bit for each in LBLK (the
; innermost bit 0): 1 for a block's {, 0 for ( [ a dict's { and a
; function's (.  Each closing token is its opener + 1.
@nest:          ldx     #4
@n:             cmp     LOPENS,x
                beq     @open
                dec     a               ; (a closer: A - 1 is its opener)
                cmp     LOPENS,x
                beq     @close
                inc     a
                dex
                bpl     @n
; Operators, punctuation and keywords, by token value, from the top:
; each CMP picks out one token (BEQ) and the range above it (BCS), down
; to the operators (below T_QUEST).  (Between those tokens, the only
; ones left here are T_DOT, T_ASSIGN and T_COLON.)
        .assert T_DOT = T_COMMA + 1 && T_ASSIGN = T_SEMI + 1, error
        .assert T_COLON = T_QUEST + 1 && N_LAST < T_QUEST, error
                cmp     #T_ARROW
                beq     @spaced         ; " => "
                bcs     @opeq           ; += to ^= ($50 up)
                cmp     #T_LET
                bcs     @kw             ; keywords ($3E to T_RETURN)
                cmp     #T_COMMA
                beq     @comma
                bcs     @plain          ; .
                cmp     #T_SEMI
                beq     @semi
                bcs     @spaced         ; =
                cmp     #T_QUEST
                beq     @quest
                bcs     @colon
; An operator is unary (! ~ -) where no operand comes before it, and
; binary (spaced) after one: the code was parsed, so T3 tells them apart.
                ldx     T3
                beq     @plain
                bra     @spaced
; A ; between a block's statements: a new row instead.  (Not a for's,
; inside its (; nor one at the end.)  One just before a block's } is left
; out: a block has no value, so "return s; }" lists as "return s" and
; then the } on its row.
@semi:          lda     (CODEP)         ; (the next token, not read yet)
                cmp     #T_ENDBLK
                beq     @drop
                lda     LBLK            ; the innermost bracket a block's?
                lsr     a
                lda     #T_SEMI
                bcs     @brk
@comma:         jsr     PROP            ; ", " and "; ", but no space
@sep:           lda     (CODEP)         ; before ] ) } ; or the end
                ldx     #5              ; (NOSPTOKS: 6 tokens, lex.s)
@ns:            cmp     NOSPTOKS,x
                beq     @nosp
                dex
                bpl     @ns
@sp1:           jsr     PRSP
@nosp:          stz     T3              ; (then as after an operator)
                .byte   $2C             ; (skips the INC: BIT $xxE6, xx
                .assert T3 <> $C0, error, "BIT of I/O" ; = T3)
@drop:          inc     T3              ; (as after an operand: T3
                                        ; counts operands in a row, as
                                        ; x)]: never 256)
; The loop: list each token, at each place to break measuring what
; comes before the next.
@loop:          lda     LEND            ; past LEND? (LEND < CODEP, as
                cmp     CODEP           ; 16-bit addresses)
                lda     LEND + 1
                sbc     CODEP + 1
                bcc     @done
                lda     LTOK
                jsr     ENDQ            ; can the last token end one?
                bcs     @tok            ; yes: no break here
                bit     LMEAS           ; a place to break: stop here if
                bmi     @done           ; measuring, else maybe break
                jsr     LFIT
; List the next token.  (LFIT also calls here, to measure: it then
; returns at the next place to break: LTOKN, below.)
@tok:           jsr     RDTOK
                sta     LTOK
                bne     @1
@done:          rts                     ; T_EOF, the end, or measured
; Literals (N_INT to N_GR) and names: after a space if after an operand.
@opnd:          jsr     LWORD           ; (then as after an operand)
                bra     @drop
@opeq:          and     #<~T_OPEQ       ; op=: " op", then "= " as an
                jsr     PROPSP          ; = (an expression follows)
                lda     #T_ASSIGN
                bra     @comma
; T2 has a 1 for each ? waiting for its :, and a 0 for each open {, so
; a : in a dict is "a: b" and one after ? is "a ? b : c".
@quest:         rol     T2              ; push a 1 (C is set: the CMP
                                        ; matched)
; " op ": binary operators, = and =>, and ? and the : after it.
@spaced:        jsr     PROPSP
                bra     @sp1
@colon:         lsr     T2              ; pop: 1, the ? one
                bcs     @spaced
                asl     T2              ; 0: a dict's (put back the 0),
                bra     @comma          ; then as a , (a value follows)
; LHF = $80 if keyword A is if or for, whose ( is a header's: its ) is
; followed by a space, and what comes after starts an expression
; ("[for (x in l) -x]", not "(x in l) - x"), where after another ) it
; would be an operator or an index.  LHB has a bit for each bracket
; open, as LBLK has, 1 for such a (.
@kw:            stz     LHF
                cmp     #T_FOR
                beq     @hdr
                cmp     #T_IF
                bne     @word
@hdr:           ror     LHF             ; ($80: C is set, as A matched)
@word:          jsr     LWORD           ; a keyword: let if else for in
                bra     @sep            ; break continue return, and a
                                        ; space after it, mostly
; (An assignment starts a new scope for @ labels, as a label does: so
; LISTFROM, which is @nosp, is worked out from LTOKN.)
                .assert @tok - @nosp = 29, error, "LISTFROM = LTOKN - 29"
LTOKN           = @tok                  ; (for LFIT; here, after the
                                        ; last @ label in LISTER)
LISTFROM        = LTOKN - 29            ; (@nosp: T3 = 0, then @loop)

; OPSP: a space if after an operand (T3 nonzero).  Clobbers A.
OPSP:           ldx     T3
                bne     PRSP
                rts

; Print A and a space (PRCHSP), a space (PRSP), a '"' (QUOTE, for
; PRQSTR, ops.s), or character A (PRCH, high bit clear).  (PRSP's $2C
; skips QUOTE's LDA, as a BIT of $22A9, in RAM.)
;
; COUT wants the high bit set for normal text; it goes through CSW, so
; to.str can capture what is printed.  Keeps X and Y, as COUT and every
; routine CSW is pointed at must (PRMSG and STROUT count on Y).
                .assert '"' = $22, error, "QUOTE's BIT"
PRCHSP:         jsr     PRCH
PRSP:           lda     #' '
                .byte   $2C             ; (skip the LDA)
QUOTE:          lda     #'"'
; In inverse (INVFLG $3F: con.inverse, pkgs.s), lowercase goes out with
; INVFLG $7F, which keeps bit 6: the alternate character set's inverse
; lowercase ($60-$7F).  (The Monitor's COUT1 only masks with INVFLG, and
; $3F would make it the primary set's inverse symbols.)  Uses ROL and LSR
; so that A is kept.
PRCH:           ora     #$80
                cmp     #$E0            ; lowercase?
                bcc     @out
                bit     INVFLG
                bmi     @out            ; (normal: $FF)
                rol     INVFLG          ; $3F to $7F (C is still set
                                        ; from the CMP)
                jsr     COUT
                lsr     INVFLG          ; and back
                rts
@out:           jmp     COUT

; Print a space, then (PROP) operator or punctuation token A, from the
; lexer's table.
; LEXOPS (lex.s) has 3-byte entries: two characters (the second 0 if
; none) and the token; the first entry with token A is used.  The token
; must be there.  Clobbers X.
PROPSP:         pha
                jsr     PRSP
                pla
PROP:           ldx     #0
@find:          cmp     LEXOPS + 2,x
                beq     @found
                inx
                inx
                inx
                bra     @find
@found:         lda     LEXOPS,x        ; the first character
                jsr     PRCH
                lda     LEXOPS + 1,x    ; and the second, if any
                bne     PRCH            ; (here, after PRCH, so that the
                rts                     ; branch reaches it)

; Print ", ", for PRLIST (ops.s); or with C set, "," and a new row
; (LBREAK), as the next item doesn't fit on this one.  A Return after a ,
; doesn't end a statement, so to.val reads the rows back as one.
COMMA:          lda     #','
                bcc     PRCHSP
                jsr     PRCH
                                        ; (on into LBREAK)

; End a row of a listing.  In a listing for the editor (EDITF is $43,
; from EPRE), the next row starts with '+', and a row that the Return
; would scroll off the top is kept first (ESTASH).
; (So that the rows read back as one entry: ENEXTL, edit.s.)  Then two
; spaces for each bracket open (up to 30, as the editor cuts its indents).
; What follows starts the row (T3 = 0: no space before it), and is listed
; without measuring again (LTOK = T_EOF, which can end a statement).
; Clobbers A, X and Y.
LBREAK:         bit     LMEAS           ; measuring: it fits, as what
                bmi     MFITS           ; follows starts a new row
                inc     LROWS           ; (one more: PRLIST)
                stz     T3
                stz     LTOK
                lda     EDITF
                cmp     #$43
                bne     @cr
                lda     CV
                cmp     #23
                bcc     @plus
                jsr     ESTASH
@plus:          ldy     #MSGCRPLUS - MSGS ; a Return and the '+'
                .byte   $2C             ; (skip the LDY: a BIT of RAM)
@cr:            ldy     #MSGCR - MSGS   ; or a Return alone (main.s)
                jsr     PRMSGY
                lda     LDEP
                asl     a
                and     #$1E
                beq     LBRTS
                tax
                jmp     PRBL2           ; (the Monitor's: X spaces)

; For LISTFROM: measure what comes before the next place to break, and
; break the row if it doesn't fit (MEASURE, below).
LFIT:           lda     #<LTOKN         ; list up to the next place
                ldx     #>LTOKN
                ldy     #0
                jsr     MEASURE
                bcs     LBREAK          ; it doesn't fit: a new row
MFITQ:          clc                     ; (it fits: on with this row;
LBRTS:          rts                     ; and MEASURE's: it fits)

; MEASURE: C clear if what the routine at A (low), X (high) prints fits
; on the row being printed, with Y more columns of it (Y < 16), as it
; would be printed now.  The routine prints with COUT counting (LCOUNT,
; below, through CSW), down from the room left on the row (ROWROOM) less
; Y, in MLIM: when that reaches 0, it doesn't fit, and the measure stops
; there, with the 6502 stack put back as it was (MSP).  When
; LBREAK would start a new row, what comes before fits, and it stops too
; (MFITS).  So the lister measures what comes before the next place to
; break, and PRLIST a list's next item, and how long a long one is
; doesn't matter.  The bytes in LSAVES (the lister's state, PRLIST's IDX
; and OBJ, and CODEP and TOKP, which listing a function moves: PRFN's
; GOTO reads TOK again when it is printed for real) are saved on the
; stack and put back, so the same is printed again for real afterwards.
; Never nested: while measuring, it gives C clear.
; With 64 columns or more left (only while to.str or os.save takes the
; output, in rows of 255), it gives C clear without measuring: measuring
; would only slow them, as what can't break its own rows (a number,
; null, a memory block) is shorter than that, and a list or dict, a
; string or a function's code breaks its own when it needs to.
MEASURE:        bit     LMEAS           ; (measuring: it fits, and MLIM
                bmi     MFITQ           ; goes on counting)
                sty     MLIM
                sta     T0              ; the routine
                stx     T1
                jsr     ROWROOM         ; MLIM = the room left, less Y
                cmp     #64             ; (64 or more: it fits, if it
                bcs     MFITQ           ; can't break its own rows)
                sbc     MLIM            ; (C clear, so less 1: C clear if
                                        ; there is none)
                bcc     MFULL
                inc     a
                sta     MLIM
                ldx     #LSAVEN - 1     ; push them, the last first
@push:          ldy     LSAVES,x
                lda     a:0,y
                pha
                dex
                bpl     @push
.ifdef RAMBUILD
CNTOUT          = MCOUNT                ; (LCOUNT, reachable from the
.else                                   ; ROM: ramio.s)
CNTOUT          = LCOUNT
.endif
                lda     #<CNTOUT        ; output only counts
                sta     CSW
                lda     #>CNTOUT
                sta     CSW + 1
                dec     LMEAS           ; ($FF: measuring)
                tsx
                stx     MSP
                jsr     MGO             ; (LANGM1, below)
MFITS:          clc                     ; it fits
MEND:           ldx     MSP             ; the stack as it was
                txs
                stz     LMEAS
                ldx     #<-LSAVEN       ; pull them, the first first (X
@pull:          pla                     ; from -LSAVEN up to -1)
                ldy     LSAVES + LSAVEN - $100,x
                sta     a:0,y
                inx
                bne     @pull
MEARTS:         rts
MFULL:          sec
                rts
        .pushseg
        .segment "LANGM1"               ; (for room)
MGO:            jmp     (T0)            ; (MEASURE: call the routine)
        .popseg
; COUT while MEASURE measures: CSW points here.  It prints nothing, and
; counts down the room left; at none, the text doesn't fit.
LCOUNT:         dec     MLIM
                bne     MEARTS
MNOFIT:         sec                     ; it doesn't fit (also from
                bcs     MEND            ; PRVCHK, main.s)

        .pushseg
        .segment "LANG2"                ; (for room)
; DOFTAB (for DOFUNC, expr.s): where a closure's values come from, the
; zero-page address of each byte from F_ENV to the end: the environment
; (FENV), the code block (CODEBV, TG_BYTES, and CODEBLK) and the offset
; (an integer: T1 is 0, its tag; T2, T3 the offset).  Its last two bytes
; are LSAVES's first two.
DOFTAB:         .byte   FENV, FENV + 1, FENV + 2, CODEBV, CODEBLK, CODEBLK + 1
                .byte   T1
; The zero-page bytes that MEASURE saves while measuring (T3: after an
; operand?  Measuring changes it).  In any order: T2, T3 first, for
; DOFTAB, and CODEP, CODEP + 1 last, for SAVETAB.
LSAVES:         .byte   T2, T3, LDEP, LBLK, CSW + 1, CSW
                .assert LSAVES - DOFTAB + 2 = FUNCSIZE - F_ENV, error, "DOFTAB"
                .byte   LHB, LHF, LTOK, TOKP, TOKP + 1
                .byte   IDX, IDX + 1, OBJ, OBJ + 1
; SAVETAB (for CALL, funcs.s): what a call saves of the caller's state,
; SAVETAB to SAVEEND.  Each entry is a zero-page address.  (to.val's
; frame starts the same: TVTAB, system.s.)  The collector (ROOTS, gc.s)
; finds the caller's code block, FENV and FRAMEV in a call's frame by
; their places here (FR_CODEB... in defs.s), so SAVETAB's order matters.
; Its first two bytes are LSAVES's last two.
SAVETAB:        .byte   CODEP, CODEP + 1
LSAVEN          = * - LSAVES
                .byte   LOOPD, CODEBV, CODEBLK, CODEBLK + 1
                .byte   FRAMEV, FRAMEV + 1, FENV, FENV + 1, FENV + 2
                .byte   QUIET
SAVEEND:
                .assert FR_CODEP = 1 && FR_LOOPD = 3 && FR_CODEB = 4, error, "SAVETAB"
                .assert FR_FRAMEV = 7 && FR_FENV = 9, error, "SAVETAB"
; The opening brackets (@nest): [, a function's ( and ( (in any order),
; a dict's {, and last a block's { (in LBLK, a 1).  (T_FUNC + 1 is no
; token.)
LOPENS:         .byte   T_LB, T_FUNC, T_LP, T_LBRACE, T_BLOCK

        .popseg

; List token A, a literal (N_INT to N_GR), a name or a keyword, after a
; space if after an operand (T3).  Clobbers X, Y, T0, R0, SA, SAL and the
; FAC.  SA, SAL are first made a view of a string's or name's text
; (ESTRVIEW, whatever the token: it only reads at TOKP).
LWORD:          pha
                jsr     OPSP
                jsr     ESTRVIEW        ; (a string's or name's text: a
                pla                     ; length, then the characters)
                cmp     #T_NAME
                bne     @lit
                jmp     PRSA            ; a name: its text
@lit:           cmp     #N_TRUE
                bcs     PRKW            ; keywords, true, false, null,
                                        ; packages
; N_INT, N_HEX, N_FLOAT, N_STR, by value: N_FLOAT, then the string
; above it, then the integers below it (N_HEX is unused) on into LINT.
        .assert N_INT < N_FLOAT && N_HEX < N_FLOAT && N_STR = N_FLOAT + 1, error, "LWORD"
                cmp     #N_FLOAT
                beq     LFLOAT
                bcs     LSTR

; An integer literal: its value as a number, printed as FOUT writes it.
LINT:           jsr     EINT            ; (R0 is free: the lister's
                                        ; callers are done with it)
; Print the number in R0 (also PRVAL's, ops.s, for numbers).
LR0OUT:         ldx     #R0
                jsr     VAL2FAC
                bra     LFOUT

; A float literal: the 4 bytes at TOKP into the FAC.
LFLOAT:         lda     TOKP
                ldy     TOKP + 1
                jsr     MOVFM
; Print the FAC.
LFOUT:          jsr     FOUT
                jmp     STROUT

; A string literal (SA, SAL, from LWORD): in quotes, with escapes for
; the characters that need them (PRQSTR, ops.s).
LSTR:           jmp     PRQSTR

; Print keyword token A, from the lexer's table.
; KWTAB (lex.s) has entries of the characters, then the token (below
; the characters, so no character matches it).  The token must be
; there.  Clobbers X.
PRKW:           ldx     #$FF
@find:          inx                     ; find the token
                cmp     KWTAB,x
                bne     @find
@back:          dex                     ; back to its entry's start: to
                lda     KWTAB - 1,x     ; just after the token before it,
                cmp     #'a'            ; or the table's start (whose
                bcs     @back           ; KWTAB - 1 is LEXOPS's 0, lex.s)
@char:          lda     KWTAB,x         ; print up to the token
                cmp     #'a'
                bcc     LRTS
                jsr     PRCH
                inx
                bra     @char
LRTS:           rts

