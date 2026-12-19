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
@bin:           sec                     ; a binary operator is N_ADD to
                sbc     #N_ADD          ; N_OR
                cmp     #N_LAST - N_ADD + 1
                bcs     @done           ; not an operator: done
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
; only checked (SKIP1); when skipping, both are checked.
@cond:          pla                     ; (the operator and precedence
                pla                     ; aren't needed)
                jsr     NEXT            ; past the ?
                jsr     TRUTH
                cmp     #C_TRUE
                bne     @else
                jsr     EXPR1           ; true: R0 = a, then check b
                jsr     EXPCOL
                jsr     SKIP1
                bra     @loop
@else:          jsr     SKIP1           ; false: check a, then R0 = b
                jsr     EXPCOL
                jsr     EXPR1
                bra     @loop

; a && b, a || b: b only if it is needed.  a must be a boolean (a type
; error otherwise, from NEEDB).  If b isn't needed, a (in R0) is the
; result and b is only checked; otherwise b, which must also be a
; boolean, is the result.  The 6502 stack has the operator under the
; right operand's precedence.
@short:         jsr     NEXT            ; past the operator (and see NEEDB)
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
                jsr     TRUTH           ; (a boolean)
                bra     @loop

; NEEDB: whether a && b or a || b needs b, with a in R0 and the operator
; in A: Z set if so.  Always, when not evaluating (so b is checked).
; Otherwise a must be a boolean (BOOLR0), and T0 is what a must be for b
; to be needed: 255 - op + N_OR + 2 is $02 = C_TRUE for N_AND and
; $01 = C_FALSE for N_OR.
; (The CLC matters: C is whatever the NEXT at @short left, which at run
; time is from RDTOK's compares, and depends on the token b starts with.)
NEEDB:          ldy     SKIPN
                bne     @yes
                eor     #$FF            ; && needs true,
                clc                     ; || needs false
                adc     #N_OR + 2
                sta     T0
                jsr     BOOLR0          ; A = a: C_FALSE or C_TRUE
                cmp     T0
                rts
@yes:           lda     #0
                rts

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
                asl     a               ; X = 2 * (A - N_ADD)
                sec
                sbc     #N_ADD * 2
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
EXPECT:         cmp     TOK
                bne     @syn
                jmp     NEXT
@syn:           jmp     SYNERR

; UNARY: unary operators (- ! ~), then a primary expression and any
; [index], .name, .method(args) or (args) after it (POSTFIX).  The
; operand of a unary operator is itself a unary expression, so postfix
; operators bind tighter (-a[0] is -(a[0])), and unary ones tighter
; than any binary one.  The 6502 stack is checked here, as this is where
; expressions recurse.
; HOT: 2% of the time in a counting loop, and 1% or more in every
; benchmark profiled.  Measure before making it slower
; (docs/implementation.md, "Speed").
UNARY:          jsr     STKCHK          ; leave room on the 6502 stack
                lda     TOK
                cmp     #N_SUB
                beq     @unary
                cmp     #N_NOT
                beq     @unary
                cmp     #N_BNOT
                bne     POSTFIX
@unary:         stz     STMTOK          ; -x = 1 is no assignment
                pha                     ; the operator
                jsr     NEXT
                jsr     UNARY           ; R0 = the operand
                pla
                jsr     IFRUN
                cmp     #N_NOT
                beq     NOTR0
                cmp     #N_BNOT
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
; op= tokens are T_OPEQ + N_ADD to T_OPEQ + N_BXOR (+= to ^=).
                sec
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
                lda     TOK             ; [ or .
                pha
                jsr     NEXT
                pla
                cmp     #T_DOT
                beq     @dot
                jsr     EXPR1           ; a[i]
                lda     #T_RB
                jsr     EXPECT
                bra     @key            ; R0 = i: a reference (kind 2)
; a.name: the name's place in the code (TOKP, its length byte, as an
; offset: the arguments may collect) is kept on the 6502 stack in case it
; is a method call; otherwise the name itself (as a TG_NAME value) is the
; key.
@dot:           lda     TOK             ; a.name, a.name(args)
                cmp     #T_NAME
                bne     @syn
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
@syn:           jmp     SYNERR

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
                lda     $0102,x         ; the kind
                cmp     #1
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

; EKW: R0 = the constant for a keyword literal token (TOK, N_TRUE to
; N_GR): true, false, null, and the packages (con, hw, to, math, os, gr).
; XOR with N_NULL ^ C_NULL maps N_TRUE to C_TRUE, N_FALSE to C_FALSE,
; N_NULL to C_NULL and the packages to C_CON...C_GR ($0F down to $0A),
; all TG_CONST values.  ENULL: R0 = null.  ECONST: R0 = the TG_CONST
; value with payload A.  The ".byte $2C" skips ENULL's LDA (a BIT of
; $00A9).
EKW:            lda     TOK             ; true, false, null, packages
                eor     #N_NULL ^ C_NULL
                .byte   $2C             ; (skip the LDA)
ENULL:          lda     #C_NULL
ECONST:         sta     R0 + 1
                lda     #TG_CONST
                sta     R0
                stz     R0 + 2
                rts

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
                bne     @nofn           ; parser made its ( T_FUNC)
                jmp     DOFUNC
@nofn:
                cmp     #T_LB
                beq     @list
                cmp     #T_LBRACE
                beq     @dict
                cmp     #N_LITEND       ; literals are N_INT to N_GR
                bcs     @syn
                cmp     #N_INT
                bcc     @syn
                ldx     SKIPN
                bne     @next
                jsr     @lit
@next:          jmp     NEXT
; A literal's value: keywords from EKW; numbers and strings from the
; token's operands, through LITTAB (indexed by 2 * token; N_INT is 1, so
; the table starts 2 bytes on).
@lit:           cmp     #N_TRUE         ; keywords
                bcs     EKW
                asl     a
                tax
                jmp     (LITTAB - 2,x)
@syn:           jmp     SYNERR
; ( while parsing: a function, if the text after it reads as names and
; commas, then ) and => (ISARROW, funcs.s).  At run time a function's (
; is already T_FUNC, so this is always an expression.
@paren:         lda     PARSING         ; (a, b) => …?
                beq     @expr
                jsr     ISARROW
                bcs     @expr
                jmp     FUNCDEF
@expr:          jsr     NEXT
                jsr     EXPR1
                jmp     EXPRP
@list:          lda     #T_RB
                bra     @coll
@dict:          lda     #T_RBRACE
; [a, b, …] or {k: v, …}: A is the closing token, kept on the 6502 stack
; ($0101,X after TSX).  An empty list or dict goes on the value stack,
; and each item is added to it as it comes (ADDITEM); at the end it is
; popped into R0.  An item may also be a for (LFOR, stmt.s), which adds
; an item on each pass.  A dict's key is read at precedence 2, above
; ?:, so that the ':' after it isn't taken for part of a ?:.  A trailing
; comma is allowed.  When skipping, nothing is made or pushed.
@coll:          pha
                jsr     NEXT
                pla
                pha
                ldx     SKIPN
                bne     @item
                cmp     #T_RB
                bne     @newd
                stz     CNT             ; a list with no elements
                stz     CNT + 1
                jsr     NEWLIST
                bra     @push
@newd:          jsr     NEWDICT
@push:          jsr     PUSH
@item:          tsx
                lda     TOK
                cmp     $0101,x         ; the closing token: the end
                beq     @end
                cmp     #T_FOR          ; a for
                bne     @nofor
                lda     $0101,x
                jsr     LFOR
                bra     @more
@nofor:         lda     $0101,x
                jsr     KEYVAL          ; key: value, or a value
                pla
                pha
                jsr     ADDITEM         ; (dicts.s; A = the closing token)
@more:          jsr     COMMAQ
                beq     @item
@end:           pla
                jsr     EXPECT          ; past the closing token
                jsr     IFRUN
                bra     POP             ; R0 = the list or dict

; LITTAB: how to make each literal's value, by token (N_INT to N_STR), at
; @lit in PRIMARY.  TOKP points at their operands.
LITTAB:         .word   EINT, EINT, EFLOAT, ESTR ; (N_HEX is unused)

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

        .segment "LANG"                 ; (for room)
; ESTR: N_STR's operands are the length and the characters (escapes
; already decoded): R0 = that string (MKSTR: inline if short, otherwise
; copied to the heap).
ESTR:           jsr     ESTRVIEW
                jmp     MKSTR
        .segment "LANG2"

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
