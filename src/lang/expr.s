; Expressions: one routine both checks and evaluates them, reading tokens
; with NEXT (docs/programs.md).  When SKIPN is nonzero it only checks: this
; is how a line is checked as it is typed, and how the side of && || ?? ?:
; that isn't needed is passed over.  Otherwise the value ends up in R0.
; Values the evaluator holds on to while it works go on the value stack,
; never on the 6502 stack (docs/implementation.md).

; A line: an expression, perhaps followed by ';'.
LINE:           lda     #1
                jsr     EXPR
                lda     TOK
                cmp     #T_SEMI
                bne     @end
                jsr     NEXT
@end:           lda     TOK
                beq     @ok
                jmp     SYNERR
@ok:            rts

; Binary operator precedences, from N_ADD to N_NULLC.  The conditional
; operator (?:) is 1.
PRECTAB:        .byte   11, 11, 12, 12, 12      ; + - * / %
                .byte   10, 10                  ; << >>
                .byte   7, 5, 6                 ; & | ^
                .byte   8, 8                    ; == !=
                .byte   9, 9, 9, 9              ; < > <= >=
                .byte   4, 3, 2                 ; && || ??

; An expression whose operators all have precedence A or more.
EXPR:           pha                     ; the minimum precedence
                jsr     UNARY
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
                cmp     $0101,x         ; below the minimum: done
                bcc     @done
                inc     a               ; the right operand binds tighter
                ldx     TOK             ; (left associative)
                phx                     ; the operator
                pha                     ; and the right operand's precedence
                cpx     #T_QUEST
                beq     @cond
                cpx     #N_AND
                bcs     @short
                jsr     PUSHV           ; the left operand
                jsr     NEXT
                pla
                jsr     EXPR
                pla
                jsr     APPLY
                bra     @loop
@done:          pla
                rts

; c ? a : b (right associative).
@cond:          pla
                pla
                jsr     NEXT
                jsr     TRUTH
                cmp     #C_TRUE
                bne     @else
                lda     #1
                jsr     EXPR
                lda     #T_COLON
                jsr     EXPECT
                lda     #1
                jsr     SKIPEXPR
                bra     @loop
@else:          lda     #1
                jsr     SKIPEXPR
                lda     #T_COLON
                jsr     EXPECT
                lda     #1
                jsr     EXPR
                bra     @loop

; a && b, a || b, a ?? b: b only if it is needed.
@short:         jsr     NEXT
                tsx
                lda     $0102,x         ; the operator
                jsr     NEEDB
                beq     @right
                pla
                jsr     SKIPEXPR        ; a is the result
                pla
                bra     @loop
@right:         pla
                jsr     EXPR            ; b is the result
                pla
                cmp     #N_NULLC
                beq     @again
                jsr     TRUTH           ; (for && and ||, a boolean)
@again:         jmp     @loop

; Whether a && b, a || b or a ?? b needs b, with a in R0 and the operator
; in A: Z set if so.  Always, when not evaluating.
NEEDB:          ldy     SKIPN
                bne     @yes
                cmp     #N_NULLC
                beq     @nullc
                eor     #$FF            ; (C clear) && needs true,
                adc     #N_NULLC + 1    ; || needs false
                sta     T0
                jsr     BOOLR0
                cmp     T0
                rts
@nullc:         lda     R0              ; ?? needs null
                eor     #TG_CONST
                ora     R0 + 1
                rts
@yes:           lda     #0
                rts

; An expression of precedence A, checked but not evaluated.
SKIPEXPR:       inc     SKIPN
                jsr     EXPR
                dec     SKIPN
                rts

; R0 must be a boolean: A is C_TRUE or C_FALSE (C_TRUE when not
; evaluating).
TRUTH:          lda     SKIPN
                bne     @skip
                jmp     BOOLR0
@skip:          lda     #C_TRUE
                rts

; Push R0, if evaluating.
PUSHV:          lda     SKIPN
                bne     @done
                jmp     PUSH
@done:          rts

; Binary operator A: the left operand on the value stack, the right in R0.
APPLY:          ldx     SKIPN
                bne     @done
                asl     a
                sec
                sbc     #N_ADD * 2
                pha
                jsr     R0TOR1
                jsr     POP
                plx
                jmp     (OPTAB,x)
@done:          rts

OPTAB:          .word   OPADD, OPSUB, OPMUL, OPDIV, OPMOD, OPSHL, OPSHR
                .word   OPBAND, OPBOR, OPBXOR, OPEQ, OPNE, OPLT, OPGT
                .word   OPLE, OPGE

R0TOR1:         ldx     #2
@copy:          lda     R0,x
                sta     R1,x
                dex
                bpl     @copy
                rts

; The current token must be A: go on to the next.
EXPECT:         cmp     TOK
                bne     @syn
                jmp     NEXT
@syn:           jmp     SYNERR

; Unary operators, then a primary expression and any [index] or
; .method(args) after it.
UNARY:          tsx                     ; leave room on the 6502 stack
                cpx     #$40            ; (for the operators, ERROR and
                bcs     @room           ; the firmware)
                jmp     CPXERR
@room:          lda     TOK
                cmp     #N_SUB
                beq     @unary
                cmp     #N_NOT
                beq     @unary
                cmp     #N_BNOT
                bne     POSTFIX
@unary:         pha
                jsr     NEXT
                jsr     UNARY
                pla
                ldx     SKIPN
                bne     @done
                cmp     #N_SUB
                bne     @1
                jmp     NEGR0
@1:             cmp     #N_NOT
                bne     @2
                jmp     NOTR0
@2:             jmp     BNOTR0
@done:          rts

POSTFIX:        jsr     PRIMARY
@loop:          lda     TOK
                cmp     #T_LB
                beq     @index
                cmp     #T_DOT
                beq     @method
                rts
@index:         jsr     PUSHV           ; a[i]
                jsr     NEXT
                lda     #1
                jsr     EXPR
                lda     #T_RB
                jsr     EXPECT
                lda     SKIPN
                bne     @loop
                jsr     R0TOR1
                jsr     POP
                jsr     DOINDEX
                bra     @loop
@method:        jsr     NEXT            ; obj.name(args)
                lda     TOK
                cmp     #T_NAME
                bne     @syn
                lda     TOKP + 1        ; the name, in the code
                pha
                lda     TOKP
                pha
                jsr     PUSHV           ; the object
                jsr     NEXT
                lda     #T_LP
                jsr     EXPECT
                lda     #T_RP
                jsr     ITEMS           ; the arguments
                inc     a               ; and the object
                plx
                stx     MNAME
                plx
                stx     MNAME + 1
                ldx     SKIPN
                bne     @loop
                jsr     DOMCALL
                bra     @loop
@syn:           jmp     SYNERR

; Expressions separated by commas (perhaps with one after the last), up to
; the token A, onto the value stack.  A = how many.
ITEMS:          pha                     ; the closer
                lda     #0
                pha                     ; the count
                lda     TOK
                tsx
                cmp     $0102,x
                beq     @close
@item:          lda     #1
                jsr     EXPR
                jsr     PUSHV
                pla
                inc     a
                pha
                lda     TOK
                cmp     #T_COMMA
                bne     @close
                jsr     NEXT
                lda     TOK
                tsx
                cmp     $0102,x
                bne     @item
@close:         pla
                plx
                pha
                txa
                jsr     EXPECT
                pla
                rts

; A literal, a list or a parenthesized expression.
PRIMARY:        lda     TOK
                cmp     #T_LP
                beq     @paren
                cmp     #T_LB
                beq     @list
                cmp     #N_NULL + 1
                bcs     @syn
                cmp     #N_INT
                bcc     @syn
                ldx     SKIPN
                bne     @next
                asl     a
                tax
                jsr     @lit
@next:          jmp     NEXT
@lit:           jmp     (LITTAB - 2,x)
@syn:           jmp     SYNERR
@paren:         jsr     NEXT
                lda     #1
                jsr     EXPR
                lda     #T_RP
                jmp     EXPECT
@list:          jsr     NEXT
                lda     #T_RB
                jsr     ITEMS
                ldx     SKIPN
                bne     @done
                jmp     DOLIST
@done:          rts

; Literals: TOKP points at their operands.
LITTAB:         .word   EINT, EHEX, EFLOAT, ESTR, EKW, EKW, EKW

EHEX:           lda     #1              ; (after the digit count)
                bra     ENUM
EINT:           lda     #0
ENUM:           tay
                stz     R0
                lda     (TOKP),y
                sta     R0 + 1
                iny
                lda     (TOKP),y
                sta     R0 + 2
                rts

EFLOAT:         lda     TOKP
                ldy     TOKP + 1
                jsr     MOVFM
                jmp     FAC2VAL

ESTR:           jsr     ESTRVIEW
                jmp     MKSTR

; SA, SAL = the string literal at TOKP.
ESTRVIEW:       lda     (TOKP)          ; length
                sta     SAL
                stz     SAL + 1
                ldx     TOKP
                ldy     TOKP + 1
                inx
                bne     @1
                iny
@1:             stx     SA
                sty     SA + 1
                rts

EKW:            lda     TOK             ; true, false, null
                eor     #N_NULL ^ C_NULL
                bra     ECONST
ENULL:          lda     #C_NULL
ECONST:         sta     R0 + 1
                lda     #TG_CONST
                sta     R0
                stz     R0 + 2
                rts

; Unary operators, on R0.
NEGR0:          lda     R0
                beq     @int
                cmp     #$FF
                bne     @float
@int:           sec                     ; 0 - R0
                lda     #0
                sbc     R0 + 1
                sta     R0 + 1
                lda     #0
                sbc     R0 + 2
                sta     R0 + 2
                lda     #0
                sbc     R0
                sta     R0
                jmp     INTCHK          ; -(-65536) doesn't fit
@float:         ldx     #R0
                jsr     VAL2FAC
                lda     FACSGN
                eor     #$FF
                sta     FACSGN
                jmp     FAC2VAL

NOTR0:          jsr     BOOLR0
                eor     #C_FALSE ^ C_TRUE
                sta     R0 + 1
                rts

BNOTR0:         jsr     INTR0
                lda     R0 + 1
                eor     #$FF
                sta     R0 + 1
                lda     R0 + 2
                eor     #$FF
                sta     R0 + 2
                rts
