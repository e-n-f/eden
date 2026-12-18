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
;
; R1 may also be a TG_SLOT reference, made by FASTVAR for a local of the
; running function at the start of a statement: R1 + 1 is then the slot's
; offset in the running function's environment, and nothing in the code
; needs to be read.  This is how `i += 1`, `i = 0` and `a[i] = x` (for the
; `a`) reach their variable without NAMEPOS and the walk out below.
LOCAL:          lda     R1              ; a TG_SLOT reference (FASTVAR)?
                cmp     #TG_SLOT
                bne     @name           ; no: a name in the code
                lda     R1 + 1          ; PTR2 = the environment's address
                clc                     ; (FENV + 1, FENV + 2) + the offset
                adc     FENV + 1
                sta     PTR2
                lda     FENV + 2
                adc     #0
                sta     PTR2 + 1
                clc                     ; (C clear: found, a local)
                rts
@name:          jsr     NAMEPOS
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

        .segment "LANG"                 ; (for room)
; ---------------------------------------------------------------------------
; FASTVAR: a shortcut for local variables of the running function.
;
; The general way to evaluate a name, say `i`, is long.  POSTFIX makes a
; "name reference" (NAMER0: a TG_NAME value pointing at the name in the
; code), moves past the name, and later FETCH copies the reference to R1
; and calls GETVAR, which calls LOCAL, which finds the two bytes after the
; name's characters (NAMEPOS: it has to read the name's length to know
; where they are), works out which environment and slot they mean, and
; only then copies the value out.  That is about 95 instructions, even
; though the slot was already worked out when the line was entered.
;
; For the commonest case, a local of the function that is running now,
; this does the same in about 30: read the slot from the code, and either
; copy the value straight out of the environment, or hand back a TG_SLOT
; reference that LOCAL can use without looking at the name again.
;
; Called from POSTFIX with TOKP pointing at the name's operands in the
; code, laid out as written by the parser (see RESOLVE and SETWHERE):
;
;       (TOKP)          the length of the name, n
;       (TOKP)+1..n     the characters
;       (TOKP)+n+1      the slot (0 = the first parameter), or $FF if the
;                       parser didn't find a local by that name
;       (TOKP)+n+2      how many functions out the local is: 0 = the
;                       function running now.  (For a global, this byte has
;                       bit 7 set, and the two bytes are where the global
;                       is in the global dict instead: see LOCAL.)
;
; FENV is the running function's environment, a TG_BLK value: FENV + 1 and
; FENV + 2 are the address of the block, which holds a 3-byte header,
; then the parent environment (3 bytes, at F_ENV), then one 3-byte value
; per slot, starting E_SLOTS = 6 bytes in.  So slot k is at
; (FENV + 1) + 3 * k + E_SLOTS.
;
; Returns:
;   C set: not a local of this function (or we are only checking code, not
;          running it).  Nothing has been changed; POSTFIX goes on the
;          general way.
;   C clear: the name has been read past (NEXT), and A says what R0 is, in
;          the same terms POSTFIX and FETCH use:
;            A = 0: R0 is the variable's value.  This is the case when
;                   the name can't be assigned to, which POSTFIX tells us
;                   with STMTOK = 0: only a name at the start of a statement
;                   can be the target of =, += and so on.
;            A = 1: R0 is a reference to the variable, for a name that
;                   starts a statement: it may be assigned to (`i += 1`),
;                   or not (`a[i] = 0`, `f(x)`), and POSTFIX doesn't know
;                   yet.  R0 = TG_SLOT, with R0 + 1 the slot's offset in
;                   the environment.  LOCAL turns that into an address.
;
; The reference is an offset, not an address, because the environment can
; move before it is used: in `i = f(i)`, calling f can start the garbage
; collector, which may move blocks (and updates FENV when it does).  By
; the time the value is stored, FENV is this function's environment again,
; so FENV + the offset is right.  The collector ignores TG_SLOT values, as
; it does all tags below $80 (they never point into the heap).
FASTVAR:        lda     SKIPN           ; only checking code (as when a line
                bne     @no             ; is entered, or the side of && not
                                        ; needed)?  Then the general way,
                                        ; which knows how to do nothing.
                lda     (TOKP)          ; Y = n + 1, where the slot is
                tay
                iny
                lda     (TOKP),y        ; T0 = the slot
                sta     T0
                iny
                lda     (TOKP),y        ; how many functions out: anything
                bne     @no             ; but 0 (this function) isn't ours.
                                        ; (Globals have bit 7 set here, so
                                        ; they are turned away too.)
                lda     T0
                cmp     #$FF            ; $FF: the parser found no local of
                beq     @no             ; that name (a global not yet seen)
                asl     a               ; A = 3 * slot + E_SLOTS, the
                adc     T0              ; slot's offset in the environment.
                adc     #E_SLOTS        ; (C is clear after each step: there
                tay                     ; are at most MAXLOC = 80 slots, so
                                        ; 3 * 79 + E_SLOTS = 243 at most.)
                tsx                     ; May it be assigned to?  POSTFIX
                lda     $0103,x         ; pushed its STMTOK before calling
                bne     @ref            ; us: $0101,x and $0102,x are our
                                        ; return address, $0103,x is that.

                ; Only read: copy the 3-byte value (tag, low, high) from the
                ; slot to R0.  FENV + 1 is itself a zero-page pointer to the
                ; environment, so (FENV + 1),y reaches the slot directly.
                lda     (FENV + 1),y    ; the tag
                sta     R0
                iny
                lda     (FENV + 1),y    ; the low byte
                sta     R0 + 1
                iny
                lda     (FENV + 1),y    ; the high byte
                sta     R0 + 2
                jsr     NEXT            ; past the name
                lda     #0              ; R0 is a value
                clc
                rts

                ; May be assigned to: a reference that LOCAL understands.
@ref:           sty     R0 + 1          ; the offset
                lda     #TG_SLOT
                sta     R0
                lda     #1              ; R0 is a variable reference
                pha                     ; (NEXT doesn't keep A)
                jsr     NEXT            ; past the name
                pla
                clc
                rts

@no:            sec                     ; the general way
                rts
        .segment "LANG2"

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
