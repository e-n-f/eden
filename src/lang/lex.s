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
;   T_BLOCK            2 bytes: how far its T_ENDBLK is (BLOCK, stmt.s)
;   T_FUNC             4 bytes: locals (me included), parameters, and a
;                      2-byte length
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
; its operands in the code.  (There are no comments: a string on its
; own does their work, and STMT passes over one without making it.)
;
; The lexer's state, all in zero page (zp.s): IN is the row being lexed,
; ending with a zero byte; LEXP is where the next token starts in it;
; TOKS is where the current token started (for the ^ under a syntax error,
; and for the editor's cursor: EDERR, and where a name's or string's text
; starts); TOKF a float literal's value (an integer's is at IV + 1:
; NUMBER).  LASTT, NESTN and NEST remember the last token and the
; brackets open, which decide whether the end of a row ends a statement
; (SEMIQ) and whether a { starts a block.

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
; X and Y.  Running, it goes on into RDTOK, which reads the token from the
; code; parsing, NEXTP lexes it and writes it to the code.
; HOT: 2% of the time in a counting loop, and 1% or more in every
; benchmark profiled.  Measure before making it slower
; (docs/implementation.md, "Speed").
NEXT:           lda     PARSING
                bne     NEXTP           ; parsing: lex it

; RDTOK: read the token at CODEP into TOK (and A), point TOKP at its
; operands, and move CODEP past them to the next token.  Z is set only
; for T_EOF.  Keeps Y; clobbers X.
; Each kind with operands goes to @skip with A and C to add to CODEP (A +
; C bytes), using the C its compare left, which saves a CLC.
; HOT: 15% of the time in qsort, and 7% or more in every benchmark
; profiled.  Measure before making it slower (docs/implementation.md,
; "Speed").
RDTOK:          lda     (CODEP)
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
                bra     @skip           ; 4 bytes (A + 1, C set); T_EOF:
                                        ; none (0, C clear)
@hi:            beq     @name
                cmp     #T_BLOCK        ; a block: its length (BLOCK)
                beq     @block
                cmp     #T_FUNC         ; a function: 4 bytes (FUNCDEF)
                bne     @rts            ; other keywords: none
                lda     #3              ; (C set, from the compares)
                bra     @skip
@block:         lda     #1              ; 2 bytes (C set)
                bra     @skip
@name:          lda     (CODEP)         ; a name: length, characters, and
                inc     a               ; slot and depth: its length + 3
                inc     a               ; (C set)
                bra     @skip
@len:           lda     (CODEP)         ; a length, and that many bytes
@skip:          adc     CODEP           ; (C set: one more)
                sta     CODEP
                bcc     @2
                inc     CODEP + 1
@2:             lda     TOK             ; (Z set only for T_EOF)
@rts:           rts

; NEXT while parsing: lex the token from IN, and write it to the code,
; then its operands, from what the lexer left.  Each kind ends with TOK
; in A, Z set only for T_EOF.
NEXTP:          jsr     LEX
                lda     TOK
                sta     LASTT           ; (for SEMIQ)
                jsr     EMIT            ; the token byte (keeps A)
                ldx     CODEW           ; its operands start here
                stx     TOKP
                ldx     CODEW + 1
                stx     TOKP + 1
                .assert N_INT = 1 && N_FLOAT = 3 && N_STR = 4, error, "NEXTP"
                cmp     #N_STR          ; its operands
                beq     @str
                bcs     @name
                tay                     ; T_EOF (0): none; N_INT (1)
                beq     @rts            ; and N_FLOAT (3): A + 1 bytes,
                iny                     ; 2 or 4: a float's from TOKF, an
                ldx     #TOKF           ; integer's from IV + 1, where
                cpy     #2              ; FACINT left it (NUMBER)
                bne     @em
                ldx     #IV + 1
@em:            lda     0,x             ; Y bytes from zero page X on
@em1:           jsr     EMIT            ; (keeps X and Y)
                inx
                dey
                bne     @em
@tok:           lda     TOK
@rts:           rts
@name:          cmp     #T_NAME
                bne     @rts            ; the rest: no operands (Z clear)
; A name: its text is IN from TOKS (where it started) up to LEXP.
                lda     LEXP            ; the length, then the characters
                sec                     ; from TOKS to LEXP (at least one)
                sbc     TOKS
                jsr     EMIT
                ldy     TOKS
@tc:            lda     IN,y
                jsr     EMIT
                iny
                cpy     LEXP
                bne     @tc
                lda     #$FF            ; where its variable is, filled in
                jsr     EMIT            ; by RESOLVE ($FF: a global, then
                inc     a               ; 0; EMIT keeps A): the 0 goes out
                ldy     #1              ; at @em1, as the last of Y = 1
                bra     @em1            ; bytes
; A string literal: its length and characters, decoding the escapes.  The
; characters start after the quote at TOKS in IN.  (STRING has already
; checked that the closing quote is there.)  The length byte is written
; first as a placeholder and filled in at the end: it is at TOKP.
; Escapes: those in ESCTAB (pkgs.s), and \xHH; any other is a syntax
; error.  More than 255 characters is a "string too long" error.  Uses
; T1 and T2.
@str:           jsr     EMIT            ; (room for the length)
                stz     T1              ; length
                ldy     TOKS            ; (the opening quote)
                iny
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
                bne     LEXSYN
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
                sta     (TOKP)
                bra     @tok

; The hex digit at IN,Y, as a number in A (either case of 'A'-'F').
; Advances Y.  Not a hex digit: a syntax error.
; (After the EOR, 'A'-'F' and 'a'-'f' are $71-$76 and $51-$56, which the
; AND makes $51-$56 both; no other character comes to those.)
HEXDIG:         lda     IN,y
                iny
                eor     #'0'
                cmp     #10
                bcc     @rts            ; '0'-'9'
                and     #$DF            ; (either case)
                sbc     #('A' ^ '0') & $DF ; (C set)
                cmp     #6
                bcs     LEXSYN          ; not 'A'-'F'
                adc     #10             ; 'A'-'F' (C clear)
@rts:           rts

; ---------------------------------------------------------------------------
; The kinds of token, from LEX.  Each starts with Y at the token's first
; character in IN, and leaves TOK, and LEXP after the token.  NUMBER
; and STRING are here, before LEX, and IDENT just after it, so that LEX's
; branches reach them.

; A number starting at Y: FIN reads it straight from IN.  N_INT if it is
; a whole number from 0 to 65535, otherwise N_FLOAT.
; The value is left for NEXTP: for N_INT, 2 bytes at IV + 1 (from
; FACINT: nothing else uses IV before NEXTP writes them); for N_FLOAT, 4
; (packed) at TOKF.  (So 70000 is a float, while 1.0 and 1e2 are whole
; and become N_INT 1 and 100, and list as 1 and 100.)
NUMBER:         jsr     FIN             ; into the FAC; Y past it
                sty     LEXP
                jsr     FACINT          ; a whole number that fits?
                bcc     @isfloat
                lda     IV              ; (FIN's result is never negative)
                bne     @isfloat        ; (IV: 0 or $FF, then low, high)
                lda     #N_INT
                bra     SETTOK
@isfloat:       jsr     NORM            ; (FIN may leave a whole number
                ldx     #TOKF           ; unnormalized) the FAC, packed,
                jsr     MOVMFZ          ; at TOKF
                lda     #N_FLOAT
                bra     SETTOK

; A syntax error (for NEXTP, HEXDIG, STRING and LEX's branches).
LEXSYN:         jmp     SYNERR

; Y at a string's opening quote in IN (or at any character in it): Y at
; its closing quote, with C set; or at the row's end (its 0), with C
; clear, if it has none.  A backslash skips the next character.  (For
; STRING and the editor's EINDENT.)  Clobbers A.
STRSKIP:        iny
                lda     IN,y
                beq     @eol            ; the row's end
                cmp     #'"'            ; (C set: the closing quote)
                beq     @rts
                cmp     #'\'
                bne     STRSKIP
                iny                     ; skip the escaped character
                lda     IN,y
                bne     STRSKIP
@eol:           clc                     ; (C clear: the row's end)
@rts:           rts

; A string: '"' ... '"'.  NEXTP decodes the escapes; here
; we only find the end.  The characters start after the quote at TOKS.
; A backslash makes the next character part of the string (so \" doesn't
; end it).  The end of the row before the closing quote is a syntax
; error: a string can't go on to another row.
STRING:         jsr     STRSKIP
                bcc     LEXSYN          ; (no closing quote)
                iny                     ; (past it)
                lda     #N_STR

; The end of a token: TOK = A, and LEXP = Y, past it (SETTOK: TOK alone).
LEXEND:         sty     LEXP
SETTOK:         sta     TOK
                rts

; ---------------------------------------------------------------------------
; The lexer: LEX reads the next token from the row in IN, starting at
; LEXP, and leaves it in TOK, with LEXP after it.  What else it leaves
; depends on the token: a number's value (NUMBER).  TOKS is where the
; token started, for error messages and for the text of a string or name.
; Operators and names end in LEXSET, which counts the brackets in NEST
; and NESTN (below).  Clobbers A, X and Y.
;
; At the end of the row LEX either gives T_SEMI (SEMIQ: Go's rule, the
; end of a row ends a statement in a block), or asks for another row
; (NEXTL, pkgs.s: the editor's next row, or to.val's string's), or, when
; there are no more, gives T_EOF.  Errors: a character that starts no
; token, or a string with no closing quote, is a syntax error (SYNERR).
LEX:            ldy     LEXP
                dey
@space:         iny                     ; skip spaces
                lda     IN,y
                cmp     #' '
                beq     @space
                sty     TOKS
                tax                     ; the end of the row?
                bne     @1
                jsr     SEMIQ           ; the end of the line: a ;?
                lda     #T_SEMI         ; (keeps C)
                bcs     LEXEND
                jsr     NEXTL           ; or the next row of the entry
                bcs     LEX             ; (a new row in IN, LEXP = 0)
                lda     #T_EOF          ; (C clear: there is none)
                bra     LEXEND
; (LEXP stays at the end of the row, so after a T_SEMI here the next LEX
; comes back to it, and with LASTT now T_SEMI, SEMIQ says no.)
; Which kind of token does this character start?  (X is it too.)
@1:             cmp     #'.'            ; ".5" is a number too: for a '.',
                bne     @digit          ; look at the character after it
                lda     IN + 1,y
@digit:         jsr     ISDIGIT
                bcc     NUMBER          ; a digit: a number
                txa                     ; (the '.' again)
                cmp     #'"'
                beq     STRING
                jsr     ISALPHA         ; a letter or _: a name or keyword
                bcc     IDENT           ; (otherwise an operator, or '.')
; Operators: search LEXOPS for the character, and the one after it for the
; two-character operators (which come first in the table).  Each entry is
; 3 bytes: the first character, the second (0 for a one-character
; operator), and the token.  A zero first character ends the table: no
; match is a syntax error.
@ops:           ldx     #0
@search:        lda     LEXOPS,x
                beq     LEXSYN          ; the end of the table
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
; An arithmetic or bitwise operator followed by '=' is the compound
; assignment op= (the operator's token ORed with T_OPEQ).
@op:            cmp     #N_ADD          ; + - * / & | ^ then =
                bcc     LEXSET
                cmp     #N_BXOR + 1
                bcs     LEXSET
                ldx     IN,y
                cpx     #'='
                bne     LEXSET
                iny
                ora     #T_OPEQ
; The end of an operator or a name: TOK = A, LEXP = Y, past it, and the
; brackets counted.
LEXSET:         sty     LEXP
                sta     TOK
; Count the brackets open, with a bit in NEST for each: 1 for a {
; that starts a block (after one of BLKTOKS), 0 for (, [ or a dict's {.
; NEST is a 16-bit shift register (bit 0 is the innermost bracket; only
; the innermost 16 are remembered) and NESTN the count.  The opening
; tokens are even, and each closing token is its opener + 1 (T_RP is T_LP
; + 1, and so on), so the token ORed with 1 is the closing one for both,
; which is searched for in the first three of ENDTOKS, ) ] }.  EORed with
; the token, that is then 0 for a closing one, 1 for an opening one.  (A
; is free here: the token is in TOK.)
                ora     #1
                ldx     #2
@n:             cmp     ENDTOKS,x
                beq     @br
                dex
                bpl     @n
                rts                     ; not a bracket
@br:            eor     TOK
                beq     @close
                cpx     #2              ; ( and [: C clear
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

; A name: a keyword (KWTAB: true, false, null, the packages and the
; statements' keywords), or T_NAME, with its text from TOKS to LEXP.
; Keywords must match exactly (in small letters).  Either way it ends in
; LEXSET, through the count of brackets (it isn't one).
; The search starts at @skip with X = $FF, which passes over the byte
; before KWTAB as if it were the token ending an entry before the first:
; that is the 0 that ends LEXOPS, just above KWTAB, below 'a'.
IDENT:          iny                     ; to the end of the name
                lda     IN,y
                jsr     ISALNUM
                bcc     IDENT
                sty     T0              ; (the name's end)
                ldx     #$FF            ; search KWTAB
@skip:          inx                     ; to the next entry, past the
                lda     KWTAB - 1,x     ; token
                cmp     #'a'
                bcs     @skip
                ldy     TOKS
@cmp:           lda     KWTAB,x         ; compare the characters
                beq     @name           ; (0: the end of the table)
                cmp     #'a'            ; (a token: the keyword's end)
                bcc     @end
                cmp     IN,y
                bne     @skip
                inx
                iny
                bra     @cmp
@end:           cpy     T0              ; the name's end too?
                bne     @skip
                .byte   $2C             ; (found: skip the LDA, BIT abs
                                        ; of $00A9 + 256 * T_NAME, RAM)
                .assert T_NAME < $C0, error, "IDENT: the BIT reads I/O"
@name:          lda     #T_NAME         ; (the text: TOKS to LEXP)
                ldy     T0
                bra     LEXSET

; The operators and punctuation: first character, second character (0 if
; none), token.  A two-character operator comes before the one-character
; operator it starts with, so that LEX finds the longer one first.
; Otherwise the commonest come first, as LEX searches from the start:
; the punctuation, then = and its kin (counted in programs such as
; XTYPER, where ( ) . , { } are three tokens in four, and this order
; takes a fifth of the comparisons the table's old order did).  The
; lister uses the same table to print a token (PROP, listing.s), taking
; the first entry with that token: so T_LP's ( comes before T_FUNC's.
; The zero at the end stops the search (and is the byte before KWTAB,
; which IDENT reads).  (There are no ++ and --, which were read as += 1
; and -= 1 and so listed differently from how they were typed: x++ is a
; syntax error, and a--1 is a - -1.)
LEXOPS:          .byte   ".", 0, T_DOT, "(", 0, T_LP, ")", 0, T_RP
                .byte   ",", 0, T_COMMA, "{", 0, T_LBRACE, "}", 0, T_RBRACE
                .byte   "[", 0, T_LB, "]", 0, T_RB
                .byte   "=>", T_ARROW, "==", N_EQ, "=", 0, T_ASSIGN
                .byte   ":", 0, T_COLON, "+", 0, N_ADD, "-", 0, N_SUB
                .byte   "<=", N_LE, "<", 0, N_LT
                .byte   ">=", N_GE, ">", 0, N_GT
                .byte   "!=", N_NE, "!", 0, N_NOT
                .byte   "&&", N_AND, "&", 0, N_BAND
                .byte   "||", N_OR, "|", 0, N_BOR
                .byte   "?", 0, T_QUEST, ";", 0, T_SEMI
                .byte   "*", 0, N_MUL, "/", 0, N_DIV, "^", 0, N_BXOR
                .byte   "~", 0, N_BNOT
                .byte   "(", 0, T_FUNC  ; (for PROP only: after "(")
LEXOPSE:        .byte   0               ; (the end, below 'a': IDENT)
                .assert KWTAB = LEXOPSE + 1, error, "IDENT, PRKW: KWTAB after LEXOPS's 0"

; The keywords: the characters (small letters, from 'a' up), then the
; token (below 'a', and not 0).  A 0 ends the table.  The lister prints
; keywords from here too (PRKW, listing.s).
KWTAB:          .byte   "true", N_TRUE
                .byte   "false", N_FALSE
                .byte   "null", N_NULL
                .byte   "con", N_CON
                .byte   "hw", N_HW
                .byte   "to", N_TO
                .byte   "math", N_MATH
                .byte   "os", N_OS
                .byte   "gr", N_GR
                .byte   "let", T_LET
                .byte   "if", T_IF
                .byte   "else", T_ELSE
                .byte   "for", T_FOR
                .byte   "in", T_IN
                .byte   "break", T_BREAK
                .byte   "continue", T_CONTINUE
                .byte   "return", T_RETURN
                .assert T_RETURN < 'a' && T_CONTINUE < 'a' && N_GR < 'a', error, "KWTAB's tokens"
; The 0 that ends KWTAB.  As a table of names, it is an empty one: the
; package table of a package that has no functions (PKGTABS, pkgs.s, for
; os and gr without EDEN.SYSTEM); and as a name, the empty name that
; SCOPEOUT (stmt.s) points a hidden local at, so that it can't be found.
NOTAB:          .byte   0               ; (also an empty package table)


; SEMIQ: at the end of a row: C set if a ; ends a statement here, because
; the innermost bracket open is a block's { (the top level of an editor
; entry counts as one: EGRUN starts NESTN and NEST at 1) and the row ends
; with something that can end one (LASTT, as in Go).  Inside (, [ or a
; dict's {, or with no bracket open (NESTN zero, or negative after more
; closed than opened), the end of a row is only a space.  Clobbers X.
; (NESTN is never above 128, which DEX/BMI would take for negative: the
; parser's check of the 6502 stack, STKCHK, stops it nesting that deep,
; even from an empty stack; and it is never below -1, as the parser
; stops at a closing bracket too many.)
SEMIQ:          ldx     NESTN           ; no bracket open (0, now
                dex                     ; negative), or negative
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
; Two overlapping token lists.  NOSPTOKS and the first four of ENDTOKS
; (the first six bytes) are the tokens the lister puts no space before
; after a , ; or keyword (listing.s, @sep).  ENDTOKS (8 bytes) are the
; tokens, other than literals, that can end a statement (ENDQ): T_RBRACE
; is a dict's }, as the lexer gives it; T_ENDBLK is a block's }, as it is
; in the code, for the lister (which puts it on a row of its own: so no
; space at the end of the row before it, as after return).  The first
; three of ENDTOKS are the closing brackets, ) ] }, in the order the
; lexer's count of brackets wants them (LEXSET, above).
NOSPTOKS:       .byte   T_EOF, T_SEMI
ENDTOKS:        .byte   T_RP, T_RB, T_RBRACE, T_ENDBLK, T_NAME, T_RETURN
                .byte   T_BREAK, T_CONTINUE
                .assert (T_LP | T_LB | T_LBRACE) & 1 = 0 && T_RP = T_LP + 1 && T_RB = T_LB + 1 && T_RBRACE = T_LBRACE + 1, error, "LEXSET's brackets"
        .segment "LANG"



; ---------------------------------------------------------------------------
; Character classes.  These take 7-bit characters (high bit clear).

; ISDIGIT: C clear if A is a digit.  Keeps A.
        .segment "LANGD2"               ; (for room)
ISDIGIT:        pha
                eor     #'0'            ; ('0'-'9' are $30-$39)
                cmp     #10             ; (now 0-9 if it was a digit)
                pla
                rts
        .segment "LANG"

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
; Writing the code.

; EMIT: add byte A to the code at CODEW, and move CODEW on.  Keeps A, X
; and Y.  CODEPG is how many more pages the code may start: 0 when its
; space is used up, at CODEEND for an entry (LOOP), or at the end of
; to.val's room in the heap (TVAL, system.s); reaching that is a "too
; complex" error (CPXERR).
EMIT:           sta     (CODEW)
                inc     CODEW
                bne     @rts
                inc     CODEW + 1
                dec     CODEPG
                beq     @full
@rts:           rts
@full:          jmp     CPXERR
