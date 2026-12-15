; The parser: turns the line in IN into code at CODEBUF, a parse tree in
; prefix order (docs/programs.md).  Binary operators come before their
; operands in the code, so when the parser meets one after its left operand
; it inserts it in front of that operand's code.

; Parse a line: an expression, perhaps followed by ';'.  C set if the line
; was empty.
PARSELINE:      lda     #<CODEBUF
                sta     CODEW
                lda     #>CODEBUF
                sta     CODEW + 1
                stz     LEXP
                jsr     NEXT
                lda     TOK
                bne     @expr
                sec
                rts
@expr:          lda     #1
                jsr     PEXPR
                lda     TOK
                cmp     #T_SEMI
                bne     @end
                jsr     NEXT
@end:           lda     TOK
                beq     @ok
                jmp     SYNERR
@ok:            clc
                rts

; Binary operator precedences, from N_ADD to N_NULLC.  The conditional
; operator (?:) is 1.
PRECTAB:        .byte   11, 11, 12, 12, 12      ; + - * / %
                .byte   10, 10                  ; << >>
                .byte   7, 5, 6                 ; & | ^
                .byte   8, 8                    ; == !=
                .byte   9, 9, 9, 9              ; < > <= >=
                .byte   4, 3, 2                 ; && || ??

; Parse an expression whose operators all have precedence A or more.
; Stack while working: start of this expression's code (2), minimum
; precedence (1).
PEXPR:          pha                     ; minimum precedence
                lda     CODEW + 1       ; start of the code
                pha
                lda     CODEW
                pha
                jsr     PUNARY
@loop:          lda     TOK
                cmp     #T_QUEST
                bne     @bin
                lda     #1
                bra     @prec
@bin:           sec
                sbc     #N_ADD
                cmp     #N_LAST - N_ADD + 1
                bcs     @done
                tax
                lda     PRECTAB,x
@prec:          tsx
                cmp     $0103,x         ; below the minimum: done
                bcc     @done
                pha                     ; this operator's precedence
                lda     $0101,x         ; insert the operator in front of
                sta     PTR1            ; the left operand
                lda     $0102,x
                sta     PTR1 + 1
                lda     TOK
                cmp     #T_QUEST
                beq     @cond
                jsr     INSERT
                jsr     NEXT
                pla                     ; right operand: higher precedence
                inc     a               ; (left associative)
                jsr     PEXPR
                bra     @loop
@cond:          pla
                lda     #N_COND
                jsr     INSERT
                jsr     NEXT
                lda     #1
                jsr     PEXPR
                lda     TOK
                cmp     #T_COLON
                bne     @syn
                jsr     NEXT
                lda     #1              ; right associative
                jsr     PEXPR
                bra     @loop
@done:          pla
                pla
                pla
                rts
@syn:           jmp     SYNERR

; Parse a unary expression: a literal, a parenthesized expression, or a
; unary operator and its operand.
PUNARY:         tsx                     ; leave room on the 6502 stack
                cpx     #$60
                bcs     @room
                jmp     CPXERR
@room:          lda     TOK
                cmp     #N_SUB
                bne     @notneg
                lda     #N_NEG
                bra     @unary
@notneg:        cmp     #N_NOT
                beq     @unary
                cmp     #N_BNOT
                beq     @unary
                cmp     #T_LP
                beq     @paren
                cmp     #N_INT
                beq     @int
                cmp     #N_HEX
                beq     @hex
                cmp     #N_FLOAT
                beq     @float
                cmp     #N_STR
                beq     @str
                cmp     #N_TRUE
                bcc     @syn
                cmp     #N_NULL + 1
                bcs     @syn
                jsr     EMIT            ; true, false, null
                jmp     NEXT
@syn:           jmp     SYNERR
@unary:         jsr     EMIT
                jsr     NEXT
                bra     PUNARY
@paren:         lda     #N_PAREN
                jsr     EMIT
                jsr     NEXT
                lda     #1
                jsr     PEXPR
                lda     TOK
                cmp     #T_RP
                bne     @syn
                jmp     NEXT
@hex:           jsr     EMIT
                lda     TOKX
                jsr     EMIT
                bra     @value
@int:           jsr     EMIT
@value:         lda     TOKV
                jsr     EMIT
                lda     TOKV + 1
                jsr     EMIT
                jmp     NEXT
@float:         jsr     EMIT
                ldx     #0
@fl:            lda     TOKF,x
                jsr     EMIT
                inx
                cpx     #5
                bne     @fl
                jmp     NEXT
@str:           jsr     EMIT
                jsr     EMITSTR
                jmp     NEXT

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

; Insert byte A into the code at PTR1, moving everything after it up.
INSERT:         pha
                lda     CODEW
                sta     PTR2
                lda     CODEW + 1
                sta     PTR2 + 1
                jsr     EMIT            ; make room at the end
@loop:          lda     PTR2
                cmp     PTR1
                bne     @move
                lda     PTR2 + 1
                cmp     PTR1 + 1
                beq     @put
@move:          lda     PTR2
                bne     @dec
                dec     PTR2 + 1
@dec:           dec     PTR2
                lda     (PTR2)
                ldy     #1
                sta     (PTR2),y
                bra     @loop
@put:           pla
                sta     (PTR1)
                rts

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
