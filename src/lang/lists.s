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

; R0 = a new list of CNT elements, with room for exactly that many (and
; OBJ points at it).  PTR2 points at its first element.
NEWLIST:        lda     #TG_LIST
                ldx     #LISTSIZE
                jsr     NEWOBJ
                lda     CNT
                ora     CNT + 1
                beq     @done
                lda     CNT + 1
                cmp     #$40
                bcs     @mem
                lda     CNT
                sta     IDX
                sta     LEN
                lda     CNT + 1
                sta     IDX + 1
                sta     LEN + 1
                jsr     SETLEN
                jsr     TIMES3          ; the block: 3 * CNT + 3 bytes
                lda     #HDRLEN
                jsr     ADDP2
                lda     PTR2
                sta     T0
                lda     PTR2 + 1
                sta     T1
                lda     #TG_BLK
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
                jmp     ADDP2
@mem:           jmp     MEMERR
@done:          rts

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

; R0[R1]: an element of a list, or a 1-character string.
DOINDEX:        lda     R0
                cmp     #TG_LIST
                bne     @str
                jsr     LISTINFO
                ldx     #R1
                jsr     NORMIDX
                jmp     GETELEM
@str:           jsr     R0STR
                bcs     NOTSTR
                ldx     #R1
                jsr     NORMIDX
; R0 = character IDX of the string at SA.  C clear.
STRCHAR:        lda     SA
                clc
                adc     IDX
                sta     SA
                lda     SA + 1
                adc     IDX + 1
                sta     SA + 1
                lda     (SA)
; R0 = the 1-character string with code A.
CHR1:           sta     R0 + 1
                lda     #TG_STR0 + 1
                sta     R0
                stz     R0 + 2
                rts
NOTSTR:         jmp     TYPERR

; Point SA, SAL at the string in R0, and LEN = SAL.  C set if it isn't
; a string.
R0STR:          ldx     #R0
                ldy     #0
                jsr     VIEW
; LEN = SAL.  Keeps C.
SALLEN:         lda     SAL
                sta     LEN
                lda     SAL + 1
                sta     LEN + 1
                rts

; d.f(args) calls the function in d.f (without telling it about d).
DMCALL:         lda     MNAME           ; R1 = the name (NAMER0)
                sec
                sbc     #HDRLEN + 1
                sta     R1 + 1
                lda     MNAME + 1
                sbc     #0
                sta     R1 + 2
                lda     #TG_NAME
                sta     R1
                jsr     GETC
                lda     NARGS           ; it takes the dict's place
                asl     a
                adc     NARGS
                tay
                ldx     #0
@fn:            lda     R0,x
                sta     (VSP),y
                iny
                inx
                cpx     #3
                bne     @fn
                lda     NARGS
                inc     a
                jmp     CALL

; obj.name(args): the object and the arguments, A values in all, are on
; the value stack, and MNAME points at the name (a length, then the
; characters).  Find the method for the object's type, and call it with
; R0 the object (and LEN its length; OBJ for a list, SA for a string).
DOMCALL:        jsr     IFRUN
                dec     a
                sta     NARGS
                lda     (MNAME)
                sta     MLEN
                inc     MNAME
                bne     @nm
                inc     MNAME + 1
@nm:            lda     NARGS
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
                cmp     #TG_DICT
                beq     DMCALL
                cmp     #TG_LIST
                bne     @notlist
                jsr     LISTINFO
                ldx     #0
                bra     @meth
@notlist:       jsr     R0STR
                bcc     @str
; con.f(args) and the like: the package's table (pkgs.s).
                lda     R0
                cmp     #TG_CONST
                bne     @nometh
                lda     R0 + 1
                sec
                sbc     #C_MATH
                bcc     @nometh         ; null, false, true
                asl     a
                tay
                stz     COL
                lda     PKGTABS,y
                ldx     PKGTABS + 1,y
                ldy     #5              ; (entries: length + 5 bytes)
                bra     @find
@str:           ldx     #2
@meth:          stx     COL
                lda     #<METHTAB
                ldx     #>METHTAB
                ldy     #7              ; (entries: length + 7 bytes)
@find:          sta     PTR1
                stx     PTR1 + 1
                sty     MSTEP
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
                jmp     DROP
@next:          lda     (PTR1)          ; length + MSTEP
                clc
                adc     MSTEP
                adc     PTR1
                sta     PTR1
                bcc     @entry
                inc     PTR1 + 1
                bra     @entry
@call:          jmp     MCALL
@nometh:        ldx     #ERRMETH
                .byte   $2C             ; (skip the LDX)
@args:          ldx     #ERRARGS
                jmp     ERROR

; R1 = argument A (from 0) of a method call (GETARG0: the first).
GETARG0:        lda     #0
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
LPUSH:          jsr     GETARG0          ; R1 = x
                ldx     #R1
                ldy     #R0
                jsr     MOVR
                jsr     APPEND
                bra     MLENGTH

; Add R0 at the end of the list at OBJ, LEN long (or of a dict's entries).
APPEND:         lda     LEN
                sta     IDX
                lda     LEN + 1
                sta     IDX + 1
                jsr     ROOM
                bcs     @store
                jsr     GROW
@store:         jsr     ELEMAT
                ldy     #2
@copy:          lda     R0,y
                sta     (PTR2),y
                dey
                bpl     @copy
                inc     LEN
                bne     @1
                inc     LEN + 1
@1:             jmp     SETLEN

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
                jsr     GETARG0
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
                jmp     COPYV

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
LINDEXOF:       jsr     GETARG0          ; R1 = x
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
SINDEXOF:       jsr     GETARG0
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
