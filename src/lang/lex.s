; Tokens.  A line is kept as tokenized text (docs/programs.md): each token
; as a byte, followed by its operands.  NEXT gets the next token in TOK,
; with TOKP pointing at its operands in the code.  While parsing, NEXT
; lexes it from IN and adds it to the code at CODEW; otherwise it reads it
; from the code at CODEP.  Comments are skipped either way.

NEXT:           lda     PARSING
                bne     @lex
@read:          jsr     RDTOK
                cmp     #T_COMMENT
                beq     @read
                rts
@lex:           jsr     LEX
                lda     TOK
                jsr     EMIT
                lda     CODEW
                sta     TOKP
                lda     CODEW + 1
                sta     TOKP + 1
                lda     TOK
                cmp     #N_INT
                beq     @int
                cmp     #N_HEX
                beq     @hex
                cmp     #N_FLOAT
                beq     @float
                cmp     #N_STR
                beq     @str
                cmp     #T_COMMENT + 1
                bcs     @none
                cmp     #T_NAME
                bcs     @text           ; T_NAME, T_COMMENT
@none:          rts
@hex:           lda     TOKX
                jsr     EMIT
@int:           lda     TOKV
                jsr     EMIT
                lda     TOKV + 1
                jmp     EMIT
@float:         ldx     #0
@fl:            lda     TOKF,x
                jsr     EMIT
                inx
                cpx     #5
                bne     @fl
                rts
@str:           jmp     EMITSTR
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
                cmp     #T_COMMENT      ; a comment ends the line
                beq     @lex
                rts

; Read the token at CODEP into TOK (and A), and move CODEP past it.
RDTOK:          jsr     GETB
                sta     TOK
                lda     CODEP
                sta     TOKP
                lda     CODEP + 1
                sta     TOKP + 1
                lda     TOK
                cmp     #N_STR
                beq     @len
                cmp     #T_COMMENT + 1
                bcs     @done
                cmp     #T_NAME
                bcs     @len            ; T_NAME, T_COMMENT
                cmp     #N_FLOAT + 1
                bcs     @done
                tax
                lda     OPLENS,x
                bra     @skip
@len:           jsr     GETB            ; a length, and that many bytes
@skip:          jsr     SKIPA
@done:          lda     TOK
                rts

OPLENS:         .byte   0, 2, 3, 5      ; EOF, N_INT, N_HEX, N_FLOAT

; Next byte of code, in A.  Keeps X and Y.
GETB:           lda     (CODEP)
                inc     CODEP
                bne     @1
                inc     CODEP + 1
@1:             rts

; Move CODEP on by A bytes.
SKIPA:          clc
                adc     CODEP
                sta     CODEP
                bcc     @1
                inc     CODEP + 1
@1:             rts

; The lexer: LEX reads the next token from the line in IN, starting at
; LEXP, and leaves it in TOK (with TOKV, TOKX, TOKF as needed).  TOKS is
; where the token started, for error messages.

LEX:            ldy     LEXP
@space:         lda     IN,y
                cmp     #' '
                bne     @start
                iny
                bra     @space
@start:         sty     TOKS
                cmp     #0
                bne     @1
@eof:           stz     TOK             ; T_EOF
                sty     LEXP
                rts
@1:             cmp     #'0'
                bcc     @notdig
                cmp     #'9' + 1
                bcs     @notdig
                jmp     NUMBER
@notdig:        cmp     #'.'
                bne     @notdot
                lda     IN + 1,y        ; ".5" is a number
                jsr     ISDIGIT
                bcs     @ops            ; otherwise '.'
                jmp     NUMBER
@notdot:        cmp     #'$'
                bne     @nothex
                jmp     HEXNUM
@nothex:        cmp     #'"'
                bne     @notstr
                jmp     STRING
@notstr:        jsr     ISALPHA
                bcs     @notalpha
                jmp     IDENT
@notalpha:      cmp     #'/'            ; "//": a comment, to the end
                bne     @ops
                lda     IN + 1,y
                cmp     #'/'
                bne     @ops0
                iny
                iny
                sty     TOKV            ; the text after "//"
@toend:         lda     IN,y
                beq     @cend
                iny
                bra     @toend
@cend:          sty     LEXP
                lda     #T_COMMENT
                sta     TOK
                rts
@ops0:          lda     IN,y
; Operators: search LEXOPS for the character, and the one after it for the
; two-character operators (which come first in the table).
@ops:           ldx     #0
@search:        lda     LEXOPS,x
                beq     @syn
                cmp     IN,y
                bne     @nextop
                lda     LEXOPS + 1,x
                beq     @one
                cmp     IN + 1,y
                beq     @two
@nextop:        inx
                inx
                inx
                bra     @search
@two:           iny
@one:           iny
                lda     LEXOPS + 2,x
                cmp     #N_ADD          ; + - * / % << >> & | ^ then =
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
                rts
@syn:           jmp     SYNERR

LEXOPS:          .byte   "<<", N_SHL, "<=", N_LE, "<", 0, N_LT
                .byte   ">>", N_SHR, ">=", N_GE, ">", 0, N_GT
                .byte   "==", N_EQ, "=", 0, T_ASSIGN
                .byte   "!=", N_NE, "!", 0, N_NOT
                .byte   "&&", N_AND, "&", 0, N_BAND
                .byte   "||", N_OR, "|", 0, N_BOR
                .byte   "??", N_NULLC, "?", 0, T_QUEST
                .byte   "+", 0, N_ADD, "-", 0, N_SUB, "*", 0, N_MUL
                .byte   "/", 0, N_DIV, "%", 0, N_MOD, "^", 0, N_BXOR
                .byte   "~", 0, N_BNOT, ":", 0, T_COLON, "(", 0, T_LP
                .byte   ")", 0, T_RP, ";", 0, T_SEMI, "[", 0, T_LB
                .byte   "]", 0, T_RB, ",", 0, T_COMMA, ".", 0, T_DOT
                .byte   "{", 0, T_LBRACE, "}", 0, T_RBRACE
                .byte   0

; C clear if A is a digit.
ISDIGIT:        cmp     #'0'
                bcc     @no
                cmp     #'9' + 1
                bcs     @no
                clc
                rts
@no:            sec
                rts

; C clear if A is a letter or '_'.
ISALPHA:        cmp     #'_'
                beq     @yes
                pha
                and     #$DF            ; upper case
                cmp     #'A'
                bcc     @no
                cmp     #'Z' + 1
                bcs     @no
                pla
@yes:           clc
                rts
@no:            pla
                sec
                rts

; C clear if A is a letter, '_' or a digit.
ISALNUM:        jsr     ISALPHA
                bcc     @yes
                jmp     ISDIGIT
@yes:           rts

; A number starting at Y.  Digits only, up to 65535, make N_INT;
; anything else goes through FIN and becomes N_FLOAT (or N_INT, if FIN's
; result is a whole number that fits).
NUMBER:         stz     IV
                stz     IV + 1
                stz     IV + 2
                stz     T0              ; set if it doesn't fit in 16 bits
@digit:         lda     IN,y
                sec
                sbc     #'0'
                cmp     #10
                bcs     @enddig
                pha
                asl     IV              ; IV = IV * 10 + digit
                rol     IV + 1
                rol     IV + 2
                lda     IV
                ldx     IV + 1
                phx
                ldx     IV + 2
                asl     IV
                rol     IV + 1
                rol     IV + 2
                asl     IV
                rol     IV + 1
                rol     IV + 2
                clc
                adc     IV
                sta     IV
                pla
                adc     IV + 1
                sta     IV + 1
                txa
                adc     IV + 2
                sta     IV + 2
                pla
                clc
                adc     IV
                sta     IV
                bcc     @nc
                inc     IV + 1
                bne     @nc
                inc     IV + 2
@nc:            lda     IV + 2
                beq     @fits
                sta     T0
@fits:          iny
                bra     @digit
@enddig:        lda     IN,y            ; a fraction or exponent?
                cmp     #'.'
                bne     @notdot
                lda     IN + 1,y
                jsr     ISDIGIT
                bcc     @float
                lda     IN,y
@notdot:        and     #$DF
                cmp     #'E'
                bne     @noexp
                jsr     EXPDIG
                bcc     @float
@noexp:         lda     T0
                bne     @float
                sty     LEXP
                lda     IV
                sta     TOKV
                lda     IV + 1
                sta     TOKV + 1
                lda     #N_INT
                sta     TOK
                rts

; Here when the number needs FIN: Y is somewhere in it.  Find its end,
; copy it to NUMBUF and convert it.
@float:         ldy     TOKS
                ldx     #0
@copy:          lda     IN,y
                jsr     ISDIGIT
                bcc     @store
                cmp     #'.'
                beq     @store
                and     #$DF
                cmp     #'E'
                bne     @end
                jsr     EXPDIG          ; only if a digit follows
                bcs     @end
                lda     #'E'
                sta     NUMBUF,x
                inx
                iny
                lda     IN,y
                cmp     #'+'
                beq     @store
                cmp     #'-'
                bne     @copy
@store:         sta     NUMBUF,x
                inx
                iny
                cpx     #30
                bcc     @copy
                jmp     SYNERR
@end:           stz     NUMBUF,x
                sty     LEXP
                lda     #<(NUMBUF - 1)
                sta     TXTPTR
                lda     #>(NUMBUF - 1)
                sta     TXTPTR + 1
                jsr     CHRGET
                jsr     FIN
                jsr     FACINT          ; a whole number that fits?
                bcc     @isfloat
                lda     IV + 2          ; (FIN's result is never negative)
                bne     @isfloat
                lda     IV
                sta     TOKV
                lda     IV + 1
                sta     TOKV + 1
                lda     #N_INT
                sta     TOK
                rts
@isfloat:       ldx     #<TOKF
                ldy     #>TOKF
                jsr     MOVMF
                lda     #N_FLOAT
                sta     TOK
                rts

; At Y is an 'e' or 'E': C clear if an exponent follows (digits, perhaps
; after a sign).
EXPDIG:         lda     IN + 1,y
                cmp     #'+'
                beq     @sign
                cmp     #'-'
                bne     @dig
@sign:          lda     IN + 2,y
@dig:           jmp     ISDIGIT

; A hex number: '$' and 1-4 hex digits.
HEXNUM:         iny
                stz     TOKV
                stz     TOKV + 1
                stz     TOKX            ; digit count
@digit:         lda     IN,y
                jsr     ISDIGIT
                bcc     @dec
                and     #$DF
                cmp     #'A'
                bcc     @end
                cmp     #'F' + 1
                bcs     @end
                sbc     #'A' - 10 - 1   ; (C clear)
                bra     @add
@dec:           sbc     #'0' - 1        ; (C clear)
@add:           ldx     TOKX
                cpx     #4
                bcs     @syn
                inc     TOKX
                ldx     #4
@shift:         asl     TOKV
                rol     TOKV + 1
                dex
                bne     @shift
                ora     TOKV
                sta     TOKV
                iny
                bra     @digit
@end:           lda     TOKX
                beq     @syn
                sty     LEXP
                lda     #N_HEX
                sta     TOK
                rts
@syn:           jmp     SYNERR

; A string: '"' ... '"'.  EMITSTR decodes the escapes; here
; we only find the end.  TOKV is where the characters start.
STRING:         iny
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
@end:           sty     LEXP
                lda     #N_STR
                sta     TOK
                rts
@syn:           jmp     SYNERR

; A name: a keyword (true, false, null), or T_NAME.
IDENT:          iny
                lda     IN,y
                jsr     ISALNUM
                bcc     IDENT
                sty     LEXP
                ldx     #0              ; search KWTAB
@kw:            lda     KWTAB,x         ; length
                beq     @name
                sta     T0
                tya
                sec
                sbc     TOKS
                cmp     T0
                bne     @next
                phy
                ldy     TOKS
@cmp:           lda     IN,y
                cmp     KWTAB + 1,x
                bne     @no
                inx
                iny
                dec     T0
                bne     @cmp
                ply
                lda     KWTAB + 1,x
                sta     TOK
                rts
@no:            ply
@next:          txa                     ; skip length, chars and token
                sec                     ; (X has moved past some chars)
                adc     T0
                tax
                inx
                bra     @kw
@name:          lda     TOKS            ; the text: TOKV to LEXP
                sta     TOKV
                lda     #T_NAME
                sta     TOK
                rts

KWTAB:          .byte   4, "true", N_TRUE
                .byte   5, "false", N_FALSE
                .byte   4, "null", N_NULL
                .byte   3, "let", T_LET
                .byte   0

; Add byte A to the code.  Keeps X and Y.
EMIT:           sta     (CODEW)
                inc     CODEW
                bne     @1
                inc     CODEW + 1
@1:             pha
                lda     CODEW + 1
                cmp     #>CODEEND
                pla
                bcs     @full
                rts
@full:          jmp     CPXERR

; Add a string literal's length and characters to the code, decoding the
; escapes.  The characters start at TOKV in IN.
EMITSTR:        lda     CODEW           ; where the length goes
                sta     PTR1
                lda     CODEW + 1
                sta     PTR1 + 1
                jsr     EMIT
                stz     T1              ; length
                ldy     TOKV
@loop:          lda     IN,y
                iny
                cmp     #'"'
                beq     @end
                cmp     #'\'
                bne     @char
                lda     IN,y            ; an escape
                iny
                ldx     #ESCEND - ESCTAB - 2
@esc:           cmp     ESCTAB,x
                beq     @found
                dex
                dex
                bpl     @esc
                cmp     #'x'
                bne     @syn
                jsr     HEXDIG          ; \xHH
                asl     a
                asl     a
                asl     a
                asl     a
                sta     T2
                jsr     HEXDIG
                ora     T2
                bra     @char
@found:         lda     ESCTAB + 1,x
@char:          jsr     EMIT
                inc     T1
                bne     @loop
                ldx     #ERRLONG
                jmp     ERROR
@end:           lda     T1
                sta     (PTR1)
                rts
@syn:           jmp     SYNERR

; The hex digit at IN,Y, as a number in A.  Advances Y.
HEXDIG:         lda     IN,y
                iny
                jsr     ISDIGIT
                bcc     @dec
                and     #$DF
                cmp     #'A'
                bcc     @syn
                cmp     #'F' + 1
                bcs     @syn
                sbc     #'A' - 10 - 1   ; (C clear)
                rts
@dec:           sbc     #'0' - 1        ; (C clear)
                rts
@syn:           jmp     SYNERR

; Escapes: the character after '\', and what it stands for.
ESCTAB:         .byte   'n', $0D, 'r', $0D, 't', $09, 'a', $07
                .byte   'e', $1B, '0', $00, '\', '\', '"', '"'
ESCEND:
