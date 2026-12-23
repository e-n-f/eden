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

; R0 = a new, empty dict (dicts.s).  (Here, to fall into LISTINFO.)
NEWDICT:        lda     #TG_DICT
; R0 = a new list or dict (type A; both are LISTSIZE bytes): no values,
; and no block.  OBJ points at it too, and LEN = 0 (LISTINFO).  ALLOCH
; zeroes it, so the count is the integer 0 already; the block is made
; null (TG_CONST, C_NULL = 0).
                .assert DICTSIZE = LISTSIZE, error, "NEWOBJ: one size"
                .assert C_NULL = 0, error, "NEWOBJ: null"
NEWOBJ:         ldx     #LISTSIZE
                stx     T0
                stz     T1
                jsr     ALLOCR0         ; R0 = it
                lda     #TG_CONST       ; no block: null
                ldy     #L_BLK
                sta     (PTR1),y        ; (then LISTINFO, just after: OBJ
                                        ; = it, and LEN = 0)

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

; PTR2 = 3 * IDX: the offset of value IDX in a block (after its header),
; or the bytes of IDX values.  Bits past 16 are lost.  A = PTR2's high
; byte (APPEND uses that, growing a block).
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

; The same, and SA = its first value (PTR1 + HDRLEN; meaningless too
; with no block).  (APPEND, and to.keys: TKEYS, pkgs.s.)
BLKSA:          jsr     BLKPTR
                ldx     #PTR1 - 1       ; (PAYLD reads PTR1 + 1 and PTR1)
                jsr     PAYLD
                sta     SA
                sty     SA + 1
BSRTS:          rts

; R0 = a new list of CNT elements, with room for exactly that many (and
; OBJ points at it, LEN = CNT).  PTR2 points at its first element.  The
; elements are 0 until the caller fills them in.  CNT = 0 makes a list
; with no block (and leaves PTR2 alone).  16,384 or more is out of
; memory, as the block's size wouldn't fit in 16 bits.
NEWLIST:        lda     #TG_LIST
                jsr     NEWOBJ          ; length 0, block null
                lda     CNT + 1         ; LEN = CNT (NEWOBJ made it 0)
                cmp     #$40            ; 3 * $4000 + 3 is past 64K
                bcs     @mem
                sta     LEN + 1
                ora     CNT
                beq     BSRTS           ; (BLKSA's RTS, just before)
                lda     CNT
                sta     LEN
                jsr     SETLENI         ; (and IDX = LEN)
                jsr     TIMES3          ; the block: 3 * CNT + 3 bytes
                ldx     #PTR2 - 1       ; (PTR2 + HDRLEN, as for a
                jsr     PAYLD           ; payload)
                sta     T0
                sty     T1
                bra     NEWBLK
@mem:           jmp     MEMERR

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

; PTR2 = the address of element IDX of the list at OBJ: the block, plus
; the header, plus 3 * IDX.  (No check against the length.)  A = PTR2's
; low byte, as ADDP2 leaves it (DDEL, dicts.s, uses that).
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

; Make reference A into a value in R0 (the references: dicts.s).
; FETCH, GETC and GETVAR are here, from dicts.s, so as to branch to
; DOINDEX, GETP2 and GETELEM, and fall into GETELEM.
; HOT: 2% of the time in qsort, and 1% or more in 11 of the 12
; benchmarks.  Measure before making it slower (docs/implementation.md,
; "Speed").
FETCH:          jsr     IFRUN
                cmp     #1
                bcc     BSRTS           ; 0: already a value
                pha
                jsr     R0TOR1          ; R1 = the name or key
                pla
                lsr     a               ; (C set for 1, clear for 2)
                bcs     GETVAR
                jsr     POP             ; R0 = what it is in
; R0 = element R1 of R0, a list, string or dict.  A key that a dict
; doesn't have gives null.
GETC:           lda     R0
                cmp     #TG_DICT
                beq     @dict
                cmp     #TG_CONST       ; pkg.name: an unknown name (a
                bne     DOINDEX         ; package's functions are only
                lda     R0 + 1          ; called: DOMCALL); a list or
                cmp     #C_GR           ; string: DOINDEX
                bcc     DOINDEX
                jmp     UNDEF
@dict:          jsr     RFIND
                bcs     GETNEXT
                jmp     ENULL
; R0 = the variable named R1.  An undeclared name error if there is
; none.
GETVAR:         jsr     LOCAL
                bcc     GETP2           ; known: R0 = the value at PTR2
                jsr     GLOBAL
GETNEXT:        inc     IDX             ; the value after the key
; R0 = element IDX of the list at OBJ.
GETELEM:        jsr     ELEMAT
; R0 = the value at PTR2, copied from the top down, so A = its tag (DMCALL
; uses that).
; HOT: 4% of the time in dict fields, and 1% or more in every benchmark
; profiled.  Measure before making it slower (docs/implementation.md,
; "Speed").
GETP2:          ldy     #2
@copy:          lda     (PTR2),y
                sta     R0,y
                dey
                bpl     @copy
                rts

; ---------------------------------------------------------------------------
; Indexes.  A negative index counts from the end.

; IDX = the integer R1 as an index of an element of something LEN long
; (LIDXR1: R0 is a list, and LEN its length).  It must be an element:
; the error is "bad index" for anything below 0, even after counting
; from the end, or at LEN or above.  A value that isn't an integer is a
; type error (a float is never a whole number in the integer range:
; those are integers).
LIDXR1:         jsr     LISTINFO
NORMR1:         lda     R1
                bne     @neg
                lda     R1 + 1          ; 0 or more: IDX = it, below LEN
                sta     IDX
                lda     R1 + 2
                sta     IDX + 1
                jsr     IDXGE
                bcs     @bad
                rts
@neg:           cmp     #$FF
                bne     NOTSTR
                lda     R1 + 1          ; negative: IDX = LEN + it, which
                clc                     ; is below LEN; the carry is set
                adc     LEN             ; if it is 0 or more
                sta     IDX
                lda     R1 + 2
                adc     LEN + 1
                sta     IDX + 1
                bcs     LIRTS
@bad:           ldx     #ERRRANGE
                jmp     ERROR

; Write LEN as the list's length (SETLEN), and then IDX = LEN.
SETLENI:        jsr     SETLEN
; IDX = LEN.
LENIDX:         lda     LEN
                sta     IDX
                lda     LEN + 1
                sta     IDX + 1
LIRTS:          rts

; ---------------------------------------------------------------------------
; Evaluating lists, indexes and method calls.

; R0[R1]: an element of a list, or a 1-character string.  Anything else
; is a type error (GETC, above, handles dicts before coming here).
DOINDEX:        lda     R0
                cmp     #TG_LIST
                bne     @str
                jsr     LIDXR1
                bra     GETELEM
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
                jmp     R0TAG           ; (and the unused payload byte: 0;
                                        ; ECONST's tail, expr.s)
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
                jsr     GETC            ; (for a dict, GETC leaves R0's
                cmp     #TG_DICT        ; tag in A: GETP2's or ENULL's)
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
                bne     DOMOBJ
                inc     MNAME + 1
DOMOBJ:         jsr     PEEKN           ; the object, below the arguments
                cmp     #TG_DICT        ; (A = its tag, as PEEKY leaves it):
                                        ; which column of METHTAB
                beq     DMCALL
@notdict:       cmp     #TG_LIST
                bne     @notlist
                jsr     LISTINFO        ; OBJ and LEN for the handler
                ldx     #0
                bra     DMMETH
@notlist:       jsr     R0STR           ; SA and LEN for the handler
                bcc     DMSTR
; con.f(args) and the like: the package's table (pkgs.s).
; PKGRAM holds a pointer to each package's table, in the order of the
; constants C_GR to C_CON (null, false and true come before C_GR).
; (The labels from here on are not cheap ones, so that MEMCLS can be
; here, after the packages', where the test for a memory block falls
; into it.)
                lda     R0
                cmp     #TG_CONST
                bne     DMNOTC
DMPKG:          lda     R0 + 1
                cmp     #C_GR
                bcc     DMNOTC          ; null, false, true (A, 0 to 2,
                asl     a               ; isn't TG_MEM: NOMETH)
                tay
                stz     COL
                lda     PKGRAM - 2 * C_GR,y
                ldx     PKGRAM - 2 * C_GR + 1,y
                ldy     #5              ; (entries: length + 5 bytes)
                bra     DMFIND
DMNOTC:         cmp     #TG_MEM         ; a memory block: as if its class
                bne     NOMETH          ; were os
; Call method MNAME of the class R0 with the object (under the NARGS
; arguments) as its first argument: R0 goes under the object, and
; DOMCALL starts again with it as the object, at DOMOBJ: NARGS (which
; INSERT counts the object in), MNAME and MLEN are already the call's.
; (DMCALL's class that isn't a dict, and MEMCLS.)
; A memory block's (EDEN.SYSTEM's) methods are os's functions, with the
; block first: b.addr() is os.addr(b), b.bsave(name) os.bsave(b, name).
MEMCLS:         lda     #C_OS           ; R0 = os
                jsr     ECONST
CLSCALL:        jsr     INSERT          ; class.f(d, args), from the top
                bra     DOMOBJ
DMSTR:          ldx     #2
DMMETH:         stx     COL
                lda     #<METHTAB
                ldx     #>METHTAB
                ldy     #7              ; (entries: length + 7 bytes)
; Search the table at A (low), X for the name at MNAME, MLEN long.
DMFIND:         sta     PTR1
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
                adc     #2              ; (length + 3: C is set, from
                                        ; the CMP that matched)
                adc     COL
                tay
                lda     (PTR1),y
                sta     MH
                iny
                lda     (PTR1),y
                sta     MH + 1
                beq     NOMETH          ; none for this type
                ldy     MLEN            ; the number of arguments
                iny                     ; (after the name, MLEN long)
                lda     NARGS
                cmp     (PTR1),y        ; at least the minimum
                bcc     ARGSERR
                iny
                lda     (PTR1),y        ; and at most the maximum
                cmp     NARGS
                bcc     ARGSERR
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
NOMETH:         ldx     #ERRMETH        ; (SIDXHK's default, pkgs.s)
                .byte   $2C             ; (skip the LDX)
ARGSERR:        ldx     #ERRARGS
                jmp     ERROR
; Find the global variable named R1, in the global dict (ENV): OBJ, LEN
; and IDX as for DFIND (dicts.s).  An error if there is none.  (Here,
; with UNDEF, so that UNKNOWN falls into it.)
LOOKUP:         jsr     ENVFIND
                bcc     UNDEF
                rts
; An unknown name error for the method name at MNAME: a package has no
; such function, or a dict no such field and no class.
UNKNOWN:        jsr     MNAMER1
; An unknown name error for R1 (GETC too).
UNDEF:          jsr     R1TOR0          ; say which name, on a row of
                jsr     PRRAW           ; its own before the message
                ldx     #ERRUNDEF
                jmp     ERROR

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
                ldx     #<-3            ; (R1 + 3 + X wraps round zero
@copy:          lda     (VSP),y         ; page to R1, R1 + 1, R1 + 2, and
                sta     R1 + 3,x        ; X reaching 0 ends the loop)
                iny
                inx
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
                .byte   4, "join", 0, 0
                .word   LJOIN, 0
                .byte   7, "indexOf", 1, 1
                .word   LINDEXOF, SIDXHK ; (EDEN.SYSTEM's)
                .byte   0                ; the end

; ---------------------------------------------------------------------------
; The methods.  Each is called by DOMCALL with R0 the object, NARGS the
; number of arguments (within the table's limits), and LEN its length;
; OBJ points at a list, SA, SAL view a string.  Each leaves its result
; in R0.

        .segment "LANGC3"               ; (for room: DOMCALL switches in
                                        ; the $Cxxx ROM for these)
; (MCALL, which DOMCALL calls, does the switching.  LPOP and LINDEXOF
; live in free bytes of the internal $Cxxx ROM at $C34A, and LPUSH and
; MLENGTH at $C9A8.)

; a.pop(): the last element, removed; null if there are none.  (The
; value stays in the block, past the new length.)
LPOP:           lda     LEN             ; LEN - 1, if it isn't 0
                bne     @1
                lda     LEN + 1
                beq     @empty
                dec     LEN + 1
@1:             dec     LEN
                jsr     SETLENI         ; IDX = the new length: the last
                jmp     GETELEM
@empty:         jmp     ENULL

; a.indexOf(x): the index of the first element equal to x, or -1.
; (Equal as for ==.)  Here for room: nothing LFIND does reads the
; slots' ROMs or soft switches, which the internal ROM would hide.
LINDEXOF:       jsr     GETARG0         ; R1 = x
                jsr     LFIND
                jmp     CIDX            ; (LANG2)

        .segment "LANGC8"               ; (for room)

; a.push(x): returns the new length (falling into MLENGTH).
LPUSH:          jsr     ARG0R0          ; R0 = x
                jsr     APPEND
; a.length(), s.length()
MLENGTH:        lda     LEN
                ldx     LEN + 1
                jmp     SETINT

        .segment "LANG2"

; Add R0 at the end of the list at OBJ, LEN long (or of a dict's entries).
; LEN and the list's length go up by one.  May allocate (making a new
; block), which may collect: R0 and OBJ are moved with their objects.
;
; First, IDX = LEN, and whether the block has room for element IDX: its
; size is at least HDRLEN + 3 * (IDX + 1).  A list with no block (null:
; TG_CONST, below TG_BLK) has none.
;
; If not, the list gets a block twice the size (or room for 4), with the
; LEN values from the old one.  The new size is 2 * size - 3, the header
; and twice the values, worked out as 2 * (size - 2) + 1.  The old values
; are copied through the view SA, which the collector moves if ALLOCH
; collects.  A block of 64K or more is out of memory; in practice ALLOCH
; runs out first, as a block must fit in one region.
; HOT: 3% of the time in making garbage (2% in collecting with live
; data), and the test for room 2% (2%).  Measure before making it
; slower (docs/implementation.md, "Speed").
                .assert TG_CONST < TG_BLK, error, "APPEND"
APPEND:         jsr     LENIDX
                ldy     #L_BLK
                lda     (OBJ),y
                cmp     #TG_BLK         ; no block: no room (and Y is
                bcc     @grow           ; still L_BLK)
                jsr     TIMES3          ; it needs 3 * IDX + 6 bytes
                lda     #HDRLEN + 3
                jsr     ADDP2
                jsr     BLKPTR
                ldy     #1              ; the block's size (and Y isn't
                lda     (PTR1),y        ; L_BLK after)
                cmp     PTR2
                iny
                lda     (PTR1),y
                sbc     PTR2 + 1
                bcs     @store          ; room
@grow:          jsr     TIMES3          ; SAL = the bytes to copy (IDX =
                sta     SAL + 1         ; LEN; A = PTR2's high byte)
                lda     PTR2
                sta     SAL
                lda     #HDRLEN + 4 * 3 ; no block yet: room for 4
                sta     T0
                stz     T1
                cpy     #L_BLK          ; (TIMES3 keeps Y)
                beq     @alloc
                jsr     BLKSA           ; copy from its values
                ldy     #1              ; size - 2
                lda     (PTR1),y
                sec
                sbc     #2
                sta     T0
                iny
                lda     (PTR1),y
                sbc     #0
                sta     T1
                sec                     ; * 2 + 1
                rol     T0
                rol     T1
                bcs     @mem
@alloc:         jsr     NEWBLK
                jsr     COPYV0          ; SAL bytes from SA to PTR2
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
@mem:           jmp     MEMERR



; R0 = IDX if C is set, else -1 (a.indexOf's ending: LINDEXOF, which is
; in the $Cxxx ROM, jumps here).  With RETIDX and MINUS1 (EDEN.SYSTEM's
; s.indexOf uses them too), which it falls and branches into.
CIDX:           bcc     MINUS1          ; (C set: found at IDX)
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
