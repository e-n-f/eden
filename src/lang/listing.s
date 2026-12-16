; Listing: print the tokenized code back as text.  The tokens are already
; in order; all the lister adds is spacing.  Binary operators, ?, : and =
; have a space on each side; a - after something that isn't an operand is
; unary, and has none.
;
; A row is broken only after a token that can't end a statement, so that
; the lexer puts no ; there when the text is read back (edit.s), and only
; when what comes before the next such place doesn't fit in it.

; List from CODEP up to LEND.
LISTFROM:       stz     T3              ; nonzero after an operand
                stz     T2              ; a bit for each ? and {
@loop:          jsr     ATEND
                bcs     @done
                lda     LTOK
                jsr     ENDQ
                bcs     @tok
                bit     LMEAS           ; a place to break: stop here if
                bmi     @done           ; measuring, else maybe break
                jsr     @fit
@tok:           jsr     RDTOK
                sta     LTOK
                bne     @1
@done:          rts
; Measure what comes before the next place to break, by listing it with
; COUT counting the characters, and break the row if it doesn't fit.
@fit:           lda     CODEP + 1
                pha
                lda     CODEP
                pha
                lda     T2
                pha
                lda     CSW + 1
                pha
                lda     CSW
                pha
                lda     #<LCOUNT
                sta     CSW
                lda     #>LCOUNT
                sta     CSW + 1
                lda     CH
                sta     LCOL
                dec     LMEAS
                jsr     @tok
                stz     LMEAS
                stz     T3              ; (as at the place to break)
                pla
                sta     CSW
                pla
                sta     CSW + 1
                pla
                sta     T2
                pla
                sta     CODEP
                pla
                sta     CODEP + 1
                lda     LCOL
                cmp     #40             ; (EMAXW + 1)
                bcc     @rts
                jmp     LBREAK
@rts:           rts
@1:             cmp     #N_LITEND
                bcs     @notlit
                jsr     @lit
@operand:       lda     #1
                sta     T3
                bra     @loop
@lit:           cmp     #N_TRUE         ; keywords
                bcc     @tab
                jmp     LKW
@tab:           asl     a
                tax
                jmp     (LLITTAB - 2,x)
@notlit:        cmp     #T_NAME
                bne     @notname
                jsr     PRTEXT
                bra     @operand
@notname:       cmp     #T_COMMENT
                bne     @op
                lda     CH
                beq     @c0
                jsr     PRSP
@c0:            lda     #'/'
                jsr     PRCH
                lda     #'/'
                jsr     PRCH
                jsr     PRTEXT
                jsr     LBREAK          ; (a comment ends a row)
                jmp     @loop
@op:            cmp     #T_OPEQ + N_ADD
                bcs     @opeq
                cmp     #N_SUB
                bne     @notsub
                ldx     T3
                beq     @plain          ; unary minus
@notsub:        cmp     #N_ADD
                bcc     @plain          ; ! ~
                cmp     #N_LAST + 1
                bcc     @spaced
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
                beq     @comma
                cmp     #T_LBRACE
                beq     @lbrace
                cmp     #T_RBRACE
                beq     @rbrace
                cmp     #T_LET
                bcc     @plain
                jmp     @kws
@lbrace:        asl     T2
@plain:         jsr     PROP            ; ( [ . ; and unary operators
                stz     T3
                jmp     @loop
@rbrace:        lsr     T2
@closer:        jsr     PROP
                jmp     @operand
; T2 has a 1 for each ? waiting for its :, and a 0 for each open {, so
; a : in a dict is "a: b" and one after ? is "a ? b : c".
@quest:         sec
                rol     T2
                bra     @spaced
@colon:         lsr     T2
                bcs     @spaced
                asl     T2
                jsr     PROP
                lda     #' '
                bra     @last
@opeq:          and     #<~T_OPEQ       ; op=
                jsr     PROPSP
                lda     #'='
                jsr     PRCH
                bra     @sp1
@spaced:        jsr     PROPSP
@sp1:           lda     #' '
@last:          jsr     PRCH
                stz     T3
                jmp     @loop
@comma:         jsr     PROP            ; ", " and "; ", but no space
@sep:           jsr     ATEND           ; before ] ) } ; or the end
                bcs     @nosp
                lda     (CODEP)
                ldx     #5
@ns:            cmp     NOSPTOKS,x
                beq     @nosp
                dex
                bpl     @ns
                lda     #' '
                bra     @last
@nosp:          stz     T3
                jmp     @loop
@sp:            lda     T3              ; a space after an operand
                beq     @nosp2
                jmp     PRSP
@nosp2:         rts
@kws:           cmp     #T_BLOCK        ; keywords, a block's braces,
                beq     @block          ; and functions
                cmp     #T_ENDBLK
                beq     @endblk
                cmp     #T_ARROW
                bne     @notarr
                jmp     @spaced
@notarr:        cmp     #T_FUNC
                bne     @kw
                lda     #T_LP
                jmp     @plain
@kw:            pha
                jsr     @sp
                pla
                jsr     PRKW
                bra     @sep
@block:         jsr     @sp
                lda     #'{'
                jsr     PRCH
                lda     #' '
                jmp     @last
@endblk:        jsr     @sp
                lda     #'}'
                jsr     PRCH
                bra     @sep

; COUT while the lister measures.
LCOUNT:         inc     LCOL
                rts

; End a row of a listing.  In a listing for the editor (EDITF is $43,
; from EPRE), the next row starts with '+'.
LBREAK:         jsr     CROUT
                lda     EDITF
                cmp     #$43
                bne     @rts
                lda     #'+'
                jmp     PRCH
@rts:           rts

; C set if the lister has reached LEND.
ATEND:          lda     CODEP
                cmp     LEND
                lda     CODEP + 1
                sbc     LEND + 1
                rts

; Print a space, then (PROP) operator or punctuation token A, from the
; lexer's table.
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
@found:         lda     LEXOPS,x
                jsr     PRCH
                lda     LEXOPS + 1,x
                beq     @done
                jmp     PRCH
@done:          rts

; Print the text at TOKP: a length, then the characters.
PRTEXT:         lda     (TOKP)
                sta     T0
                ldy     #0
@loop:          cpy     T0
                beq     @done
                iny
                lda     (TOKP),y
                jsr     PRCH
                bra     @loop
@done:          rts

LLITTAB:        .word   LINT, LHEX, LFLOAT, LSTR

LINT:           stz     IV
                lda     (TOKP)
                sta     IV + 1
                ldy     #1
                lda     (TOKP),y
                sta     IV + 2
                ldx     #IV
                jsr     INT2FAC
                bra     LFOUT

LHEX:           lda     #'$'
                jsr     PRCH
                lda     (TOKP)          ; digits
                tax
                ldy     #1
                lda     (TOKP),y
                sta     T0
                iny
                lda     (TOKP),y
                cpx     #3
                bcc     @low
                beq     @three
                jsr     PRBYTE          ; four digits
                bra     @low
@three:         jsr     PRHEX
@low:           lda     T0
                cpx     #1
                bne     @two
                jmp     PRHEX
@two:           jmp     PRBYTE

LFLOAT:         lda     TOKP
                ldy     TOKP + 1
                jsr     MOVFM
LFOUT:          jsr     FOUT
                jmp     STROUT

LSTR:           jsr     ESTRVIEW
                jmp     PRQSTR

LKW:            lda     TOK             ; true, false, null
; Print keyword token A, from the lexer's table.
PRKW:           sta     T0
                ldx     #0
@find:          txa                     ; the token is after the length
                sec                     ; and the characters
                adc     KWTAB,x
                tay
                lda     KWTAB,y
                cmp     T0
                beq     @found
                iny
                tya
                tax
                bra     @find
@found:         sty     T0
@char:          inx
                cpx     T0
                beq     @done
                lda     KWTAB,x
                jsr     PRCH
                bra     @char
@done:          rts

; Print ", ".
COMMA:          lda     #','
; Print A and a space.
PRCHSP:         jsr     PRCH
                jmp     PRSP

; Print a monitor hex digit (low 4 bits of A).
PRHEX           = $FDE3

