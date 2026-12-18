; Statements and blocks: let, if/else, the two kinds of for, break and
; continue.  Like expressions, they are read from the tokens with NEXT,
; and one routine both checks and runs each kind (docs/programs.md).
;
; Blocks have no length bytes: a block that isn't run (an if whose
; condition is false, a loop's last check) is read through with SKIPN
; set, as the parser checks it.  A loop jumps back by setting CODEP to
; where its condition or body starts.  break and continue set LOOPF and
; skip the rest of the body the same way; the loop then clears SKIPN.

; A line: statements, and the end.
LINE:           lda     #T_EOF
; Statements up to the closing token A (T_EOF or T_ENDBLK), which is left
; as the current token.  Each must end with ';' unless it ends with a
; block, or comes last.  QUIET is set if the last has nothing to print.
STMTS:          pha
@loop:          jsr     @atend
                beq     @end
                jsr     STMT
                lda     TOK
                bcs     @opt            ; it ended with a block
                cmp     #T_SEMI
                bne     @last
@opt:           cmp     #T_SEMI         ; (then ; is allowed)
                bne     @loop
                jsr     NEXT
                bra     @loop
@last:          jsr     @atend
                bne     SYN
@end:           pla
                rts
@atend:         ldx     #T_RBRACE       ; at the end?  (A } at the start of
                lda     #T_ENDBLK       ; a statement ends a block.)
                jsr     FIXTOK
                tsx
                cmp     $0103,x
                rts
SYN:            jmp     SYNERR

; A statement.  C set if it ended with a block.
STMT:           jsr     STKCHK          ; leave room on the 6502 stack
                stz     QUIET
                jsr     FORGET
                jsr     FIXBLK          ; a block, not a dict
                cmp     #T_BLOCK
                beq     @block
                cmp     #T_IF
                beq     @if
                cmp     #T_FOR
                beq     @for
                cmp     #T_LET
                beq     @let
                cmp     #T_BREAK
                beq     @brk
                cmp     #T_CONTINUE
                beq     @brk
                cmp     #T_RETURN
                beq     @ret
                lda     #1              ; an expression or assignment
                sta     STMTOK
                jsr     EXPR
                clc
                rts
@if:            jsr     IF
                bra     @comp
@for:           jsr     FORS
                bra     @comp
@block:         jsr     BLOCK
@comp:          lda     #1
                sta     QUIET
                sec
                rts
@ret:           jsr     INFN            ; only in a function
                bcc     @notfn
                jmp     RETURN
@notfn:         lda     PARSING
                bne     SYN
                jmp     RETURN
@brk:           ldx     LOOPD           ; only in a loop
                beq     SYN
                pha
                jsr     NEXT
                pla
                clc
                jsr     IFRUN
                sta     LOOPF
                inc     SKIPN           ; skip the rest of the body
                rts
; let name = value, or (in for) let name in.
@let:           jsr     NEXT
                cmp     #T_NAME
                bne     SYN
                jsr     DECLARE
                jsr     NAMER0
                jsr     PUSHNX
                cmp     #T_IN
                bne     @init
                jsr     PUSHV           ; the name again, for FORIN
                inc     STMTOK
                jsr     ENULL           ; (null until the loop sets it)
                bra     @dolet
@init:          lda     #T_ASSIGN
                jsr     EXPECT
                jsr     EXPR1
@dolet:         inc     QUIET
                jsr     DOLET
                clc
                rts
; If the current token is X (FIXBLK: a {), make it A (T_BLOCK), in the
; code too if parsing.  Returns the token in A.
FIXBLK:         ldx     #T_LBRACE
                lda     #T_BLOCK
FIXTOK:         cpx     TOK
                bne     @done
                sta     TOK
                ldx     PARSING
                beq     @done
                ldx     CODEW           ; it was the last byte written
                bne     @1
                dec     CODEW + 1
@1:             dec     CODEW
                jsr     EMIT
@done:          lda     TOK
                rts

; { statements }, after FIXBLK.  In the code, T_BLOCK is followed by 2
; bytes, written here while parsing: how far its T_ENDBLK is from them,
; for SKIPQ.
BLOCK:          jsr     SKIPQ           ; (skipping it while running: past
                beq     @end            ; it at once)
                ldx     CODEW + 1       ; where the length goes
                phx
                ldx     CODEW
                phx
                ldx     PARSING
                beq     @run
                jsr     EMIT            ; (room for it)
                jsr     EMIT
@run:           lda     #T_BLOCK
                jsr     EXPECT
                jsr     SCOPEIN         ; its own names
                pha
                lda     #T_ENDBLK
                jsr     STMTS
                pla
                jsr     SCOPEOUT
                pla
                sta     PTR2
                pla
                sta     PTR2 + 1
                lda     PARSING
                beq     @end
                clc                     ; the T_ENDBLK just written, at
                lda     CODEW           ; CODEW - 1
                sbc     PTR2
                sta     (PTR2)
                lda     CODEW + 1
                sbc     PTR2 + 1
                ldy     #1
                sta     (PTR2),y
@end:           lda     #T_ENDBLK
                jmp     EXPECT

; A block's names (or a for's), while parsing.  SCOPEIN: they start at
; the next name; A = where the enclosing block's started, to be pushed.
; SCOPEOUT, with that A: no name since SCOPEIN can be found any more (it
; points at an empty name), but it keeps its slot, which a closure may
; still use.  (At run time there are none, and SDEPTH may drift, as a
; return leaves blocks: LOOP clears it.)
        .segment "LANG"                 ; (for room)
; for in a list or dict literal ([for (x in l) x * 2], from PRIMARY): A
; is its closing token.  The list or dict is on top of the value stack,
; and LISTV says where, for BODY.
LFOR:           ldx     LISTK
                phx
                ldx     LISTV
                phx
                ldx     LISTV + 1
                phx
                sta     LISTK
                lda     VSP
                sta     LISTV
                lda     VSP + 1
                sta     LISTV + 1
                jsr     FORS
                stz     QUIET           ; (a let in it set it: the list
                pla                     ; is a value, to print)
                sta     LISTV + 1
                pla
                sta     LISTV
                pla
                sta     LISTK
                rts

; BLOCK, at a block's {: if it is being skipped while code runs (not
; while it is parsed), go straight to its } and read it (with Z set).  Its code has been
; checked, so nothing in it needs looking at.  Otherwise Z clear.
SKIPQ:          lda     PARSING
                bne     @rts
                ldx     SKIPN
                dex
                bmi     @rts            ; (not skipping)
                lda     (TOKP)          ; to the T_ENDBLK (BLOCK)
                clc
                adc     TOKP
                sta     CODEP
                ldy     #1
                lda     (TOKP),y
                adc     TOKP + 1
                sta     CODEP + 1
                jsr     RDTOK           ; (keeps Y)
                dey                     ; (Z set)
@rts:           rts

SCOPEIN:        inc     SDEPTH
                lda     BBASE
                ldx     NNAMES
                stx     BBASE
                rts
SCOPEOUT:       dec     SDEPTH
                ldx     BBASE
                sta     BBASE
@hide:          cpx     NNAMES
                bcs     @rts
                lda     #<NOTAB
                sta     SCOPES,x
                lda     #>NOTAB
                sta     SCOPES + $80,x
                inx
                bra     @hide
@rts:           rts
        .segment "LANG2"

; for, with a let in its header known only in the loop.
FORS:           jsr     SCOPEIN
                pha
                jsr     FOR
                pla
                jmp     SCOPEOUT

; A loop body: a block that break and continue may be in, or for a for
; in a list literal, an element (BODY).
LBLOCK:         inc     LOOPD
                jsr     BODY
                dec     LOOPD
                rts

; A loop body that isn't run.
SKIPBODY:       inc     SKIPN
                jsr     LBLOCK
                dec     SKIPN
                rts

; if (cond) block, perhaps followed by else and a block or another if.
IF:             jsr     NEXTLP
                jsr     EXPRTR
                pha
                jsr     EXPRP
                pla
                pha
                ldx     #C_FALSE        ; skip the block if false
                jsr     MAYBE
                pla
                ldx     TOK
                cpx     #T_ELSE
                beq     @else
                rts
@else:          pha
                jsr     NEXT
                pla
                ldx     #C_TRUE         ; skip the else if true
; Run the block (or if) that is next, but skip it if A is X.
MAYBE:          stx     T0
                cmp     T0
                bne     @run
                inc     SKIPN
                jsr     @run
                dec     SKIPN
                rts
@run:           ; (into BODY)

; The body of an if, an else or a loop: a block, or an if.  In a for in
; a list literal ([for (x in l) if (x > 0) x * 2], from LFOR) it may also
; be an element, which goes on the list at LISTV, or in a dict literal
; ({for (k in l) k: 0}) a key and value, which go in the dict there.
BODY:           jsr     FIXBLK          ; (a block, not a dict)
                cmp     #T_IF
                beq     IF
                cmp     #T_BLOCK
                beq     BODYBLK
                ldx     LISTV + 1       ; (not in a list: it needs a
                beq     SYN2            ; block)
                lda     LISTK
                cmp     #T_RB
                beq     @value
                lda     #2              ; a dict's key (above ?:)
                jsr     EXPR
                jsr     PUSHV
                jsr     EXPCOL
@value:         jsr     EXPR1
                jsr     IFRUN
                jsr     R0TOR2          ; R2 = the value
                lda     LISTK
                cmp     #T_RB
                beq     @at
                jsr     POP             ; R1 = the key
                jsr     R0TOR1
@at:            lda     LISTV           ; R0 = the list or dict
                sec
                sbc     VSP
                tay
                iny
                iny
                jsr     PEEKY
                lda     LISTK
                cmp     #T_RB
                bne     @dict
                jmp     ADDLIST
@dict:          jmp     RDSET
SYN2:           jmp     SYNERR
BODYBLK:        jmp     BLOCK

; Run a loop body.  Z set if break ended it.  break and continue are
; then done with, so stop skipping.
RUNBODY:        jsr     LBLOCK
                stz     SKIPN
                lda     LOOPF
                stz     LOOPF
                cmp     #T_BREAK
                rts

; A, Y = where the current token starts in the code (SEMIHERE: after
; a ;, EXPSEMI).
SEMIHERE:       jsr     EXPSEMI
HERE:           ldy     TOKP + 1
                lda     TOKP
                bne     @1
                dey
@1:             dec     a
                rts

; Go on from the token at A, Y in the code (GOTOTOP: at the address on
; top of the caller's 6502 stack, high byte first).
GOTOTOP:        tsx
                lda     $0104,x
                ldy     $0103,x
GOTO:           sta     CODEP
                sty     CODEP + 1
                jmp     NEXT

; for (init; cond; step) block, or for (name in coll) block.
; The 6502 stack has where the condition starts, then a flag that is
; nonzero if the body isn't run, then where the step starts.  The step is
; checked when it is reached, and run by going back to it after the body.
FOR:            jsr     NEXTLP
                stz     STMTOK          ; set if init is "name" before in
                lda     TOK
                cmp     #T_SEMI
                beq     @semi
                jsr     STMT
                bcs     SYN2
                lda     TOK
                cmp     #T_IN
                bne     @semi
                lda     STMTOK
                beq     SYN2
                bra     FORIN
@semi:          jsr     SEMIHERE        ; the condition
                pha
                phy
@iter:          lda     SKIPN
                pha
                lda     TOK
                cmp     #T_SEMI
                beq     @cond
                jsr     EXPRTR
                cmp     #C_TRUE
                beq     @cond
                pla                     ; false: don't run the body
                inc     a
                pha
@cond:          jsr     SEMIHERE        ; the step
                pha
                phy
                inc     SKIPN
                jsr     STEP
                dec     SKIPN
                jsr     EXPRP
                tsx
                lda     $0103,x
                bne     @last
                jsr     RUNBODY
                beq     @done
                ply                     ; run the step
                pla
                jsr     GOTO
                jsr     STEP
                pla                     ; and check the condition again
                jsr     GOTOTOP
                bra     @iter
@last:          jsr     SKIPBODY
@done:          pla
                pla
                pla
                pla
                pla
                rts

; The step: a statement, or nothing.
STEP:           lda     TOK
                cmp     #T_RP
                beq     @done
                jsr     STMT
                bcs     @syn
@done:          rts
@syn:           jmp     SYNERR

; for (name in coll) block: the name is on the value stack, and the
; current token is in.  The value stack also has the collection and the
; position in it, and the 6502 stack where the body starts.
FORIN:          jsr     NEXT
                jsr     EXPR1
                jsr     PUSHV           ; the collection
                stz     R0              ; position 0
                stz     R0 + 1
                stz     R0 + 2
                jsr     PUSHV
                jsr     EXPRP
                jsr     HERE
                pha
                phy
@iter:          lda     SKIPN
                bne     @last
                jsr     NEXTEL
                bcs     @last
                jsr     R0TOR2          ; set the variable
                ldy     #8
                jsr     PEEKY
                jsr     R0TOR1
                jsr     SETVAR
                jsr     RUNBODY
                beq     @done
                jsr     GOTOTOP
                bra     @iter
@last:          jsr     SKIPBODY
@done:          pla
                pla
                lda     #9
                jsr     IFRUN
                jmp     DROP

; R0 = the next element of the collection on the value stack (a list's
; values, a string's characters, a dict's keys), and move on.  C set if
; there are no more.
NEXTEL:         ldy     #5
                jsr     PEEKY           ; R0 = the collection
                ldy     #1              ; IDX = the position
                lda     (VSP),y
                sta     IDX
                clc
                adc     #1
                sta     (VSP),y
                iny
                lda     (VSP),y
                sta     IDX + 1
                adc     #0
                sta     (VSP),y
                lda     R0
                cmp     #TG_DICT
                bne     @notd
                asl     IDX             ; a dict: key 2 * IDX
                rol     IDX + 1
                bra     @list
@notd:          cmp     #TG_LIST
                bne     @str
@list:          jsr     LISTINFO
                jsr     IDXGE
                bcs     @done
                jsr     GETELEM
                clc
@done:          rts
@str:           jsr     R0STR
                bcs     @type
                jsr     IDXGE
                bcs     @done
                jmp     STRCHAR
@type:          jmp     TYPERR

; C set if IDX >= LEN.
IDXGE:          lda     IDX
                cmp     LEN
                lda     IDX + 1
                sbc     LEN + 1
                rts
