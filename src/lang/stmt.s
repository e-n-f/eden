; Statements and blocks: let, if/else, the two kinds of for, break,
; continue, return (which goes back to CALL, funcs.s) and { } blocks.
;
; Like expressions (expr.s), statements are read from the tokens with
; NEXT, and one routine both checks and runs each kind
; (docs/programs.md).  A line is gone through twice: once while it is
; typed (PARSING nonzero, SKIPN 1), when NEXT lexes each token from IN
; and writes it to the code, so that the same routines check the syntax,
; and once more to run it (PARSING 0, SKIPN 0), when NEXT reads the
; tokens back from the code at CODEP.  While SKIPN is nonzero nothing is
; evaluated: the routines only read through the tokens.
;
; Blocks.  The parser marks a block's braces as T_BLOCK and T_ENDBLK,
; apart from a dict's (which stay T_LBRACE and T_RBRACE), and writes 2
; bytes after T_BLOCK: the distance from those 2 bytes to the block's
; T_ENDBLK.  A block that is skipped while code runs (an if whose
; condition is false, a loop's last check) is jumped over at once with
; that distance (SKIPQ).  Anything else that isn't run (an else if, or
; a list literal's element, that isn't taken; the rest of a loop body
; after break or continue; everything, while parsing) is read through
; token by token with SKIPN raised, as the parser checks it.
;
; Loops.  A loop keeps where its condition, step or body starts in the
; code on the 6502 stack (raw addresses into the running copy, which
; stays put while it runs), and jumps back by pointing CODEP there (GOTO).  break and
; continue set LOOPF to their token and raise SKIPN, so the rest of the
; body is read through without running; RUNBODY then clears SKIPN and
; LOOPF, and tells the loop whether to stop.  LOOPD counts the loop
; bodies we are inside (so break and continue are only allowed in one);
; a function's body starts again from 0.
;
; Scope (parse time only).  A block, or a for with its header, has its
; own names: SCOPEIN and SCOPEOUT note where they start in the parser's
; table SCOPES (BBASE) and hide them at the end.  See funcs.s for how a
; name becomes a slot.
;
; The 6502 stack is only used for return addresses and small
; bookkeeping; values are kept in R0-R2 and on the value stack
; (docs/implementation.md, "The evaluator and the 6502 stack").

; ---------------------------------------------------------------------------
; Statement lists.

; LINE: a whole line (an entry at the prompt): its statements up to
; T_EOF.  main.s calls it twice, once to parse and once to run.  On return
; R0 is the value of the last statement, and QUIET says whether it should
; not be printed.
LINE:           lda     #T_EOF
; STMTS: statements up to the closing token A (T_EOF for a line, T_ENDBLK
; for a block), which is left as the current token and not read past.
; Each must end with ';' unless it ends with a block (then a ';' is
; allowed but not needed), or comes last.  QUIET is set if the last
; statement has nothing to print.  Keeps A (the closing token).
; The closing token is kept on the 6502 stack, where @atend finds it.
; HOT: 2% of the time in qsort.  Measure before making it slower
; (docs/implementation.md, "Speed").
STMTS:          pha
@loop:          jsr     @atend          ; (A = TOK)
                beq     @end            ; Z: at the closing token
; A string on its own, the language's comment, is passed over when the
; code runs, so that it makes nothing on the heap: a statement that is
; only N_STR, as the ; or } after it shows (in the code, at CODEP, once
; RDTOK has read the string).  While parsing, the next token isn't there
; yet, so then it is evaluated, once, as any expression is.  (An entry
; at the prompt is checked as it is parsed, then run from the code.)
                cmp     #N_STR
                bne     @stmt
                ldx     PARSING
                bne     @stmt
                lda     (CODEP)         ; the token after the string
                cmp     #T_ENDBLK
                beq     @alone
                cmp     #T_SEMI
                bne     @stmt
                ldy     #1              ; a ; that ends the entry (T_EOF
                lda     (CODEP),y       ; is 0) makes it the last
                beq     @stmt           ; statement, which the prompt
                                        ; prints
@alone:         inc     QUIET           ; (nothing to print)
                jsr     NEXT            ; A = the ; or }
                bra     @opt
@stmt:          jsr     STMT
                lda     TOK
                bcs     @opt            ; it ended with a block
                cmp     #T_SEMI         ; otherwise it needs a ';', unless
                bne     @last           ; it is the last
@opt:           cmp     #T_SEMI         ; (then ; is allowed)
                bne     @loop           ; no ';': the next statement
                jsr     NEXT            ; past the ';'
                bra     @loop
@last:          jsr     @atend          ; no ';': it must be the end
                bne     SYN
@end:           pla                     ; A = the closing token again
                rts
; Z set if the current token is the closing token.  While parsing, a '}'
; at the start of a statement can only end a block, so it is made
; T_ENDBLK (in the code too) first.  The closing token is at $0103,X:
; above it are only this routine's return address ($0101-$0102).
@atend:         ldx     #T_RBRACE       ; at the end?  (A } at the start of
                lda     #T_ENDBLK       ; a statement ends a block.)
                jsr     FIXTOK
                tsx
                cmp     $0103,x
                rts

; let, return, break and continue, for STMT (below): they come before
; it, and SYN between, so that all of STMT's branches reach.
;
; LET: let name = value, or (in a for's header) let name in ...  The
; name is declared (DECLARE: a local if in a function or block) and
; pushed on the value stack as a TG_NAME value, for DOLET (dicts.s).
; For "let name in", it is pushed twice: DOLET sets it to null now and
; takes one, and FORIN (which STMTOK, set here, lets FOR choose) uses
; the other.
LET:            jsr     NEXT
                jsr     DECLN           ; a name (parse time: a slot if
                                        ; local)
                jsr     NAMER0          ; R0 = the name, as a TG_NAME
                jsr     PUSHNAME        ; push it (as an offset: dicts.s)
                jsr     NEXT            ; past the name (A = TOK)
                cmp     #T_IN
                bne     @init
                jsr     PUSHNAME        ; the name again, for FORIN
                inc     STMTOK          ; (tells FOR this was "name in")
                jsr     ENULL           ; (null until the loop sets it)
                bra     @dolet
@init:          lda     #T_ASSIGN       ; "let name" alone is an error
                jsr     EXPECT
                jsr     EXPR1           ; R0 = the value
@dolet:         inc     QUIET           ; (a let prints nothing)
                jsr     DOLET
                clc
                rts

; RETST: return, from STMT: while parsing, only allowed in a function.
; At run time the check was already made, so it just goes on into
; RETURN, which either leaves the function or, when skipping, returns
; from STMT.
RETST:          lda     PARSING         ; (at run time, not checked again)
                beq     RETURN
                lda     FDEPTH          ; only in a function
                beq     SYN
; RETURN: return, or return value (from STMT, at the return): R0 = the
; value (null if there is none: the statement ends with ;, } or the
; block's end), and go back to CALL (funcs.s).  When skipping (or
; parsing), it returns from STMT instead, with C clear.  At run time the
; 6502 stack is simply reset to where RUNFN's return address is,
; whatever loops and blocks were in progress; CALL puts back the value
; stack.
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

; BRKST: break or continue, from STMT (A is the token): only allowed in
; a loop body.  Unless skipping, LOOPF = the token, and SKIPN is raised
; so that the rest of the loop's body is only read through (RUNBODY
; clears it).
BRKST:          ldx     LOOPD           ; only in a loop
                beq     SYN
                pha
                jsr     NEXT
                pla
                clc                     ; (no block: C clear for STMT)
                jsr     IFRUN           ; skipping: return from STMT
                sta     LOOPF
                inc     SKIPN           ; skip the rest of the body
                rts

SYN:            jmp     SYNERR

; STMT: one statement, starting at the current token.  Returns C set if
; it ended with a block (if, for, or a block), so needs no ';' after it;
; C clear otherwise.  QUIET is cleared first, and set by statements whose
; value isn't printed (let, assignment, if, for, a block); an
; expression statement leaves its value in R0 for the prompt to print.
; Also forgets the raw pointers OBJ, SA and SB (FORGET, pkgs.s), which
; must not keep objects alive from one statement to the next.
; HOT: 3% of the time in a loop in a function, and 1% or more in every
; benchmark profiled.  Measure before making it slower
; (docs/implementation.md, "Speed").
STMT:           jsr     STKCHK          ; leave room on the 6502 stack
                stz     QUIET
                jsr     FORGET
                jsr     FIXBLK          ; a block, not a dict
; The statements' keywords are T_LET and up, and most expressions start
; with a token below them (a name, a literal, a ( or [, an operator):
; one compare sends those straight to @expr.  The commonest statements
; are tested first: expressions (assignments among them), let, then if
; and for.
                .assert T_IF > T_LET && T_FOR > T_LET && T_BLOCK > T_LET, error, "STMT"
                .assert T_NAME < T_LET && T_LP < T_LET && T_LB < T_LET, error, "STMT"
                cmp     #T_LET
                bcc     @expr
                beq     LET
                jsr     @comp           ; if, for or a block
                inc     QUIET           ; a compound statement: nothing to
                                        ; print, and no ';' needed
                sec
                rts
; A compound statement is run as a subroutine of STMT, which then sets
; QUIET and C for it.  Anything else drops that return address: break,
; continue, return, or an expression after all (one that starts with
; T_FUNC, or a token no statement starts with).
@comp:          cmp     #T_IF
                beq     IF
                cmp     #T_FOR
                beq     FORS
                cmp     #T_BLOCK
                beq     BLOCK
                plx                     ; (PLX keeps the token in A)
                plx
                cmp     #T_BREAK
                beq     BRKST
                cmp     #T_CONTINUE
                beq     BRKST
                cmp     #T_RETURN
                beq     RETST
@expr:          lda     #1              ; an expression or assignment:
                sta     STMTOK          ; STMTOK tells POSTFIX that what
                jsr     EXPR            ; starts it may be assigned to
                clc                     ; (A = 1: EXPR is EXPR1 here)
                rts
        .segment "LANG"                 ; (for room)
; LFOR: a for in a list or dict literal ([for (x in l) x * 2], or
; {for (k in l) k: 0}), from PRIMARY (expr.s), at the for.  A is the
; literal's closing token (T_RB for a list, T_RBRACE for a dict), and the
; list or dict being built is on top of the value stack (unless
; skipping).  LISTK = A and LISTV = where that value is on the value
; stack, so that BODY can add each pass's element to it; both are saved
; on the 6502 stack and put back afterwards, so these can nest.
; (LISTV + 1 is never 0 here, as the value stack is high in memory;
; BODY takes LISTV + 1 = 0 to mean "not in a literal".)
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

; SKIPQ: from BLOCK, at a block's T_BLOCK: if it is being skipped while
; code runs (not while it is parsed), go straight to its T_ENDBLK and
; read it (as the current token), with Z set.  Its code has been
; checked, so nothing in it needs looking at.  Otherwise Z clear and
; nothing done.  (TOKP points at T_BLOCK's 2 length bytes, and the
; length is counted from there.)
; SKIPY: go on from the token at TOKP + the 2 bytes at (TOKP),Y (low,
; high), reading it with RDTOK (so only while code runs); Z set only if
; Y was 0.  DOFUNC (funcs.s) skips a function's body with it.
SKIPQ:          ldy     PARSING         ; (Y = 0 if not parsing, for SKIPY)
                bne     SKIPQR          ; parsing: Z clear
                ldx     SKIPN
                dex
                bmi     SKIPQR          ; (not skipping)
SKIPY:          lda     (TOKP),y        ; to the T_ENDBLK (BLOCK)
                clc
                adc     TOKP
                sta     CODEP
                iny
                lda     (TOKP),y
                adc     TOKP + 1
                sta     CODEP + 1
                jsr     RDTOK           ; (keeps Y)
                dey                     ; (Z set, for SKIPQ: Y was 0)
SKIPQR:         rts

; FIXBLK: if the current token is a '{', it starts a block: make it
; T_BLOCK.  FIXTOK, the general form: if the current token is X, make it
; A, in the code too if parsing.  The token must have no operands, so
; that it is the last byte written to the code: CODEW is moved back one
; and the new token written over it.  Returns the (new) current token in
; A.  Used for { (T_BLOCK), } (T_ENDBLK, STMTS) and a function's (
; (T_FUNC, FUNCDEF in funcs.s).  At run time the code already holds the
; new token, so nothing changes.
FIXBLK:         ldx     #T_LBRACE
                lda     #T_BLOCK
; FIXTOKA: the same, when the current token is known to be the one to
; change (FUNCDEF's ().
FIXTOK:         cpx     TOK
                bne     FIXTOKR
FIXTOKA:        sta     TOK
                ldx     PARSING
                beq     FIXTOKR
                ldx     CODEW           ; it was the last byte written
                bne     FIXTOK1
                dec     CODEW + 1
                inc     CODEPG          ; (EMIT crosses the page again)
FIXTOK1:        dec     CODEW
                jsr     EMIT            ; write A over it
FIXTOKR:        lda     TOK
                rts

; A block's names (or a for's), while parsing.  SCOPEIN: they start at
; the next name: BBASE = NNAMES, and A = the enclosing block's BBASE, to
; be pushed and handed back to SCOPEOUT.  DECLARE (funcs.s) only looks
; for duplicates from BBASE up, so an inner let may hide an outer one.
; SDEPTH counts the blocks we are in: at the prompt, a let in a block is
; a local of the entry rather than a global.
; SCOPEOUT, with that A: the names declared since SCOPEIN can't be found
; any more (each SCOPES entry is pointed at NOTAB, an empty name, which
; never matches), but each keeps its slot, which a closure made in the
; block may still use.  BBASE goes back to the enclosing block's.
; (At run time there are no new names, so this does nothing but move
; BBASE and SDEPTH; SDEPTH may drift, as a return leaves blocks without
; SCOPEOUT: LOOP clears it.)
SCOPEIN:        inc     SDEPTH
                lda     BBASE
                ldx     NNAMES
                stx     BBASE
                rts
SCOPEOUT:       dec     SDEPTH
                ldx     BBASE           ; X = this block's first name
                sta     BBASE
@hide:          cpx     NNAMES
                bcs     @rts
                lda     #<NOTAB
                sta     SCOPES,x        ; (low bytes, then high at +$80)
                lda     #>NOTAB
                sta     SCOPES + $80,x
                inx
                bra     @hide
@rts:           rts
        .segment "LANG2"

; ---------------------------------------------------------------------------
; if, and the bodies of if, else and loops.

; FORS: a for statement (or a for in a list literal), with its own scope,
; so that a let in its header is known only in the loop.
FORS:           jsr     SCOPEIN
                pha
                jsr     FOR
                pla
                jmp     SCOPEOUT

; IF: if (cond) body, perhaps followed by else and another body (a
; block, or another if: else if).  The condition must be a boolean; when
; skipping, TRUTH gives C_TRUE, so the if side is "run" (only checked,
; as SKIPN is already raised) and the else side skipped (also checked).
IF:             jsr     NEXTLP          ; past "if ("
                jsr     EXPRTR          ; A = C_TRUE or C_FALSE
                pha
                jsr     EXPRP           ; past the ")"
                pla
                pha
                jsr     MAYBE           ; skip the block if false
                pla
                ldx     TOK
                cpx     #T_ELSE
                bne     MAYRTS          ; no else
                pha
                jsr     NEXT
                pla
                eor     #C_FALSE ^ C_TRUE ; skip the else if true
; MAYBE: run the body (block or if) that is next, but skip it (read it
; with SKIPN raised) if A is C_FALSE.  BODY follows, to run it.
                .assert C_FALSE = 1 && C_TRUE = 2, error, "MAYBE"
MAYBE:          lsr     a               ; (C set only for C_FALSE)
                bcc     BODY
                inc     SKIPN
                jsr     BODY
                dec     SKIPN
MAYRTS:         rts                     ; (IF's too)

; BODY: the body of an if, an else or a loop: a block, or an if (so
; "else if" works, and so does "if (a) if (b) { }").  In a for in a list
; literal ([for (x in l) if (x > 0) x * 2], from LFOR) it may also be an
; element, which goes on the list at LISTV, or in a dict literal
; ({for (k in l) k: 0}) a key and value, which go in the dict there.
; Outside a literal (LISTV + 1 = 0) anything else is a syntax error.
BODY:           jsr     FIXBLK          ; (a block, not a dict)
                cmp     #T_IF
                beq     IF
                cmp     #T_BLOCK
                beq     BLOCK
                ldx     LISTV + 1       ; (not in a list: it needs a
                beq     SYN2            ; block)
                lda     LISTK           ; key: value, or a value
                jsr     KEYVAL          ; (expr.s)
                jsr     IFRUN           ; skipping: return from BODY
                lda     LISTK           ; R2 = the value, R1 = the key
                jsr     KEYPOP          ; (dicts.s)
; R0 = the list or dict: LISTV is its address on the value stack, so
; LISTV - VSP + 2 is the offset of its last byte from the top, for PEEKY.
; (Only the low bytes: the loop's own values above it are far fewer than
; 256 bytes.)
                lda     LISTV           ; R0 = the list or dict
                sec
                sbc     VSP
                tay
                iny
                iny
                lda     LISTK           ; append R2 to the list R0, or set
                jmp     ITEMY           ; key R1 to R2 in the dict R0

; BLOCK: { statements }, after FIXBLK has made the { T_BLOCK.  In the
; code, T_BLOCK is followed by 2 bytes (low, high): how far its T_ENDBLK
; is from those 2 bytes, for SKIPQ.  While parsing, room for them is
; made here and they are filled in at the end.  A block skipped at run
; time is jumped over by SKIPQ.  The block's names are scoped
; (SCOPEIN, SCOPEOUT).  Ends past the T_ENDBLK.  (Its callers only come
; here at a T_BLOCK, and STMTS and SKIPQ stop at the T_ENDBLK, so NEXT
; goes past each without checking it.)
; HOT: 1.8% of the time in qsort (2% in a counting loop).  Measure
; before making it slower (docs/implementation.md, "Speed").
BLOCK:          jsr     SKIPQ           ; (skipping it while running: past
                beq     @end            ; it at once)
                ldx     PARSING         ; (only while parsing, to save 2
                beq     @run            ; bytes of the 6502 stack for each
                ldx     CODEW + 1       ; block running)
                phx                     ; where the length goes
                ldx     CODEW
                phx
                jsr     EMIT            ; (room for it)
                jsr     EMIT
@run:           jsr     NEXT            ; past T_BLOCK and its 2 bytes
                jsr     SCOPEIN         ; its own names
                pha                     ; (A = the enclosing BBASE)
                lda     #T_ENDBLK
                jsr     STMTS
                pla
                jsr     SCOPEOUT
                lda     PARSING
                beq     @end
                pla                     ; PTR2 = where the length goes
                sta     PTR2
                pla
                sta     PTR2 + 1
; The length: from the 2 bytes to the T_ENDBLK, the current token (STMTS
; made the } T_ENDBLK), with LENAT (funcs.s).
                ldy     #0
                jsr     LENAT
@end:           jmp     NEXT            ; past the T_ENDBLK
SYN2:           jmp     SYNERR

; RUNBODY: run a loop body (with SKIPN 0).  Z set if break ended it.
; break and continue are then done with, so stop skipping: SKIPN and
; LOOPF are cleared.  First, a Ctrl-C stops the program (CHKBRK).
RUNBODY:        jsr     CHKBRK
                inc     LOOPD           ; a loop body (SKIPBODY)
                jsr     BODY
                dec     LOOPD
                stz     SKIPN
                lda     LOOPF           ; T_BREAK, T_CONTINUE or 0
                stz     LOOPF
                cmp     #T_BREAK
                rts

; SKIPBODY: a loop body that isn't run (the loop has ended, or it is
; only being checked): read through with SKIPN raised.
; A loop body is a block that break and continue may be in, or, for a
; for in a list or dict literal, an element (BODY).  LOOPD counts how
; many loop bodies deep we are.  (BODY is called with LOOPD raised both
; here and in RUNBODY, rather than through a routine of its own, to
; save 2 bytes of the 6502 stack for each loop nested.)
SKIPBODY:       inc     SKIPN
                inc     LOOPD
                jsr     BODY
                dec     LOOPD
                dec     SKIPN
                rts


; ---------------------------------------------------------------------------
; Positions in the code, for loops.

; Places in the code are kept as offsets from the start of the code
; block being run (CODEBLK), since a collection may move it: in loops, in
; a call's frame, in TG_NAME values.  Code that isn't in the heap (an
; entry with no function, in CODEBUF, or code being parsed) has CODEBLK
; 0, so there the offsets are addresses.

; HERE: A (low), Y (high) = where the current token starts in the code,
; as an offset: TOKP - 1 (TOKP points at its operands, just after the
; token's byte) less CODEBLK.
; SEMIHERE: first expect a ';' and go past it (EXPSEMI), so that it is
; where the token after the ';' starts.
SEMIHERE:       jsr     EXPSEMI
HERE:           lda     TOKP            ; (TOKP - CODEBLK - 1: C clear
                ldy     TOKP + 1        ; for the - 1)
                clc
                .byte   $24             ; (skip the SEC: a BIT of $38)
; A, Y -= CODEBLK: an address in the running code as an offset.  Keeps X.
SUBBASE:        sec
                sbc     CODEBLK
                pha
                tya
                sbc     CODEBLK + 1
                tay
                pla
                rts

; GOTO: go on from the token at offset A (low), Y (high) in the code:
; CODEP = CODEBLK + A, Y, and NEXT reads it as the current token.
; GOTOTOP: the same as GOTO, with the offset on top of the caller's 6502
; stack, pushed low byte first (so high byte on top): above it is only
; the return address to the caller, at $0101-$0102.  It is left there.
; (While parsing, NEXT lexes from IN instead, but loops never jump back
; while parsing.)
GOTOTOP:        tsx
                lda     $0104,x
                ldy     $0103,x
GOTO:           clc                     ; (ADDBASE, inline for speed)
                adc     CODEBLK
                sta     CODEP
                tya
                adc     CODEBLK + 1
                sta     CODEP + 1
                jmp     NEXT

; A, Y += CODEBLK: an offset in the running code as an address.  Keeps X.
ADDBASE:        clc
                adc     CODEBLK
                pha
                tya
                adc     CODEBLK + 1
                tay
                pla
                rts

; ---------------------------------------------------------------------------
; for.

; STEP: a for's step: a statement (not one ending with a block), or
; nothing before the ')'.
STEP:           lda     TOK
                cmp     #T_RP
                beq     @done
                jsr     STMT
                bcs     SYN2
@done:          rts

; FOR: for (init; cond; step) block, or for (name in coll) block, at the
; for.  The init statement is run (or checked) first; if it was a bare
; name or "let name" followed by in, it is the second kind (FORIN).
;
; The counting for keeps, on the 6502 stack (from the bottom up): where
; the condition starts (low, high), then a flag that is nonzero if the
; body isn't to be run (the condition was false, or the whole loop is
; only being checked), then where the step starts (low, high).  The step
; comes before the body in the code, so each pass checks the step
; without running it, runs the body, then goes back to run the step and
; then the condition.  When the loop ends (the condition is false, or
; break), the body has been read to its end, so the code goes on from
; after the loop.
; HOT: 2% of the time in a counting loop (2% in a loop on a global).
; Measure before making it slower (docs/implementation.md, "Speed").
FOR:            jsr     NEXTLP          ; past "for (" (A = TOK)
                stz     STMTOK          ; set if init is "name" before in
                cmp     #T_SEMI
                beq     @semi           ; no init
                jsr     STMT            ; the init (not a block)
                bcs     SYN2
                lda     TOK
                cmp     #T_IN
                beq     @in
                cmp     #T_RP           ; for (coll) or for (start, coll):
                beq     @bare           ; an expression alone, then ) or ,
                cmp     #T_COMMA
                bne     @semi
@bare:          lda     QUIET           ; (not an assignment: SEMIHERE
                bne     @semi           ; finds the ) or , a syntax error)
                jsr     PUSHV           ; the value itself in the name's
                bra     FORVAL          ; place (a value is never a
                                        ; TG_NAME), and on in FORIN
                                        ; (with the value in R0, as after
                                        ; its EXPR1)
@in:            lda     STMTOK          ; in after a name or "let name"
                bne     FORIN           ; (after anything else, SEMIHERE
                                        ; finds the in a syntax error)
@semi:          jsr     SEMIHERE        ; the condition
                pha
                phy
; Each pass starts here, at the condition (or the ';' after it, if
; there is none: then it is always true).
@iter:          lda     SKIPN           ; the flag: nonzero if skipping
                pha
                lda     TOK
                cmp     #T_SEMI
                beq     @cond           ; no condition: true
                jsr     EXPRTR          ; (C_TRUE when skipping)
                cmp     #C_TRUE
                beq     @cond
                pla                     ; false: don't run the body
                inc     a
                pha
@cond:          jsr     SEMIHERE        ; the step
                pha
                phy
                inc     SKIPN           ; check the step, but don't run it
                jsr     STEP            ; yet
                dec     SKIPN
                jsr     EXPRP           ; past the ")"
                tsx
                lda     $0103,x         ; the flag (under the step's
                bne     @last           ; address)
                jsr     RUNBODY
                beq     @done           ; break
                ply                     ; run the step
                pla
                jsr     GOTO
                jsr     STEP
                pla                     ; and check the condition again
                jsr     GOTOTOP         ; (drops the flag)
                bra     @iter
@last:          jsr     SKIPBODY        ; read through the body, once
@done:          pla                     ; drop the step's address, the
                pla                     ; flag and the condition's
                pla                     ; address
                pla
                pla
                rts

; FORIN: for (name in coll) block, or for (name in start, coll) block;
; or (FORVAL, with the collection or start in R0) for (coll) block or
; for (start, coll) block, with no name: FOR pushes the collection or
; start in its place, which, being a value, is no TG_NAME.
; The name is on the value stack (as a TG_NAME value, pushed by POSTFIX
; or by STMT's let), and the current token is in.  The position in the
; collection (an integer: start, or 0) and the collection are pushed
; above the name (0 is pushed as null, whose payload is 0 too: only the
; payload is looked at, and its tag stays a constant's as the position is
; counted up), so the value stack has, from the top: the collection
; (bytes 0-2), the position (3-5), the name (6-8).  The 6502 stack has
; where the body starts (low, high).  Each pass sets the variable to
; the next element and runs the body.  When skipping, nothing
; was pushed (PUSHV and PUSHNX do nothing then), and the body is only
; read through.
FORIN:          jsr     NEXT            ; past in
                jsr     EXPR1           ; the collection, or the start
FORVAL:         jsr     COMMAQ          ; (past a ,)
                beq     @from
                jsr     R0TOR1          ; (the collection)
                jsr     ENULL           ; position 0: null, whose payload
                jsr     PUSHV           ; bytes are 0, as 0's are
                jsr     R1TOR0
                bra     @coll
@from:          jsr     STARTV          ; the start: the position, pushed
                jsr     EXPR1           ; (NEXT kept R0)
@coll:          jsr     PUSHV           ; the collection
                jsr     EXPRP           ; past the ")"
                jsr     HERE            ; where the body starts
                pha
                phy
@iter:          lda     SKIPN
                bne     @last
; The next element: R0 = the next element of the collection on the value
; stack (a list's values, a string's characters as 1-character strings,
; a dict's keys, or for an integer n, 0 to n - 1: none if n is negative),
; and the position moved on by one.  The collection is on top of the
; value stack, and the position under it (an integer, so its low and
; high bytes are at 4 and 5).  None left: @last.  Other types are a type
; error.  Positions are counted afresh each pass, so a list that grows
; during the loop gives its new values too.
                ldy     #2
                jsr     PEEKY           ; R0 = the collection
                ldy     #4              ; IDX = the position, and add 1
                ldx     #2              ; to the one on the value stack
                sec                     ; (the 1)
@inc:           lda     (VSP),y
                sta     IDX - 4,y
                adc     #0
                sta     (VSP),y
                iny
                dex
                bne     @inc
                lda     R0
                cmp     #TG_LIST
                beq     @list
                cmp     #TG_DICT
                bne     @str
; A dict's entries block holds key, value, key, value...  and its count
; (in the place of a list's length) counts values, so the key of entry
; IDX is value 2 * IDX of the block, read as a list's would be.
                asl     IDX             ; a dict: key 2 * IDX
                rol     IDX + 1
@list:          jsr     LISTINFO        ; OBJ, LEN = the list (or dict)
                jsr     IDXGE
                bcs     @last           ; past the end
                jsr     GETELEM         ; R0 = element IDX
                bra     @set
@str:           tax                     ; an integer, 0-65535 (tag 0):
                bne     @neg            ; the position, while it is below
                lda     IDX             ; it
                cmp     R0 + 1
                lda     IDX + 1
                sbc     R0 + 2
                bcs     @last
                jsr     RETIDX          ; R0 = IDX (lists.s)
                bra     @set
@neg:           cmp     #$FF            ; a negative one: none
                beq     @last
                jsr     STRR0           ; SA, LEN = the string (a type
                jsr     IDXGE           ; error if it isn't one)
                bcs     @last
                jsr     STRCHAR         ; R0 = character IDX
@set:           jsr     R0TOR2          ; set the variable
                ldy     #8              ; (R1 = the name, the value
                jsr     PEEKY           ; whose last byte is 8 from the
                cmp     #TG_NAME        ; top; A = its tag; a value: there
                bne     @run            ; is none, for (coll))
                jsr     R0TOR1
                jsr     NAMEABS         ; (an address again: dicts.s)
                jsr     SETVAR
@run:           jsr     RUNBODY
                beq     @done           ; break
                jsr     GOTOTOP         ; back to the body's start
                bra     @iter
@last:          jsr     SKIPBODY
@done:          pla                     ; drop the body's address
                pla
                lda     #9              ; drop the name, the collection
                jsr     IFRUN           ; and the position, unless
                jmp     DROP            ; skipping (nothing was pushed)

; IDXGE: C set if IDX >= LEN (unsigned 16-bit).
IDXGE:          lda     IDX
                cmp     LEN
                lda     IDX + 1
                sbc     LEN + 1
                rts
