; ---------------------------------------------------------------------------
; Listing: print the tokenized code back as text.  The tokens are already
; in order; all the lister adds is spacing.  Binary operators, ?, : and =
; have a space on each side; a - after something that isn't an operand is
; unary, and has none.
; (So do => and the op= operators; a : in a dict has a space only after
; it.  A , or ; has a space after it, unless what follows is ) ] } ; or
; the end.  Keywords have a space after them, and a space before them
; after an operand.)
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
; counter (LCOUNT, pkgs.s) to measure.
;
; The lister reads the code with RDTOK, so it moves CODEP, TOK and TOKP:
; PRFN puts them back afterwards (GOTO).  Its state: LTOK, the last token
; listed; LMEAS, $FF while measuring; LCOL, the column measured to; T3,
; nonzero after an operand; T2, a stack of bits for ? and a dict's {;
; LDEP and LBLK, the brackets open (LNEST).

; LISTFROM: list from CODEP up to LEND.  LTOK is the token taken as coming
; before (it is not set here: it is the last token of the last listing),
; which decides whether the start is a place to break.  Clobbers A, X, Y,
; T0, T2, T3, R0 and the FAC (for numbers).
LISTFROM:       stz     T3              ; nonzero after an operand
                stz     T2              ; a bit for each ? and {
                stz     LDEP            ; no brackets open
                stz     LBLK
@loop:          jsr     ATEND
                bcs     @done
                lda     LTOK
                jsr     ENDQ            ; can the last token end one?
                bcs     @tok            ; yes: no break here
                bit     LMEAS           ; a place to break: stop here if
                bmi     @done           ; measuring, else maybe break
                jsr     @fit
; List the next token.  (@fit also calls here, to measure: it then
; returns at the next place to break.)
@tok:           jsr     RDTOK
                sta     LTOK
                bne     @1
@done:          rts                     ; T_EOF, the end, or measured
@1:             jsr     LNEST           ; (count the brackets; keeps A)
; Literals: N_INT to N_GR.
                cmp     #N_LITEND       ; (a literal or a name after an
                bcs     @notlit         ; operand: after a for's ")" in
                jsr     @sp             ; a list literal)
                jsr     @lit
@operand:       inc     T3              ; what follows comes after an
                                        ; operand (T3 counts operands in
                                        ; a row, as x)]: never 256)
                bra     @loop
@lit:           cmp     #N_TRUE         ; keywords
                bcc     @tab
                jmp     LKW             ; true, false, null, packages
; N_INT, N_HEX, N_FLOAT, N_STR: through LLITTAB (entry A - 1, as a word
; index: LLITTAB - 2 + 2A).
@tab:           asl     a
                tax
                jmp     (LLITTAB - 2,x)
@notlit:        cmp     #T_NAME
                bne     @op
                jsr     @sp             ; a name: its text
                jsr     PRTEXT
                bra     @operand
; Operators, punctuation and keywords.
@op:            cmp     #T_OPEQ + N_ADD
                bcs     @opeq           ; += to ^= ($50 up)
                cmp     #N_SUB
                bne     @notsub
                ldx     T3
                beq     @plain          ; unary minus
@notsub:        cmp     #N_ADD
                bcc     @plain          ; ! ~
                cmp     #N_LAST + 1
                bcc     @spaced         ; binary operators
                cmp     #T_QUEST
                beq     @quest
                cmp     #T_COLON
                beq     @colon
                cmp     #T_ASSIGN
                beq     @spaced
                cmp     #T_RP
                beq     @closer
                cmp     #T_RB
                beq     @closer
                cmp     #T_COMMA
                beq     @comma
                cmp     #T_SEMI
                beq     @semi
                cmp     #T_RBRACE       ; (in the code, only a dict's {
                beq     @rbrace         ; and } are T_LBRACE and T_RBRACE)
                cmp     #T_LET
                bcs     @kws            ; keywords, blocks, functions
                cmp     #T_LBRACE
                bne     @plain          ; ( [ .
                asl     T2              ; push a 0 for a dict's {
@plain:         jsr     PROP            ; ( [ . ; and unary operators
                bra     @nosp
@rbrace:        lsr     T2              ; pop the dict's 0
@closer:        jsr     PROP            ; ) ] }: then as after an operand
                bra     @operand
; T2 has a 1 for each ? waiting for its :, and a 0 for each open {, so
; a : in a dict is "a: b" and one after ? is "a ? b : c".
@quest:         sec
                rol     T2              ; push a 1
                bra     @spaced
@colon:         lsr     T2              ; pop: 1, the ? one
                bcs     @spaced
                asl     T2              ; 0: a dict's (put back the 0)
                jsr     PROP
                lda     #' '
                bra     @last
@opeq:          and     #<~T_OPEQ       ; op=
                jsr     PROPSP          ; " op"
                lda     #'='
                jsr     PRCH
                bra     @sp1
@spaced:        jsr     PROPSP          ; " op "
@sp1:           lda     #' '
@last:          jsr     PRCH            ; print A, then as after an
                bra     @nosp           ; operator
; A ; between a block's statements: a new row instead.  (Not a for's,
; inside its (; nor one at the end.)  One just before a block's } is left
; out: a block has no value, so "return s; }" is "return s }" (and the
; } then has a space before it, even after return or break).
@semi:          jsr     ATEND
                bcs     @semi1
                lda     (CODEP)         ; (the next token, not read yet)
                cmp     #T_ENDBLK
                beq     @drop
                lda     LBLK            ; the innermost bracket a block's?
                lsr     a
                bcc     @semi1
                jsr     LBRK
                bra     @nosp
@semi1:         lda     #T_SEMI
                bra     @comma
@drop:          inc     T3              ; (as after an operand)
                jmp     @loop
@comma:         jsr     PROP            ; ", " and "; ", but no space
@sep:           jsr     ATEND           ; before ] ) } ; or the end
                bcs     @nosp
                lda     (CODEP)         ; (the next token, not read yet)
                ldx     #4              ; (NOSPTOKS: 5 tokens, lex.s)
@ns:            cmp     NOSPTOKS,x
                beq     @nosp
                dex
                bpl     @ns
                lda     #' '
                bra     @last
@nosp:          stz     T3
                jmp     @loop
@sp:            ldx     T3              ; a space after an operand
                beq     @nosp2          ; (keeps A)
                pha
                jsr     PRSP
                pla
@nosp2:         rts
@kws:           cmp     #T_BLOCK        ; keywords, a block's braces,
                beq     @block          ; and functions
                cmp     #T_ENDBLK
                beq     @endblk
                cmp     #T_ARROW
                beq     @spaced         ; " => "
                cmp     #T_FUNC         ; a function's ( (its operands
                bne     @kw             ; were skipped by RDTOK)
                lda     #T_LP
                jmp     @plain
@kw:            jsr     @sp             ; a keyword: let if else for in
                jsr     PRKW            ; break continue return
                bra     @sep            ; a space after it, mostly
@block:         jsr     @sp             ; a block's "{", and a new row,
                lda     #'{'            ; or "{ }" if it is empty
                jsr     PRCH
                lda     (CODEP)         ; (the next token, not read yet)
                cmp     #T_ENDBLK
                beq     @empty
                jsr     LBRK
                bra     @nosp
@empty:         jsr     RDTOK           ; (its }, here: no new row)
                sta     LTOK
                jsr     LNEST
                jsr     PRSP
                bra     @rbr
; A block's "}", on a row of its own, indented as the row its { is on
; (LNEST has counted it closed); then as after an operand ("} else",
; "}, 3").  (Ending a statement there, the row before reads back with a
; ; before the }, which the lister leaves out again.)
@endblk:        jsr     LBRK
@rbr:           lda     #'}'
                jsr     PRCH
                jmp     @operand
; Measure what comes before the next place to break, by listing it with
; COUT counting the characters, and break the row if it doesn't fit.
; CODEP, T2, T3, LDEP, LBLK and CSW are saved on the 6502 stack and put
; back, so the same tokens are listed again for real afterwards.  LCOL
; starts at the cursor's column (CH) and LCOUNT adds one for each
; character.  If it reaches 40, the text would reach the last column of
; the screen (where COUT would wrap it), so the row is broken first.
@fit:           lda     CODEP + 1
                pha
                lda     CODEP
                pha
                lda     T2
                pha
                lda     LDEP
                pha
                lda     LBLK
                pha
                lda     CSW + 1
                pha
                lda     CSW
                pha
                lda     T3              ; (after an operand?  Measuring
                pha                     ; changes it)
                lda     #<LCOUNT        ; output only counts
                sta     CSW
                lda     #>LCOUNT
                sta     CSW + 1
                lda     CH
                sta     LCOL
                dec     LMEAS           ; ($FF: measuring)
                jsr     @tok            ; list up to the next place
                stz     LMEAS
                pla
                sta     T3
                pla
                sta     CSW
                pla
                sta     CSW + 1
                pla
                sta     LBLK
                pla
                sta     LDEP
                pla
                sta     T2
                pla
                sta     CODEP
                pla
                sta     CODEP + 1
                lda     LCOL
                cmp     #40             ; (EMAXW + 1)
                bcc     LBRTS           ; it fits: on with this row
                                        ; (on into LBREAK)

; End a row of a listing.  In a listing for the editor (EDITF is $43,
; from EPRE), the next row starts with '+', and a row that the Return
; would scroll off the top is kept first (ESTASH).
; (So that the rows read back as one entry: ENEXTL, edit.s.)  Then two
; spaces for each bracket open (up to 30, as the editor cuts its indents).
; What follows starts the row (T3 = 0: no space before it).
LBREAK:         stz     T3
                lda     EDITF
                cmp     #$43
                bne     @cr
                lda     CV
                cmp     #23
                bcc     @plus
                jsr     ESTASH
@plus:          jsr     CROUT
                lda     #'+'
                jsr     PRCH
                bra     @ind
@cr:            jsr     CROUT
@ind:           lda     LDEP
                asl     a
                and     #$1E
                beq     LBRTS
                tax
                jmp     PRBL2           ; (the Monitor's: X spaces)
LBRTS:          rts

        .pushseg
        .segment "LANG2"                ; (for room)
; A new row now (a block's { or }, or in place of a ;).  The next token
; is then listed on it without measuring again (LTOK = T_EOF, which can
; end a statement).  When measuring, the measure stops here instead: what
; follows is on another row.  (LBRK is called at the depth of @fit's
; JSR @tok, from @semi, @block and @endblk, so it returns to @fit.)
LBRK:           bit     LMEAS
                bmi     @stop
                stz     LTOK
                jmp     LBREAK
@stop:          pla                     ; (the caller's return)
                pla
                rts

; Count the brackets open (LDEP), with a bit for each (LBLK, the
; innermost bit 0): 1 for a block's {, 0 for ( [ a dict's { and a
; function's (.  Each closing token is its opener + 1.  Keeps A; uses X.
LNEST:          cmp     #T_FUNC
                beq     @paren
                ldx     #3
@n:             cmp     LOPENS,x
                beq     @open
                dec     a               ; (a closer: A - 1 is its opener)
                cmp     LOPENS,x
                beq     @close
                inc     a
                dex
                bpl     @n
                rts
@paren:         ldx     #0
@open:          cpx     #3              ; (C set for a block's {)
                rol     LBLK
                inc     LDEP
                rts
@close:         inc     a
                lsr     LBLK
                dec     LDEP
                rts
LOPENS:         .byte   T_LP, T_LB, T_LBRACE, T_BLOCK
        .popseg

; C set if the lister has reached LEND.
; (CODEP >= LEND, as 16-bit addresses.)
ATEND:          lda     CODEP
                cmp     LEND
                lda     CODEP + 1
                sbc     LEND + 1
ATRTS:          rts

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
                beq     ATRTS
                jmp     PRCH

; Print the text at TOKP: a length, then the characters.
; (A name's, in the code.)  Clobbers T0, Y.
PRTEXT:         lda     (TOKP)
                sta     T0
                ldy     #0
@loop:          cpy     T0
                beq     ATRTS
                iny
                lda     (TOKP),y
                jsr     PRCH
                bra     @loop

; The literals with operands, by token - 1 (see @tab above).
        .pushseg
        .segment "LANG2"                ; (for room)
LLITTAB:        .word   LINT, LINT, LFLOAT, LSTR ; (N_HEX is unused)
        .popseg

; An integer literal: its value as a number, printed as FOUT writes it.
LINT:           jsr     EINT            ; (R0 is free: the lister's
                ldx     #R0             ; callers are done with it)
                jsr     INT2FAC
                bra     LFOUT

; A float literal: the 4 bytes at TOKP into the FAC.
LFLOAT:         lda     TOKP
                ldy     TOKP + 1
                jsr     MOVFM
; Print the FAC (also PRVAL's, ops.s, for numbers).
LFOUT:          jsr     FOUT
                jmp     STROUT

; A string literal: in quotes, with escapes for the characters that need
; them (PRQSTR, ops.s).
LSTR:           jsr     ESTRVIEW
                jmp     PRQSTR

; A keyword literal: true, false, null, or a package's name.
LKW:            lda     TOK             ; true, false, null
; Print keyword token A, from the lexer's table.
; KWTAB (lex.s) has entries of the characters, then the token (below
; the characters).  The token must be there.  Clobbers T0, X.
PRKW:           sta     T0
                ldx     #$FF
@find:          inx                     ; find the token
                lda     KWTAB,x
                cmp     T0
                bne     @find
@back:          dex                     ; back to its entry's start: past
                bmi     @char           ; the token before it, or the
                lda     KWTAB,x         ; table's start
                cmp     #'a'
                bcs     @back
@char:          inx                     ; print up to the token
                lda     KWTAB,x
                cmp     #'a'
                bcc     ATRTS
                jsr     PRCH
                bra     @char

; Print ", ".
; (For PRLIST, ops.s.)
COMMA:          lda     #','
; Print A and a space.
PRCHSP:         jsr     PRCH
                jmp     PRSP
