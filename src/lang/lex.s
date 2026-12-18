; ---------------------------------------------------------------------------
; Tokens: the lexer, and reading and writing the tokenized code.
;
; A line is kept as tokenized text (docs/programs.md), in the order it was
; typed: each token is one byte (the N_ and T_ numbers in defs.s),
; followed by its operands.  The operands, by token:
;
;   N_INT              2 bytes: the value, low byte first (0-65535)
;   N_FLOAT            4 bytes: a packed float (fp.s; MOVMFZ's layout)
;   N_STR              a length byte, then that many characters, with the
;                      escapes already decoded
;   T_NAME             a length byte, the characters, then 2 bytes that
;                      say where the variable is: its slot and how many
;                      functions out, written by RESOLVE (funcs.s) while
;                      parsing; $FF, 0 for a global (or a key after "."),
;                      which GLOBAL (funcs.s) later replaces with the
;                      entry number in the global dict, plus $8000
;   T_COMMENT          a length byte, then the text after the "//"
;   T_BLOCK            2 bytes: how far its T_ENDBLK is (BLOCK, stmt.s)
;   T_FUNC             4 bytes: locals, parameters, and a 2-byte length
;                      (FUNCDEF, funcs.s)
;   everything else    none (operators, punctuation, keywords, true,
;                      false, null and the package names)
;
; The lexer itself only makes T_LBRACE and T_LP: the parser turns a {
; that starts a block into T_BLOCK, a } that ends one into T_ENDBLK and
; the ( of a function into T_FUNC (FIXTOK, stmt.s), and adds the operands
; of T_BLOCK and T_FUNC itself.
;
; The one routine that both checks and runs code (expressions, statements)
; gets each token from NEXT, which works one of two ways:
;
; * While parsing (PARSING nonzero), NEXT lexes the token from the row of
;   text in IN (LEX, from LEXP) and appends it, with its operands, to the
;   code at CODEW (EMIT).  The parser runs with SKIPN set, so this is
;   only a syntax check, and an error can point at the place in the row.
; * Otherwise NEXT reads the token back from the code at CODEP (RDTOK),
;   for running.
;
; Either way the current token is left in TOK (and A), and TOKP points at
; its operands in the code.  Comments are never returned: they are kept
; in the code (for the lister) but passed over.
;
; The lexer's state, all in zero page (zp.s): IN is the row being lexed,
; ending with a zero byte; LEXP is where the next token starts in it;
; TOKS is where the current token started (for the ^ under a syntax error,
; and for the editor's cursor: EDERR); TOKV is the token's value, or where
; its text starts in IN; TOKF a float literal.  LASTT, NESTN and NEST
; remember the last token and the brackets open, which decide whether the
; end of a row ends a statement (SEMIQ) and whether a { starts a block.

; ---------------------------------------------------------------------------
; Getting the next token.

; PUSHNX: push R0 onto the value stack if evaluating (SKIPN zero: PUSH,
; value.s), then go on into NEXT.  Used after a value that becomes the
; left operand of what follows.
PUSHNX:         ldx     SKIPN
                bne     NEXT            ; only checking: nothing to push
                jsr     PUSH
; NEXT: the next token in TOK and A, with TOKP at its operands.  While
; parsing, Z is set if it is T_EOF (PSTART relies on that); when reading
; the code, the flags are those of the last compare, so test A.  Clobbers
; X and Y.
NEXT:           lda     PARSING
                bne     @lex
; Running: read it from the code, passing over comments.
@read:          jsr     RDTOK
                cmp     #T_COMMENT
                beq     @read
                rts
; Parsing: lex it from IN, and write it to the code.
@lex:           jsr     LEX
                lda     TOK
                cmp     #T_COMMENT
                beq     @nc             ; (LASTT ignores comments, so that
                sta     LASTT           ; SEMIQ sees what came before one)
@nc:            jsr     EMIT            ; the token byte (keeps A)
                ldx     CODEW           ; its operands start here
                stx     TOKP
                ldx     CODEW + 1
                stx     TOKP + 1
                jsr     @opnds
                lda     TOK
                rts
; Write the operands of token A, from what the lexer left.  (Called as a
; subroutine; after a comment it jumps back to @lex for the token after
; it, so its RTS then returns to the "lda TOK; rts" above, which is run a
; second time, harmlessly: that leaves an extra return address, which the
; second RTS uses.)
@opnds:         cmp     #N_INT          ; its operands
                beq     @int
                cmp     #N_FLOAT
                beq     @float
                cmp     #N_STR
                beq     @str
                cmp     #T_COMMENT + 1
                bcs     @none           ; above T_COMMENT: no operands
                cmp     #T_NAME
                bcs     @text           ; T_NAME, T_COMMENT
@none:          rts
@int:           ldx     #TOKV           ; 2 bytes from TOKV
                ldy     #2
                bra     @em
@float:         ldx     #TOKF           ; or 4 from TOKF
                ldy     #4
@em:            lda     0,x             ; Y bytes from zero page X on
                jsr     EMIT            ; (keeps X and Y)
                inx
                dey
                bne     @em
                rts
@str:           jmp     EMITSTR         ; (decodes the escapes)
; A name or a comment: its text is IN from TOKV up to LEXP.
@text:          lda     LEXP            ; the length, then the characters
                sec                     ; from TOKV to LEXP
                sbc     TOKV
                jsr     EMIT
                ldy     TOKV
@tc:            cpy     LEXP
                beq     @tend
                lda     IN,y
                jsr     EMIT
                iny
                bra     @tc
@tend:          lda     TOK
                cmp     #T_COMMENT      ; a comment ends the line: lex the
                beq     @lex            ; token after it at once (above)
                lda     #$FF            ; a name: where its variable is,
                jsr     EMIT            ; filled in by RESOLVE ($FF: a
                lda     #0              ; global)
                jmp     EMIT

; RDTOK: read the token at CODEP into TOK (and A), point TOKP at its
; operands, and move CODEP past them to the next token.  Z is set only
; for T_EOF.  Keeps Y; clobbers X.
RDTOK:          lda     (CODEP)         ; (GETB, here for speed)
                inc     CODEP
                bne     @1
                inc     CODEP + 1
@1:             sta     TOK
                ldx     CODEP           ; its operands start here
                stx     TOKP
                ldx     CODEP + 1
                stx     TOKP + 1
                cmp     #T_NAME         ; (the commonest first: operators
                bcs     @hi             ; and punctuation have no operands)
                cmp     #N_STR
                beq     @len
                bcs     @rts            ; N_STR+1 to T_DOT: none
                cmp     #1              ; N_INT, (N_HEX), N_FLOAT: 2, 3 or
                adc     #0              ; 4 bytes; T_EOF: none
                bra     @skip           ; (C is set for 1 to 3: A + 1)
@hi:            beq     @name
                cmp     #T_COMMENT
                beq     @len
                cmp     #T_BLOCK        ; a block: its length (BLOCK)
                beq     @block
                cmp     #T_FUNC         ; a function: 4 bytes (FUNCDEF)
                bne     @rts            ; other keywords: none
                lda     #4
                bra     @skip
@block:         lda     #2
                bra     @skip
@name:          jsr     GETB            ; a name: length, characters, and
                inc     a               ; slot and depth
                inc     a
                bra     @skip
@len:           jsr     GETB            ; a length, and that many bytes
@skip:          jsr     SKIPA
                lda     TOK             ; (Z set only for T_EOF)
@rts:           rts

; GETB: the next byte of code, at CODEP, in A; CODEP moves past it.
; Keeps X and Y.
GETB:           lda     (CODEP)
                inc     CODEP
                bne     @1
                inc     CODEP + 1
@1:             rts

; SKIPA: move CODEP on by A bytes.  Keeps X and Y.
SKIPA:          clc
                adc     CODEP
                sta     CODEP
                bcc     @1
                inc     CODEP + 1
@1:             rts

; ---------------------------------------------------------------------------
; The lexer: LEX reads the next token from the row in IN, starting at
; LEXP, and leaves it in TOK, with LEXP after it.  What else it leaves
; depends on the token: TOKV (an integer's value, or where the text of a
; string, name or comment starts in IN), TOKF (a float).  TOKS is where
; the token started, for error messages.  Bracket tokens also update NEST
; and NESTN (below).  Clobbers A, X and Y.
;
; At the end of the row LEX either gives T_SEMI (SEMIQ: Go's rule, the
; end of a row ends a statement in a block), or asks for another row
; (NEXTL, pkgs.s: the editor's next row, or to.val's string's), or, when
; there are no more, gives T_EOF.  Errors: a character that starts no
; token, or a string with no closing quote, is a syntax error (SYNERR).

LEX:            ldy     LEXP
@space:         lda     IN,y            ; skip spaces
                cmp     #' '
                bne     @start
                iny
                bra     @space
@start:         sty     TOKS
                cmp     #0              ; the end of the row?
                bne     @1
                jsr     SEMIQ           ; the end of the line: a ;?
                bcs     @semi
                jsr     NEXTL           ; or the next row of the entry
                bcc     @eof            ; (C clear: there is none)
                bra     LEX             ; (a new row in IN, LEXP = 0)
; (LEXP stays at the end of the row, so after a T_SEMI here the next LEX
; comes back to it, and with LASTT now T_SEMI, SEMIQ says no.)
@semi:          lda     #T_SEMI
                .byte   $2C             ; (skip the LDA)
@eof:           lda     #T_EOF
                sta     TOK
                sty     LEXP
                rts
; Which kind of token does this character start?
@1:             jsr     ISDIGIT
                bcc     @num            ; a digit: a number
                cmp     #'.'
                bne     @notdot
                lda     IN + 1,y        ; ".5" is a number
                jsr     ISDIGIT
                bcs     @ops            ; otherwise '.'
@num:           jmp     NUMBER
@notdot:        cmp     #'"'
                bne     @notstr
                jmp     STRING
@notstr:        jsr     ISALPHA         ; a letter or _: a name or keyword
                bcs     @notalpha
                jmp     IDENT
@notalpha:      cmp     #'/'            ; "//": a comment, to the end
                bne     @ops
                lda     IN + 1,y
                cmp     #'/'
                bne     @ops0
; A comment.  If the row ends a statement, the T_SEMI comes first: give
; that now, with LEXP still at the "//", and the comment next time.
                jsr     SEMIQ           ; (a ; goes before it)
                bcs     @semi
                iny
                iny
                sty     TOKV            ; the text after "//"
@toend:         lda     IN,y            ; to the end of the row
                beq     @cend
                iny
                bra     @toend
@cend:          sty     LEXP
                lda     #T_COMMENT
                sta     TOK
                rts
@ops0:          lda     IN,y            ; (A was the character after '/')
; Operators: search LEXOPS for the character, and the one after it for the
; two-character operators (which come first in the table).  Each entry is
; 3 bytes: the first character, the second (0 for a one-character
; operator), and the token.  A zero first character ends the table: no
; match is a syntax error.
@ops:           ldx     #0
@search:        lda     LEXOPS,x
                beq     @syn            ; the end of the table
                cmp     IN,y
                bne     @nextop
                lda     LEXOPS + 1,x
                beq     @one            ; a one-character operator
                cmp     IN + 1,y
                beq     @two            ; both characters match
@nextop:        inx
                inx
                inx
                bra     @search
@two:           iny
@one:           iny                     ; Y: past the operator
                lda     LEXOPS + 2,x    ; the token
                bpl     @op
; ++ and -- (the token with bit 7 set: N_ADD or N_SUB | $80) are read as
; += 1 and -= 1: the second + or - in IN is overwritten with a '1', which
; the next LEX reads as the operand.  (So a--1 is a -= 11.)
                dey                     ; ++ and --: += 1 and -= 1, with
                pha                     ; the second character made a 1
                lda     #'1'
                sta     IN,y
                pla
                eor     #$80 ^ T_OPEQ   ; bit 7 off, T_OPEQ on
                bra     @set
; An arithmetic or bitwise operator followed by '=' is the compound
; assignment op= (the operator's token ORed with T_OPEQ).
@op:            cmp     #N_ADD          ; + - * / & | ^ then =
                bcc     @set
                cmp     #N_BXOR + 1
                bcs     @set
                ldx     IN,y
                cpx     #'='
                bne     @set
                iny
                ora     #T_OPEQ
@set:           sty     LEXP
                sta     TOK
; Count the brackets open, with a bit in NEST for each: 1 for a {
; that starts a block (after one of BLKTOKS), 0 for (, [ or a dict's {.
; NEST is a 16-bit shift register (bit 0 is the innermost bracket; only
; the innermost 16 are remembered) and NESTN the count.  OPENS holds the
; three opening tokens; each closing token is its opener + 1 (T_RP is
; T_LP + 1, and so on), so A - 1 is compared with them too.
                ldx     #2
@n:             cmp     OPENS,x
                beq     @open
                dec     a               ; (a closing bracket: A - 1 is
                cmp     OPENS,x         ; its opener)
                beq     @close
                inc     a
                dex
                bpl     @n
                rts                     ; not a bracket
@open:          cpx     #2              ; ( and [: C clear
                bcc     @push
                lda     LASTT           ; {: a block after one of BLKTOKS
                ldx     #6              ; (7 entries, pkgs.s)
@blk:           cmp     BLKTOKS,x
                beq     @push           ; (C set)
                dex
                bpl     @blk
                clc                     ; otherwise a dict
@push:          rol     NEST            ; push C as the innermost bit
                rol     NEST + 1
                inc     NESTN
                rts
@close:         lsr     NEST + 1        ; pop the innermost bit
                ror     NEST
                dec     NESTN
                rts

@syn:           jmp     SYNERR


; SEMIQ: at the end of a row: C set if a ; ends a statement here, because
; the innermost bracket open is a block's { (the top level of an editor
; entry counts as one: EGRUN starts NESTN and NEST at 1) and the row ends
; with something that can end one (LASTT, as in Go).  Inside (, [ or a
; dict's {, or with no bracket open (NESTN zero, or negative after more
; closed than opened), the end of a row is only a space.  Clobbers X.
SEMIQ:          lda     NESTN
                beq     ENDNO           ; no bracket open
                bmi     ENDNO
                lda     NEST
                lsr     a               ; the innermost bracket's bit
                bcc     ENDNO           ; not directly in a block
                lda     LASTT
; ENDQ: C set if token A can end a statement (the lister breaks a row only
; after one that can't): a literal (N_INT to N_GR, and T_EOF), or one of
; ENDTOKS.  Clobbers X.
ENDQ:           cmp     #N_LITEND
                bcc     ENDYES          ; a literal
                ldx     #7              ; (ENDTOKS has 8 entries)
@q:             cmp     ENDTOKS,x
                beq     ENDYES
                dex
                bpl     @q
ENDNO:          clc
                rts
ENDYES:         sec
                rts

        .segment "LANGM1"               ; (for room)
; Two overlapping token lists.  NOSPTOKS and the first three of ENDTOKS
; (the first six bytes) are the tokens the lister puts no space before
; after a , or ; (listing.s, @sep).  ENDTOKS (8 bytes) are the tokens,
; other than literals, that can end a statement (ENDQ): T_RBRACE is a
; dict's }, as the lexer gives it; T_ENDBLK is a block's }, as it is in
; the code, for the lister.
; (The lister puts no space before these, the first six.)
NOSPTOKS:       .byte   T_EOF, T_SEMI, T_COMMENT
ENDTOKS:        .byte   T_RP, T_RB, T_RBRACE, T_NAME, T_RETURN, T_BREAK
                .byte   T_CONTINUE, T_ENDBLK
; The opening brackets, for the lexer's count (LEX, above): ( [ {.
OPENS:          .byte   T_LP, T_LB, T_LBRACE
        .segment "LANG"

; The operators and punctuation: first character, second character (0 if
; none), token.  A two-character operator comes before the one-character
; operator it starts with, so that LEX finds the longer one first.  The
; lister uses the same table to print a token (PROP, listing.s), taking
; the first entry with that token.  "++" and "--" have bit 7 set in the
; token: LEX reads them as += 1 and -= 1.  The zero at the end stops the
; search.
LEXOPS:          .byte   "<=", N_LE, "<", 0, N_LT
                .byte   ">=", N_GE, ">", 0, N_GT
                .byte   "=>", T_ARROW, "==", N_EQ, "=", 0, T_ASSIGN
                .byte   "!=", N_NE, "!", 0, N_NOT
                .byte   "&&", N_AND, "&", 0, N_BAND
                .byte   "||", N_OR, "|", 0, N_BOR
                .byte   "?", 0, T_QUEST
                .byte   "++", N_ADD | $80, "--", N_SUB | $80 ; (x += 1)
                .byte   "+", 0, N_ADD, "-", 0, N_SUB, "*", 0, N_MUL
                .byte   "/", 0, N_DIV, "^", 0, N_BXOR
                .byte   "~", 0, N_BNOT, ":", 0, T_COLON, "(", 0, T_LP
                .byte   ")", 0, T_RP, ";", 0, T_SEMI, "[", 0, T_LB
                .byte   "]", 0, T_RB, ",", 0, T_COMMA, ".", 0, T_DOT
                .byte   "{", 0, T_LBRACE, "}", 0, T_RBRACE
                .byte   0


; ---------------------------------------------------------------------------
; Character classes.  These take 7-bit characters (high bit clear).

; ISDIGIT: C clear if A is a digit.  Keeps A.
ISDIGIT:        pha
                eor     #'0'            ; ('0'-'9' are $30-$39)
                cmp     #10             ; (now 0-9 if it was a digit)
                pla
                rts

; ISALNUM: C clear if A is a letter, '_' or a digit (ISALPHA: a letter or
; '_').  Keeps A.  Letters are either case.
ISALNUM:        jsr     ISDIGIT
                bcc     ISARTS
ISALPHA:        cmp     #'_'
                clc
                beq     ISARTS
                pha
                and     #$DF            ; upper case
                sbc     #'A' - 1        ; (C clear: A - 'A')
                cmp     #26             ; C clear for 'A'-'Z'
                pla
ISARTS:         rts

; ---------------------------------------------------------------------------
; The kinds of token, from LEX.  Each starts with Y at the token's first
; character in IN, and leaves TOK, and LEXP after the token.

; A number starting at Y: FIN reads it straight from IN.  N_INT if it is
; a whole number from 0 to 65535, otherwise N_FLOAT.
; N_INT: TOKV holds the value.  N_FLOAT: TOKF holds it, 4 bytes.  (So
; 70000 is a float, while 1.0 and 1e2 are whole and become N_INT 1 and
; 100, and list as 1 and 100.)
NUMBER:         jsr     FIN             ; into the FAC; Y past it
                sty     LEXP
                jsr     FACINT          ; a whole number that fits?
                bcc     @isfloat
                lda     IV              ; (FIN's result is never negative)
                bne     @isfloat        ; (IV: 0 or $FF, then low, high)
                lda     IV + 1
                sta     TOKV
                lda     IV + 2
                sta     TOKV + 1
                lda     #N_INT
                sta     TOK
                rts
@isfloat:       ldx     #TOKF           ; the FAC, packed, at TOKF
                jsr     MOVMFZ
                lda     #N_FLOAT
                sta     TOK
                rts

; A string: '"' ... '"'.  EMITSTR decodes the escapes; here
; we only find the end.  TOKV is where the characters start.
; A backslash makes the next character part of the string (so \" doesn't
; end it).  The end of the row before the closing quote is a syntax
; error: a string can't go on to another row.
STRING:         iny                     ; past the opening quote
                sty     TOKV
@loop:          lda     IN,y
                beq     @syn            ; no closing quote
                iny
                cmp     #'"'
                beq     @end
                cmp     #'\'
                bne     @loop
                lda     IN,y            ; skip the escaped character
                beq     @syn
                iny
                bra     @loop
@end:           sty     LEXP            ; past the closing quote
                lda     #N_STR
                sta     TOK
                rts
@syn:           jmp     SYNERR

; A name: a keyword (KWTAB: true, false, null, the packages and the
; statements' keywords), or T_NAME, with its text from TOKV to LEXP.
; Keywords must match exactly (in small letters).
IDENT:          iny                     ; to the end of the name
                lda     IN,y
                jsr     ISALNUM
                bcc     IDENT
                sty     LEXP
                ldx     #0              ; search KWTAB
@kw:            lda     KWTAB,x         ; length
                beq     @name           ; (0: the end of the table)
                sta     T0
                tya                     ; the same length as the name?
                sec
                sbc     TOKS
                cmp     T0
                bne     @next
                phy
                ldy     TOKS
@cmp:           lda     IN,y            ; compare the characters
                cmp     KWTAB + 1,x
                bne     @no
                inx
                iny
                dec     T0
                bne     @cmp
                ply                     ; all matched: X + 1 is the token
                lda     KWTAB + 1,x
                sta     TOK
                rts
@no:            ply
@next:          txa                     ; skip length, chars and token
                sec                     ; (X has moved past some chars,
                adc     T0              ; and T0 counts those left)
                tax
                inx
                bra     @kw
@name:          lda     TOKS            ; the text: TOKV to LEXP
                sta     TOKV
                lda     #T_NAME
                sta     TOK
                rts

; The keywords: a length, the characters, then the token.  A zero length
; ends the table.  The lister prints keywords from here too (PRKW,
; listing.s).
KWTAB:          .byte   4, "true", N_TRUE
                .byte   5, "false", N_FALSE
                .byte   4, "null", N_NULL
                .byte   3, "con", N_CON
                .byte   2, "hw", N_HW
                .byte   2, "to", N_TO
                .byte   4, "math", N_MATH
                .byte   2, "os", N_OS
                .byte   2, "gr", N_GR
                .byte   3, "let", T_LET
                .byte   2, "if", T_IF
                .byte   4, "else", T_ELSE
                .byte   3, "for", T_FOR
                .byte   2, "in", T_IN
                .byte   5, "break", T_BREAK
                .byte   8, "continue", T_CONTINUE
                .byte   6, "return", T_RETURN
; The 0 that ends KWTAB.  As a table of names, it is an empty one: the
; package table of a package that has no functions (PKGTABS, pkgs.s, for
; os and gr without EDEN.SYSTEM); and as a name, the empty name that
; SCOPEOUT (stmt.s) points a hidden local at, so that it can't be found.
NOTAB:          .byte   0               ; (also an empty package table)

; ---------------------------------------------------------------------------
; Writing the code.

; EMIT: add byte A to the code at CODEW, and move CODEW on.  Keeps A, X
; and Y.  The code buffer ends at CODEEND (zp.s): reaching it is a "too
; complex" error (CPXERR).
EMIT:           sta     (CODEW)
                inc     CODEW
                bne     @1
                inc     CODEW + 1
@1:             pha
                lda     CODEW + 1
                cmp     #>CODEEND       ; (CODEEND is page-aligned)
                pla
                bcs     @full
                rts
@full:          jmp     CPXERR

; Add a string literal's length and characters to the code, decoding the
; escapes.  The characters start at TOKV in IN.
; (STRING has already checked that the closing quote is there.)  The
; length byte is written first as a placeholder (PTR1 remembers where)
; and filled in at the end.  Escapes: those in ESCTAB (pkgs.s), and \xHH;
; any other is a syntax error.  More than 255 characters is a "string too
; long" error.  Clobbers A, X, Y, T1, T2, PTR1.
EMITSTR:        lda     CODEW           ; where the length goes
                sta     PTR1
                lda     CODEW + 1
                sta     PTR1 + 1
                jsr     EMIT            ; (room for it)
                stz     T1              ; length
                ldy     TOKV
@loop:          lda     IN,y
                iny
                cmp     #'"'
                beq     @end            ; the closing quote
                cmp     #'\'
                bne     @char
                lda     IN,y            ; an escape
                iny
; ESCTAB is pairs: the character after '\', and what it stands for.
; Search it from the last pair down.
                ldx     #ESCEND - ESCTAB - 2
@esc:           cmp     ESCTAB,x
                beq     @found
                dex
                dex
                bpl     @esc
                cmp     #'x'
                bne     @syn
                jsr     HEXDIG          ; \xHH
                asl     a               ; the high digit
                asl     a
                asl     a
                asl     a
                sta     T2
                jsr     HEXDIG          ; and the low
                ora     T2
                bra     @char
@found:         lda     ESCTAB + 1,x    ; what it stands for
@char:          jsr     EMIT
                inc     T1
                bne     @loop
                jmp     LONGERR         ; (256 characters)
@end:           lda     T1
                sta     (PTR1)
                rts
@syn:
ESSYN:          jmp     SYNERR

; The hex digit at IN,Y, as a number in A.  Advances Y.
; Not a hex digit: a syntax error.
HEXDIG:         lda     IN,y
                iny
                jsr     HEXVAL
                bcs     ESSYN
                rts

; The value of hex digit A, with C clear; C set if it isn't one.
; Either case of 'A'-'F'.
HEXVAL:         eor     #'0'
                cmp     #10
                bcc     @rts            ; '0'-'9'
                eor     #'0'            ; (back as it was)
                and     #$DF            ; upper case
                sbc     #'A'            ; (C set)
                cmp     #6
                bcs     @rts            ; not 'A'-'F'
                adc     #10             ; 'A'-'F' (C clear)
@rts:           rts
