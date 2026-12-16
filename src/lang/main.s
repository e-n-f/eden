; Startup, the prompt, errors and output.

; Cold start: set up zero page and the Reset vector, then the prompt.
COLD:           cld
                ldx     #$FF
                txs
                ldx     #CHRIMGEND - CHRIMG - 1
@copy:          lda     CHRIMG,x        ; CHRGET and the RND seed
                sta     CHRGET,x
                dex
                bpl     @copy
                lda     #<WARM          ; Reset comes back to the prompt
                sta     SOFTEV
                lda     #>WARM
                sta     SOFTEV + 1
                eor     #$A5
                sta     PWREDUP
                stz     SAVCSW + 1      ; (to.str isn't capturing output)
                lda     #1              ; list each line back, for now
                sta     ECHO
                jsr     EMPTY           ; an empty heap
                lda     #<HEAPLO
                sta     HEAPNX
                sta     HEAPNX2
                lda     #>HEAPLO
                sta     HEAPNX + 1
                lda     #>HIRES
                sta     HEAPNX2 + 1
                jsr     NEWDICT         ; and the global environment
                ldx     #R0
                ldy     #ENV
                jsr     MOVR
                jsr     CROUT
                ldx     #MSGBANNER
                jsr     PRMSG
                jsr     CROUT

; Warm start, and the prompt loop.
WARM:           cld
LOOP:           ldx     #$FF
                txs
                jsr     EMPTY
                stz     PARSING
                stz     LOOPD
                stz     LOOPF
                stz     NNAMES
                stz     FDEPTH
                stz     HASFN
                lda     #TG_CONST       ; at the prompt, not in a function
                sta     FENV
                stz     FENV + 1
                stz     FENV + 2
                stz     R0              ; nothing is kept from the last
                stz     R1              ; line but variables
                stz     R2
                jsr     FORGET
                lda     GCFLAG          ; collected while running the last
                beq     @prompt         ; line: again, moving code blocks
                stz     GCFLAG          ; too, which can only stay where
                lda     #0              ; they are while code runs
                jsr     COLLECT
@prompt:        lda     #'>' | $80
                sta     PROMPT
                jsr     GETLN           ; X = length; ends with a return
                jsr     STRIP
; Check the line as it is tokenized into CODEBUF, then list it back, then
; evaluate it from the tokens.
@parse:         lda     #<CODEBUF
                sta     CODEW
                lda     #>CODEBUF
                sta     CODEW + 1
                stz     LEXP
                lda     #1
                sta     PARSING
                sta     SKIPN
                jsr     NEXT
                lda     TOK
                beq     LOOP            ; nothing on the line
                jsr     LINE
                stz     PARSING
                stz     SKIPN
                lda     ECHO
                beq     @eval
                jsr     LISTCODE
                jsr     CROUT
@eval:          ldy     #L_LEN + 1      ; what let may set again
                lda     (ENV + 1),y
                sta     LETBASE
                iny
                lda     (ENV + 1),y
                sta     LETBASE + 1
                lda     #<CODEBUF
                sta     CODEP
                sta     CODEBLK
                lda     #>CODEBUF
                sta     CODEP + 1
                sta     CODEBLK + 1
                lda     HASFN           ; a line that makes a function runs
                beq     @run            ; from a copy in the heap, which
                lda     CODEW           ; the function can point into
                sec
                sbc     #<(CODEBUF - HDRLEN - 1)
                sta     T0
                lda     CODEW + 1
                sbc     #>(CODEBUF - HDRLEN - 1)
                sta     T1
                lda     #TG_BYTES
                jsr     ALLOCH
                lda     #<CODEBUF
                sta     A1L
                lda     #>CODEBUF
                sta     A1L + 1
                lda     CODEW
                sta     A2L
                lda     CODEW + 1
                sta     A2L + 1
                lda     PTR1
                sta     CODEBLK
                clc
                adc     #HDRLEN
                sta     A4L
                sta     CODEP
                lda     PTR1 + 1
                sta     CODEBLK + 1
                adc     #0
                sta     A4L + 1
                sta     CODEP + 1
                ldy     #0
                jsr     MOVE
@run:           jsr     NEXT
                jsr     LINE
                lda     QUIET
                bne     @quiet
                lda     R0              ; null isn't printed either
                eor     #TG_CONST
                ora     R0 + 1
                beq     @quiet
                jsr     PRVAL
                jsr     CROUT
@quiet:         jmp     LOOP

; Forget raw pointers into objects, which would keep them from being
; collected (gc.s): none is used from one statement to the next.
FORGET:         stz     OBJ + 1
                stz     SA + 1
                stz     SB + 1
                rts

; End the line GETLN read (X long) with a zero, and clear the high bits.
; Keeps X.
STRIP:          stz     IN,x
                phx
@loop:          lda     IN,x
                and     #$7F
                sta     IN,x
                dex
                cpx     #$FF            ; (lines can be over 128)
                bne     @loop
                plx
                rts

; Empty the value stack.
EMPTY:          lda     #<VSTOP
                sta     VSP
                sta     FRAMEV          ; (no calls)
                lda     #>VSTOP
                sta     VSP + 1
                sta     FRAMEV + 1
                rts

; Report error X and go back to the prompt.  A syntax error while parsing
; also shows where it was found.
ERROR:          cld
                phx
                jsr     OUTRST          ; (to.str may have been printing)
                lda     CH
                beq     @col0
                jsr     CROUT
@col0:          lda     PARSING
                beq     @msg
                ldx     TOKS            ; the prompt is column 0
                inx
@sp:            lda     #' '
                jsr     PRCH
                dex
                bne     @sp
                lda     #'^'
                jsr     PRCH
                jsr     CROUT
@msg:           lda     #'?'
                jsr     PRCH
                plx
                jsr     PRMSG
                ldx     #MSGERROR
                jsr     PRMSG
                jsr     CROUT
                jmp     LOOP

; Errors raised by the floating-point code.
; (Each $2C skips the next LDX, as a BIT of an address in pages 0-12.)
FCERR:          ldx     #ERRFC
                .byte   $2C
SYNERR:         ldx     #ERRSYN
                .byte   $2C
TYPERR:         ldx     #ERRTYPE
                .byte   $2C
CPXERR:         ldx     #ERRCPX
                jmp     ERROR

; Print the zero-terminated string at A (low), Y (high).
STROUT:         sta     PTR2
                sty     PTR2 + 1
                ldy     #0
@loop:          lda     (PTR2),y
                beq     @done
                jsr     PRCH
                iny
                bne     @loop
@done:          rts

; Print character A (high bit clear).
PRCH:           ora     #$80
                jmp     COUT

; Print message X of MSGS.
PRMSG:          ldy     #0
@skip:          dex
                bmi     @print
@find:          lda     MSGS,y
                iny
                asl     a
                bcc     @find
                bra     @skip
@print:         lda     MSGS,y
                pha
                jsr     PRCH
                iny
                pla
                bpl     @print
                rts

; The messages, each with the high bit set on its last character: the
; errors (in the order of their numbers in lang.s), then these.
MSGERROR = ERRDUP + 1
MSGBANNER = ERRDUP + 2

.macro MSG s
        .repeat .strlen(s) - 1, i
                .byte   .strat(s, i)
        .endrepeat
                .byte   .strat(s, .strlen(s) - 1) | $80
.endmacro

MSGS:           MSG     "syntax"
                MSG     "type"
                MSG     "overflow"
                MSG     "division by zero"
                MSG     "illegal quantity"
                MSG     "out of memory"
                MSG     "too complex"
                MSG     "string too long"
                MSG     "bad index"
                MSG     "unknown method"
                MSG     "argument count"
                MSG     "undefined name"
                MSG     "duplicate name"
                MSG     " error"
                MSG     "NEW LANGUAGE, STEP 8"

; CHRGET and the initial random number seed, copied to $B1-$CD.
CHRIMG:         inc     CHRGET + 7
                bne     CHRIMG + 6
                inc     CHRGET + 8
                lda     $EA60           ; TXTPTR
                cmp     #':'
                bcs     CHRIMG + 23
                cmp     #$FF            ; (Applesoft's skips spaces here)
                beq     CHRIMG
                sec
                sbc     #'0'
                sec
                sbc     #$100 - '0'
                rts
                .byte   $80, $4F, $C7, $52, $58
CHRIMGEND:
