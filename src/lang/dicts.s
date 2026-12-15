; Dicts, variables and assignment.

; ---------------------------------------------------------------------------
; Dicts (docs/values.md): a header, the number of values in the entries
; block (two for each entry: the key, then the value), the entries block,
; the index (always null for now: dicts are searched in order) and the
; parent.  The count and the block are where a list has its length and
; block, so LISTINFO, APPEND and the rest work on dicts too.

; R0 = a new, empty dict.
NEWDICT:        lda     #DICTSIZE
                sta     T0
                stz     T1
                lda     #TG_DICT
                jsr     ALLOCH
                ldy     #DICTSIZE - 1
@init:          lda     DICTINIT - HDRLEN,y
                sta     (PTR1),y
                dey
                cpy     #HDRLEN
                bcs     @init
                lda     #TG_DICT
                jmp     SETR0

DICTINIT:       .byte   0, 0, 0                 ; no values
                .byte   TG_CONST, C_NULL, 0     ; no entries block
                .byte   TG_CONST, C_NULL, 0     ; no index
                .byte   TG_CONST, C_NULL, 0     ; no parent

; Find key R1 in the dict at OBJ (LEN values).  C set if it is there, with
; IDX the key's position.  Uses R0.
DFIND:          stz     IDX
                stz     IDX + 1
@loop:          lda     IDX
                cmp     LEN
                lda     IDX + 1
                sbc     LEN + 1
                bcs     @no
                jsr     GETELEM
                jsr     EQUAL
                beq     @yes
                inc     IDX
                inc     IDX             ; (IDX is even)
                bne     @loop
                inc     IDX + 1
                bra     @loop
@no:            clc
                rts
@yes:           sec
                rts

; Set key R1 to R2 in the dict at OBJ, adding it if it isn't there.
DSET:           jsr     DFIND
                bcs     SETVAL
; Add key R1 with value R2 at the end of the dict at OBJ.  A name becomes
; a string.
DADD:           ldx     #R1
                ldy     #R0
                jsr     MOVR
                lda     R0
                cmp     #TG_NAME
                bne     @key
                ldx     #R0
                ldy     #0
                jsr     VIEW
                jsr     MKSTR
@key:           jsr     APPEND
                ldx     #R2
                ldy     #R0
                jsr     MOVR
                jmp     APPEND

; Element IDX + 1 (the value after key IDX), or IDX, of the list or dict
; at OBJ = R2.
SETVAL:         inc     IDX
SETELEM:        jsr     ELEMAT
                ldy     #2
@copy:          lda     R2,y
                sta     (PTR2),y
                dey
                bpl     @copy
                rts

; Find the variable named R1, in the environment and its parents: OBJ, LEN
; and IDX as for DFIND.  An error if there is none.
LOOKUP:         ldx     #ENV
                ldy     #R0
                jsr     MOVR
@dict:          jsr     LISTINFO
                jsr     DFIND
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
@undef:         ldx     #ERRUNDEF
                jmp     ERROR

; {k: v, …}: a new dict from the A values (keys and values in turn) on the
; value stack.  A later key replaces an earlier one that is the same.
DODICT:         sta     IDX
                stz     IDX + 1
                jsr     TIMES3          ; PTR2 = their size
                jsr     NEWDICT
                jsr     PUSH            ; the dict goes on top
                lda     VSP             ; the first key: just below the
                clc                     ; values
                adc     PTR2
                sta     START
                lda     VSP + 1
                adc     PTR2 + 1
                sta     START + 1
                lda     START           ; and where the stack will end
                clc
                adc     #3
                sta     DST
                lda     START + 1
                adc     #0
                sta     DST + 1
@pair:          lda     START           ; up to the dict
                cmp     VSP
                bne     @add
                lda     START + 1
                cmp     VSP + 1
                beq     @done
@add:           ldx     #R1
                jsr     @next           ; R1 = key
                ldx     #R2
                jsr     @next           ; R2 = value
                jsr     PEEK
                jsr     LISTINFO
                jsr     DSET
                bra     @pair
@done:          jsr     PEEK
                lda     DST
                sta     VSP
                lda     DST + 1
                sta     VSP + 1
                rts
; The register at X = the value at START, and START moves to the next.
@next:          ldy     #0
@copy:          lda     (START),y
                sta     0,x
                inx
                iny
                cpy     #3
                bne     @copy
                lda     START
                sec
                sbc     #3
                sta     START
                bcs     @1
                dec     START + 1
@1:             rts

; ---------------------------------------------------------------------------
; References.  POSTFIX (expr.s) leaves one of these in R0, and A says
; which: 0, a value; 1, the name of a variable; 2, a key or index, with
; the dict, list or string it is in on the value stack.

; R0 = the name at TOKP, as a TG_NAME value.  It points 3 bytes before
; the length, so it looks like a short string's header to VIEW.
NAMER0:         lda     #TG_NAME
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
FETCH:          ldx     SKIPN
                bne     GDONE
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
@dict:          jsr     LISTINFO
                jsr     DFIND
                bcs     GETNEXT
                jmp     ENULL
; R0 = the variable named R1.
GETVAR:         jsr     LOOKUP
GETNEXT:        inc     IDX             ; the value after the key
                jmp     GETELEM
GDONE:          rts

; Store R0 through reference A (1 or 2).  The name or key is on top of
; the value stack, with what it is in under it.
STORE:          ldx     SKIPN
                bne     GDONE
                pha
                ldx     #R0             ; R2 = the value
                ldy     #R2
                jsr     MOVR
                jsr     POP             ; R1 = the name or key
                jsr     R0TOR1
                pla
                cmp     #1
                beq     @var
                jsr     POP             ; R0 = what it is in
                lda     R0
                cmp     #TG_DICT
                bne     @list
                jsr     LISTINFO
                jmp     DSET
@list:          cmp     #TG_LIST        ; (strings can't be changed)
                bne     @type
                jsr     LISTINFO
                ldx     #R1
                jsr     NORMIDX
                jmp     SETELEM
@var:           jsr     LOOKUP
                jmp     SETVAL
@type:          jmp     TYPERR

; let name = value: name on the value stack, the value in R0.
DOLET:          ldx     #R0
                ldy     #R2
                jsr     MOVR
                jsr     POP
                jsr     R0TOR1
                ldx     #ENV
                ldy     #R0
                jsr     MOVR
                jsr     LISTINFO
                jsr     DFIND
                bcs     @dup
                jmp     DADD
@dup:           ldx     #ERRDUP
                jmp     ERROR
