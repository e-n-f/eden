; Expressions: one routine both checks and evaluates them, reading tokens
; with NEXT (docs/programs.md).  When SKIPN is nonzero it only checks: this
; is how a line is checked as it is typed, and how the side of && || ?:
; that isn't needed is passed over.  Otherwise the value ends up in R0.
; Values the evaluator holds on to while it works go on the value stack,
; never on the 6502 stack (docs/implementation.md), so that the collector
; can find them; the 6502 stack holds only return addresses, operator
; tokens, precedences and such small bookkeeping.
;
; The parser is precedence climbing: EXPR reads a unary expression, then
; as long as the next token is a binary operator at least as tight as
; its minimum precedence, it reads the right operand with a higher
; minimum and applies the operator.  UNARY handles - ! ~, POSTFIX a
; primary followed by [index], .name, .name(args) and (args), and
; assignments, and PRIMARY literals, (expr), functions and list and dict
; literals.
;
; Conventions used throughout:
; * IFRUN returns from its caller too when skipping, so a routine that
;   computes a value starts with "jsr IFRUN" after its tokens are read.
; * POSTFIX can leave a "reference" rather than a value (see dicts.s):
;   0, a value in R0; 1, a variable (R0 is its name, a TG_NAME value);
;   2, a key or index in R0, with the list, dict or string it is in on
;   the value stack.  FETCH turns a reference into its value, and STORE
;   assigns through one.
; * Tokens are read with NEXT, which returns the new current token in A
;   (and TOK), with TOKP pointing at its operands.

; PRECTAB: binary operator precedences (higher binds tighter), indexed by
; token - N_ADD, from N_ADD to N_OR.  The conditional operator (?:) is 1,
; and 2 is used to read a dict literal's key (just above ?:).
PRECTAB:        .byte   11, 11, 12, 12          ; + - * /
                .byte   7, 5, 6                 ; & | ^
                .byte   8, 8                    ; == !=
                .byte   9, 9, 9, 9              ; < > <= >=
                .byte   4, 3                    ; && ||

; EXPR: an expression whose operators all have precedence A or more, from
; the current token; R0 = its value (unless skipping).  The current token
; is then the first one after it.  EXPR1: any expression (precedence 1
; or more).  The minimum precedence stays on the 6502 stack ($0101,X
; after TSX in @loop) while the loop runs.
; KEYVAL: for a dict (A, the closing token, isn't T_RB) a key, which
; waits on the value stack, a ':' and the value; for a list just the
; value (EXPR1).  The key is read at precedence 2, above ?:, so that the
; ':' after it isn't taken as part of a ?:.  (BODY, stmt.s, too.)
KEYVAL:         cmp     #T_RB
                beq     EXPR1
                lda     #2              ; a dict's key (above ?:)
                jsr     EXPR
                jsr     PUSHV
                jsr     EXPCOL
EXPR1:          lda     #1
; HOT: 5% of the time in a counting loop, and 2% or more in every
; benchmark profiled.  Measure before making it slower
; (docs/implementation.md, "Speed").
EXPR:           pha                     ; the minimum precedence
                jsr     UNARY           ; the left operand
@loop:          lda     TOK             ; A = the next operator's
                cmp     #T_QUEST        ; precedence, if it is one
                bne     @bin
                lda     #1
                bra     @prec
; A binary operator is N_ADD to N_OR, below T_QUEST: so for one, the CMP
; left C clear, and SBC #N_ADD - 1 takes N_ADD.  Above T_QUEST (C set) it
; takes N_ADD - 1, which leaves A above N_LAST - N_ADD all the same.
                .assert N_LAST < T_QUEST && T_QUEST - (N_ADD - 1) > N_LAST - N_ADD, error, "EXPR's @bin"
@bin:           sbc     #N_ADD - 1
                cmp     #N_LAST - N_ADD + 1
                bcs     @done           ; not an operator: done
                tax
                lda     PRECTAB,x
@prec:          tsx
                cmp     $0101,x         ; below the minimum: done
                bcc     @done
                inc     a               ; the right operand binds tighter
                ldx     TOK             ; (left associative)
                cpx     #T_QUEST
                beq     @cond
                phx                     ; the operator
                pha                     ; and the right operand's precedence
                cpx     #N_AND
                bcs     @short          ; && or ||
                jsr     PUSHNX          ; the left operand
                pla
                jsr     EXPR            ; R0 = the right operand
                pla
                jsr     APPLY           ; R0 = left op right
                bra     @loop
@done:          pla
                rts

; c ? a : b (right associative: b is a whole expression, so a ?: in it
; belongs to it).  c, in R0, must be a boolean.  The side not chosen is
; only checked (SKIP1, through @side); when skipping, both are checked.
@cond:          jsr     NEXT            ; past the ?
                jsr     TRUTH
                pha
                jsr     @side           ; a, checked only if c is false
                jsr     EXPCOL
                pla
                eor     #C_FALSE ^ C_TRUE ; b, checked only if c is true
                jsr     @side
                bra     @loop

; a && b, a || b: b only if it is needed.  a must be a boolean (a type
; error otherwise, from TRUTH).  If b isn't needed, a (in R0) is the
; result and b is only checked; otherwise b, which must also be a
; boolean, is the result.  The 6502 stack has the operator under the
; right operand's precedence.
; b is needed if a is C_TRUE for N_AND or C_FALSE for N_OR: just when a
; EOR the operator is N_AND ^ C_TRUE.  When skipping, TRUTH gives C_TRUE
; without looking at R0, and either way b is only checked.
; The other two values of a EOR the operator are below that one, so the
; CMP leaves C set just when b is needed, and the PLA (of the right
; operand's precedence) can come before the branch.
                .assert N_AND ^ C_TRUE = N_OR ^ C_FALSE, error, "@short"
                .assert N_AND ^ C_FALSE < N_AND ^ C_TRUE && N_OR ^ C_TRUE < N_AND ^ C_TRUE, error, "@short"
@short:         jsr     NEXT            ; past the operator
                jsr     TRUTH           ; A = a: C_FALSE or C_TRUE
                tsx
                eor     $0102,x         ; the operator
                cmp     #N_AND ^ C_TRUE
                pla
                bcs     @right
                jsr     SKIPEXPR        ; a is the result
                bra     @op
@right:         jsr     EXPR            ; b is the result
                jsr     TRUTH           ; (a boolean)
@op:            pla                     ; (the operator)
                bra     @loop
; One side of a ?:: R0 = an expression (EXPR1), but if A is C_FALSE
; only check it (SKIP1, which follows).
                .assert C_FALSE = 1 && C_TRUE = 2, error, "@side"
@side:          lsr     a               ; (C set only for C_FALSE)
                bcc     EXPR1

; SKIPEXPR: an expression of precedence A (SKIP1: any), checked but not
; evaluated: SKIPN is raised around it, so R0 is left as it was.
SKIP1:          lda     #1
SKIPEXPR:       inc     SKIPN
                jsr     EXPR
                dec     SKIPN
                rts

; TRUTH: R0 must be a boolean: A is C_TRUE or C_FALSE (a type error if it
; isn't one).  When not evaluating, A is C_TRUE, and R0 isn't looked at.
; EXPRTR: first read an expression into R0 (EXPR1).
EXPRTR:         jsr     EXPR1
TRUTH:          lda     SKIPN
                bne     @skip
                jmp     BOOLR0
@skip:          lda     #C_TRUE
                rts

; IFRUN: return from the caller too, unless evaluating (SKIPN 0): the
; PLA PLA throws away the return address into the caller, so the RTS
; goes back to the caller's caller.  Keeps A, Y and C (X is changed).
; HOT: 3% of the time in a counting loop, and 1% or more in every
; benchmark profiled.  Measure before making it slower
; (docs/implementation.md, "Speed").
IFRUN:          ldx     SKIPN
                beq     @run
                pla
                pla
@run:           rts

; STARTV: R0, for (name in start, coll)'s start (FORIN, stmt.s), must be
; an integer, taken as 16 bits unsigned (so a negative one is past any
; end), unless skipping: a float or anything else is a type error.  Then
; it is pushed, as the loop's position (PUSHV, which follows).
STARTV:         jsr     IFRUN
                ldx     #R0
                jsr     INTX
; PUSHV: push R0 on the value stack, if evaluating.
PUSHV:          jsr     IFRUN
                jmp     PUSH

; APPLY: binary operator A (N_ADD to N_GE): the left operand on top of
; the value stack (popped), the right in R0.  The handler is called with
; the left operand in R0 and the right in R1, and X = its offset in
; OPTAB (OPBIT tells & | ^ apart by it); it leaves the result in R0.
; && and || never come here (EXPR's @short).
; HOT: 1.5% of the time in a counting loop (2% in a loop in a function).
; Measure before making it slower (docs/implementation.md, "Speed").
APPLY:          jsr     IFRUN
                asl     a               ; X = 2 * (A - N_ADD) (the ASL
                sbc     #N_ADD * 2 - 1  ; clears C: A is under $80)
                pha
                jsr     R0TOR1          ; R1 = the right operand
                jsr     POP             ; R0 = the left
                plx
                jmp     (OPTAB,x)

; OPTAB: the operator handlers (ops.s), indexed by 2 * (token - N_ADD).
OPTAB:          .word   OPADD, OPSUB, OPMUL, OPDIV, OPBIT, OPBIT
                .word   OPBIT, OPEQ, OPNE, OPLT, OPGT, OPLE, OPGE

; COMMAQ: if the current token is a comma, go on to the next one, with Z
; set.  Otherwise Z clear and nothing read.
COMMAQ:         lda     TOK
                cmp     #T_COMMA
                bne     @rts
                jsr     NEXT
                lda     #0
@rts:           rts

; UNARY: unary operators (- ! ~), then a primary expression and any
; [index], .name, .method(args) or (args) after it (POSTFIX).  The
; operand of a unary operator is itself a unary expression, so postfix
; operators bind tighter (-a[0] is -(a[0])), and unary ones tighter
; than any binary one.  The 6502 stack is checked here, as this is where
; expressions recurse.
; HOT: 2% of the time in a counting loop, and 1% or more in every
; benchmark profiled.  Measure before making it slower
; (docs/implementation.md, "Speed").
; The operator is told by the token less N_NOT: 0 for !, 1 for ~ and 3
; for -; anything else (2 is N_ADD) is no unary operator.  (POSTFIX
; reads TOK again.)
                .assert N_BNOT = N_NOT + 1 && N_SUB = N_NOT + 3, error, "UNARY"
UNARY:          jsr     STKCHK          ; leave room on the 6502 stack
                lda     TOK             ; (C set: STKCHK returns only
                sbc     #N_NOT          ; with it set, main.s)
                cmp     #N_SUB - N_NOT + 1
                bcs     POSTFIX
                cmp     #N_ADD - N_NOT
                beq     POSTFIX
                stz     STMTOK          ; -x = 1 is no assignment
                pha                     ; the operator, less N_NOT
                jsr     NEXT
                jsr     UNARY           ; R0 = the operand
                pla
                jsr     IFRUN
                lsr     a               ; 0 (!): C clear; 1 (~): C set and
                bcc     NOTR0           ; A 0; 3 (-): C set and A 1
                beq     BNOTR0
; NEGR0: R0 = -R0, as 0 - R0 (OPSUB: integers, floats, or a type error).
NEGR0:          jsr     R0TOR1          ; 0 - R0
                stz     R0
                stz     R0 + 1
                stz     R0 + 2
                jmp     OPSUB

; NOTR0: R0 = !R0.  R0 must be a boolean (TG_CONST, payload C_FALSE or
; C_TRUE): flipping the payload's two low bits swaps 1 and 2.
NOTR0:          jsr     BOOLR0
                eor     #C_FALSE ^ C_TRUE
                sta     R0 + 1
                rts

; BNOTR0: R0 = ~R0, as R0 ^ -1 (OPBIT, ops.s: an integer, or a type
; error), so ~5 is -6 and ~-1 is 0.
BNOTR0:         lda     #$FF            ; R1 = -1: all three bytes $FF
                sta     R1
                sta     R1 + 1
                sta     R1 + 2
                ldx     #(N_BXOR - N_ADD) * 2
                jmp     OPBIT

; ARGS: (args), at the '(': each argument is evaluated and pushed on the
; value stack, first first.  A = how many, plus 1 (the count includes
; the function or object under them, for CALL and DOMCALL).  A trailing
; comma is allowed.  The count is kept on the 6502 stack meanwhile.
ARGS:           jsr     NEXT
                lda     #1
                pha
@arg:           lda     TOK
                cmp     #T_RP
                beq     @close
                jsr     EXPR1
                jsr     PUSHV
                pla
                inc     a
                pha
                jsr     COMMAQ
                beq     @arg
@close:         jsr     EXPRP
                pla
                rts

; POSTFIX: a primary (or a variable's name), then any number of [index],
; .name, .name(args) and (args), then an assignment if one may come here.
; R0 = the value (unless skipping).
;
; The 6502 stack holds two bytes while it works: STMTOK as it was on
; entry ($0102,X after TSX), nonzero if what this starts may be assigned
; to (the start of a statement, or a for's init), and the kind of
; reference in R0 ($0101,X): 0, a value; 1, a variable, whose name is in
; R0; 2, a key or index in R0, with what it is in on the value stack.
; A reference is only made into a value (FETCH) when we know it isn't
; being assigned to.  STMTOK is cleared at once, so nothing inside
; (an index, the arguments) is taken as assignable.
;
; In a for's header, "name in" leaves the name on the value stack and
; returns with STMTOK set again, so that FOR knows to go to FORIN.
; HOT: 12% of the time in a counting loop, and 5% or more in every
; benchmark profiled.  Measure before making it slower
; (docs/implementation.md, "Speed").
POSTFIX:        lda     STMTOK          ; may this be assigned to?
                stz     STMTOK
                pha
                lda     TOK
                cmp     #T_NAME
                bne     @prim
                jsr     RESOLVE         ; a variable (parse time: its slot)
                jsr     NAMER0          ; R0 = the name
                jsr     NEXT
                lda     #1
                bra     @kind
@prim:          jsr     PRIMARY
                lda     #0
@kind:          pha                     ; what R0 is (FETCH)
@loop:          lda     TOK
                cmp     #T_LB
                beq     @sub
                cmp     #T_DOT
                beq     @sub
                cmp     #T_LP
                beq     @call
; No more postfix operators.  An assignment or in may follow only if
; this may be assigned to and R0 is a reference (kind 1 or 2).
                tsx
                lda     $0102,x         ; not at a statement's start
                beq     @fetch
                lda     $0101,x         ; a value, not a reference
                beq     @fetch
                lda     TOK
                cmp     #T_IN
                beq     @in
                cmp     #T_ASSIGN
                beq     @assign
; op= tokens are T_OPEQ + N_ADD to T_OPEQ + N_BXOR (+= to ^=), above
; T_ASSIGN, so C is set for them; a token below T_ASSIGN (C clear) is
; taken one further down, which leaves it out of that range all the same.
        .assert T_OPEQ + N_ADD > T_ASSIGN && 255 - (T_OPEQ + N_ADD) > N_BXOR - N_ADD, error, "POSTFIX's op="
                sbc     #T_OPEQ + N_ADD
                cmp     #N_BXOR - N_ADD + 1
                bcc     @assign
@fetch:         pla                     ; the kind
                jsr     FETCH           ; R0 = the value
                pla                     ; (STMTOK as it was)
                rts
; name in (a for's header): only for a variable (kind 1).
@in:            lda     $0101,x         ; for (name in …): push the name
                dec     a
                bne     @fetch
                pla
                pla
                inc     STMTOK          ; (and tell FOR)
                jmp     PUSHNAME        ; (as an offset: dicts.s)
; f(args): R0 = the function's value, pushed under the arguments, and
; CALL (funcs.s) leaves what it returns in R0.
@call:          pla                     ; f(args)
                jsr     FETCH
                jsr     PUSHV
                jsr     ARGS            ; A = the arguments + 1
                jsr     CALL
                bra     @value
; a[i], a.name and a.name(args): the value of a goes on the value stack.
@sub:           pla                     ; the value, on the value stack
                jsr     FETCH
                jsr     PUSHV
                ldx     TOK             ; [ or .
                phx
                jsr     NEXT            ; (A = TOK, for @dot)
                plx
                cpx     #T_DOT
                beq     @dot
                jsr     EXPR1           ; a[i]
                lda     #T_RB
                jsr     EXPECT
                bra     @key            ; R0 = i: a reference (kind 2)
; a.name: the name's place in the code (TOKP, its length byte, as an
; offset: the arguments may collect) is kept on the 6502 stack in case it
; is a method call; otherwise the name itself (as a TG_NAME value) is the
; key.
@dot:           cmp     #T_NAME         ; a.name, a.name(args)
                bne     EXSYN
                lda     TOKP            ; the name, in the code
                ldy     TOKP + 1
                jsr     SUBBASE
                phy
                pha
                jsr     NAMER0          ; R0 = the name, as the key
                jsr     NEXT
                cmp     #T_LP
                beq     @method
                pla
                pla
; The kind of what R0 now is (2: a key, 0: a value) goes on the 6502
; stack, and round again for more postfix operators.
@key:           lda     #2
                .byte   $2C             ; (skip the LDA)
@value:         lda     #0
                pha
                jmp     @loop
; a.name(args): the arguments go on the value stack above a, and
; DOMCALL (lists.s) finds the method by the name at MNAME (or calls the
; function in a dict's field).
@method:        jsr     ARGS            ; A = the arguments + 1
                tax                     ; (ADDBASE keeps X)
                pla                     ; MNAME = the name's address
                ply
                jsr     ADDBASE
                sta     MNAME
                sty     MNAME + 1
                txa
                jsr     DOMCALL
                bra     @value

; Assignment: = or op=, and the value.  R0 is a reference (kind 1 or 2
; at $0101,X).  The name or key is pushed; for op=, the current value is
; fetched and pushed too, as APPLY's left operand.  STORE (dicts.s) then
; pops the name or key (and what it is in) and stores R0.  An
; assignment prints nothing (QUIET), and isn't an expression: what
; follows the = is an ordinary expression, read with STMTOK clear, so
; a = b = 1 is a syntax error.
@assign:        lda     TOK             ; the =, or op=
                pha
                jsr     PUSHNX          ; the name or key
                jsr     NAMEOFS         ; (a name as an offset: dicts.s)
                tsx
                lda     $0101,x
                cmp     #T_ASSIGN
                beq     @rhs
                lda     SKIPN           ; op=: the value it has now
                bne     @rhs
                jsr     R0TOR1          ; R1 = the name or key
                tsx
                lda     $0102,x         ; the kind: 1, a variable
                dec     a
                beq     @var
                ldy     #5
                jsr     PEEKY           ; what it is in
                jsr     GETC
                bra     @old
@var:           jsr     GETVAR
@old:           jsr     PUSH            ; the current value
@rhs:           jsr     EXPR1           ; R0 = the right side
                pla
                cmp     #T_ASSIGN
                beq     @store
                and     #<~T_OPEQ       ; op= : the operator
                jsr     APPLY           ; R0 = current op right side
@store:         pla                     ; the kind
                jsr     STORE
                pla                     ; (STMTOK as it was)
                inc     QUIET
                rts

EXSYN:          jmp     SYNERR          ; (EXPECT's, POSTFIX's and PRIMARY's)

; EXPECT: the current token must be A (a syntax error otherwise): go on
; to the next.  EXPSEMI: a ';', EXPCOL: a ':', EXPRP: a ')'.  NEXTLP: go
; on to the next token, which must be a '(', and past it (for "if (" and
; "for (").
; The entry points share one EXPECT: each ".byte $2C" makes the LDA #
; that follows it the operand of a BIT absolute, so it is skipped.
; (Each $2C reads $xxA9, xx a token: not the I/O page.)
NEXTLP:         jsr     NEXT
                lda     #T_LP
                .byte   $2C             ; (each skips the next LDA)
EXPSEMI:        lda     #T_SEMI
                .byte   $2C
EXPCOL:         lda     #T_COLON
                .byte   $2C
EXPRP:          lda     #T_RP
; (Here, after EXSYN, so that the branch reaches it.)
EXPECT:         cmp     TOK
                bne     EXSYN
                jmp     NEXT

; DOFUNC: T_FUNC at TOKP, when running (from PRIMARY, which follows, so
; that it can branch here; the rest of the function code is in funcs.s): R0 = a new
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
                                        ; (listing.s, by LSAVES)
@val:           ldx     DOFTAB - F_ENV,y
                lda     0,x
                sta     (PTR1),y
                iny
                cpy     #FUNCSIZE
                bne     @val
@skip:          ldy     #2              ; skip the function (SKIPY,
                jmp     SKIPY           ; stmt.s: DOFUNC only runs as code
                                        ; does, so RDTOK is NEXT here)

; PRIMARY: a literal, a list or dict literal, a function, or a
; parenthesized expression; R0 = its value (unless skipping), and the
; current token is the one after it.  (A name is handled by POSTFIX.)
; HOT: 3% of the time in making garbage, and 1% or more in 11 of the 12
; benchmarks.  Measure before making it slower (docs/implementation.md,
; "Speed").
PRIMARY:        lda     TOK
                cmp     #T_LP
                beq     @paren
                cmp     #T_FUNC         ; (a function at run time: the
                beq     DOFUNC          ; parser made its ( T_FUNC)
                cmp     #T_LB
                beq     @coll
                cmp     #T_LBRACE
                beq     @coll
                dec     a               ; literals are N_INT to N_GR (one
                cmp     #N_GR           ; compare: T_EOF, 0, wraps round
                bcs     EXSYN           ; to $FF)
                inc     a
                ldx     SKIPN
                bne     @next
                jsr     @lit
@next:          jmp     NEXT
; ( while parsing: a function (FUNCDEF, funcs.s), if the text after it
; reads as names and commas (and spaces), then ), then =>.  This looks
; ahead in the text in IN from LEXP, not at tokens, so a function's
; parameters and its => must be on one row.  (Any letters and digits
; pass here, so (1) => passes too: FUNCDEF then checks that each
; parameter is a name.)  At run time a function's ( is already T_FUNC,
; so this is always an expression.
@paren:         lda     PARSING         ; (a, b) => …?
                beq     @expr
                ldy     LEXP
@par:           lda     IN,y            ; names, commas and spaces
                iny
                cmp     #' '
                beq     @par
                cmp     #','
                beq     @par
                cmp     #')'
                beq     @close
                jsr     ISALNUM
                bcc     @par
                bra     @expr           ; anything else: not one
@close:         lda     IN,y            ; then ), spaces and =>
                iny
                cmp     #' '
                beq     @close
                cmp     #'='
                bne     @expr
                lda     IN,y
                cmp     #'>'
                bne     @expr
                jmp     FUNCDEF
@expr:          jsr     NEXT
                jsr     EXPR1
                jmp     EXPRP
; [a, b, …] or {k: v, …}: A is the opening token, and the closing one
; (one more) is kept on the 6502 stack ($0101,X after TSX).  An empty
; list or dict goes on the value stack, and each item is added to it as
; it comes (ADDITEM); at the end it is popped into R0.  An item may also be a for (LFOR, stmt.s), which adds
; an item on each pass.  A dict's key is read at precedence 2, above
; ?:, so that the ':' after it isn't taken for part of a ?:.  A trailing
; comma is allowed.  When skipping, nothing is made or pushed.
                .assert T_RB = T_LB + 1 && T_RBRACE = T_LBRACE + 1, error, "@coll"
@coll:          inc     a               ; the closing token
                pha
                jsr     NEXT
                pla
                pha
                ldx     SKIPN
                bne     @item
; A list or a dict with no items (NEWOBJ, lists.s): its tag from the
; closing token's bit 3, 0 for ] and 1 for }, as bit 4 of TG_LIST.
        .assert T_RB & 8 = 0 && T_RBRACE & 8 = 8 && TG_LIST & $10 = 0 && TG_DICT = TG_LIST | $10, error, "@coll's tag"
                and     #8
                asl     a
                ora     #TG_LIST
                jsr     NEWOBJ
                jsr     PUSH
@item:          tsx
                lda     $0101,x         ; A = the closing token
                cmp     TOK             ; (at it: the end)
                beq     @end
                ldy     TOK
                cpy     #T_FOR          ; a for
                bne     @nofor
                jsr     LFOR
                bra     @more
@nofor:         jsr     KEYVAL          ; key: value, or a value
                pla
                pha
                jsr     ADDITEM         ; (dicts.s; A = the closing token)
@more:          jsr     COMMAQ
                beq     @item
@end:           pla
                jsr     EXPECT          ; past the closing token
                jsr     IFRUN
                bra     POP             ; R0 = the list or dict
; A literal's value, for its token A (N_INT to N_GR): keywords from EKW,
; numbers and strings from the token's operands (TOKP points at them).
@lit:           cmp     #N_TRUE         ; keywords
                bcs     EKW
                cmp     #N_FLOAT
                bcc     EINT            ; (N_HEX, below N_FLOAT, is unused)
                beq     EFLOAT          ; (N_STR: into ESTR)
                .assert N_STR = N_FLOAT + 1 && N_TRUE = N_STR + 1, error, "@lit"

; ESTR: N_STR's operands are the length and the characters (escapes
; already decoded): R0 = that string (MKSTR: inline if short, otherwise
; copied to the heap).
ESTR:           jsr     ESTRVIEW
                jmp     MKSTR

; EKW: R0 = the constant for a keyword literal token (A, N_TRUE to
; N_GR): true, false, null, and the packages (con, hw, to, math, os, gr).
; XOR with N_NULL ^ C_NULL maps N_TRUE to C_TRUE, N_FALSE to C_FALSE,
; N_NULL to C_NULL and the packages to C_CON...C_GR ($0F down to $0A),
; all TG_CONST values.  ENULL: R0 = null.  ECONST: R0 = the TG_CONST
; value with payload A.  The ".byte $2C" skips ENULL's LDA (a BIT of
; $00A9).  (R0TAG: R0's tag = A, and its high byte 0, for CHR1, lists.s.)
EKW:            eor     #N_NULL ^ C_NULL ; true, false, null, packages
                .byte   $2C             ; (skip the LDA)
ENULL:          lda     #C_NULL
ECONST:         sta     R0 + 1
                lda     #TG_CONST
R0TAG:          sta     R0
                stz     R0 + 2
                rts

; EINT: N_INT's operands are the integer, low byte then high (0-65535).
EINT:           ldy     #1
                lda     (TOKP),y
                tax
                lda     (TOKP)
                jmp     SETINT

; EFLOAT: N_FLOAT's operands are a packed 4-byte float (fp.s): load it
; into the FAC and make it a value (a heap float).
EFLOAT:         lda     TOKP
                ldy     TOKP + 1
                jsr     MOVFM
                jmp     FAC2VAL

; ESTRVIEW: SA, SAL = the string literal at TOKP, as a view: SA points
; at its characters (TOKP + 1), SAL is its length (at TOKP).  The lister
; uses it too (LSTR, listing.s).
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
