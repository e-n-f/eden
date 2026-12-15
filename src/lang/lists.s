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
NEWLIST:        stz     DST + 1         ; no block
                lda     CNT
                ora     CNT + 1
                beq     @list
                lda     CNT + 1
                cmp     #$40
                bcs     @mem
                lda     CNT
                sta     IDX
                lda     CNT + 1
                sta     IDX + 1
                jsr     TIMES3
                lda     #HDRLEN
                jsr     ADDP2
                lda     PTR2
                sta     T0
                lda     PTR2 + 1
                sta     T1
                lda     #TG_BLK
                jsr     ALLOCH
                lda     PTR1
                sta     DST
                lda     PTR1 + 1
                sta     DST + 1
@list:          lda     #LISTSIZE
                sta     T0
                stz     T1
                lda     #TG_LIST
                jsr     ALLOCH
                lda     PTR1
                sta     OBJ
                lda     PTR1 + 1
                sta     OBJ + 1
                lda     CNT
                sta     LEN
                lda     CNT + 1
                sta     LEN + 1
                jsr     SETLEN
                ldy     #L_LEN
                lda     #0
                sta     (OBJ),y
                ldy     #L_BLK
                lda     DST + 1
                beq     @none
                lda     #TG_BLK
                sta     (OBJ),y
                iny
                lda     DST
                sta     (OBJ),y
                sta     PTR2
                iny
                lda     DST + 1
                sta     (OBJ),y
                sta     PTR2 + 1
                lda     #HDRLEN
                jmp     ADDP2
@none:          lda     #TG_CONST       ; null
                sta     (OBJ),y
                iny
                lda     #C_NULL
                sta     (OBJ),y
                iny
                sta     (OBJ),y
                rts
@mem:           jmp     MEMERR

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
                lda     LEN             ; it goes at the end
                sta     IDX
                lda     LEN + 1
                sta     IDX + 1
                jsr     ROOM
                bcs     @store
                jsr     GROW
@store:         jsr     ELEMAT
                ldy     #2
@copy:          lda     R1,y
                sta     (PTR2),y
                dey
                bpl     @copy
                inc     LEN
                bne     @1
                inc     LEN + 1
@1:             jsr     SETLEN
                bra     MLENGTH

; C set if the block of the list at OBJ has room for element IDX.
ROOM:           ldy     #L_BLK
                lda     (OBJ),y
                cmp     #TG_BLK
                bne     @no
                jsr     TIMES3          ; it needs 3 * IDX + 6 bytes
                lda     #HDRLEN + 3
                jsr     ADDP2
                jsr     BLKPTR
                ldy     #1              ; the block's size
                lda     (PTR1),y
                cmp     PTR2
                iny
                lda     (PTR1),y
                sbc     PTR2 + 1
                rts
@no:            clc
                rts

; Give the list at OBJ a block twice the size (or room for 4), with the
; LEN values from the old one.
GROW:           jsr     TIMES3          ; (IDX = LEN) bytes to copy
                lda     PTR2
                sta     SAL
                lda     PTR2 + 1
                sta     SAL + 1
                lda     #HDRLEN + 4 * 3
                sta     T0
                stz     T1
                ldy     #L_BLK
                lda     (OBJ),y
                cmp     #TG_BLK
                bne     @alloc
                jsr     BLKPTR
                lda     PTR1            ; copy from its values
                clc
                adc     #HDRLEN
                sta     SA
                lda     PTR1 + 1
                adc     #0
                sta     SA + 1
                ldy     #1              ; size * 2 - 3
                lda     (PTR1),y
                asl     a
                sta     T0
                iny
                lda     (PTR1),y
                rol     a
                sta     T1
                bcs     @mem
                lda     T0
                sbc     #2              ; (C clear)
                sta     T0
                bcs     @alloc
                dec     T1
@alloc:         lda     #TG_BLK
                jsr     ALLOCH
                ldy     #L_BLK
                sta     (OBJ),y
                iny
                lda     PTR1
                sta     (OBJ),y
                sta     PTR2
                iny
                lda     PTR1 + 1
                sta     (OBJ),y
                sta     PTR2 + 1
                lda     #HDRLEN
                jsr     ADDP2
                ldx     #0
                jmp     COPYV
@mem:           jmp     MEMERR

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
SLICEARGS:      stz     IDX
                stz     IDX + 1
                lda     NARGS
                beq     @start
                lda     #0
                jsr     GETARG
                ldx     #R1
                jsr     CLAMP
@start:         lda     IDX
                sta     START
                lda     IDX + 1
                sta     START + 1
                lda     LEN
                sta     IDX
                lda     LEN + 1
                sta     IDX + 1
                lda     NARGS
                cmp     #2
                bcc     @end
                lda     #1
                jsr     GETARG
                ldx     #R1
                jsr     CLAMP
@end:           lda     IDX             ; count = end - start, or 0
                sec
                sbc     START
                sta     CNT
                lda     IDX + 1
                sbc     START + 1
                sta     CNT + 1
                bcs     @ok
                stz     CNT
                stz     CNT + 1
@ok:            rts

; a.slice(start, end): a new list.
LSLICE:         jsr     SLICEARGS
                lda     START
                sta     IDX
                lda     START + 1
                sta     IDX + 1
                jsr     ELEMAT          ; copy from here
                lda     PTR2
                sta     SA
                lda     PTR2 + 1
                sta     SA + 1
                lda     CNT
                sta     IDX
                lda     CNT + 1
                sta     IDX + 1
                jsr     TIMES3          ; this many bytes
                lda     PTR2
                sta     SAL
                lda     PTR2 + 1
                sta     SAL + 1
                jsr     NEWLIST
                ldx     #0
                jsr     COPYV
                jmp     LISTR0

; s.slice(start, end)
SSLICE:         jsr     SLICEARGS
                lda     SA
                clc
                adc     START
                sta     SA
                lda     SA + 1
                adc     START + 1
                sta     SA + 1
                lda     CNT
                sta     SAL
                lda     CNT + 1
                sta     SAL + 1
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
