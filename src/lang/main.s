; Startup, the prompt, errors and output.

; Cold start: set up zero page and the Reset vector, then the prompt.
COLD:           cld
                ldx     #$FF
                txs
                lda     #<WARM          ; Reset comes back to the prompt
                sta     SOFTEV
                lda     #>WARM
                sta     SOFTEV + 1
                eor     #$A5
                sta     PWREDUP
                stz     SAVCSW + 1      ; (to.str isn't capturing output)
                stz     ERUN            ; (nor is the editor running)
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
                stz     LMEAS
                lsr     EDITF           ; ($42 for an entry from Ctrl-E)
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
                lda     #0              ; too, which can only stay where
                jsr     COLLECT         ; they are while code runs
@prompt:        jsr     EGETLN          ; edit an entry (edit.s), then
; check it as it is tokenized into CODEBUF, then evaluate it from the
; tokens.  PARSING is $81 for an entry from the editor.
                ldx     #1
                stx     SKIPN
                sta     PARSING
                lda     #<CODEBUF
                sta     CODEW
                lda     #>CODEBUF
                sta     CODEW + 1
                stz     LEXP
                lda     #T_SEMI         ; (as at the start of a statement)
                sta     LASTT
                jsr     NEXT
                beq     LOOP            ; nothing on the line
                jsr     LINE
                stz     PARSING
                stz     SKIPN
                ldy     #L_LEN + 1      ; what let may set again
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
                lda     EDITF
                cmp     #$42
                bne     @print
                jmp     EPRE            ; (edit.s)
@print:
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

; Report error X and go back to the prompt (or to the editor: EDERR).  A
; syntax error while parsing also shows where it was found.
ERROR:          cld
                sta     CLRCXROM        ; (a math handler may have been
                                        ; running from the $Cxxx ROM)
                phx
                jsr     OUTRST          ; (to.str may have been printing)
                lda     CH
                beq     @col0
                jsr     CROUT
@col0:          lda     PARSING
                beq     @msg
                ldx     TOKS            ; the prompt is column 0
                inx
@sp:            jsr     PRSP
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
                jmp     EDERR

; Leave room on the 6502 stack for the operators, ERROR and the firmware
; (as at least $40 free at the call), or a "too complex" error.
STKCHK:         tsx
                cpx     #$40 - 2        ; (with this call's return address)
                bcc     CPXERR
                rts

; Errors raised by the floating-point code.
; (Each $2C skips the next LDX, as a BIT of an address in pages 0-12.)
FCERR:          ldx     #ERRFC
                .byte   $2C
SYNERR:         ldx     #ERRSYN
                .byte   $2C
TYPERR:         ldx     #ERRTYPE
                .byte   $2C
CPXERR:         ldx     #ERRCPX
                .byte   $2C
LONGERR:        ldx     #ERRLONG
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

; Copy R0 to R2 or R1 (in LANG for room).
                .assert R1 < $C0, error, "BIT of I/O" ; (the $2C)
R0TOR2:         ldy     #R2
                .byte   $2C             ; (skip the LDY)
R0TOR1:         ldy     #R1
                ldx     #R0
                jmp     MOVR

; Print character A (high bit clear), or (PRSP) a space.
PRSP:           lda     #' '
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

