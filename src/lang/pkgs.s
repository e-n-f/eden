; The built-in packages (docs/syntax.md): con, hw, to and dict.  A package name
; is a keyword whose value is a constant, and its functions are found the
; way methods are (DOMCALL, lists.s), in the package's own table.  So
; con.print(x) is a method call on the constant con.

GETLN1  = $FD6F                         ; GETLN without the prompt
CSW     = $36                           ; the output routine
SAVCSW  = $0348                         ; CSW while to.str captures output
CAPN    = $034A                         ; how much it has captured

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
                .byte   3, "int", 1, 1
                .word   TINT
                .byte   3, "chr", 1, 1
                .word   TCHR
                .byte   4, "code", 1, 1
                .word   TCODE
                .byte   0
DICTTAB:        .byte   4, "keys", 1, 1
                .word   DKEYS
                .byte   3, "has", 2, 2
                .word   DHAS
                .byte   6, "remove", 2, 2
                .word   DREMOVE
                .byte   5, "count", 1, 1
                .word   DCOUNT
                .byte   0

; ---------------------------------------------------------------------------
; dict

; The first argument, which must be a dict, in R0 (with OBJ and LEN), and
; the second, if there is one, in R1.
DARGS:          lda     #0
                jsr     ARGR0
                lda     R0
                cmp     #TG_DICT
                beq     @ok
                jmp     TYPERR
@ok:            jsr     LISTINFO
                lda     NARGS
                lsr     a
                beq     @rts
                lda     #1
                jmp     GETARG
@rts:           rts

; dict.count(d): the number of keys.
DCOUNT:         jsr     DARGS
                lda     LEN + 1
                lsr     a
                tax
                lda     LEN
                ror     a
                jmp     SETINT

; dict.has(d, k): whether d has the key k.
DHAS:           jsr     DARGS
                jsr     DFIND
                bcs     @yes
                jmp     FALSE
@yes:           jmp     TRUE

; dict.remove(d, k): the value of key k, which is removed from d; null if
; d doesn't have it.
DREMOVE:        jsr     DARGS
                jsr     DFIND
                bcs     @found
                jmp     ENULL
@found:         inc     IDX             ; R0 = the value (IDX is even)
                jsr     GETELEM
                dec     IDX
                lda     LEN             ; two fewer
                sec
                sbc     #2
                sta     LEN
                bcs     @1
                dec     LEN + 1
@1:             jsr     SETLEN
                lda     IDX + 1         ; move the LEN - IDX values after
                pha                     ; the entry down over it
                lda     IDX
                pha
                sec
                lda     LEN
                sbc     IDX
                sta     IDX
                lda     LEN + 1
                sbc     IDX + 1
                sta     IDX + 1
                jsr     TIMES3
                lda     PTR2
                sta     SAL
                lda     PTR2 + 1
                sta     SAL + 1
                pla
                sta     IDX
                pla
                sta     IDX + 1
                jsr     ELEMAT
                lda     PTR2
                clc
                adc     #6
                sta     SA
                lda     PTR2 + 1
                adc     #0
                sta     SA + 1
                ldx     #0
                jmp     COPYV

; dict.keys(d): a new list of d's keys.
DKEYS:          jsr     DARGS
                lda     LEN + 1
                lsr     a
                sta     CNT + 1
                lda     LEN
                ror     a
                sta     CNT
                jsr     NEWLIST         ; (which may move d)
                lda     CNT
                ora     CNT + 1
                beq     @rts
                ldx     #R0
                ldy     #R2
                jsr     MOVR
                lda     PTR1            ; (NEWLIST: the new block)
                sta     SB
                lda     PTR1 + 1
                sta     SB + 1
                lda     #0              ; d again
                jsr     ARGR0
                lda     R0 + 1
                sta     OBJ
                lda     R0 + 2
                sta     OBJ + 1
                jsr     BLKPTR
@key:           ldy     #HDRLEN         ; copy a key
@copy:          lda     (PTR1),y
                sta     (SB),y
                iny
                cpy     #HDRLEN + 3
                bne     @copy
                lda     SB
                clc
                adc     #3
                sta     SB
                bcc     @2
                inc     SB + 1
@2:             lda     PTR1
                clc
                adc     #6
                sta     PTR1
                bcc     @3
                inc     PTR1 + 1
@3:             lda     CNT
                bne     @4
                dec     CNT + 1
@4:             dec     CNT
                lda     CNT
                ora     CNT + 1
                bne     @key
                ldx     #R2
                ldy     #R0
                jmp     MOVR
@rts:           rts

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
                lda     #0
                jsr     ARGR0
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
@str:           ldx     #0
                jsr     GETCH
                bcs     @rts
                jsr     PRCH
                bra     @str
@rts:           rts

        .segment "LANG2"

PKGTABS:        .word   DICTTAB, TOTAB, HWTAB, CONTAB  ; C_DICT … C_CON

; ---------------------------------------------------------------------------
; to

; to.str(x): x as the prompt would print it.  A string is itself.
TSTR:           lda     #0
                jsr     ARGR0
                jsr     R0STR
                bcc     @rts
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
@rts:           rts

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
@long:          ldx     #ERRLONG
                jmp     ERROR

; Put output back where it was, if to.str was capturing it (and an error
; may have stopped it).
OUTRST:         lda     SAVCSW + 1
                beq     @rts
                sta     CSW + 1
                lda     SAVCSW
                sta     CSW
                stz     SAVCSW + 1
@rts:           rts

; to.int(x): x rounded towards zero; an error if that doesn't fit.
TINT:           jsr     GETARG0
                lda     R1
                jsr     ISNUM
                bcs     TYPERR1
                ldx     #R1
                jsr     VAL2FAC
                jsr     TRUNC
                jsr     FACINT
                bcc     FCERR1
                ldx     #IV
                ldy     #R0
                jmp     MOVR

; to.chr(code): the 1-character string.
TCHR:           jsr     ARGINT0
                lda     R1 + 2
                bne     FCERR1
                lda     R1 + 1
                jmp     CHR1

FCERR1:         jmp     FCERR
TYPERR1:        jmp     TYPERR

; to.num(s): the number written in s, or null if it isn't one.
TNUM:           lda     #0
                jsr     ARGR0
                jsr     R0STR
                bcs     TYPERR1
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
TCODE:          lda     #0
                jsr     ARGR0
                jsr     R0STR
                bcs     TYPERR1
                ldx     #0
                jsr     GETCH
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

; hw.call(address): JSR there.  Gives null.
HCALL:          jsr     ARGINT0
                jsr     @go
                jmp     ENULL
@go:            jmp     (R1 + 1)


; ---------------------------------------------------------------------------
; In the Monitor's free blocks (lang.cfg), and back.

        .segment "LANGM1"

; R0 = argument A.
ARGR0:          jsr     GETARG
                ldx     #R1
                ldy     #R0
                jmp     MOVR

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
