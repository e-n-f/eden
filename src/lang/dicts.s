; Dicts, variables and assignment.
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

; R0 = a new, empty dict.
NEWDICT:        lda     #TG_DICT
; R0 = a new list or dict (type A; both are LISTSIZE bytes): no values,
; and no block.  OBJ points at it too.  The fields after the header, the
; count and the block, are copied from DICTINIT.
                .assert DICTSIZE = LISTSIZE, error, "NEWOBJ: one size"
NEWOBJ:         ldx     #LISTSIZE
                stx     T0
                stz     T1
                jsr     ALLOCH
                pha                     ; (the type)
                ldy     #HDRLEN
@init:          lda     DICTINIT - HDRLEN,y
                sta     (PTR1),y
                iny
                cpy     #LISTSIZE
                bcc     @init
                lda     PTR1
                sta     OBJ
                lda     PTR1 + 1
                sta     OBJ + 1
                pla
                jmp     SETR0

; The fields of a new list or dict, after the header.
DICTINIT:       .byte   0, 0, 0                 ; no values
                .byte   TG_CONST, C_NULL, 0     ; no block

; Find key R1 in the dict at OBJ (LEN values), or (LFIND) the value R1 in
; the list at OBJ.  C set if it is there, with IDX its position.  Uses R0
; and T3.  (RFIND: the dict in R0.)
; A linear search from the start, comparing with EQUAL (ops.s): keys are
; equal as for ==, and a name (TG_NAME) matches the string key with the
; same characters.  T3 is the step: 2 for a dict (only its keys), 1 for
; a list.  EQUAL also uses SA, SB, T0, PTR2 and the FAC.
RFIND:          jsr     LISTINFO
DFIND:          lda     #2              ; (keys are every other value)
                .byte   $2C             ; (skip the LDA)
LFIND:          lda     #1
                sta     T3
                stz     IDX
                stz     IDX + 1
@loop:          jsr     IDXGE           ; past the end: not there
                bcs     @no
                jsr     GETELEM         ; R0 = key or element IDX
                jsr     EQUAL
                beq     @yes
                lda     IDX             ; IDX += T3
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
                eor     #TG_CONST       ; Z set if R2 is null: the tag is
                ora     R2 + 1          ; (C_NULL = 0) TG_CONST, payload 0
                bne     @set
                bcc     DFRTS           ; null, not there: nothing to do
                jmp     DDEL            ; null, there: remove it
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
                jsr     R2TOR0
                jmp     APPEND          ; and the value

        .segment "LANG"
; Remove the entry (key IDX) from the dict at OBJ (LEN values): the last
; entry takes its place.  So the order the keys were added in is kept
; only until one is removed.  (SA is used as a second pointer here; the
; last entry's old place, past the new count, is left as it was.)
DDEL:           jsr     ELEMAT          ; SA = the key
                lda     PTR2
                sta     SA
                lda     PTR2 + 1
                sta     SA + 1
                lda     LEN             ; two fewer
                sec
                sbc     #2
                sta     LEN
                bcs     @1
                dec     LEN + 1
@1:             jsr     SETLEN
                jsr     LENIDX          ; PTR2 = the last entry
                jsr     ELEMAT
                ldy     #5              ; copy its key and value (6
@copy:          lda     (PTR2),y        ; bytes) over the one removed
                sta     (SA),y
                dey
                bpl     @copy
                rts

        .segment "LANG2"
; Set the variable named R1 to R2.  A local (or a global whose entry
; the name already remembers) is set where LOCAL says it is; otherwise
; GLOBAL finds it in the global dict, an undeclared name error if it
; isn't there.
SETVAR:         jsr     LOCAL
                bcc     SETP2
                jsr     GLOBAL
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

; Find the global variable named R1, in the global dict (ENV): OBJ, LEN
; and IDX as for DFIND.  An error if there is none.
LOOKUP:         jsr     ENVTOR0
                jsr     RFIND
                bcc     UNDEF
                rts
; An unknown name error for R1 (UNKNOWN, lists.s, too).
UNDEF:          jsr     R1TOR0          ; say which name, on a row of
                jsr     PRRAW           ; its own before the message
                ldx     #ERRUNDEF
                jmp     ERROR

; R2 = R0, the value; and for a dict (A isn't T_RB), R1 = the key, popped
; from the value stack.  Keeps A.
KEYPOP:         pha
                jsr     R0TOR2          ; R2 = the value
                pla
                pha
                cmp     #T_RB
                beq     @list
                jsr     POP
                jsr     R0TOR1          ; R1 = the key
@list:          pla
                rts

; Add R0 to the list on top of the value stack (A is T_RB), or set the key
; on top of the value stack to R0 in the dict under it.
; (For list and dict literals, PRIMARY in expr.s: A is the literal's
; closing token.  As for any dict, a null value adds nothing.)
ADDITEM:        jsr     IFRUN
                jsr     KEYPOP
                ldy     #2              ; (the list or dict is on top)
; R0 = the list or dict on the value stack whose last byte is Y from the
; top (PEEKY), and add R2 to it (A is T_RB: a list) or set key R1 to R2
; in it (a dict).  (BODY, stmt.s, too.)
ITEMY:          pha
                jsr     PEEKY
                pla
                cmp     #T_RB
                bne     RDSET
; Add R2 to the list in R0.
ADDLIST:        jsr     LISTINFO
                jsr     R2TOR0
                jmp     APPEND

; ---------------------------------------------------------------------------
; References.  POSTFIX (expr.s) leaves one of these in R0, and A says
; which: 0, a value; 1, the name of a variable; 2, a key or index, with
; the dict, list or string it is in on the value stack.
; FETCH turns a reference into its value; STORE assigns through one.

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

; Make reference A into a value in R0.
; HOT: 2% of the time in qsort, and 1% or more in 11 of the 12
; benchmarks.  Measure before making it slower (docs/implementation.md,
; "Speed").
FETCH:          jsr     IFRUN
                cmp     #1
                bcc     GDONE           ; 0: already a value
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
                cmp     #TG_CONST       ; pkg.name: an unknown name (a
                bne     @index          ; package's functions are only
                lda     R0 + 1          ; called: DOMCALL)
                cmp     #C_GR
                bcs     UNDEF
@index:         jmp     DOINDEX         ; a list or string (lists.s)
@dict:          jsr     RFIND
                bcs     GETNEXT
                jmp     ENULL
; R0 = the variable named R1.  An undeclared name error if there is
; none.
GETVAR:         jsr     LOCAL
                bcs     @global
                jmp     GETP2           ; known: R0 = the value at PTR2
@global:        jsr     GLOBAL
GETNEXT:        inc     IDX             ; the value after the key
                jmp     GETELEM
GDONE:          rts

; Store R0 through reference A (1 or 2).  The name or key is on top of
; the value stack, with what it is in under it.
; A dict's key is set (or removed, for null) by RDSET; a list's element,
; which must exist, is replaced; anything else is a type error.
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

; let name = value: name on the value stack, the value in R0.  The name
; mustn't be declared already, unless by this line, which a loop may run
; more than once.
; A local's slot (from the parser) is just set.  Otherwise it is a
; global: added to the global dict if it isn't there.  If it is, it was
; added by this line if its entry is at or after LETBASE (the dict's
; count when the line started, main.s), and is set again; otherwise it
; is a duplicate name error.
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
