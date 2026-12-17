; The built-in packages (docs/syntax.md): con, hw, to and math.  A package name
; is a keyword whose value is a constant, and its functions are found the
; way methods are (DOMCALL, lists.s), in the package's own table.  So
; con.print(x) is a method call on the constant con.

GETLN1  = $FD6F                         ; GETLN without the prompt
SAVCSW  = $0348                         ; CSW while to.str captures output
CAPN    = $034A                         ; how much it has captured
RNDS    = $034B                         ; math.rnd's state (2 bytes)
RNDL    = $4E                           ; counted by the Monitor's KEYIN

        .segment "LANG"             ; (the tables and con, for room)

; The tables: name length, name, fewest and most arguments, handler.
CONTAB:         .byte   5, "print", 0, 255
                .word   CPRINT
                .byte   5, "write", 0, 255
                .word   CWRITE
                .byte   5, "input", 0, 1
                .word   CINPUT
                .byte   0
HWTAB:          .byte   4, "peek", 1, 1
                .word   HPEEK
                .byte   4, "poke", 2, 2
                .word   HPOKE
                .byte   4, "call", 1, 1
                .word   HCALL
                .byte   0
TOTAB:          .byte   3, "str", 1, 1
                .word   TSTR
                .byte   3, "num", 1, 1
                .word   TNUM
                .byte   3, "chr", 1, 1
                .word   TCHR
                .byte   4, "code", 1, 1
                .word   TCODE
                .byte   3, "val", 1, 1
                .word   TVAL
                .byte   0

MATHTAB:        .byte   3, "abs", 1, 1
                .word   MABS
                .byte   5, "floor", 1, 1
                .word   MFLOOR
                .byte   4, "ceil", 1, 1
                .word   MCEIL
                .byte   3, "rnd", 0, 1
                .word   MRND
                .byte   4, "sqrt", 1, 1
                .word   MSQRT
                .byte   0

; ---------------------------------------------------------------------------
; math

; The next state of math.rnd's generator, in RNDS and A (the high byte).
RNDNEXT:        lda     RNDS
                ora     RNDS + 1
                bne     @next
                lda     RNDL
                ora     #1
                sta     RNDS
                lda     RNDL + 1
                sta     RNDS + 1
@next:          lda     RNDS + 1
                lsr     a
                lda     RNDS
                ror     a
                eor     RNDS + 1
                sta     RNDS + 1
                ror     a
                eor     RNDS
                sta     RNDS
                eor     RNDS + 1
                sta     RNDS + 1
                rts

; ---------------------------------------------------------------------------
; dict


; ---------------------------------------------------------------------------
; con

; con.write(a, b, …): strings as they are, anything else as the prompt
; would print it.  Gives null.
CWRITE:         lda     #0
@loop:          cmp     NARGS
                beq     @done
                pha
                jsr     ARGR0
                jsr     PRRAW
                pla
                inc     a
                bra     @loop
@done:          jmp     ENULL

; con.input(prompt): a line typed at the keyboard, as a string.
CINPUT:         lda     NARGS
                beq     @read
                jsr     ARG0R0
                jsr     PRRAW
@read:          jsr     GETLN1
                jsr     STRIP
                stx     SAL             ; (X: the length)
                stz     SAL + 1
INSTR:          stz     SA              ; R0 = the string in IN
                lda     #>IN
                sta     SA + 1
                jmp     MKSTR

; Print R0, a string as it is or another value as PRVAL does.
PRRAW:          jsr     R0STR
                bcc     @str
                jmp     PRVAL
@str:           jsr     GETCH0
                bcs     @rts
                jsr     PRCH
                bra     @str
@rts:           rts

        .segment "LANG2"

PKGTABS:        .word   MATHTAB, TOTAB, HWTAB, CONTAB   ; C_MATH …
                .assert C_TO = C_MATH + 1 && C_CON = C_MATH + 3, error, "PKGTABS order"

; ---------------------------------------------------------------------------
; to

; to.str(x): x as the prompt would print it.  A string is itself.
; R0 = the first argument, with SA and LEN if it is a string (C clear).
TSTR:           jsr     ARG0R0
                lda     CSW             ; print into IN
                sta     SAVCSW
                lda     CSW + 1
                sta     SAVCSW + 1
                lda     #<CAPT
                sta     CSW
                lda     #>CAPT
                sta     CSW + 1
                stz     CAPN
                jsr     PRVAL
                jsr     OUTRST
                lda     CAPN
                sta     SAL
                stz     SAL + 1
                jmp     INSTR

; Output while to.str captures it (from COUT): keeps X and Y.
CAPT:           phx
                ldx     CAPN
                inx
                beq     @long
                stx     CAPN
                pha
                and     #$7F
                sta     IN - 1,x
                pla
                plx
                rts
@long:          jmp     LONGERR

; Put output back where it was, if to.str was capturing it (and an error
; may have stopped it).
OUTRST:         lda     SAVCSW + 1
                beq     @rts
                sta     CSW + 1
                lda     SAVCSW
                sta     CSW
                stz     SAVCSW + 1
@rts:           rts

; The next row for the lexer: the entry's (ENEXTL), or to.val's string's,
; up to a return.  C clear at the end.
NEXTL:          bit     PARSING
                bvs     NEXTLS
                jmp     ENEXTL
NEXTLS:         ldy     #0
                ldx     #<(VSRC - SA)   ; (GETCH's view X)
@c:             jsr     GETCH
                bcs     @end
                cmp     #$0D
                beq     @row            ; (C set)
                sta     IN,y
                iny
                bne     @c
                jmp     LONGERR
@end:           cpy     #1              ; (C clear if nothing is left)
@row:           lda     #0
                sta     IN,y
                stz     LEXP
                rts

; to.val(s): the value of the expression written in s, which may take
; several rows (each ending with a return), as to.str writes them.  It is
; parsed at the end of the code (CODEW) and run there, as an entry is, but
; with every name global.  PARSING is $40 while it is parsed: no ^ under
; an error, and the rows come from s (NEXTL), not the editor.
TVAL:           jsr     STRARG0
                ldx     #3              ; the rest of it: VSRC, VLEN
@src:           lda     SA,x
                sta     VSRC,x
                dex
                bpl     @src
                ldx     #VALEND - VALTAB - 1
@save:          ldy     VALTAB,x        ; save what the caller still needs
                lda     a:0,y
                pha
                dex
                bpl     @save
                stz     HASFN
                jsr     NEXTLS          ; its first row
                lda     #$40            ; (X is no token: a { is a dict's)
                jsr     PSTART
                jsr     @expr
                jsr     PEND
                jsr     @expr
                ldx     #0
@rest:          ldy     VALTAB,x
                pla
                sta     a:0,y
                inx
                cpx     #VALEND - VALTAB
                bne     @rest
                rts
@expr:          jsr     EXPR1           ; one expression, then the end
                lda     #T_EOF
                jmp     EXPECT

FCERR1:         jmp     FCERR

; The first argument, which must be a string, in R0, and its view SA.
STRARG0:        jsr     ARG0R0
                jsr     R0STR
                bcs     TYPERR1
                rts
TYPERR1:        jmp     TYPERR

; to.num(s): the number written in s, or null if it isn't one.
TNUM:           jsr     STRARG0
                ldx     SAL
                beq     @null
                lda     SAL + 1
                bne     @null
                stz     IN,x            ; copy it to IN, with a zero
                txa
                tay
@copy:          dey
                lda     (SA),y
                sta     IN,y
                tya
                bne     @copy
                ldy     #0
                jsr     FIN
                lda     IN,y            ; all of it?
                bne     @null
                jmp     FAC2VAL
@null:          jmp     ENULL

; to.code(s): the code of the first character of s ("" is an error).
TCODE:          jsr     STRARG0
                jsr     GETCH0
                bcs     FCERR1
                ldx     #0
                jmp     SETINT

; ---------------------------------------------------------------------------
; hw

; hw.peek(address): the byte there.
HPEEK:          jsr     ARGINT0
                lda     (R1 + 1)
                ldx     #0
                jmp     SETINT

; hw.poke(address, byte).  Gives null.
HPOKE:          lda     #1
                jsr     ARGINT
                lda     R1 + 2
                bne     FCERR1
                lda     R1 + 1
                pha
                jsr     ARGINT0
                pla
                sta     (R1 + 1)
                jmp     ENULL

        .segment "LANG"                 ; (for room)
; hw.call(address): JSR there.  Gives null.
HCALL:          jsr     ARGINT0
                jsr     @go
                jmp     ENULL
@go:            jmp     (R1 + 1)
        .segment "LANG2"


; math.sqrt(x), by Newton's method: g = (g + x / g) / 2, five times,
; starting from x with its exponent halved.
MSQRT:          jsr     NUMARG
                lda     M1
                bpl     @pos
                jmp     FCERR
@pos:           lda     X1
                beq     @rts            ; (0)
                ldx     #TMPF           ; x
                jsr     MOVMFZ
                lda     X1
                clc
                adc     #$80
                ror     a
                sta     X1
                lda     #5
@loop:          pha
                ldx     #TMPF2          ; g
                jsr     MOVMFZ
                lda     #TMPF
                jsr     LOADZ
                jsr     DIVIDE          ; x / g
                lda     #TMPF2
                jsr     LOADZ
                jsr     WFADD           ; + g
                dec     X1              ; / 2
                pla
                dec     a
                bne     @loop
                jmp     FAC2VAL
@rts:           rts

; ---------------------------------------------------------------------------
; math, in the internal $Cxxx ROM (DOMCALL switches it in for handlers
; below $D000; ERROR switches it out).

        .segment "LANGCX"

; to.chr(code): the 1-character string.  (Here for room.)
TCHR:           jsr     ARGINT0
                lda     R1 + 2
                beq     @ok
                jmp     FCERR
@ok:            lda     R1 + 1
                jmp     CHR1

; math.abs(x)
MABS:           jsr     NUMARG
                lda     M1
                bpl     @rts
                jmp     NEGR0
@rts:           rts


        .segment "LANGC8"

; math.ceil(x): -floor(-x).
MCEIL:          jsr     NUMARG
                jsr     NEGR0
                jsr     FLOOR
                jmp     NEGR0

; math.floor(x)
MFLOOR:         jsr     NUMARG
; R0 = floor(R0), a number.
FLOOR:          lda     R0
                cmp     #TG_FLOAT
                bne     MRTS            ; (an integer)
                jsr     R0TOR1
                ldx     #R0
                jsr     VAL2FAC
                lda     M1
                php
                jsr     TRUNC
                jsr     FAC2VAL         ; R0 = trunc(x)
                plp
                bpl     MRTS
                jsr     EQUAL           ; negative and not whole: one less
                beq     MRTS
                stz     R1              ; R0 - 1
                lda     #1
                sta     R1 + 1
                stz     R1 + 2
                jmp     OPSUB
MRTS:           rts

; math.rnd(): a float from 0 to 1; math.rnd(n): a whole number from 0 to
; n - 1.  A 16-bit xorshift, seeded from the Monitor's keyboard count.
MRND:           jsr     RNDNEXT
                stz     IV              ; / 65536
                sta     IV + 2
                lda     RNDS
                sta     IV + 1
                ldx     #IV
                jsr     INT2FAC
                lda     X1
                sec
                sbc     #16
                sta     X1
                jsr     FAC2VAL
                lda     NARGS
                beq     MRTS
                jsr     GETARG0
                jsr     OPMUL
                bra     FLOOR


        .segment "LANG2"

; ---------------------------------------------------------------------------
; In the Monitor's free blocks (lang.cfg), and back.

        .segment "LANGM1"

; Forget raw pointers into objects, which would keep them from being
; collected (gc.s): none is used from one statement to the next.
FORGET:         stz     OBJ + 1
                stz     SA + 1
                stz     SB + 1
                rts

; COUT while the lister measures.
LCOUNT:         inc     LCOL
                rts

; Call the method or package handler at MH, switching in the internal
; $Cxxx ROM if it is there (math).
MCALL:          lda     MH + 1
                cmp     #$D0
                bcs     @direct
                lda     RDCXROM
                pha
                sta     SETCXROM
                jsr     @direct
                pla
                bmi     @in
                sta     CLRCXROM
@in:            rts
@direct:        jmp     (MH)

; The first argument, which must be a number, in R0 and the FAC.
NUMARG:         jsr     ARG0R0
                ldx     #R0
                jmp     VAL2FAC

; R0 = argument A (ARG0R0: the first).
ARG0R0:         lda     #0
ARGR0:          jsr     GETARG
                jmp     R1TOR0

        .segment "LANGM2"

; R1 = argument A (ARGINT0: the first), as an unsigned 16-bit integer.
ARGINT0:        lda     #0
ARGINT:         jsr     GETARG
                ldx     #R1
                jmp     INTX

        .segment "LANGM3"

; con.print(a, b, …): each value as con.write does, then a return.
CPRINT:         jsr     CWRITE
                jmp     CROUT

        .segment "LANG2"
