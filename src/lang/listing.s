; Listing: print code back as text.

; List the code at CODEBUF, then a return.
LISTCODE:       lda     #<CODEBUF
                sta     CODEP
                lda     #>CODEBUF
                sta     CODEP + 1
                jsr     LNODE
                jmp     CROUT

; Next byte of code, in A.  Keeps X and Y.
GETB:           lda     (CODEP)
                inc     CODEP
                bne     @1
                inc     CODEP + 1
@1:             rts

; List the node at CODEP.
LNODE:          tsx
                cpx     #$40
                bcs     @room
                jmp     CPXERR
@room:          jsr     GETB
                cmp     #N_ADD
                bcs     @binary
                asl     a
                tax
                jmp     (LISTTAB,x)
@binary:        pha                     ; left, operator, right
                jsr     LNODE
                lda     #' '
                jsr     PRCH
                pla
                sec
                sbc     #N_ADD
                asl     a
                tax
                lda     OPTEXT,x
                jsr     PRCH
                lda     OPTEXT + 1,x
                cmp     #' '
                beq     @one
                jsr     PRCH
@one:           lda     #' '
                jsr     PRCH
                jmp     LNODE

OPTEXT:         .byte   "+ - * / % <<>>& | ^ ==!=< > <=>=&&||??"

LISTTAB:        .word   SYNERR, LINT, LHEX, LFLOAT, LSTR, LTRUE, LFALSE
                .word   LNULL, LPAREN, LNEG, LNOT, LBNOT, LCOND
                .word   LLIST, LINDEX, LMCALL

LINT:           jsr     GETB            ; LINPRT wants A high, X low
                tax
                jsr     GETB
                jmp     LINPRT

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

LSTR:           jsr     GETB            ; length
                sta     SAL
                stz     SAL + 1
                lda     CODEP
                sta     SA
                lda     CODEP + 1
                sta     SA + 1
                lda     SAL
                jsr     SKIPA
                jmp     PRQSTR

LTRUE:          lda     #<WTRUE
                ldy     #>WTRUE
                jmp     STROUT
LFALSE:         lda     #<WFALSE
                ldy     #>WFALSE
                jmp     STROUT
LNULL:          lda     #<WNULL
                ldy     #>WNULL
                jmp     STROUT

LPAREN:         lda     #'('
                jsr     PRCH
                jsr     LNODE
                lda     #')'
                jmp     PRCH

LNEG:           lda     #'-'
                bra     LUNARY
LNOT:           lda     #'!'
                bra     LUNARY
LBNOT:          lda     #'~'
LUNARY:         jsr     PRCH
                jmp     LNODE

LCOND:          jsr     LNODE
                lda     #'?'
                jsr     PRSPC
                jsr     LNODE
                lda     #':'
                jsr     PRSPC
                jmp     LNODE

; [a, b, …]
LLIST:          lda     #'['
                jsr     PRCH
                jsr     GETB
                jsr     LITEMS
                lda     #']'
                jmp     PRCH

; a[i]
LINDEX:         jsr     LNODE
                lda     #'['
                jsr     PRCH
                jsr     LNODE
                lda     #']'
                jmp     PRCH

; obj.name(args): the name comes before the object in the code.
LMCALL:         jsr     GETB            ; children
                pha
                jsr     GETB            ; name length
                pha
                lda     CODEP + 1
                pha
                lda     CODEP
                pha
                tsx
                lda     $0103,x
                jsr     SKIPA
                jsr     LNODE           ; the object
                lda     #'.'
                jsr     PRCH
                pla
                sta     PTR2
                pla
                sta     PTR2 + 1
                pla
                sta     T3
                ldy     #0
@name:          lda     (PTR2),y
                jsr     PRCH
                iny
                cpy     T3
                bne     @name
                lda     #'('
                jsr     PRCH
                pla
                dec     a               ; the arguments
                jsr     LITEMS
                lda     #')'
                jmp     PRCH

; List A nodes, separated by commas.
LITEMS:         cmp     #0
                beq     @done
@loop:          pha
                jsr     LNODE
                pla
                dec     a
                beq     @done
                pha
                jsr     COMMA
                pla
                bra     @loop
@done:          rts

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
