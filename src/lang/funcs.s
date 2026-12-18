; Functions: (a, b) => expression, or (a, b) => { statements }.
;
; A function's code stays where it was typed, in the line's tokens: a line
; that makes a function is copied to the heap before it runs, and a
; closure points at its T_FUNC token there.  T_FUNC is followed by the
; number of local variables, the number of parameters, and the length of
; the function from its operands, so making a closure skips the body.
;
; Local variables are found when the line is parsed, not by name: each
; T_NAME has two more bytes after its characters, the variable's slot and
; how many functions out it is, or $FF for a global (or a key).  A call
; makes an environment, a block of values holding the parent environment
; (the closure's) and the slots.  Parameters are the first slots.
;
; A call copies the part of the 6502 stack in use to the value stack, and
; starts the function with the 6502 stack empty, so recursion is limited
; by the value stack, not the 6502 stack (docs/implementation.md).

; ---------------------------------------------------------------------------
; Parsing.

; Whether the ( just read starts a function: names and commas, ), =>.
; C clear if so.
ISARROW:        ldy     LEXP
@par:           lda     IN,y
                iny
                cmp     #' '
                beq     @par
                cmp     #','
                beq     @par
                cmp     #')'
                beq     @close
                jsr     ISALNUM
                bcc     @par
                rts
@close:         lda     IN,y
                iny
                cmp     #' '
                beq     @close
                cmp     #'='
                bne     @no
                lda     IN,y
                cmp     #'>'
                beq     @yes
@no:            sec
                rts
@yes:           clc
                rts

; (params) => body, while parsing: TOK is the (.  Make it T_FUNC, with room
; for its operands, then read the parameters and the body as a new scope.
FUNCDEF:        ldx     #T_LP
                lda     #T_FUNC
                jsr     FIXTOK
                lda     LOOPD           ; break can't leave a function
                pha
                stz     LOOPD
                lda     CODEW           ; where the operands go
                pha
                lda     CODEW + 1
                pha
                ldx     #4
@room:          jsr     EMIT
                dex
                bne     @room
                ldx     FDEPTH          ; a new scope
                cpx     #MAXFN
                bcs     @cpx
                inx
                stx     FDEPTH
                lda     BBASE           ; (the parameters' scope)
                pha
                lda     NNAMES
                sta     FBASE,x
                sta     BBASE
                stx     HASFN           ; (nonzero)
                jsr     NEXT
@par:           lda     TOK             ; the parameters
                cmp     #T_RP
                beq     @pend
                cmp     #T_NAME
                bne     @syn
                jsr     DECLARE
                jsr     NEXT
                jsr     COMMAQ
                beq     @par
@pend:          jsr     EXPRP
                jsr     NLOCAL
                pha
                lda     #T_ARROW
                jsr     EXPECT
                jsr     FBODY
                jsr     NLOCAL          ; the end of the scope
                sta     T0
                ldx     FDEPTH
                lda     FBASE,x
                sta     NNAMES
                dec     FDEPTH
                pla                     ; the operands: locals,
                sta     T1
                pla
                sta     BBASE
                pla
                sta     PTR2 + 1
                pla
                sta     PTR2
                pla
                sta     LOOPD
                lda     T0
                sta     (PTR2)
                ldy     #1              ; parameters,
                lda     T1
                sta     (PTR2),y
                jsr     HERE            ; and the length from here
                sec
                sbc     PTR2
                pha
                tya
                sbc     PTR2 + 1
                ldy     #3
                sta     (PTR2),y
                dey
                pla
                sta     (PTR2),y
                rts
@syn:           jmp     SYNERR
@cpx:
CPXERR2:        jmp     CPXERR

; A = how many locals the function being parsed has so far.
NLOCAL:         ldx     FDEPTH
                lda     NNAMES
                sec
                sbc     FBASE,x
                rts

; A function's body, after =>: a block (R0 = null) or an expression.
FBODY:          jsr     FIXBLK
                cmp     #T_BLOCK
                bne     @expr
                jsr     BLOCK
                jmp     ENULL
@expr:          jmp     EXPR1

; let name, or a parameter, while parsing: the name at TOKP is a new local
; of the function being parsed, or at the prompt of the entry, if it is in
; a block (otherwise a global, found by name).  Two in one block, or two
; parameters, is an error; one in an inner block hides the outer one.
DECLARE:        lda     PARSING
                beq     @done
                lda     FDEPTH
                ora     SDEPTH
                beq     @done
                lda     BBASE
                jsr     FINDIN
                bcs     @dup
                ldx     NNAMES
                bmi     CPXERR2
                lda     TOKP
                sta     SCOPES,x
                lda     TOKP + 1
                sta     SCOPES + $80,x
                inc     NNAMES
                jsr     NLOCAL
                dec     a
                cmp     #MAXLOC
                bcs     CPXERR2
                ldx     #0
                bra     SETWHERE
@dup:           jmp     DUPERR
@done:          rts

; C set if parsing a function.
INFN:           lda     PARSING
                beq     @no
                lda     FDEPTH
@no:            cmp     #1
                rts

; A name used as a variable, while parsing: if it is a local of this
; function or one it is in, or of the entry, note its slot and how many
; functions out (the entry's are FDEPTH out: FBASE is 0).
RESOLVE:        lda     PARSING
                beq     WHERERTS
                lda     #0              ; all the names
                jsr     FINDIN
                bcc     WHERERTS        ; a global
                ldy     FDEPTH          ; which function has it?
@out:           txa
                cmp     FBASE,y
                bcs     @found
                dey
                bra     @out
@found:         sbc     FBASE,y         ; the slot
                pha
                sty     T0
                lda     FDEPTH
                sec
                sbc     T0
                tax                     ; how many functions out
                pla
; Note slot A, depth X for the name at TOKP.
SETWHERE:       pha
                lda     (TOKP)
                tay
                iny
                pla
                sta     (TOKP),y
                iny
                txa
                sta     (TOKP),y
WHERERTS:       rts

; Look for the name at TOKP among SCOPES from entry A up, latest first.
; C set if it is there, with X its entry.
FINDIN:         sta     T2
                ldx     NNAMES
@entry:         cpx     T2
                beq     @no
                dex
                lda     SCOPES,x
                sta     PTR2
                lda     SCOPES + $80,x
                sta     PTR2 + 1
                lda     (PTR2)          ; length, then characters
                tay
@cmp:           lda     (PTR2),y
                cmp     (TOKP),y
                bne     @entry
                dey
                cpy     #$FF
                bne     @cmp
                sec
                rts
@no:            clc
                rts

; ---------------------------------------------------------------------------
; Running.

; T_FUNC at TOKP, when running: R0 = a closure (unless skipping), and go on
; after the function.
DOFUNC:         ldx     SKIPN
                bne     @skip
                jsr     HERE            ; the offset of T_FUNC
                sec
                sbc     CODEBLK
                sta     T2
                tya
                sbc     CODEBLK + 1
                sta     T3
                lda     #FUNCSIZE
                sta     T0
                stz     T1
                lda     #TG_FUNC
                jsr     ALLOCR0         ; (keeps T1, 0)
                lda     #TG_BYTES
                sta     T0
                ldy     #F_ENV          ; its values, from DOFTAB
@val:           ldx     DOFTAB - F_ENV,y
                lda     0,x
                sta     (PTR1),y
                iny
                cpy     #FUNCSIZE
                bne     @val
@skip:          ldy     #2              ; skip the function
                lda     (TOKP),y
                clc
                adc     TOKP
                pha
                iny
                lda     (TOKP),y
                adc     TOKP + 1
                tay
                pla
                jmp     GOTO

; Where a closure's values come from: the environment, the code block (T0
; is its tag) and the offset (an integer: T1 is 0).
DOFTAB:         .byte   FENV, FENV + 1, FENV + 2, T0, CODEBLK, CODEBLK + 1
                .byte   T1, T2, T3
                .assert * - DOFTAB = FUNCSIZE - F_ENV, error, "DOFTAB"

; Call the function under A - 1 arguments on the value stack (A counts the
; function).  R0 = what it returns.
CALL:           jsr     IFRUN
                dec     a
                sta     NARGS
                jsr     PEEKN           ; R0 = the function
                lda     R0
                cmp     #TG_FUNC
                beq     @fn
                jmp     TYPERR
@fn:            jsr     LISTINFO        ; (for OBJ; LEN is meaningless)
                jsr     FNCODE          ; PTR2 = its T_FUNC token
                ldy     #2              ; the parameters
                lda     (PTR2),y
                cmp     NARGS
                beq     @nargs
                jmp     ARGSERR
@nargs:         dey                     ; an environment for the locals
                lda     (PTR2),y
                jsr     SLOTOF
                sta     T0
                stz     T1
                lda     VSP             ; under 2 pages left for the value
                cmp     HEAPNX          ; stack (which the 6502 stack is
                lda     VSP + 1         ; about to be moved to): collect
                sbc     HEAPNX + 1      ; first, as ALLOCH only keeps
                cmp     #2              ; RESERVE free
                bcs     @room
                lda     #1
                jsr     COLLECT
@room:          lda     #TG_BLK
                jsr     ALLOCH
                ldy     #F_ENV + 2      ; its parent: the closure's
@par:           lda     (OBJ),y
                sta     (PTR1),y
                dey
                cpy     #F_ENV
                bcs     @par
                ldy     #E_SLOTS        ; locals are null
@null:          cpy     T0              ; (ALLOCH zeroed the rest)
                bcs     @arg
                lda     #TG_CONST
                sta     (PTR1),y
                iny
                iny
                iny
                bra     @null
@arg:           dec     NARGS           ; parameters are the arguments
                bmi     @argend
                jsr     POP
                jsr     NARGY
                adc     #E_SLOTS - 2
                tay
                ldx     #0
@byte:          lda     R0,x
                sta     (PTR1),y
                iny
                inx
                cpx     #3
                bne     @byte
                bra     @arg
@argend:        lda     #3              ; and the function
                jsr     DROP
                jsr     HERE            ; come back to this token
                sta     CODEP
                sty     CODEP + 1
                ldx     #SAVEEND - SAVETAB - 1
@save:          ldy     SAVETAB,x       ; save the caller's state
                lda     a:0,y
                pha
                dex
                bpl     @save
                lda     #TG_BLK         ; the new state
                jsr     SETFENV
                ldy     #F_CODE + 1
                lda     (OBJ),y
                sta     CODEBLK
                iny
                lda     (OBJ),y
                sta     CODEBLK + 1
                lda     PTR2
                sta     CODEP
                lda     PTR2 + 1
                sta     CODEP + 1
                stz     LOOPD
                tsx                     ; move the 6502 stack in use
                txa                     ; to the value stack
                eor     #$FF
                sta     T0              ; (how many bytes)
                inc     a
                jsr     VALLOC
                lda     T0
                sta     (VSP)
                tsx
                ldy     #0
@spill:         inx
                iny
                lda     $0100,x
                sta     (VSP),y
                cpx     #$FF
                bne     @spill
                lda     VSP
                sta     FRAMEV
                lda     VSP + 1
                sta     FRAMEV + 1
                ldx     #$FF            ; and run the function on an
                txs                     ; empty one
                jsr     RUNFN
                lda     FRAMEV          ; return goes back to here
                sta     VSP
                lda     FRAMEV + 1
                sta     VSP + 1
                lda     (VSP)           ; put the 6502 stack back
                eor     #$FF
                tax
                ldy     #0
@unspill:       inx
                iny
                lda     (VSP),y
                sta     $0100,x
                cpx     #$FF
                bne     @unspill
                lda     (VSP)
                tay
                eor     #$FF
                tax
                txs
                tya
                inc     a
                jsr     DROP
                ldx     #0
@restore:       ldy     SAVETAB,x
                pla
                sta     a:0,y
                inx
                cpx     #SAVEEND - SAVETAB
                bne     @restore
                jmp     NEXT

; What to.val saves (TVAL, pkgs.s), then what a call saves of the
; caller's state (the collector knows where FENV is in a call's frame).
VALTAB:         .byte   CODEW, CODEW + 1, TOK, TOKP, TOKP + 1, NARGS
SAVETAB:        .byte   CODEP, CODEP + 1, CODEBLK, CODEBLK + 1
VALEND:
                .byte   FENV, FENV + 1, FENV + 2, FRAMEV, FRAMEV + 1
                .byte   LOOPD, QUIET
SAVEEND:

; Run the function whose T_FUNC token is at CODEP, with the 6502 stack
; empty, so return can go back to CALL from anywhere in it.
RUNFN:          jsr     NEXT
@par:           jsr     NEXT            ; past the parameters
                cmp     #T_ARROW
                bne     @par
                jsr     NEXT
                jmp     FBODY

; return, or return value: R0 = the value, and go back to CALL.
RETURN:         jsr     NEXT
                jsr     ENULL
                lda     TOK
                cmp     #T_SEMI
                beq     @go
                cmp     #T_RBRACE
                beq     @go
                cmp     #T_ENDBLK
                beq     @go
                jsr     EXPR1
@go:            clc                     ; (a statement: C clear)
                jsr     IFRUN
                ldx     #$FD            ; RUNFN's return address
                txs
                rts

; If where the variable named R1 is is known (a local, or a global found
; before), C clear, with PTR2 pointing at it.  The two bytes after the
; name's characters are the slot and how many functions out (a local),
; or the entry in the global dict, with $80 added to the high byte (a
; global found before), or $FF and 0 (not known: search for it).
LOCAL:          jsr     NAMEPOS
                lda     (R1 + 1),y      ; the slot
                sta     T0
                iny
                lda     (R1 + 1),y      ; how many functions out
                bmi     @global
                tax
                lda     T0
                cmp     #$FF
                beq     @no             ; (C set)
                lda     FENV + 1
                ldy     FENV + 2
@out:           sta     PTR2
                sty     PTR2 + 1
                dex
                bmi     @at
                ldy     #F_ENV + 2      ; (an environment's parent is
                lda     (PTR2),y        ; where a closure's is)
                pha
                dey
                lda     (PTR2),y
                ply
                bra     @out
@at:            lda     T0              ; (SLOTOF, inline for speed)
                asl     a
                adc     T0
                adc     #E_SLOTS
                jsr     ADDP2
                clc
@no:            rts
@global:        and     #$7F            ; the value after key T0, A
                sta     IDX + 1
                ldx     T0
                inx
                stx     IDX
                lda     ENV + 1
                sta     OBJ
                lda     ENV + 2
                sta     OBJ + 1
                jsr     ELEMAT
                clc
                rts

; From POSTFIX, at a name being read while running (not one that a
; statement starts with, which may be assigned to): if it is a local of
; the running function, R0 = its value, past the name, with C clear.
; Otherwise C set, for the general way (NAMER0, FETCH, LOCAL).
FASTVAR:        tsx
                lda     $0103,x         ; POSTFIX's STMTOK
                ora     SKIPN
                bne     @no
                lda     (TOKP)          ; the slot
                tay
                iny
                lda     (TOKP),y
                sta     T0
                iny
                lda     (TOKP),y        ; this function's?
                bne     @no
                lda     T0
                cmp     #$FF            ; (not known)
                beq     @no
                asl     a               ; (C clear)
                adc     T0
                adc     #E_SLOTS
                tay
                lda     (FENV + 1),y
                sta     R0
                iny
                lda     (FENV + 1),y
                sta     R0 + 1
                iny
                lda     (FENV + 1),y
                sta     R0 + 2
                jsr     NEXT
                clc
                rts
@no:            sec
                rts

; A = where slot A of an environment is, 3 * A + E_SLOTS, and T0 = A.
SLOTOF:         sta     T0
                asl     a
                adc     T0
                adc     #E_SLOTS
                rts

; Y = where the two bytes after the characters of the name R1 are.
NAMEPOS:        ldy     #HDRLEN         ; the length
                lda     (R1 + 1),y
                clc
                adc     #HDRLEN + 1
                tay
                rts

; Find the global named R1, as LOOKUP does, and if it is in the global
; dict, remember where in the code (LOCAL).  Its entry never changes,
; since nothing is ever removed from the global dict.
GLOBAL:         jsr     LOOKUP
                lda     OBJ
                cmp     ENV + 1
                bne     @done
                lda     OBJ + 1
                cmp     ENV + 2
                bne     @done
                jsr     NAMEPOS
                lda     IDX
                sta     (R1 + 1),y
                iny
                lda     IDX + 1
                ora     #$80
                sta     (R1 + 1),y
@done:          rts

; PTR2 = the T_FUNC token of the function in R0.
FNCODE:         ldy     #F_CODE + 1
                lda     (R0 + 1),y
                ldy     #F_OFS
                clc
                adc     (R0 + 1),y
                sta     PTR2
                ldy     #F_CODE + 2
                lda     (R0 + 1),y
                ldy     #F_OFS + 1
                adc     (R0 + 1),y
                sta     PTR2 + 1
                rts

; Print the function in R0 as its code.  The lister reads it as code is
; read, so afterwards the token being run is read again (to.str and
; con.print run while code does).
PRFN:           jsr     HERE
                pha
                phy
                jsr     FNCODE
                lda     PTR2
                sta     CODEP
                lda     PTR2 + 1
                sta     CODEP + 1
                ldy     #3              ; it ends at the length from its
                lda     (CODEP),y       ; operands
                sec                     ; (+ 1)
                adc     CODEP
                sta     LEND
                ldy     #4
                lda     (CODEP),y
                adc     CODEP + 1
                sta     LEND + 1
                jsr     LISTFROM
                ply
                pla
                jmp     GOTO
