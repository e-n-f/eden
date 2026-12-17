; Startup, the prompt, errors and output.

; Cold start: set up zero page and the Reset vector, then the prompt.
; The .system file (src/system) starts at COLDOS, having put its own
; tables' addresses in PKGRAM, and H2LO and VSTOPH below and above its memory.
COLD:           ldx     #PKGEND - PKGTABS - 1
@pkg:           lda     PKGTABS,x
                sta     PKGRAM,x
                dex
                bpl     @pkg
COLDOS:         cld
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
                lda     H2LO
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
                stz     BBASE
                stz     SDEPTH
                stz     LISTV + 1       ; (not in a list's for)
                stz     FBASE           ; (the entry's names start at 0)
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
                ldx     #<CODEBUF
                stx     CODEW
                ldx     #>CODEBUF
                stx     CODEW + 1
                ldx     #T_SEMI         ; (as at the start of a statement)
                jsr     PSTART
                beq     LOOP            ; nothing on the line
                jsr     LINE
                ldy     #L_LEN + 1      ; what let may set again
                lda     (ENV + 1),y
                sta     LETBASE
                iny
                lda     (ENV + 1),y
                sta     LETBASE + 1
                jsr     PEND
                jsr     PENV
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

; Parse (PARSING = A) to code at CODEW, which is to run from CODEP: the
; first token, as if after token X (LASTT: whether a { starts a block).
PSTART:         sta     PARSING
                stx     LASTT
                lda     #1
                sta     SKIPN
                lda     CODEW
                sta     CODEP
                lda     CODEW + 1
                sta     CODEP + 1
                jmp     NEXT

; If the entry just parsed has locals (lets in its blocks, NNAMES of
; them), an environment for them, as a call makes (funcs.s): FENV.  Its
; parent and slots are 0 until set.
PENV:           lda     NNAMES
                beq     @rts
                sta     T0
                asl     a
                adc     T0
                adc     #E_SLOTS
                sta     T0
                stz     T1
                lda     #TG_BLK
                jsr     ALLOCH
                jsr     SETR0
                ldx     #R0
                ldy     #FENV
                jmp     MOVR
@rts:           rts

; Run the code just parsed, from CODEP to CODEW: where it is, or, if it
; makes a function, from a copy in the heap, which a closure can point
; into.  Read the first token.
PEND:           stz     PARSING
                stz     SKIPN
CODERUN:        lda     CODEP
                sta     CODEBLK
                lda     CODEP + 1
                sta     CODEBLK + 1
                lda     HASFN
                beq     @rts
                lda     CODEW           ; its length + HDRLEN + 1 (MOVE
                sec                     ; copies one byte more)
                sbc     CODEP
                tax
                lda     CODEW + 1
                sbc     CODEP + 1
                sta     T1
                txa
                adc     #HDRLEN         ; (C set: + 1)
                sta     T0
                bcc     @1
                inc     T1
@1:             lda     #TG_BYTES       ; (the collector uses A1)
                jsr     ALLOCH
                ldx     #3
@a:             lda     CODEP,x         ; A1, A2 = CODEP, CODEW
                sta     A1L,x
                dex
                bpl     @a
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
@rts:           jmp     NEXT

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

        .segment "LANGM1"               ; (for room)
; Empty the value stack.
EMPTY:          stz     VSP
                stz     FRAMEV          ; (no calls)
                lda     VSTOPH
                sta     VSP + 1
                sta     FRAMEV + 1
                rts
        .segment "LANG"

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
@col0:          bit     PARSING         ; (not for to.val's string)
                bpl     @msg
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
                MSG     "undeclared name"
                MSG     "duplicate name"
                .byte   " error", $0D | $80  ; (and a Return)
                MSG     "EDEN"

