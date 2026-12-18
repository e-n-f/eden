; Dicts, variables and assignment.

; ---------------------------------------------------------------------------
; Dicts (docs/values.md): a header, the number of values in the entries
; block (two for each entry: the key, then the value), the entries block,
; the index (always null for now: dicts are searched in order) and the
; parent.  The count and the block are where a list has its length and
; block, so LISTINFO, APPEND and the rest work on dicts too.

; R0 = a new, empty dict.
NEWDICT:        lda     #TG_DICT
                ldx     #DICTSIZE
; R0 = a new list or dict: type A, X bytes, no values, and null in the
; rest of its fields.  OBJ points at it too.
NEWOBJ:         stx     T0
                stz     T1
                jsr     ALLOCH
                pha
                ldy     #HDRLEN
@init:          lda     DICTINIT - HDRLEN,y
                sta     (PTR1),y
                iny
                cpy     T0
                bcc     @init
                lda     PTR1
                sta     OBJ
                lda     PTR1 + 1
                sta     OBJ + 1
                pla
                jmp     SETR0

DICTINIT:       .byte   0, 0, 0                 ; no values
                .byte   TG_CONST, C_NULL, 0     ; no block
                .byte   TG_CONST, C_NULL, 0     ; no index
                .byte   TG_CONST, C_NULL, 0     ; no parent

; Find key R1 in the dict at OBJ (LEN values), or (LFIND) the value R1 in
; the list at OBJ.  C set if it is there, with IDX its position.  Uses R0
; and T3.  (RFIND: the dict in R0.)
RFIND:          jsr     LISTINFO
DFIND:          lda     #2              ; (keys are every other value)
                .byte   $2C             ; (skip the LDA)
LFIND:          lda     #1
                sta     T3
                stz     IDX
                stz     IDX + 1
@loop:          jsr     IDXGE
                bcs     @no
                jsr     GETELEM
                jsr     EQUAL
                beq     @yes
                lda     IDX
                clc
                adc     T3
                sta     IDX
                bcc     @loop
                inc     IDX + 1
                bra     @loop
@no:            clc
                rts
@yes:           sec
DFRTS:          rts

; Set key R1 to R2 in the dict at OBJ (RDSET: the dict in R0), adding it
; if it isn't there.  If R2 is null, remove the key instead (if it is
; there).
RDSET:          jsr     LISTINFO
DSET:           jsr     DFIND
                lda     R2              ; (C is kept)
                eor     #TG_CONST
                ora     R2 + 1          ; (C_NULL = 0)
                bne     @set
                bcc     DFRTS
                jmp     DDEL
@set:           bcs     SETVAL
; Add key R1 with value R2 at the end of the dict at OBJ.  A name becomes
; a string.
DADD:           jsr     R1TOR0
                lda     R0
                cmp     #TG_NAME
                bne     @key
                jsr     VIEWR0
                jsr     MKSTR
@key:           jsr     APPEND
                jsr     R2TOR0
                jmp     APPEND

        .segment "LANG"
; Remove the entry (key IDX) from the dict at OBJ (LEN values): move the
; LEN - 2 - IDX values after it down over it.
DDEL:           lda     LEN             ; two fewer
                sec
                sbc     #2
                sta     LEN
                bcs     @1
                dec     LEN + 1
@1:             jsr     SETLEN
                lda     IDX + 1
                pha
                lda     IDX
                pha
                sec
                lda     LEN
                sbc     IDX
                sta     IDX
                lda     LEN + 1
                sbc     IDX + 1
                sta     IDX + 1
                jsr     TIMES3V         ; SAL = 3 * the count
                pla
                sta     IDX
                pla
                sta     IDX + 1
                jsr     ELEMAT          ; PTR2 = the key
                lda     PTR2
                clc
                adc     #6
                sta     SA
                lda     PTR2 + 1
                adc     #0
                sta     SA + 1
                jmp     COPYV0

        .segment "LANG2"
; Set the variable named R1 to R2.
SETVAR:         jsr     LOCAL
                bcc     SETP2
                jsr     GLOBAL
; Element IDX + 1 (the value after key IDX), or IDX, of the list or dict
; at OBJ = R2.
SETVAL:         inc     IDX
SETELEM:        jsr     ELEMAT
; Store R2 at PTR2.
SETP2:          ldy     #2
@copy:          lda     R2,y
                sta     (PTR2),y
                dey
                bpl     @copy
                rts

; Find the variable named R1, in the environment and its parents: OBJ, LEN
; and IDX as for DFIND.  An error if there is none.
LOOKUP:         jsr     ENVTOR0
@dict:          jsr     RFIND
                bcs     @found
                ldy     #D_PARENT
                lda     (OBJ),y
                cmp     #TG_DICT
                bne     @undef
                sta     R0
                iny
                lda     (OBJ),y
                sta     R0 + 1
                iny
                lda     (OBJ),y
                sta     R0 + 2
                bra     @dict
@found:         rts
@undef:         jsr     R1TOR0          ; say which name, on a row of
                jsr     PRRAW           ; its own before the message
                ldx     #ERRUNDEF
                jmp     ERROR

; Add R0 to the list on top of the value stack (A is T_RB), or set the key
; on top of the value stack to R0 in the dict under it.
ADDITEM:        jsr     IFRUN
                pha
                jsr     R0TOR2          ; R2 = the value
                pla
                cmp     #T_RB
                beq     @list
                jsr     POP
                jsr     R0TOR1          ; R1 = the key
                jsr     PEEK
                jmp     RDSET
@list:          jsr     PEEK
; Add R2 to the list in R0.
ADDLIST:        jsr     LISTINFO
                jsr     R2TOR0
                jmp     APPEND

; ---------------------------------------------------------------------------
; References.  POSTFIX (expr.s) leaves one of these in R0, and A says
; which: 0, a value; 1, the name of a variable; 2, a key or index, with
; the dict, list or string it is in on the value stack.

; R0 = the name at TOKP, as a TG_NAME value.  It points 3 bytes before
; the length, so it looks like a short string's header to VIEW.
NAMER0:         jsr     IFRUN           ; (not when skipping: R0 may
                lda     #TG_NAME        ; be the result)
                sta     R0
                lda     TOKP
                sec
                sbc     #HDRLEN
                sta     R0 + 1
                lda     TOKP + 1
                sbc     #0
                sta     R0 + 2
                rts

; Make reference A into a value in R0.
FETCH:          jsr     IFRUN
                cmp     #1
                bcc     GDONE
                pha
                jsr     R0TOR1          ; R1 = the name or key
                pla
                cmp     #1
                beq     GETVAR
                jsr     POP             ; R0 = what it is in
; R0 = element R1 of R0, a list, string or dict.  A key that a dict
; doesn't have gives null.
GETC:           lda     R0
                cmp     #TG_DICT
                beq     @dict
                jmp     DOINDEX
@dict:          jsr     RFIND
                bcs     GETNEXT
                jmp     ENULL
; R0 = the variable named R1.
GETVAR:         jsr     LOCAL
                bcs     @global
                jmp     GETP2
@global:        jsr     GLOBAL
GETNEXT:        inc     IDX             ; the value after the key
                jmp     GETELEM
GDONE:          rts

; Store R0 through reference A (1 or 2).  The name or key is on top of
; the value stack, with what it is in under it.
STORE:          jsr     IFRUN
                pha
                jsr     POPREF
                pla
                cmp     #1
                beq     @var
                jsr     POP             ; R0 = what it is in
                lda     R0
                cmp     #TG_DICT
                bne     @list
                jmp     RDSET
@list:          cmp     #TG_LIST        ; (strings can't be changed)
                bne     @type
                jsr     LIDXR1
                jmp     SETELEM
@var:           jmp     SETVAR
@type:          jmp     TYPERR

; R2 = R0 (the value), and R1 = the name or key, from the value stack.
POPREF:         jsr     R0TOR2
                jsr     POP
                jmp     R0TOR1

; let name = value: name on the value stack, the value in R0.  The name
; mustn't be declared already, unless by this line, which a loop may run
; more than once.
DOLET:          jsr     IFRUN
                jsr     POPREF
                jsr     LOCAL           ; a local: just set it
                bcs     @global
                jmp     SETP2
@global:        jsr     ENVTOR0
                jsr     RFIND
                bcs     @dup
                jmp     DADD
@dup:           lda     IDX             ; added by this line (in a loop):
                cmp     LETBASE         ; set it again
                lda     IDX + 1
                sbc     LETBASE + 1
                bcc     @err
                jmp     SETVAL
@err:
DUPERR:         ldx     #ERRDUP
                jmp     ERROR
