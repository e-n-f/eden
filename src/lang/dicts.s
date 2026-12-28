; Dicts, variables and assignment (and APPEND, which adds to a list or a
; dict's entries).
;
; Globals are the entries of the global dict, ENV (made by COLD, main.s),
; whose keys are strings.  Locals are not here: they are slots in a
; call's environment block, found when the code is parsed (LOCAL and
; GLOBAL, funcs.s).  The routines here look a name up through LOCAL
; first, and fall back to searching the global dict.

; ---------------------------------------------------------------------------
; Dicts (docs/values.md): a header, the number of values in the entries
; block (two for each entry: the key, then the value) and the entries
; block, searched in order.  The count and the block are where a list has
; its length and block, so LISTINFO, APPEND and the rest work on dicts
; too.
;
;   dict:     header (TG_DICT, size 9) | count | entries
;   entries:  header (TG_BLK) | key 0 | value 0 | key 1 | value 1 | ...
;
; So key N is value 2 * N of the entries block, and its value 2 * N + 1;
; IDX for a key found is always even.  Setting
; a key to null (DSET) removes it, so a dict never holds a null value;
; the global dict is the exception, as a variable may hold null (DOLET
; and SETVAR store it as it is).

; (NEWDICT, which makes a new, empty dict, is in lists.s, with NEWOBJ,
; which falls into LISTINFO there.)

; Find key R1 in the dict at OBJ (LEN values), or (LFIND) the value R1 in
; the list at OBJ.  C set if it is there, with IDX its position.  Uses R0,
; T3, PTR1 and DFNS (below).  (RFIND: the dict in R0.)
; A linear search from the start, comparing with EQUAL (ops.s): keys are
; equal as for ==, and a name (TG_NAME) matches the string key with the
; same characters.  T3 is the step: 2 for a dict (only its keys), 1 for
; a list.  EQUAL also uses SA, SB, T0, PTR2 and the FAC.  (ENVFIND: in
; the global dict, ENV, for DOLET and LOOKUP.)
ENVFIND:        jsr     ENVTOR0
RFIND:          jsr     LISTINFO
DFIND:          lda     #2              ; (keys are every other value)
                .byte   $2C             ; (skip the LDA)
LFIND:          lda     #1
                sta     T3
                stz     IDX
                stz     IDX + 1
; A string (or a name) is looked for apart: its view SB is made once, and
; each value's only, to compare their lengths, the characters only if
; those are the same (and the view made again after, which STRCMP uses
; up).  Most of a dict's keys differ in length from the one looked for.
; The values are read through PTR1, moved on 3 * T3 bytes each time,
; rather than found from IDX each time.  (SB and PTR1 stay put: nothing
; here allocates, R1 doesn't change, and only a heap string's view uses
; PTR2, while it is made.)  Anything else is compared with EQUAL, each
; value fetched by GETELEM (which uses PTR1 itself).  DFNS's bit 7 says
; which: set if R1 isn't a string.  (DFNS is MSTEP, DOMCALL's, which is
; done with by the time anything here runs: DMFIND doesn't call this,
; and a handler doesn't read MSTEP.)
DFNS            = MSTEP
                jsr     VIEWR1B         ; SB = R1 (value.s)
                ror     DFNS            ; (C set: not a string)
                jsr     ELEMAT          ; PTR1 = value 0 (A = PTR2's low
                sta     PTR1            ; byte, from ADDP2)
                lda     PTR2 + 1
                sta     PTR1 + 1
@top:           jsr     IDXGE           ; past the end: not there
                bcs     @no
                bit     DFNS
                bmi     @other
                ldy     #2              ; R0 = the value at PTR1
@get:           lda     (PTR1),y
                sta     R0,y
                dey
                bpl     @get
                jsr     VIEWR0
                bcs     @snext          ; not a string: not it
                lda     SAL
                cmp     SBL
                bne     @snext
                lda     SAL + 1
                cmp     SBL + 1
                bne     @snext
                jsr     STRCMP          ; the same length: A = 0 if the
                beq     @yes            ; same characters
                jsr     VIEWR1B         ; (SB again)
@snext:         lda     T3              ; PTR1 += 3 * T3 (3 or 6)
                asl     a
                adc     T3              ; (C clear from the ASL)
                adc     PTR1            ; (and from that ADC)
                sta     PTR1
                bcc     @next
                inc     PTR1 + 1
@next:          lda     IDX             ; IDX += T3
                clc
                adc     T3
                sta     IDX
                bcc     @top
                inc     IDX + 1
                bra     @top
@other:         jsr     GETELEM         ; R0 = key or element IDX
                jsr     EQUAL
                bne     @next
@yes:           sec
                rts
@no:            clc
                rts

; let name = value: name on the value stack, the value in R0.  The name
; mustn't be declared already, unless by this line, which a loop may run
; more than once.
; A local's slot (from the parser) is just set.  Otherwise it is a
; global: added to the global dict if it isn't there.  If it is, it was
; added by this line if its entry is at or after LETBASE (the dict's
; count when the line started, main.s), and is set again; otherwise it
; is a duplicate name error.  (Here, before SETVAR, and in reach of
; DADD further on: that comes before ADDLIST and APPR2, and APPR2 falls
; into APPEND, at the end.)
DOLET:          jsr     IFRUN
                jsr     POPREF
                jsr     LOCAL           ; a local: just set it
                bcc     SETP2
                jsr     ENVFIND         ; a global
                bcc     NEWADD          ; not there: add it
                lda     IDX             ; added by this line (in a loop):
                cmp     LETBASE         ; set it again
                lda     IDX + 1
                sbc     LETBASE + 1
                bcs     SETVAL
DUPERR:         ldx     #ERRDUP
                jmp     ERROR

; Set the variable named R1 to R2.  A local (or a global whose entry
; the name already remembers) is set where LOCAL says it is; otherwise
; GLOBAL finds it in the global dict, an undeclared name error if it
; isn't there.
; SETNEW (name = value, from STORE): the same, except that a name typed
; at the prompt outside any function (RESOLVE marks it: the byte after
; its slot is 1, which LOCAL leaves in X) is added to the global dict if
; it isn't there, as let does.  (for's variable goes through SETVAR, so
; it must be declared.)
SETNEW:         jsr     LOCAL
                bcc     SETP2
                dex                     ; (X = 1: marked)
                bne     SETGLOB
                jsr     ENVFIND
NEWADD:         bcc     DADD            ; not there: add it (DOLET too)
                bra     SETGLOB         ; (GLOBAL remembers its entry)
SETVAR:         jsr     LOCAL
                bcc     SETP2
SETGLOB:        jsr     GLOBAL
; Element IDX + 1 (the value after key IDX), or IDX, of the list or dict
; at OBJ = R2.
SETVAL:         inc     IDX             ; (IDX is even: no carry)
SETELEM:        jsr     ELEMAT
; Store R2 at PTR2.
SETP2:          ldy     #2
@copy:          lda     R2,y
                sta     (PTR2),y
                dey
                bpl     @copy
                rts

; (LOOKUP, which finds a global variable, is in lists.s, with UNDEF.)

; Remove the entry (key IDX) from the dict at OBJ (LEN values): the last
; entry takes its place.  So the order the keys were added in is kept
; only until one is removed.  (SA is used as a second pointer here; the
; last entry's old place, past the new count, is left as it was.)
; (Here, in reach of DSET's branch.)
DDEL:           jsr     ELEMAT          ; SA = the key (A = PTR2's low
                sta     SA              ; byte, from ADDP2)
                lda     PTR2 + 1
                sta     SA + 1
                lda     LEN             ; two fewer
                sec
                sbc     #2
                sta     LEN
                bcs     @1
                dec     LEN + 1
@1:             jsr     SETLENI         ; IDX = LEN: the last entry
                jsr     ELEMAT          ; PTR2 = it
                ldy     #5              ; copy its key and value (6
@copy:          lda     (PTR2),y        ; bytes) over the one removed
                sta     (SA),y
                dey
                bpl     @copy
                rts

; Store R0 through reference A (1 or 2).  The name or key is on top of
; the value stack, with what it is in under it.
; A dict's key is set (or removed, for null) by RDSET; a list's element,
; which must exist, is replaced; anything else is a type error.
; (Here, after DOLET and SETVAR and before RDSET, so that branches
; reach them, with its type error first.)
STORET:         jmp     TYPERR
STORE:          jsr     IFRUN
                pha
                jsr     POPREF
                pla
                lsr     a               ; (C set for 1, clear for 2)
                bcs     SETNEW
                jsr     POP             ; R0 = what it is in
                lda     R0
                cmp     #TG_DICT
                beq     RDSET
                cmp     #TG_LIST        ; (strings can't be changed)
                bne     STORET
                jsr     LIDXR1
                bra     SETELEM

; Set key R1 to R2 in the dict at OBJ (RDSET: the dict in R0), adding it
; if it isn't there.  If R2 is null, remove the key instead (if it is
; there).
RDSET:          jsr     LISTINFO
DSET:           jsr     DFIND
                lda     R2              ; (C is kept)
                eor     #TG_CONST       ; Z set if R2 is null: the tag is
                ora     R2 + 1          ; (C_NULL = 0) TG_CONST, payload 0
                bne     @set
                bcs     DDEL            ; null, there: remove it
                rts                     ; null, not there: nothing to do
@set:           bcs     SETVAL          ; there: set its value
; Add key R1 with value R2 at the end of the dict at OBJ.  A name becomes
; a string.  (OBJ and LEN must be set, as DFIND leaves them.)  May
; allocate: the key string, and a bigger entries block.
DADD:           jsr     R1TOR0
                lda     R0
                cmp     #TG_NAME        ; a name in the code: copy its
                bne     @key            ; characters into a string, as
                jsr     VIEWR0          ; the code can go away
                jsr     MKSTR
@key:           jsr     APPEND          ; the key
                bra     APPR2           ; and the value (ADDLIST's tail)

; Add R0 to the list on top of the value stack (A is T_RB), or set the key
; on top of the value stack to R0 in the dict under it.
; (For list and dict literals, PRIMARY in expr.s: A is the literal's
; closing token.  As for any dict, a null value adds nothing.)
ADDITEM:        jsr     IFRUN
                pha
                jsr     KEYPOP
                pla
                ldy     #2              ; (the list or dict is on top)
; R0 = the list or dict on the value stack whose last byte is Y from the
; top (PEEKY), and add R2 to it (A is T_RB: a list) or set key R1 to R2
; in it (a dict).  (BODY, stmt.s, too.)
ITEMY:          pha
                jsr     PEEKY
                pla
                cmp     #T_RB
                bne     RDSET
; Add R2 to the list in R0 (APPR2: to the list at OBJ, LEN long).
ADDLIST:        jsr     LISTINFO
APPR2:          jsr     R2TOR0          ; (and on into APPEND)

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
                bcc     @grow           ; no room (room: on, untaken, so
                                        ; that no branch the common path
                                        ; takes can cross a page)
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
                bra     @store
@mem:           jmp     MEMERR

; ---------------------------------------------------------------------------
; References.  POSTFIX (expr.s) leaves one of these in R0, and A says
; which: 0, a value; 1, the name of a variable; 2, a key or index, with
; the dict, list or string it is in on the value stack.
; FETCH (lists.s, by GETELEM) turns a reference into its value; STORE
; assigns through one.

; R0 = the name at TOKP, as a TG_NAME value.  It points 3 bytes before
; the length, so it looks like a short string's header to VIEW.  On the
; value stack, where a collection may find it, it is an offset in the
; running code instead (NAMEOFS, NAMEABS), as the code may move.
; (In the code a name is T_NAME, its length, its characters, then two
; bytes saying where the variable is, which LOCAL and GLOBAL read and
; write; TOKP points at the length.)
; HOT: 2% of the time in qsort, and 1% or more in 11 of the 12
; benchmarks.  Measure before making it slower (docs/implementation.md,
; "Speed").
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

; R2 = R0, the value; and for a dict (A isn't T_RB), R1 = the key, popped
; from the value stack.  (POPREF's NAMEABS leaves the key alone: it is a
; value, never a name.)
KEYPOP:         cmp     #T_RB
                bne     POPREF
                jmp     R0TOR2          ; a list: R2 = the value alone

; R2 = R0 (the value), and R1 = the name or key, from the value stack.
POPREF:         jsr     R0TOR2
                jsr     POP
                jsr     R0TOR1
; NAMEABS: if R1 is a name taken from the value stack (a TG_NAME value,
; there an offset in the running code: NAMEOFS), make it an address
; again (ADDBASE, stmt.s).
NAMEABS:        lda     R1
                cmp     #TG_NAME
                bne     NAMERTS
                lda     R1 + 1          ; (inline, not ONEBASE: this is
                clc                     ; on every assignment's path)
                adc     CODEBLK
                sta     R1 + 1
                lda     R1 + 2
                adc     CODEBLK + 1
                sta     R1 + 2
                rts

; NAMEOFS: if the value just pushed on the value stack (when running) is
; a name, a TG_NAME value, make its address there an offset in the
; running code (SUBBASE, stmt.s): while it is there, a collection may
; move the code, and the offset stays right.  NAMEABS takes it back.
; PUSHNAME: push R0 (PUSHV), then that.
PUSHNAME:       jsr     PUSHV
NAMEOFS:        lda     SKIPN           ; (nothing was pushed)
                bne     NAMERTS
                lda     (VSP)
                cmp     #TG_NAME
                bne     NAMERTS
                ldy     #1              ; (C set: it was TG_NAME)
                lda     (VSP),y
                sbc     CODEBLK
                sta     (VSP),y
                iny
                lda     (VSP),y
                sbc     CODEBLK + 1
                sta     (VSP),y
NAMERTS:        rts
