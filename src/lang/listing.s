; Listing: print code back as text.

; Listing: print code back as text.  Mostly VM code (docs/vm.md).

; List the code at CODEBUF, then a return.
LISTCODE:       jsr     VM
                v_set   rCODEP, CODEBUF
                v_bs    LNODE
                v_nat   CROUT
                v_rtn
                rts

; Next byte of code, in A.  Keeps X and Y.
GETB:           lda     (CODEP)
                inc     CODEP
                bne     @1
                inc     CODEP + 1
@1:             rts

; List the node at CODEP (VM subroutine).
LNODE:          v_call  VC_LCHK
                v_call  VC_GETB
                v_cpi   N_ADD
                v_bc    LBINARY
                v_add   rACC            ; go to LISTTAB's handler
                v_set   rPTR1, LISTTAB
                v_add   rPTR1
                v_st    rPTR1
                v_ldw   rPTR1
                v_pha
                v_rs
; Left, operator, right.
LBINARY:        v_pha
                v_bs    LNODE
                v_prc   ' '
                v_pla
                v_add   rACC
                v_set   rPTR1, OPTEXT - 2 * N_ADD
                v_add   rPTR1
                v_st    rPTR1
                v_ldb   rPTR1
                v_call  VC_PRCH
                v_ldb   rPTR1
                v_cpi   ' '
                v_bz    @one
                v_call  VC_PRCH
@one:           v_prc   ' '
                v_br    LNODE

LNEG:           v_prc   '-'
                v_br    LNODE
LNOT:           v_prc   '!'
                v_br    LNODE
LBNOT:          v_prc   '~'
                v_br    LNODE

LCOND:          v_bs    LNODE
                v_ldi   '?'
                v_call  VC_PRSPC
                v_bs    LNODE
                v_ldi   ':'
                v_call  VC_PRSPC
                v_br    LNODE

LSYN:           v_nat   SYNERR
LHEXV:          v_nat   LHEX
                v_rs
LFLOATV:        v_nat   LFLOAT
                v_rs
LTRUEV:         v_nat   LTRUE
                v_rs
LFALSEV:        v_nat   LFALSE
                v_rs
LNULLV:         v_nat   LNULL
                v_rs

LINT:           v_ldw   rCODEP
                v_call  VC_LINPRT
                v_rs

LSTR:           v_call  VC_GETB         ; length
                v_st    rSAL
                v_ld    rCODEP
                v_st    rSA
                v_add   rSAL
                v_st    rCODEP
                v_nat   PRQSTR
                v_rs

LPAREN:         v_prc   '('
                v_bs    LNODE
                v_prc   ')'
                v_rs

; [a, b, …]
LLIST:          v_prc   '['
                v_call  VC_GETB
                v_bs    LITEMS
                v_prc   ']'
                v_rs

; a[i]
LINDEX:         v_bs    LNODE
                v_prc   '['
                v_bs    LNODE
                v_prc   ']'
                v_rs

; obj.name(args): the name comes before the object in the code.
LMCALL:         v_call  VC_GETB         ; children
                v_pha
                v_call  VC_GETB         ; the name
                v_st    rSAL
                v_ld    rCODEP
                v_st    rSA
                v_add   rSAL
                v_st    rCODEP
                v_ld    rSA
                v_pha
                v_ld    rSAL
                v_pha
                v_bs    LNODE           ; the object
                v_prc   '.'
                v_pla
                v_st    rSAL
                v_pla
                v_st    rSA
@name:          v_ldb   rSA
                v_call  VC_PRCH
                v_dcr   rSAL
                v_bnz   @name
                v_prc   '('
                v_pla
                v_dcr   rACC            ; the arguments
                v_bs    LITEMS
                v_prc   ')'
                v_rs

; List ACC nodes, separated by commas.
LITEMS:         v_ld    rACC
@loop:          v_bz    @done
                v_pha
                v_bs    LNODE
                v_pla
                v_dcr   rACC
                v_bz    @done
                v_pha
                v_call  VC_COMMA
                v_pla
                v_br    @loop
@done:          v_rs

; Room on the 6502 stack to list another node?
LCHK:           tsx
                cpx     #$40
                bcs     @room
                jmp     CPXERR
@room:          rts

OPTEXT:         .byte   "+ - * / % <<>>& | ^ ==!=< > <=>=&&||??"

; Handlers, by node kind (minus 1, for v_rs).
LISTTAB:        .word   LSYN - 1, LINT - 1, LHEXV - 1, LFLOATV - 1, LSTR - 1
                .word   LTRUEV - 1, LFALSEV - 1, LNULLV - 1, LPAREN - 1
                .word   LNEG - 1, LNOT - 1, LBNOT - 1, LCOND - 1
                .word   LLIST - 1, LINDEX - 1, LMCALL - 1

; 6502 handlers.
LHEX:           lda     #'$'
                jsr     PRCH
                jsr     GETB            ; digits
                pha
                jsr     GETB
                sta     T0
                jsr     GETB
                plx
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

LFLOAT:         lda     CODEP
                ldy     CODEP + 1
                jsr     MOVFM
                lda     #5
                jsr     SKIPA
                jsr     FOUT
                jmp     STROUT

LTRUE:          lda     #<WTRUE
                ldy     #>WTRUE
                jmp     STROUT
LFALSE:         lda     #<WFALSE
                ldy     #>WFALSE
                jmp     STROUT
LNULL:          lda     #<WNULL
                ldy     #>WNULL
                jmp     STROUT

; LINPRT for VM code: A low, X high.
LINPRTW:        pha
                txa
                plx
                jmp     LINPRT

; Print ", ".
COMMA:          lda     #','
                jsr     PRCH
                lda     #' '
                jmp     PRCH

; Move CODEP on by A bytes.
SKIPA:          clc
                adc     CODEP
                sta     CODEP
                bcc     @1
                inc     CODEP + 1
@1:             rts

; Print a monitor hex digit (low 4 bits of A).
PRHEX           = $FDE3

WTRUE:          .byte   "true", 0
WFALSE:         .byte   "false", 0
WNULL:          .byte   "null", 0
