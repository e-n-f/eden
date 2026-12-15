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
                lda     #1              ; list each line back, for now
                sta     ECHO
                jsr     EMPTY           ; an empty heap
                lda     #<HEAPLO
                sta     HEAPNX
                lda     #>HEAPLO
                sta     HEAPNX + 1
                jsr     NEWDICT         ; and the global environment
                ldx     #R0
                ldy     #ENV
                jsr     MOVR
                jsr     CROUT
                lda     #<BANNER
                ldy     #>BANNER
                jsr     STROUT
                jsr     CROUT

; Warm start, and the prompt loop.
WARM:           cld
LOOP:           ldx     #$FF
                txs
                jsr     EMPTY
                stz     PARSING
                lda     #'>' | $80
                sta     PROMPT
                jsr     GETLN           ; X = length; ends with a return
                stx     INLEN
                stz     IN,x            ; end the line with a zero
@strip:         dex                     ; and clear the high bits
                bmi     @parse
                lda     IN,x
                and     #$7F
                sta     IN,x
                bra     @strip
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
@eval:          lda     #<CODEBUF
                sta     CODEP
                lda     #>CODEBUF
                sta     CODEP + 1
                jsr     NEXT
                jsr     LINE
                lda     QUIET
                bne     @quiet
                jsr     PRVAL
                jsr     CROUT
@quiet:         jmp     LOOP

; Empty the value stack.
EMPTY:          lda     #<VSTOP
                sta     VSP
                lda     #>VSTOP
                sta     VSP + 1
                rts

; Report error X and go back to the prompt.  A syntax error while parsing
; also shows where it was found.
ERROR:          cld
                phx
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
                lda     ERRTABL,x
                ldy     ERRTABH,x
                jsr     STROUT
                lda     #<ERRWORD
                ldy     #>ERRWORD
                jsr     STROUT
                jsr     CROUT
                jmp     LOOP

; Errors raised by the floating-point code.
FCERR:          ldx     #ERRFC
                jmp     ERROR
SYNERR:         ldx     #ERRSYN
                jmp     ERROR
TYPERR:         ldx     #ERRTYPE
                jmp     ERROR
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

; Print " A " where A is a character.
PRSPC:          pha
                lda     #' '
                jsr     PRCH
                pla
                jsr     PRCH
                lda     #' '
                jmp     PRCH

BANNER:         .byte   "NEW LANGUAGE, STEP 3", 0
ERRWORD:        .byte   " error", 0

ERRTABL:        .byte   <ESYN, <ETYPE, <EOV, <EDV0, <EFC, <EMEM, <ECPX, <ELONG
                .byte   <ERANGE, <EMETH, <EARGS, <EUNDEF, <EDUP
ERRTABH:        .byte   >ESYN, >ETYPE, >EOV, >EDV0, >EFC, >EMEM, >ECPX, >ELONG
                .byte   >ERANGE, >EMETH, >EARGS, >EUNDEF, >EDUP
ESYN:           .byte   "syntax", 0
ETYPE:          .byte   "type", 0
EOV:            .byte   "overflow", 0
EDV0:           .byte   "division by zero", 0
EFC:            .byte   "illegal quantity", 0
EMEM:           .byte   "out of memory", 0
ECPX:           .byte   "too complex", 0
ELONG:          .byte   "string too long", 0
ERANGE:         .byte   "bad index", 0
EMETH:          .byte   "unknown method", 0
EARGS:          .byte   "argument count", 0
EUNDEF:         .byte   "undefined name", 0
EDUP:           .byte   "duplicate name", 0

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
