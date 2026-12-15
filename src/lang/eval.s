; The evaluator: EVAL evaluates the node at CODEP, moves CODEP past it and
; leaves the value in R0.  Values the evaluator holds on to while it works
; go on the value stack, never on the 6502 stack (docs/implementation.md).

EVAL:           tsx                     ; leave room on the 6502 stack
                cpx     #$50
                bcs     @room
                jmp     CPXERR
@room:          jsr     GETB
                cmp     #N_LAST + 1
                bcs     @bad
                asl     a
                tax
                jmp     (EVALTAB,x)
@bad:           jmp     SYNERR

EVALTAB:        .word   SYNERR, EINT, EHEX, EFLOAT, ESTR, ETRUE, EFALSE
                .word   ENULL, EVAL, ENEG, ENOT, EBNOT, ECOND
                .word   ELIST, EINDEX, EMCALL
                .word   EBIN, EBIN, EBIN, EBIN, EBIN, EBIN, EBIN, EBIN
                .word   EBIN, EBIN, EBIN, EBIN, EBIN, EBIN, EBIN, EBIN
                .word   ELAND, ELOR, ENULLC

; Literals.
EHEX:           jsr     GETB            ; digit count
EINT:           stz     R0
                jsr     GETB
                sta     R0 + 1
                jsr     GETB
                sta     R0 + 2
                rts

EFLOAT:         lda     CODEP
                ldy     CODEP + 1
                jsr     MOVFM
                lda     #5
                jsr     SKIPA
                jmp     FAC2VAL

ESTR:           jsr     GETB            ; length
                sta     SAL
                stz     SAL + 1
                lda     CODEP
                sta     SA
                lda     CODEP + 1
                sta     SA + 1
                lda     SAL
                jsr     SKIPA
                jmp     MKSTR

ETRUE:          lda     #C_TRUE
                bra     ECONST
EFALSE:         lda     #C_FALSE
                bra     ECONST
ENULL:          lda     #C_NULL
ECONST:         sta     R0 + 1
                lda     #TG_CONST
                sta     R0
                stz     R0 + 2
                rts

; Unary operators.
ENEG:           jsr     EVAL
                lda     R0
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

ENOT:           jsr     EVAL
                jsr     BOOLR0
                eor     #C_FALSE ^ C_TRUE
                sta     R0 + 1
                rts

EBNOT:          jsr     EVAL
                jsr     INTR0
                lda     R0 + 1
                eor     #$FF
                sta     R0 + 1
                lda     R0 + 2
                eor     #$FF
                sta     R0 + 2
                rts

; c ? a : b
ECOND:          jsr     EVAL
                jsr     BOOLR0
                cmp     #C_TRUE
                bne     @false
                jsr     EVAL
                jmp     SKIP
@false:         jsr     SKIP
                jmp     EVAL

; a && b, a || b: b is only evaluated if needed.  Both must be booleans.
ELAND:           lda     #C_FALSE        ; the value that decides early
                bra     ELOGIC
ELOR:            lda     #C_TRUE
ELOGIC:         pha
                jsr     EVAL
                jsr     BOOLR0
                ply
                sty     T0
                cmp     T0
                bne     @right
                jmp     SKIP            ; decided: the result is a
@right:         jsr     EVAL
                jsr     BOOLR0
                rts

; a ?? b: a, unless it is null.
ENULLC:         jsr     EVAL
                lda     R0
                cmp     #TG_CONST
                bne     @skip
                lda     R0 + 1
                cmp     #C_NULL
                bne     @skip
                jmp     EVAL
@skip:          jmp     SKIP

; Binary operators: left operand in R0, right in R1.
EBIN:           phx                     ; kind * 2
                jsr     EVAL2
                pla
                sec
                sbc     #N_ADD * 2
                tax
                jmp     (OPTAB,x)

OPTAB:          .word   OPADD, OPSUB, OPMUL, OPDIV, OPMOD, OPSHL, OPSHR
                .word   OPBAND, OPBOR, OPBXOR, OPEQ, OPNE, OPLT, OPGT
                .word   OPLE, OPGE

; Evaluate two children: the first into R0, the second into R1.
EVAL2:          jsr     EVAL
                jsr     PUSH
                jsr     EVAL
                ldx     #2
@copy:          lda     R0,x
                sta     R1,x
                dex
                bpl     @copy
                jmp     POP

; Skip the node at CODEP without evaluating it.
SKIP:           jsr     GETB
                tax
                lda     NODEINFO,x
                lsr     a               ; children
                lsr     a
                lsr     a
                lsr     a
                cmp     #$0F            ; (or a count byte)
                bne     @kids
                jsr     GETB
@kids:          pha
                lda     NODEINFO,x
                and     #$0F            ; operand bytes
                cmp     #$0F            ; (or a length byte)
                bne     @fixed
                jsr     GETB
@fixed:         jsr     SKIPA
                pla
@child:         beq     @done
                pha
                jsr     SKIP
                pla
                dec     a
                bra     @child
@done:          rts

; For each node kind: children (high 4 bits; $F means a count byte that
; gives them), then operand bytes (low 4 bits; $F means a length byte and
; that many more).
NODEINFO:       .byte   $00, $02, $03, $05, $0F, $00, $00, $00   ; 00-07
                .byte   $10, $10, $10, $10, $30, $F0, $20, $FF   ; 08-0F
                .byte   $20, $20, $20, $20, $20, $20, $20, $20   ; 10-17
                .byte   $20, $20, $20, $20, $20, $20, $20, $20   ; 18-1F
                .byte   $20, $20, $20                            ; 20-22
