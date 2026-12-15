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

; Add R0 to the list on top of the value stack (A is T_RB), or set the key
; on top of the value stack to R0 in the dict under it.
ADDITEM:        jsr     IFRUN
                pha
                ldx     #R0
                ldy     #R2
                jsr     MOVR            ; R2 = the value
                pla
                cmp     #T_RB
                beq     @list
                jsr     POP
                jsr     R0TOR1          ; R1 = the key
                jsr     PEEK
                jsr     LISTINFO
                jmp     DSET
@list:          jsr     PEEK
                jsr     LISTINFO
                ldx     #R2
                ldy     #R0
                jsr     MOVR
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
@dict:          jsr     LISTINFO
                jsr     DFIND
                bcs     GETNEXT
                jmp     ENULL
; R0 = the variable named R1.
GETVAR:         jsr     LOCAL
                bcs     @global
                ldy     #2
@copy:          lda     (PTR2),y
                sta     R0,y
                dey
                bpl     @copy
                rts
@global:        jsr     LOOKUP
GETNEXT:        inc     IDX             ; the value after the key
                jmp     GETELEM
GDONE:          rts

; Set the variable named R1 to R2.
SETVAR:         jsr     LOCAL
                bcc     SETP2
                jsr     LOOKUP
                jmp     SETVAL
SETP2:          ldy     #2              ; (local: PTR2 points at it)
@copy:          lda     R2,y
                sta     (PTR2),y
                dey
                bpl     @copy
                rts

; Store R0 through reference A (1 or 2).  The name or key is on top of
; the value stack, with what it is in under it.
STORE:          jsr     IFRUN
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
@var:           jmp     SETVAR
@type:          jmp     TYPERR

; let name = value: name on the value stack, the value in R0.  The name
; mustn't be declared already, unless by this line, which a loop may run
; more than once.
DOLET:          jsr     IFRUN
                ldx     #R0
                ldy     #R2
                jsr     MOVR
                jsr     POP
                jsr     R0TOR1
                jsr     LOCAL           ; a local: just set it
                bcc     SETP2
                ldx     #ENV
                ldy     #R0
                jsr     MOVR
                jsr     LISTINFO
                jsr     DFIND
                bcs     @dup
                jmp     DADD
@dup:           lda     IDX             ; added by this line (in a loop):
                cmp     LETBASE         ; set it again
                lda     IDX + 1
                sbc     LETBASE + 1
                bcc     @err
                jmp     SETVAL
@err:           ldx     #ERRDUP
                jmp     ERROR
