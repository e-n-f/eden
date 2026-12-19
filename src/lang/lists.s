; Lists, indexing, and the methods of lists and strings.
;
; Most routines here work on "the list at OBJ": OBJ is a raw pointer to a
; list (or dict) object, LEN its length in values, and IDX an index into
; it.  OBJ is one of the raw pointers the collector moves with its object
; (gc.s), so it stays good across an allocation; PTR1 and PTR2 don't.
; Strings are reached through views (SA, SAL: value.s), with LEN their
; length.

; ---------------------------------------------------------------------------
; Lists (docs/values.md): a header, the length, and a block of values that
; is replaced by one twice the size when it fills up.
;
;   list:   header (TG_LIST, size 9) | length | block
;   block:  header (TG_BLK, size)    | value 0 | value 1 | ...
;
; The length (offset L_LEN) is an integer value, so its payload is at
; L_LEN + 1 and L_LEN + 2.  The block (offset L_BLK) is a TG_BLK value
; pointing at the block, or null for a list that has never had room for
; anything.  The capacity is the block's size, less its header, over 3.
; Values past the length are left as they were (zeroed, so integers, in
; a new block).  A dict is laid out the same way for its first two
; fields (dicts.s), so everything here works on a dict's entries too.

; R0 is a list: OBJ points at it, LEN is its length.
; HOT: 1.5% of the time in making garbage.  Measure before making it
; slower (docs/implementation.md, "Speed").
LISTINFO:       lda     R0 + 1
                sta     OBJ
                lda     R0 + 2
                sta     OBJ + 1
                ldy     #L_LEN + 1      ; the length's payload
                lda     (OBJ),y
                sta     LEN
                iny
                lda     (OBJ),y
                sta     LEN + 1
                rts

; Write LEN as the length of the list at OBJ.  (The tag, 0, is left.)
SETLEN:         ldy     #L_LEN + 1
                lda     LEN
                sta     (OBJ),y
                iny
                lda     LEN + 1
                sta     (OBJ),y
                rts

; SAL and PTR2 = 3 * IDX (TIMES3V), or PTR2 alone (TIMES3): the offset of
; value IDX in a block (after its header), or (TIMES3V) the bytes of IDX
; values as a length to copy with COPYV0.  Bits past 16 are lost.
TIMES3V:        jsr     TIMES3
                lda     PTR2
                sta     SAL
                lda     PTR2 + 1
                sta     SAL + 1
                rts
; HOT: 3% of the time in making garbage (3% in dict fields).  Measure
; before making it slower (docs/implementation.md, "Speed").
TIMES3:         lda     IDX + 1         ; PTR2 = IDX * 2
                sta     PTR2 + 1
                lda     IDX
                asl     a
                rol     PTR2 + 1
                clc                     ; + IDX
                adc     IDX
                sta     PTR2
                lda     PTR2 + 1
                adc     IDX + 1
                sta     PTR2 + 1
                rts

; PTR1 = the block of the list at OBJ (meaningless if it has none).
; HOT: 2% of the time in dict fields (2% in making garbage).  Measure
; before making it slower (docs/implementation.md, "Speed").
BLKPTR:         ldy     #L_BLK + 1
                lda     (OBJ),y
                sta     PTR1
                iny
                lda     (OBJ),y
                sta     PTR1 + 1
                rts

; PTR2 = the address of element IDX of the list at OBJ: the block, plus
; the header, plus 3 * IDX.  (No check against the length.)
; HOT: 2% of the time in dict fields (2% in a loop on a global).
; Measure before making it slower (docs/implementation.md, "Speed").
ELEMAT:         jsr     TIMES3
                jsr     BLKPTR
                lda     PTR1
                clc
                adc     PTR2
                sta     PTR2
                lda     PTR1 + 1
                adc     PTR2 + 1
; Entry with A = the high byte of PTR2: store it, and add the header.
P2HDR:          sta     PTR2 + 1        ; (and past the header)
                lda     #HDRLEN
                jmp     ADDP2

; R0 = element IDX of the list at OBJ.
GETELEM:        jsr     ELEMAT
; R0 = the value at PTR2.
; HOT: 4% of the time in dict fields, and 1% or more in every benchmark
; profiled.  Measure before making it slower (docs/implementation.md,
; "Speed").
GETP2:          ldy     #2
@copy:          lda     (PTR2),y
                sta     R0,y
                dey
                bpl     @copy
                rts

; R0 = a new list of CNT elements, with room for exactly that many (and
; OBJ points at it).  PTR2 points at its first element.  The elements
; are 0 until the caller fills them in.  CNT = 0 makes a list with no
; block (and leaves PTR2 alone).  16,384 or more is out of memory, as
; the block's size wouldn't fit in 16 bits.
NEWLIST:        lda     #TG_LIST
                jsr     NEWOBJ          ; length 0, block null
                lda     CNT
                ora     CNT + 1
                beq     @done
                lda     CNT + 1
                cmp     #$40            ; 3 * $4000 + 3 is past 64K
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
                bra     NEWBLK
@mem:           jmp     MEMERR
@done:          rts

; Give the list at OBJ a new block of T0, T1 bytes; PTR2 points at its
; first value.  (OBJ is moved by a collection, so it is still good after
; ALLOCH; PTR1 is the new block.)
NEWBLK:         lda     #TG_BLK
                jsr     ALLOCH
                ldy     #L_BLK          ; the list's block value: tag,
                sta     (OBJ),y         ; then the address
                iny
                lda     PTR1
                sta     (OBJ),y
                sta     PTR2
                iny
                lda     PTR1 + 1
                sta     (OBJ),y
                bra     P2HDR           ; PTR2 = PTR1 + HDRLEN

; ---------------------------------------------------------------------------
; Indexes.  A negative index counts from the end.

; The integer in the register at X as an index into something LEN long,
; in IDX.  C clear if it is negative even after counting from the end.
; A value that isn't an integer is a type error (a float is never a
; whole number in the integer range: those are integers).
IDXOF:          lda     0,x
                beq     @pos
                cmp     #$FF
                bne     NOTSTR
                lda     1,x             ; negative: IDX = LEN + it, and
                clc                     ; the carry is set if that is 0
                adc     LEN             ; or more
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

; The same, but it must be an element: an error if not.  (LIDXR1: R0 is
; a list, and the index is R1; NORMR1: the index is R1.)
; The error is "bad index" for anything below 0 or at LEN or above.
LIDXR1:         jsr     LISTINFO
NORMR1:         ldx     #R1
NORMIDX:        jsr     IDXOF
                bcc     @bad
                jsr     IDXGE
                bcs     @bad
                rts
@bad:           ldx     #ERRRANGE
                jmp     ERROR

; The same, but brought into 0..LEN, as slice() does.  (CLAMPR1: the
; index is R1.)  Never an error but a type error.
CLAMPR1:        ldx     #R1
CLAMP:          jsr     IDXOF
                bcs     @pos
                stz     IDX             ; still negative: 0
                stz     IDX + 1
                rts
@pos:           lda     LEN             ; LEN >= IDX: it is in range
                cmp     IDX
                lda     LEN + 1
                sbc     IDX + 1
                bcs     LIRTS
; IDX = LEN.
LENIDX:         lda     LEN
                sta     IDX
                lda     LEN + 1
                sta     IDX + 1
LIRTS:          rts

; ---------------------------------------------------------------------------
; Evaluating lists, indexes and method calls.

; R0[R1]: an element of a list, or a 1-character string.  Anything else
; is a type error (GETC, dicts.s, handles dicts before coming here).
DOINDEX:        lda     R0
                cmp     #TG_LIST
                bne     @str
                jsr     LIDXR1
                jmp     GETELEM
@str:           jsr     R0STR
                bcs     NOTSTR
                jsr     NORMR1
; R0 = character IDX of the string at SA.  C clear.
; (SA may point into R0 itself, for an inline string: the character is
; read before R0 is written.)
STRCHAR:        jsr     SAIDX
                lda     (SA)
; R0 = the 1-character string with code A.
CHR1:           sta     R0 + 1
                lda     #TG_STR0 + 1
                sta     R0
                stz     R0 + 2          ; (unused payload byte: 0)
                rts
NOTSTR:         jmp     TYPERR

; Move SA on by IDX.  C clear.
SAIDX:          lda     SA
                clc
                adc     IDX
                sta     SA
                lda     SA + 1
                adc     IDX + 1
                sta     SA + 1
                rts

; Point SA, SAL at the string in R0, and LEN = SAL.  C set if it isn't
; a string.
R0STR:          jsr     VIEWR0
; LEN = SAL.  Keeps C.
SALLEN:         lda     SAL
                sta     LEN
                lda     SAL + 1
                sta     LEN + 1
                rts

; d.f(args) calls the function in d.f (without telling it about d).
; Entered from DOMCALL, with NARGS the number of arguments, R0 the dict,
; and MNAME already moved past the name's length byte.  R1 is made a
; TG_NAME value for the name (MNAMER1).  The function found replaces the
; dict on the value stack, under the arguments, and CALL takes it from
; there, as for f(args) (a value that isn't a function is a type error).
;
; Classes: if d has no field f (or it is null), but has a field "class",
; the call is d.class.f(d, args): the dict is passed as the first
; argument.  The class may be a dict, whose field f is the function (and
; if it has none either, its own class is tried, and so on), or anything
; else with methods, such as a package (gr): then the class goes under
; the dict on the value stack and DOMCALL starts again with it as the
; object.  No f and no class is an unknown name error.  COL is 0 until a
; class has been used: then the function goes under the dict (INSERT)
; instead of in its place.  (A class that is its own class, at any
; distance, looks for ever.)
DMCALL:         stz     COL             ; no class yet
@look:          jsr     R0TOR2          ; R2 = the dict to look in
                jsr     MNAMER1         ; R1 = the name
                jsr     GETC            ; R0 = its field f
                jsr     NULLR0
                bne     @found
                jsr     R2TOR0          ; null: R0 = its field "class"
                lda     #<(CLASSN - HDRLEN)
                sta     R1 + 1
                lda     #>(CLASSN - HDRLEN)
                sta     R1 + 2
                jsr     GETC
                lda     R0
                cmp     #TG_DICT
                bne     @other
                dec     COL             ; a dict: look in it
                bra     @look
@other:         jsr     NULLR0          ; anything else: as a package
                bne     CLSCALL
                jmp     UNKNOWN         ; no class either
@found:         lda     COL
                beq     @place
                jsr     INSERT          ; f(d, args)
                bra     @call
@place:         jsr     NARGY           ; f(args): it takes the dict's place
                jsr     PUTR0Y
@call:          lda     NARGS           ; CALL counts the function too
                inc     a
                jmp     CALL

; Z set if R0 is null: tag TG_CONST and payload C_NULL (0).
NULLR0:         lda     R0
                eor     #TG_CONST
                ora     R0 + 1
                rts

; Call method MNAME of the class R0 with the object (under the NARGS
; arguments) as its first argument: R0 goes under the object, and
; DOMCALL starts again with it as the object.  (DMCALL's class that
; isn't a dict, and MEMCLS.)
; A memory block's (EDEN.SYSTEM's) methods are os's functions, with the
; block first: b.addr() is os.addr(b), b.bsave(name) os.bsave(b, name).
MEMCLS:         lda     #C_OS           ; R0 = os
                jsr     ECONST
CLSCALL:        jsr     INSERT          ; class.f(d, args), from the top
                lda     MNAME           ; (MNAME back to the length)
                bne     @back
                dec     MNAME + 1
@back:          dec     MNAME
                lda     NARGS           ; DOMCALL counts the object too
                inc     a
                bra     DOMCALL

; obj.name(args): the object and the arguments, A values in all, are on
; the value stack, and MNAME points at the name (a length, then the
; characters).  Find the method for the object's type, and call it with
; R0 the object (and LEN its length; OBJ for a list, SA for a string).
;
; The handler is looked up by name in a table: METHTAB for lists and
; strings, with a handler for each (COL = 0 for a list, 2 for a string),
; or a package's table (pkgs.s) for a package constant (con, hw, ...),
; with one handler (COL = 0).  An entry is the name's length, the name,
; the fewest and the most arguments, then the handler(s): MSTEP is the
; size of an entry less the name.  The table ends with a length of 0.
; No entry, or a handler of 0, is a no method error (an unknown name
; error for a package, printing the name, as for a variable); the wrong
; number of arguments is an argument count error.  A dict instead calls
; the function in its field (DMCALL).
;
; The handler runs through MCALL (pkgs.s), which switches in the internal
; $Cxxx ROM for a handler there, with NARGS the number of arguments
; (GETARG fetches them) and the object and arguments still on the value
; stack; afterwards they are dropped, and the result is in R0.  Not
; evaluated when skipping (IFRUN).
; HOT: 5% of the time in push and pop (3% in slicing strings).  Measure
; before making it slower (docs/implementation.md, "Speed").
DOMCALL:        jsr     IFRUN
                dec     a               ; NARGS = A - 1: not the object
                sta     NARGS
                lda     (MNAME)         ; MLEN = the name's length, and
                sta     MLEN            ; MNAME = its first character
                inc     MNAME
                bne     @nm
                inc     MNAME + 1
@nm:            jsr     PEEKN           ; the object, below the arguments
                lda     R0              ; which column of METHTAB
                cmp     #TG_DICT
                beq     DMCALL
@notdict:       cmp     #TG_LIST
                bne     @notlist
                jsr     LISTINFO        ; OBJ and LEN for the handler
                ldx     #0
                bra     @meth
@notlist:       jsr     R0STR           ; SA and LEN for the handler
                bcc     @str
; con.f(args) and the like: the package's table (pkgs.s).
; PKGRAM holds a pointer to each package's table, in the order of the
; constants C_GR to C_CON (null, false and true come before C_GR).
                lda     R0
                cmp     #TG_CONST
                beq     @pkgc
                cmp     #TG_MEM         ; a memory block: as if its class
                beq     MEMCLS          ; were os
                bra     NOMETH
@pkgc:          lda     R0 + 1
                sec
                sbc     #C_GR
                bcc     @nometh         ; null, false, true
                asl     a
                tay
                stz     COL
                lda     PKGRAM,y
                ldx     PKGRAM + 1,y
                ldy     #5              ; (entries: length + 5 bytes)
                bra     @find
@str:           ldx     #2
@meth:          stx     COL
                lda     #<METHTAB
                ldx     #>METHTAB
                ldy     #7              ; (entries: length + 7 bytes)
; Search the table at A (low), X for the name at MNAME, MLEN long.
@find:          sta     PTR1
                stx     PTR1 + 1
                sty     MSTEP
@entry:         lda     (PTR1)          ; name length
                beq     @end            ; (0: the end of the table)
                cmp     MLEN
                bne     @next
                tay                     ; compare the names from the
@cmp:           lda     (PTR1),y        ; end: the entry's character Y
                dey                     ; (after its length byte) with
                cmp     (MNAME),y       ; the name's character Y - 1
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
                jsr     MCALL
                jsr     NARGY           ; drop the object and arguments
                iny                     ; (3 * NARGS + 3 bytes)
                tya
                jmp     DROP
@next:          lda     (PTR1)          ; length + MSTEP
                clc
                adc     MSTEP
                adc     PTR1
                sta     PTR1
                bcc     @entry
                inc     PTR1 + 1
                bra     @entry
@end:           lda     MSTEP           ; not in a package's table: an
                cmp     #5              ; unknown name
                beq     UNKNOWN
@nometh:        ldx     #ERRMETH
                .byte   $2C             ; (skip the LDX)
@args:
ARGSERR:        ldx     #ERRARGS
                jmp     ERROR
NOMETH          = ARGSERR - 3           ; (@nometh: SIDXHK's default, pkgs.s)
; An unknown name error for the method name at MNAME: a package has no
; such function, or a dict no such field and no class.
UNKNOWN:        jsr     MNAMER1
                jmp     UNDEF

; Put R0 under the dict and the NARGS arguments on the value stack,
; moving them up, and count the dict as an argument (NARGS + 1).
INSERT:         jsr     PUSH            ; room for one more value
                jsr     NARGY           ; T0 = 3 * NARGS + 6: the bytes
                adc     #4              ; to move, plus 3
                sta     T0
                ldy     #3
@move:          lda     (VSP),y         ; each byte 3 down (to the top)
                dey
                dey
                dey
                sta     (VSP),y
                iny
                iny
                iny
                iny
                cpy     T0
                bne     @move
                dey                     ; R0 in the dict's old place
                inc     NARGS
; Store R0 with its last byte at (VSP),Y.
PUTR0Y:         ldx     #2
@put:           lda     R0,x
                sta     (VSP),y
                dey
                dex
                bpl     @put
                rts

; The key "class" (as a TG_NAME, HDRLEN bytes before it, sees it).
CLASSN:         .byte   5, "class"

; R1 = the method name at MNAME (past its length byte) as a TG_NAME
; value, as NAMER0 (dicts.s) makes one: pointing HDRLEN bytes before the
; length byte, so the length is where a short string's is.
MNAMER1:        lda     MNAME
                sec
                sbc     #HDRLEN + 1
                sta     R1 + 1
                lda     MNAME + 1
                sbc     #0
                sta     R1 + 2
                lda     #TG_NAME
                sta     R1
                rts

; R1 = argument A (from 0) of a method call (GETARG0: the first).
; The arguments are on the value stack in order, so the last is on top,
; and argument A starts 3 * (NARGS - 1 - A) bytes from the top.
GETARG0:        lda     #0
GETARG:         eor     #$FF            ; NARGS - 1 - A
                clc                     ; (~A is -A - 1)
                adc     NARGS
                sta     T0
                asl     a               ; times 3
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
                .word   LINDEXOF, SIDXHK ; (EDEN.SYSTEM's)
                .byte   0                ; the end

; ---------------------------------------------------------------------------
; The methods.  Each is called by DOMCALL with R0 the object, NARGS the
; number of arguments (within the table's limits), and LEN its length;
; OBJ points at a list, SA, SAL view a string.  Each leaves its result
; in R0.

        .segment "LANGCE1"              ; (for room: DOMCALL switches in
                                        ; the $Cxxx ROM for these)
; (MCALL, which DOMCALL calls, does the switching.  MLENGTH and LPOP
; live in free bytes of the internal $Cxxx ROM, at $CE1F and $C34A.)
; a.length(), s.length()
MLENGTH:        lda     LEN
                ldx     LEN + 1
                jmp     SETINT

        .segment "LANGC3"

; a.pop(): the last element, removed; null if there are none.  (The
; value stays in the block, past the new length.)
LPOP:           lda     LEN
                ora     LEN + 1
                beq     @empty
                lda     LEN             ; LEN - 1
                bne     @1
                dec     LEN + 1
@1:             dec     LEN
                jsr     SETLEN
                jsr     LENIDX          ; IDX = the new length: the last
                jmp     GETELEM
@empty:         jmp     ENULL

        .segment "LANGC8"               ; (for room)

; a.push(x): returns the new length.
LPUSH:          jsr     GETARG0          ; R1 = x
                jsr     R1TOR0
                jsr     APPEND
                jmp     MLENGTH         ; (R0 = LEN)

        .segment "LANG2"

; Add R0 at the end of the list at OBJ, LEN long (or of a dict's entries).
; LEN and the list's length go up by one.  May allocate (GROW), which may
; collect: R0 and OBJ are moved with their objects.
; HOT: 3% of the time in making garbage (2% in collecting with live
; data).  Measure before making it slower (docs/implementation.md,
; "Speed").
APPEND:         jsr     LENIDX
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

; C set if the block of the list at OBJ has room for element IDX: its
; size is at least HDRLEN + 3 * (IDX + 1).  C clear if it has no block.
; HOT: 2% of the time in making garbage (2% in collecting with live
; data).  Measure before making it slower (docs/implementation.md,
; "Speed").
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
; LEN values from the old one.  (IDX = LEN, from APPEND.)
; The new size is 2 * size - 3, the header and twice the values.  The
; old values are copied through the view SA, which the collector moves
; if ALLOCH collects.  A block of 64K or more is out of memory; in
; practice ALLOCH runs out first, as a block must fit in one region.
GROW:           jsr     TIMES3V         ; (IDX = LEN) bytes to copy
                lda     #HDRLEN + 4 * 3 ; no block yet: room for 4
                sta     T0
                stz     T1
                ldy     #L_BLK
                lda     (OBJ),y
                cmp     #TG_BLK
                bne     @alloc
                jsr     BLKPTR
                ldx     #PTR1 - 1       ; copy from its values
                jsr     PAYLD
                sta     SA
                sty     SA + 1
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
@alloc:         jsr     NEWBLK
                jmp     COPYV0          ; SAL bytes from SA to PTR2
@mem:           jmp     MEMERR


; slice(start, end): START (and IDX) and CNT, as in JavaScript.  Both
; are optional, and negative ones count from the end.  Each is brought
; into 0..LEN (CLAMP), and CNT is end - start, or 0 if end is before
; start.
SLICEARGS:      stz     IDX             ; start: 0 if not given
                stz     IDX + 1
                lda     NARGS
                beq     @start
                jsr     GETARG0
                jsr     CLAMPR1
@start:         lda     IDX
                sta     START
                lda     IDX + 1
                sta     START + 1
                jsr     LENIDX          ; end: LEN if not given
                lda     NARGS
                cmp     #2
                bcc     @end
                lda     #1
                jsr     GETARG
                jsr     CLAMPR1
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
@ok:            lda     START
                sta     IDX
                lda     START + 1
                sta     IDX + 1
                rts

        .pushseg
        .segment "LANGC8"               ; (for room: these two are only
                                        ; called through MCALL, which
                                        ; switches in the $Cxxx ROM)
; a.slice(start, end): a new list.  The values are copied through the
; view SA, which the collector moves if NEWLIST collects.
LSLICE:         jsr     SLICEARGS
                jsr     ELEMAT          ; copy from here
                lda     PTR2
                sta     SA
                lda     PTR2 + 1
                sta     SA + 1
                lda     CNT
                sta     IDX
                lda     CNT + 1
                sta     IDX + 1
                jsr     TIMES3V         ; this many bytes
                jsr     NEWLIST
                jmp     COPYV0

        .segment "LANGCF"
; s.slice(start, end): the view moved on to start and cut to CNT
; characters, made into a string.
SSLICE:         jsr     SLICEARGS
                jsr     SAIDX
                lda     CNT
                sta     SAL
                lda     CNT + 1
                sta     SAL + 1
                jmp     MKSTR
        .popseg

; a.indexOf(x): the index of the first element equal to x, or -1.
; (Equal as for ==.)
; (In the internal ROM, for room: so jumps, not branches.)
        .pushseg
        .segment "LANGCF"
LINDEXOF:       jsr     GETARG0         ; R1 = x
                jsr     LFIND
                bcs     @found
                jmp     MINUS1
@found:         jmp     RETIDX
        .popseg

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

; s.indexOf(t) is EDEN.SYSTEM's (SINDEXOF, system.s), through SIDXHK
; (defs.s), for room: without it, it is an unknown method.
