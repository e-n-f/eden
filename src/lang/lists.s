; Lists, indexing, and the methods of lists and strings.

; ---------------------------------------------------------------------------
; Lists (docs/values.md): a header, the length, and a block of values that
; is replaced by one twice the size when it fills up.

; R0 is a list: OBJ points at it, LEN is its length.
LISTINFO:       lda     R0 + 1
                sta     OBJ
                lda     R0 + 2
                sta     OBJ + 1
                ldy     #L_LEN + 1
                lda     (OBJ),y
                sta     LEN
                iny
                lda     (OBJ),y
                sta     LEN + 1
                rts

; R0 = the list at OBJ.
LISTR0:         lda     #TG_LIST
                sta     R0
                lda     OBJ
                sta     R0 + 1
                lda     OBJ + 1
                sta     R0 + 2
                rts

; Write LEN as the length of the list at OBJ.
SETLEN:         ldy     #L_LEN + 1
                lda     LEN
                sta     (OBJ),y
                iny
                lda     LEN + 1
                sta     (OBJ),y
                rts

; PTR2 = 3 * IDX.
TIMES3:         lda     IDX
                asl     a
                sta     PTR2
                lda     IDX + 1
                rol     a
                sta     PTR2 + 1
                lda     PTR2
                clc
                adc     IDX
                sta     PTR2
                lda     PTR2 + 1
                adc     IDX + 1
                sta     PTR2 + 1
                rts

; PTR1 = the block of the list at OBJ.
BLKPTR:         ldy     #L_BLK + 1
                lda     (OBJ),y
                sta     PTR1
                iny
                lda     (OBJ),y
                sta     PTR1 + 1
                rts

; PTR2 = the address of element IDX of the list at OBJ.
ELEMAT:         jsr     TIMES3
                jsr     BLKPTR
                lda     PTR1
                clc
                adc     PTR2
                sta     PTR2
                lda     PTR1 + 1
                adc     PTR2 + 1
                sta     PTR2 + 1
                lda     #HDRLEN
                jmp     ADDP2

; R0 = element IDX of the list at OBJ.
GETELEM:        jsr     ELEMAT
                ldy     #2
@copy:          lda     (PTR2),y
                sta     R0,y
                dey
                bpl     @copy
                rts

; A new list of CNT elements, with room for exactly that many, at OBJ.
; PTR2 points at its first element.
NEWLIST:        jsr     VM
                v_bs    VNEWLIST
                v_rtn
                rts
VNEWLIST:       v_set   rDST, 0         ; no block
                v_ld    rCNT
                v_bz    @list
                v_st    rIDX
                v_set   rPTR1, $4000
                v_cpr   rPTR1
                v_bc    @mem
                v_call  VC_TIMES3
                v_ldi   HDRLEN
                v_add   rPTR2
                v_call  VC_ALLOCBLK
                v_ld    rPTR1
                v_st    rDST
@list:          v_ldi   LISTSIZE
                v_nat   ALLOCLIST
                v_ld    rPTR1
                v_st    rOBJ
                v_ldi   0               ; length
                v_sto   rOBJ, L_LEN
                v_ld    rCNT
                v_st    rLEN
                v_sto   rOBJ, L_LEN + 1
                v_ld    rDST            ; block, or null
                v_bz    @none
                v_ldi   TG_BLK
                v_sto   rOBJ, L_BLK
                v_ld    rDST
                v_sto   rOBJ, L_BLK + 1
                v_ldi   HDRLEN
                v_add   rDST
                v_st    rPTR2
                v_rs
@none:          v_sto   rOBJ, L_BLK + 1
                v_ldi   TG_CONST
                v_sto   rOBJ, L_BLK
                v_rs
@mem:           v_nat   MEMERR

; Allocate A (low), X (high) bytes for a list or a block, at PTR1.
ALLOCLIST:      ldy     #TG_LIST
                bra     ALLOCV
ALLOCBLK:       ldy     #TG_BLK
ALLOCV:         sta     T0
                stx     T1
                tya
                jmp     ALLOCH

; ---------------------------------------------------------------------------
; Indexes.  A negative index counts from the end.

; The integer in the register at X as an index into something LEN long,
; in IDX.  C clear if it is negative even after counting from the end.
IDXOF:          lda     0,x
                beq     @pos
                cmp     #$FF
                bne     @type
                lda     1,x
                clc
                adc     LEN
                sta     IDX
                lda     2,x
                adc     LEN + 1
                sta     IDX + 1
                rts                     ; C set if now 0 or more
@pos:           lda     1,x
                sta     IDX
                lda     2,x
                sta     IDX + 1
                sec
                rts
@type:          jmp     TYPERR

; The same, but it must be an element: an error if not.
NORMIDX:        jsr     IDXOF
                bcc     @bad
                lda     IDX
                cmp     LEN
                lda     IDX + 1
                sbc     LEN + 1
                bcs     @bad
                rts
@bad:           ldx     #ERRRANGE
                jmp     ERROR

; The same, but brought into 0..LEN, as slice() does.
CLAMP:          jsr     IDXOF
                bcs     @pos
                stz     IDX
                stz     IDX + 1
                rts
@pos:           lda     LEN
                cmp     IDX
                lda     LEN + 1
                sbc     IDX + 1
                bcs     @ok
                lda     LEN
                sta     IDX
                lda     LEN + 1
                sta     IDX + 1
@ok:            rts

; ---------------------------------------------------------------------------
; Evaluating lists, indexes and method calls.

; [a, b, …]: the items go on the value stack, then into a new list.
ELIST:          jsr     GETB            ; count
                pha
                pha
@item:          pla
                beq     @made
                dec     a
                pha
                jsr     EVAL
                jsr     PUSH
                bra     @item
@made:          pla
                sta     CNT
                stz     CNT + 1
                jsr     NEWLIST
                lda     CNT             ; fill it from the end
                sta     IDX
                stz     IDX + 1
@fill:          lda     IDX
                beq     @done
                dec     IDX
                jsr     ELEMAT
                jsr     POP
                ldy     #2
@copy:          lda     R0,y
                sta     (PTR2),y
                dey
                bpl     @copy
                bra     @fill
@done:          jmp     LISTR0

; a[i]: an element of a list, or a 1-character string.
EINDEX:         jsr     EVAL2
                lda     R0
                cmp     #TG_LIST
                bne     @str
                jsr     LISTINFO
                ldx     #R1
                jsr     NORMIDX
                jmp     GETELEM
@str:           ldx     #R0
                ldy     #0
                jsr     VIEW
                bcs     @type
                jsr     SALLEN
                ldx     #R1
                jsr     NORMIDX
                lda     SA
                clc
                adc     IDX
                sta     SA
                lda     SA + 1
                adc     IDX + 1
                sta     SA + 1
                lda     (SA)
                sta     R0 + 1
                lda     #TG_STR0 + 1
                sta     R0
                stz     R0 + 2
                rts
@type:          jmp     TYPERR

; LEN = SAL.
SALLEN:         lda     SAL
                sta     LEN
                lda     SAL + 1
                sta     LEN + 1
                rts

; obj.name(args): evaluate the object and the arguments onto the value
; stack, find the method for the object's type, and call it with R0 the
; object (and LEN its length; OBJ for a list, SA for a string).
EMCALL:         jsr     GETB            ; children
                pha
                jsr     GETB            ; name length
                pha
                lda     CODEP + 1       ; the name
                pha
                lda     CODEP
                pha
                tsx
                lda     $0103,x
                jsr     SKIPA
                tsx
                lda     $0104,x
@arg:           pha
                jsr     EVAL
                jsr     PUSH
                pla
                dec     a
                bne     @arg
                pla
                sta     MNAME
                pla
                sta     MNAME + 1
                pla
                sta     MLEN
                pla
                dec     a
                sta     NARGS
                sta     T0              ; the object is below the arguments
                asl     a
                adc     T0
                tay
                ldx     #0
@obj:           lda     (VSP),y
                sta     R0,x
                iny
                inx
                cpx     #3
                bne     @obj
                lda     R0              ; which column of METHTAB
                cmp     #TG_LIST
                bne     @notlist
                jsr     LISTINFO
                ldx     #0
                bra     @find
@notlist:       ldx     #R0
                ldy     #0
                jsr     VIEW
                bcs     @nometh
                jsr     SALLEN
                ldx     #2
@find:          stx     COL
                lda     #<METHTAB
                sta     PTR1
                lda     #>METHTAB
                sta     PTR1 + 1
@entry:         lda     (PTR1)          ; name length
                beq     @nometh
                cmp     MLEN
                bne     @next
                tay
@cmp:           lda     (PTR1),y
                dey
                cmp     (MNAME),y
                bne     @next
                tya
                bne     @cmp
                lda     (PTR1)          ; found the name: the handler
                sec
                adc     #2              ; (length + 3)
                adc     COL
                tay
                lda     (PTR1),y
                sta     MH
                iny
                lda     (PTR1),y
                sta     MH + 1
                beq     @nometh         ; none for this type
                lda     (PTR1)          ; the number of arguments
                tay
                iny
                lda     NARGS
                cmp     (PTR1),y        ; at least the minimum
                bcc     @args
                iny
                lda     (PTR1),y        ; and at most the maximum
                cmp     NARGS
                bcc     @args
                jsr     @call
                lda     NARGS           ; drop the object and arguments
                inc     a
                sta     T0
                asl     a
                adc     T0
                clc
                adc     VSP
                sta     VSP
                bcc     @1
                inc     VSP + 1
@1:             rts
@next:          lda     (PTR1)          ; length + 7
                clc
                adc     #7
                adc     PTR1
                sta     PTR1
                bcc     @entry
                inc     PTR1 + 1
                bra     @entry
@call:          jmp     (MH)
@nometh:        ldx     #ERRMETH
                jmp     ERROR
@args:          ldx     #ERRARGS
                jmp     ERROR

; R1 = argument A (from 0) of a method call.
GETARG:         eor     #$FF            ; NARGS - 1 - A
                clc
                adc     NARGS
                sta     T0
                asl     a
                adc     T0
                tay
                ldx     #0
@copy:          lda     (VSP),y
                sta     R1,x
                iny
                inx
                cpx     #3
                bne     @copy
                rts

; The methods: name length, name, fewest and most arguments, then the
; handler for a list and for a string (0 if none).
METHTAB:        .byte   6, "length", 0, 0
                .word   MLENGTH, MLENGTH
                .byte   4, "push", 1, 1
                .word   LPUSH, 0
                .byte   3, "pop", 0, 0
                .word   LPOP, 0
                .byte   5, "slice", 0, 2
                .word   LSLICE, SSLICE
                .byte   7, "indexOf", 1, 1
                .word   LINDEXOF, SINDEXOF
                .byte   0

; ---------------------------------------------------------------------------
; The methods.

; a.length(), s.length()
MLENGTH:        lda     LEN
                ldx     LEN + 1
                jmp     SETINT

; a.push(x): returns the new length.
LPUSH:          lda     #0
                jsr     GETARG          ; R1 = x
                jsr     VM
                v_ld    rLEN            ; it goes at the end
                v_st    rIDX
                v_bs    VROOM
                v_bc    @room
                v_bs    VGROW
                v_nat   COPYV0
@room:          v_rtn
                jsr     ELEMAT
                ldy     #2
@copy:          lda     R1,y
                sta     (PTR2),y
                dey
                bpl     @copy
                jsr     VM
                v_inr   rLEN
                v_ld    rLEN
                v_sto   rOBJ, L_LEN + 1
                v_rtn
                bra     MLENGTH

; C set if the block of the list at OBJ has room for element IDX.
VROOM:          v_ldo   rOBJ, L_BLK
                v_cpi   TG_BLK
                v_bnz   @no
                v_call  VC_TIMES3       ; it needs 3 * IDX + 6 bytes
                v_ldi   HDRLEN + 3
                v_add   rPTR2
                v_st    rPTR2
                v_ldo   rOBJ, L_BLK + 1
                v_st    rPTR1
                v_ldo   rPTR1, 1        ; the block's size
                v_cpr   rPTR2
                v_rs
@no:            v_ldi   0               ; carry clear
                v_cpi   1
                v_rs

; Give the list at OBJ a block twice the size (or room for 4).  The LEN
; values to copy from the old one are at SA, SAL bytes; PTR2 is where
; they go.
VGROW:          v_call  VC_TIMES3       ; (IDX = LEN) bytes to copy
                v_ld    rPTR2
                v_st    rSAL
                v_set   rCNT, HDRLEN + 4 * 3
                v_ldo   rOBJ, L_BLK
                v_cpi   TG_BLK
                v_bnz   @alloc
                v_ldo   rOBJ, L_BLK + 1
                v_st    rPTR1
                v_ldi   HDRLEN          ; copy from its values
                v_add   rPTR1
                v_st    rSA
                v_ldo   rPTR1, 1        ; size * 2 - 3
                v_add   rACC
                v_bc    @mem
                v_st    rCNT
                v_ldi   3
                v_st    rPTR2
                v_ld    rCNT
                v_sub   rPTR2
                v_st    rCNT
@alloc:         v_ld    rCNT
                v_call  VC_ALLOCBLK
                v_ldi   TG_BLK
                v_sto   rOBJ, L_BLK
                v_ld    rPTR1
                v_sto   rOBJ, L_BLK + 1
                v_ldi   HDRLEN
                v_add   rPTR1
                v_st    rPTR2
                v_rs
@mem:           v_nat   MEMERR

COPYV0:         ldx     #0
                jmp     COPYV

; a.pop(): the last element, removed; null if there are none.
LPOP:           lda     LEN
                ora     LEN + 1
                beq     @empty
                lda     LEN
                bne     @1
                dec     LEN + 1
@1:             dec     LEN
                jsr     SETLEN
                lda     LEN
                sta     IDX
                lda     LEN + 1
                sta     IDX + 1
                jmp     GETELEM
@empty:         jmp     ENULL

; slice(start, end): START and CNT, as in JavaScript.  Both are optional,
; and negative ones count from the end.
VSLICEARGS:     v_set   rIDX, 0
                v_ldz   NARGS
                v_bz    @start
                v_ldi   0
                v_call  VC_ARGCLAMP
@start:         v_ld    rIDX
                v_st    rSTART
                v_ld    rLEN
                v_st    rIDX
                v_ldz   NARGS
                v_cpi   2
                v_bnc   @end
                v_ldi   1
                v_call  VC_ARGCLAMP
@end:           v_ld    rIDX            ; count = end - start, or 0
                v_sub   rSTART
                v_bc    @ok
                v_ldi   0
@ok:            v_st    rCNT
                v_rs

; IDX = argument A, clamped.
ARGCLAMP:       jsr     GETARG
                ldx     #R1
                jmp     CLAMP

; a.slice(start, end): a new list.
LSLICE:         jsr     VM
                v_bs    VSLICEARGS
                v_ld    rSTART
                v_st    rIDX
                v_nat   ELEMAT          ; copy from here
                v_ld    rPTR2
                v_st    rSA
                v_ld    rCNT
                v_st    rIDX
                v_call  VC_TIMES3       ; this many bytes
                v_ld    rPTR2
                v_st    rSAL
                v_bs    VNEWLIST
                v_nat   COPYV0
                v_rtn
                jmp     LISTR0

; s.slice(start, end)
SSLICE:         jsr     VM
                v_bs    VSLICEARGS
                v_ld    rSA
                v_add   rSTART
                v_st    rSA
                v_ld    rCNT
                v_st    rSAL
                v_rtn
                jmp     MKSTR

; a.indexOf(x): the index of the first element equal to x, or -1.
LINDEXOF:       lda     #0
                jsr     GETARG          ; R1 = x
                stz     IDX
                stz     IDX + 1
@loop:          lda     IDX
                cmp     LEN
                lda     IDX + 1
                sbc     LEN + 1
                bcs     MINUS1
                jsr     GETELEM
                jsr     EQUAL
                beq     RETIDX
                inc     IDX
                bne     @loop
                inc     IDX + 1
                bra     @loop

; R0 = IDX.
RETIDX:         lda     IDX
                ldx     IDX + 1
                jmp     SETINT

; R0 = -1.
MINUS1:         lda     #$FF
                sta     R0
                sta     R0 + 1
                sta     R0 + 2
                rts

; s.indexOf(t): where t first appears in s, or -1.
SINDEXOF:       lda     #0
                jsr     GETARG
                ldx     #R1
                ldy     #SB - SA
                jsr     VIEW
                bcs     @type
                stz     IDX
                stz     IDX + 1
@try:           lda     SAL             ; is what's left of s long enough?
                cmp     SBL
                lda     SAL + 1
                sbc     SBL + 1
                bcc     MINUS1
                ldx     #7              ; does it start with t?
@save:          lda     SA,x
                sta     SAVEV,x
                dex
                bpl     @save
                lda     SBL
                sta     SAL
                lda     SBL + 1
                sta     SAL + 1
                jsr     STRCMP
                tay
                ldx     #7
@restore:       lda     SAVEV,x
                sta     SA,x
                dex
                bpl     @restore
                tya
                beq     RETIDX
                ldx     #0              ; no: one character on
                jsr     GETCH
                inc     IDX
                bne     @try
                inc     IDX + 1
                bra     @try
@type:          jmp     TYPERR
