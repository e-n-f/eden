; Functions: (a, b) => expression, or (a, b) => { statements }: making
; them while a line is parsed, making closures and calling them while it
; runs, return, and finding local and global variables.
;
; A function's code is the tokens of the line it was typed in: a line
; that makes a function (HASFN) is copied to the heap, as a TG_BYTES
; block, before it runs (CODERUN, main.s), and a closure holds that block
; and the offset of its T_FUNC token there.  A call runs the function
; from the block itself, which the collector may move at any collection:
; so the places in it that are kept are offsets from its start (CODEBLK,
; stmt.s), and the collector's caller turns CODEP and TOKP into offsets
; and back (COLLECT, value.s).  The parser turns the function's ( into
; T_FUNC, followed by 4 bytes of operands:
;
;   T_FUNC  locals  parameters  length (low, high)  ...params...  =>  body
;
; locals is how many local variables the function has (parameters
; included), parameters how many of them are parameters, and length is
; how far the token after the function is from the first operand byte,
; so making a closure skips the body.
;
; A closure (TG_FUNC, FUNCSIZE bytes on the heap, defs.s) is a header and
; three values, so the collector can scan it like any other block:
;
;   F_ENV (3)   the environment it was made in (FENV then)
;   F_CODE (6)  the code block (TG_BYTES and its address)
;   9           0, the tag of an integer, and
;   F_OFS (10)  the offset of the T_FUNC token from the code block's start
;
; Local variables are found when the line is parsed, not by name: each
; T_NAME has two more bytes after its characters, the variable's slot and
; how many functions out it is, or $FF, 0 for a global (or a key), which
; becomes the global's entry in the global dict the first time it is
; found, in the code block, for every later run (LOCAL, GLOBAL).  A call
; makes an environment, a TG_BLK block of
; values: the parent environment (the closure's) at F_ENV, as in a
; closure, then the slots from E_SLOTS on, 3 bytes each.  Slot 0 is me,
; the closure being called (so a function can call itself, or pass
; itself on, whatever it is named), and the parameters are the slots
; after it: me is a local like any other, which FUNCDEF declares before
; the parameters.  An entry at the prompt with lets in blocks gets an
; environment the same way (PENV, main.s).
;
; While parsing, the names that can be locals are in SCOPES: the address
; in the code of each name's T_NAME operands (low bytes at SCOPES, high
; at SCOPES + $80), NNAMES of them.  FBASE,X is where the names of the
; function X deep start (FBASE+0 = 0: the entry's own, which are FDEPTH
; functions out from a function's code), and BBASE where the innermost
; block's start (stmt.s).
;
; A call copies the part of the 6502 stack in use to the value stack, and
; starts the function with the 6502 stack empty, so recursion is limited
; by the value stack, not the 6502 stack (docs/implementation.md).  The
; copy (the call's frame) is a byte giving its length, then the bytes;
; FRAMEV points at the newest, and each holds the one before it (see
; CALL and SAVETAB).

; ---------------------------------------------------------------------------
; Parsing.

; ISARROW: whether the ( just read starts a function: only names and
; commas (and spaces), then ), then =>.  It looks ahead in the text in IN
; from LEXP, not at tokens, so a function's parameters and its => must
; be on one row.  C clear if so.  (Any letters and digits pass here, so
; (1) => passes too: FUNCDEF then checks that each parameter is a name.)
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
                rts                     ; anything else: C set, not one
@close:         lda     IN,y
                iny
                cmp     #' '
                beq     @close
                eor     #'='            ; (A is 0 only for "=>")
                bne     @ne
                lda     IN,y
                eor     #'>'
@ne:            cmp     #1              ; C clear only for 0
                rts

; FUNCDEF: (params) => body, while parsing: TOK is the (.  Make it T_FUNC,
; with room for its 4 operand bytes, then read the parameters and the
; body as a new function's scope, and fill in the operands.  R0 is then
; whatever FBODY left (nothing is evaluated while parsing).  Errors:
; too complex if functions are nested more than MAXFN deep, a syntax
; error if a parameter isn't a name.
; The 6502 stack holds, while the body is read: LOOPD, where the operands
; go (low, high), the enclosing BBASE and the number of parameters.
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
@room:          jsr     EMIT            ; (EMIT keeps X)
                dex
                bne     @room
                ldx     FDEPTH          ; a new scope
                cpx     #MAXFN
                bcs     @cpx
                inx
                stx     FDEPTH
                stx     HASFN           ; (nonzero: copy the line to the heap)
                lda     BBASE           ; (the parameters' scope)
                pha
                lda     NNAMES          ; its names start at the next one
                sta     FBASE,x
                sta     BBASE
                lda     #<MENAME        ; the first is me, slot 0: a name
                ldy     #>MENAME        ; in ROM, as a hidden one is in
                jsr     ADDNAME         ; NOTAB (SCOPEOUT, stmt.s)
                jsr     NEXT
@par:           lda     TOK             ; the parameters
                cmp     #T_RP
                beq     @pend
                cmp     #T_NAME
                bne     @syn
                jsr     DECLARE         ; (two the same: duplicate name)
                jsr     NEXT
                jsr     COMMAQ
                beq     @par
@pend:          jsr     EXPRP
                jsr     NLOCAL          ; the parameters: the locals so far,
                dec     a               ; less me
                pha
                lda     #T_ARROW
                jsr     EXPECT
                jsr     FBODY
                plx                     ; (X = the parameters)
                pla
                sta     BBASE
                pla
                sta     PTR2 + 1
                pla
                sta     PTR2
                pla
                sta     LOOPD
                txa                     ; the operands: parameters,
                ldy     #1
                sta     (PTR2),y
                jsr     NLOCAL          ; locals (all of them, at the end
                sta     (PTR2)          ; of the scope),
                lda     FBASE,x         ; (and forget its names: X is
                sta     NNAMES          ; FDEPTH)
                dec     FDEPTH
                jsr     HERE            ; and the length from here
                sec                     ; (to the token after the
                sbc     PTR2            ; function, which is the current
                pha                     ; one)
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

; ADDNAME: add the name whose T_NAME operands are at A (low), Y (high)
; to SCOPES, then (NLOCAL) A = how many locals there are with it.  Too
; complex if SCOPES is full (128 names).
ADDNAME:        ldx     NNAMES
                bmi     CPXERR2
                sta     SCOPES,x
                tya
                sta     SCOPES + $80,x
                inc     NNAMES
; NLOCAL: A = how many locals the function being parsed (FDEPTH deep)
; has so far: NNAMES - FBASE,FDEPTH.
NLOCAL:         ldx     FDEPTH
                lda     NNAMES
                sec
                sbc     FBASE,x
                rts

; FBODY: a function's body, after =>: a block (R0 = null, which is what
; falling off its end returns) or an expression (R0 = its value).  Used
; both while parsing (FUNCDEF) and when the function runs (RUNFN).
FBODY:          jsr     FIXBLK
                cmp     #T_BLOCK
                bne     @expr
                jsr     BLOCK
                jmp     ENULL
@expr:          jmp     EXPR1

; DECLARE: let name, or a parameter, while parsing.  If it is in a
; function, or in a block at the prompt (FDEPTH or SDEPTH nonzero), the
; name at TOKP becomes a new local of the function being parsed (or of
; the entry): it is added to SCOPES, and its slot (and depth 0) written
; after its characters (SETWHERE).  Otherwise it is a global, found by
; name when it runs (DOLET), and nothing is done.  Two in one block, or
; two parameters, is a duplicate name error (only names from BBASE up
; are looked at); one in an inner block hides the outer one.  More than
; 128 names in SCOPES, or MAXLOC locals in one function, is too complex.
; Does nothing at run time.
DECLARE:        lda     PARSING
                beq     WHERERTS
                lda     FDEPTH
                ora     SDEPTH
                beq     WHERERTS
                lda     BBASE
                jsr     FINDIN
                bcs     @dup
                lda     TOKP            ; add it, and A = the locals
                ldy     TOKP + 1
                jsr     ADDNAME
                dec     a               ; its slot
                cmp     #MAXLOC
                bcs     CPXERR2
                ldx     #0              ; in this function
                bra     SETWHERE
@dup:           jmp     DUPERR

; RESOLVE: a name used as a variable, while parsing (from POSTFIX): if it
; is a local of this function or one it is in, or of the entry, note its
; slot and how many functions out (the entry's are FDEPTH out: FBASE is
; 0).  Otherwise the bytes after it stay $FF, 0, as the lexer wrote them:
; a global.  Searching all of SCOPES latest first finds the innermost
; declaration (hidden names, in blocks that have ended, never match).
; Does nothing at run time.
RESOLVE:        lda     PARSING
                beq     WHERERTS
                lda     #0              ; all the names
                jsr     FINDIN
                bcc     WHERERTS        ; a global
; Name X belongs to the innermost function Y whose names start at or
; before it.
                txa                     ; which function has it?
                ldy     FDEPTH
                ldx     #0              ; (X: how many functions out)
@out:           cmp     FBASE,y
                bcs     @found
                dey
                inx
                bra     @out
@found:         sbc     FBASE,y         ; the slot (C is set)
; SETWHERE: note slot A, depth X for the name at TOKP, in the two bytes
; after its characters (TOKP points at its length byte).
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

        .pushseg
        .segment "LANG"                 ; (FINDIN to DOFTAB, for room)

; FINDIN: look for the name at TOKP among SCOPES from entry A up, latest
; first.  C set if it is there, with X its entry; C clear if not.  The
; names are compared as a length byte and characters, from the last
; character down to the length.  (A hidden entry points at NOTAB, a
; length of 0, which never matches a name.)  Uses T2 and PTR2.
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
                cpy     #$FF            ; (C set when it is)
                bne     @cmp
                rts
@no:            clc
                rts

; me's name, as a T_NAME's operands are: the first local of every
; function (FUNCDEF).
MENAME:         .byte   2, "me"

; SLOTOF: A = where slot A of an environment is, 3 * A + E_SLOTS, and
; T0 = A.  (Also the size of an environment with A slots.)
SLOTOF:         sta     T0
                asl     a
                adc     T0
                adc     #E_SLOTS
                rts


; ---------------------------------------------------------------------------
; Running.

; DOFUNC: T_FUNC at TOKP, when running (from PRIMARY): R0 = a new
; closure (unless skipping), and go on after the function: the length
; operand (at TOKP + 2) is added to TOKP, the first operand's address.
; The closure's offset is the token's offset in the running code block
; (HERE); the block (CODEBV) is a root, which the collector moves.
DOFUNC:         ldx     SKIPN
                bne     @skip
                jsr     HERE            ; the T_FUNC token: T2, T3 =
                sta     T2              ; its offset in the block
                sty     T3
                lda     #FUNCSIZE
                sta     T0
                stz     T1
                lda     #TG_FUNC
                jsr     ALLOCR0         ; (keeps T1, 0)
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
                jmp     GOTOA

; DOFTAB: where a closure's values come from, the zero-page address of
; each byte from F_ENV to the end: the environment (FENV), the code block
; (CODEBV, TG_BYTES, and CODEBLK) and the offset (an integer: T1 is 0,
; its tag; T2, T3 the offset).
DOFTAB:         .byte   FENV, FENV + 1, FENV + 2, CODEBV, CODEBLK, CODEBLK + 1
                .byte   T1, T2, T3
                .assert * - DOFTAB = FUNCSIZE - F_ENV, error, "DOFTAB"

        .popseg

; CALL: call the function under A - 1 arguments on the value stack (A
; counts the function too, as ARGS returns it), from POSTFIX or
; DMCALL (lists.s).  R0 = what it returns, and the function and the
; arguments are taken off the value stack.  The current token is the
; one after the call, which is read again at the end.  Errors: type
; error if it isn't a function, argument count if the number of
; arguments isn't the number of parameters.
;
; How a call works:
; 1. Make the environment (a TG_BLK): the closure's environment as its
;    parent, the arguments in the first slots, null in the others.
;    This may collect, so the environment ends up in R0, a root.
; 2. Push the caller's state (SAVETAB) on the 6502 stack, with its CODEP
;    as an offset in its code block (HERE: the call's token, read again
;    after), and set up the function's: FENV, the code block, CODEP at
;    its T_FUNC there, LOOPD 0.
; 3. Copy the 6502 stack in use to the value stack (the frame), point
;    FRAMEV at it, and run the function (RUNFN) with S = $FF.
; 4. When it returns (falling off its end, or RETURN putting S back to
;    $FD and doing an RTS), drop anything it left on the value stack,
;    copy the frame back to the 6502 stack, and restore the caller's
;    state from the frame: its code block (which the collector may have
;    moved: the frame's copy is a root), and CODEP from the offset.
;
; So the value stack holds, for each call, its frame, then what it
; pushes:
;
;       VSP ->  ...the function's values...
;       FRAMEV: the frame: a length byte, then the 6502 stack as it was
;               at the call (FR_CODEP... in defs.s: the caller's state)
;               ...the caller's values...
;
; and the collector (ROOTS, gc.s) walks it that way.
; HOT: 22% of the time in fib(15).  Measure before making it slower
; (docs/implementation.md, "Speed").
CALL:           jsr     IFRUN
                dec     a
                sta     NARGS
                jsr     PEEKN           ; R0 = the function
                lda     R0
                cmp     #TG_FUNC
                beq     @fn
                jmp     TYPERR
@fn:            jsr     CHKBRK          ; Ctrl-C: stop (stmt.s)
                jsr     LISTINFO        ; (for OBJ; LEN is meaningless)
                jsr     FNCODE          ; CODEP = its T_FUNC token
                ldy     #2              ; the parameters
                lda     (CODEP),y
                cmp     NARGS
                beq     @nargs
                jmp     ARGSERR
@nargs:         dey                     ; an environment for the locals
                lda     (CODEP),y       ; (T0, T1 = its size: E_SLOTS +
                jsr     SLOTOF          ; 3 * locals)
                sta     T0
                stz     T1
; (OBJ, which the collector moves with the closure, is used for it from
; here on.  CODEP points into its code block, which may move; it is
; set again below, and a collection meanwhile only moves it by as much
; as the caller's code block moves.)
                lda     VSP             ; under 2 pages left for the value
                cmp     HEAPNX          ; stack (which the 6502 stack is
                lda     VSP + 1         ; about to be moved to): collect
                sbc     HEAPNX + 1      ; first, as ALLOCH only keeps
                cmp     #2              ; RESERVE free
                bcs     @room
                jsr     COLLECT
@room:          lda     #TG_BLK
                jsr     ALLOCH          ; PTR1 = the environment
                ldy     #F_ENV + 2      ; its parent: the closure's
@par:           lda     (OBJ),y
                sta     (PTR1),y
                dey
                cpy     #F_ENV
                bcs     @par
                ldy     #E_SLOTS        ; me (slot 0): the closure
                lda     #TG_FUNC
                sta     (PTR1),y
                iny
                lda     OBJ
                sta     (PTR1),y
                iny
                lda     OBJ + 1
                sta     (PTR1),y
                iny                     ; the other locals are null
@null:          cpy     T0              ; (ALLOCH zeroed the rest)
                bcs     @arg
                lda     #TG_CONST
                sta     (PTR1),y
                iny
                iny
                iny
                bra     @null
; The arguments are popped last first: argument NARGS (counting from 0)
; goes in slot NARGS + 1 (after me), at 3 * NARGS + E_SLOTS + 3 (NARGY
; gives 3 * NARGS + 2, with C clear).
@arg:           dec     NARGS           ; parameters are the arguments
                bmi     @argend
                jsr     POP
                jsr     NARGY
                adc     #E_SLOTS + 1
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
                lda     #TG_BLK         ; R0 = the environment, which the
                jsr     SETR0           ; collector sees there
                jsr     HERE            ; come back to this token: its
                sta     CODEP           ; offset (CODEP is saved below,
                sty     CODEP + 1       ; and read again at the end)
; Push SAVETAB's bytes, last first, so that CODEP ends on top: the
; frame's layout, which the collector relies on, is then its length
; byte, the caller's CODEP, LOOPD, code block, FRAMEV, FENV and QUIET
; (FR_CODEP... in defs.s), and below them whatever the caller had on the
; 6502 stack.  Nothing may collect from here until the frame is on the
; value stack: the collector doesn't see the 6502 stack.
                ldx     #SAVEEND - SAVETAB - 1
@save:          ldy     SAVETAB,x       ; save the caller's state
                lda     a:0,y
                pha
                dex
                bpl     @save
                ldx     #R0             ; the new state: FENV = the
                ldy     #FENV           ; environment
                jsr     MOVR
                lda     #TG_BYTES       ; the code block: the closure's
                sta     CODEBV
                ldy     #F_CODE + 1
                lda     (OBJ),y
                sta     CODEBLK
                clc                     ; and CODEP = its T_FUNC: the
                ldy     #F_OFS          ; block + the offset
                adc     (OBJ),y
                sta     CODEP
                ldy     #F_CODE + 2
                lda     (OBJ),y
                sta     CODEBLK + 1
                ldy     #F_OFS + 1
                adc     (OBJ),y
                sta     CODEP + 1
                stz     LOOPD
; The frame: $FF - S bytes are in use on the 6502 stack ($0100,S+1 to
; $01FF).  VALLOC makes room for them and a length byte before them.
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
                jsr     RUNFN           ; (its return address: $01FE-$01FF)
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
                lda     (VSP)           ; S as it was
                tay
                eor     #$FF
                tax
                txs
                tya                     ; and drop the frame
                inc     a
                jsr     DROP
                ldx     #0
@restore:       ldy     SAVETAB,x
                pla
                sta     a:0,y
                inx
                cpx     #SAVEEND - SAVETAB
                bne     @restore
                lda     CODEP           ; the call's token again, at its
                ldy     CODEP + 1       ; offset in the caller's block
                jmp     GOTO            ; (then the token after it)

; VALTAB: what to.val saves (TVAL, pkgs.s), VALTAB to VALEND; then
; SAVETAB: what a call saves of the caller's state, SAVETAB to SAVEEND.
; The two overlap.  Each entry is a zero-page address.  The collector
; (ROOTS, gc.s) finds the caller's code block, FENV and FRAMEV in a
; call's frame by their places here (FR_CODEB... in defs.s), so
; SAVETAB's order matters.
VALTAB:         .byte   CODEW, CODEW + 1, TOK, TOKP, TOKP + 1, NARGS
SAVETAB:        .byte   CODEP, CODEP + 1, LOOPD, CODEBV, CODEBLK
                .byte   CODEBLK + 1
VALEND:
                .byte   FRAMEV, FRAMEV + 1, FENV, FENV + 1, FENV + 2
                .byte   QUIET
SAVEEND:
                .assert FR_CODEP = 1 && FR_LOOPD = 3 && FR_CODEB = 4, error, "SAVETAB"
                .assert FR_FRAMEV = 7 && FR_FENV = 9, error, "SAVETAB"

; RUNFN: run the function whose T_FUNC token is at CODEP, with the 6502
; stack empty, so return can go back to CALL from anywhere in it (RETURN
; sets S to $FD, just under this routine's return address into CALL).
; The parameters are already in the environment, so their tokens are
; just read past, up to the =>.  R0 = the body's value.
RUNFN:          jsr     NEXT            ; T_FUNC
@par:           jsr     NEXT            ; past the parameters
                cmp     #T_ARROW
                bne     @par
                jsr     NEXT
                jmp     FBODY

; RETURN: return, or return value (from STMT, at the return): R0 = the
; value (null if there is none: the statement ends with ;, } or the
; block's end), and go back to CALL.  When skipping (or parsing), it
; returns from STMT instead, with C clear.  At run time the 6502 stack
; is simply reset to where RUNFN's return address is, whatever loops
; and blocks were in progress; CALL puts back the value stack.
RETURN:         jsr     ENULL           ; (NEXT keeps R0)
                jsr     NEXT
                cmp     #T_SEMI
                beq     @go
                cmp     #T_RBRACE       ; (while parsing)
                beq     @go
                cmp     #T_ENDBLK       ; (at run time)
                beq     @go
                jsr     EXPR1
@go:            clc                     ; (a statement: C clear)
                jsr     IFRUN
                ldx     #$FD            ; RUNFN's return address
                txs
                rts

; LOCAL: if where the variable named R1 is is known (a local, or a global
; found before), C clear, with PTR2 pointing at its value.  R1 is a
; TG_NAME value (NAMER0, dicts.s), pointing HDRLEN bytes before the
; name's length byte in the code.  The two bytes after the name's
; characters are the slot and how many functions out (a local),
; or the entry in the global dict, with $80 added to the high byte (a
; global found before), or $FF and 0 (not known: search for it; C set).
; HOT: 6% of the time in a loop in a function, and 2% or more in every
; benchmark profiled.  Measure before making it slower
; (docs/implementation.md, "Speed").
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
; A local: start at FENV's environment and go out X parents.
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
; A global found before: its value is the entry after its key in the
; global dict's entries block.  (A key is always at an even entry, so
; adding 1 to the low byte alone can't carry.)
@global:        and     #$7F            ; the value after key T0, A
                sta     IDX + 1
                ldx     T0
                inx
                stx     IDX
; ENVELEM: PTR2 = element IDX of the global dict (OBJ), and C clear.
ENVELEM:        lda     ENV + 1         ; OBJ = the global dict
                sta     OBJ
                lda     ENV + 2
                sta     OBJ + 1
                jsr     ELEMAT          ; PTR2 = element IDX
                clc
                rts

; NAMEPOS: Y = where the two bytes after the characters of the name R1
; are, from R1's pointer: HDRLEN + 1 + the length.
; HOT: 1.5% of the time in a loop in a function.  Measure before making
; it slower (docs/implementation.md, "Speed").
NAMEPOS:        ldy     #HDRLEN         ; the length
                lda     (R1 + 1),y
                clc
                adc     #HDRLEN + 1
                tay
                rts

        .pushseg
        .segment "LANG"                 ; (for room)
; GLOBAL: find the global named R1, as LOOKUP (dicts.s) does (OBJ = the
; dict it is in, IDX = its key's entry; undeclared name if there is
; none), and if it is in the global dict itself, remember the entry in
; the code (LOCAL).  Its entry never changes, since nothing is ever
; removed from the global dict (assigning null to a global sets it to
; null).  It is written in the code being run: the code block, so every
; later run of it finds the global at once.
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

        .popseg

; FNCODE: CODEP = the T_FUNC token of the function in R0: the address in
; its code block value (F_CODE + 1, + 2) plus its offset (F_OFS).  (Its
; callers set CODEP again before any token is read.)
FNCODE:         ldy     #F_CODE + 1
                lda     (R0 + 1),y
                ldy     #F_OFS
                clc
                adc     (R0 + 1),y
                sta     CODEP
                ldy     #F_CODE + 2
                lda     (R0 + 1),y
                ldy     #F_OFS + 1
                adc     (R0 + 1),y
                sta     CODEP + 1
                rts

; PRFN: print the function in R0 as its code, from its T_FUNC up to the
; token after it (LEND), with LISTFROM (listing.s).  The lister reads it
; as code is read, with CODEP, so afterwards the token being run is read
; again (to.str and con.print run while code does): its offset is kept
; on the 6502 stack meanwhile.  Nothing collects while it lists.
PRFN:           jsr     HERE
                pha
                phy
                jsr     FNCODE          ; CODEP = its T_FUNC
                ldy     #3              ; it ends at the length from its
                lda     (CODEP),y       ; operands
                sec                     ; (+ 1)
                adc     CODEP
                sta     LEND
                iny
                lda     (CODEP),y
                adc     CODEP + 1
                sta     LEND + 1
                jsr     LISTFROM
                ply
                pla
                jmp     GOTO
