; The binary operators (left operand in R0, right in R1, result in R0),
; and printing values.
;
; APPLY (expr.s) pops the left operand into R0, puts the right one in R1
; and jumps through OPTAB to OPADD ... OPGE, with X the operator's offset
; in OPTAB: (token - N_ADD) * 2.  So + - * / are X = 0, 2, 4, 6 (the same
; numbering FLOATOP uses), & | ^ are 8, 10, 12, and == != < > <= >= are
; 14 to 24.  Each leaves its result in R0.
;
; There is no conversion between types: an operator given the wrong
; types is a type error, except == and !=, which work on any two values.

; ---------------------------------------------------------------------------
; Arithmetic.  Two integers are added or subtracted as 24-bit numbers
; (the tag is the top byte), and the result becomes a float only if it
; leaves the integer range; everything else goes through floating point.

; a + b: integers, floats, or two strings (joined).
OPADD:          jsr     BOTHINT
                bcs     ADDSTR
; R0 = R0 + R1, both integers: a 24-bit add, low byte, high byte, then
; the tag (the top byte).  It can't overflow 24 bits, as both are in
; -65536..65535.  (ADDC: R0 + R1 + C, for OPSUB.)
ADDINT:         clc
ADDC:           lda     R0 + 1
                adc     R1 + 1
                sta     R0 + 1
                lda     R0 + 2
                adc     R1 + 2
                sta     R0 + 2
                lda     R0
                adc     R1
                sta     R0
                jmp     INTCHK          ; a float if out of range
; Not two integers: two strings are joined, anything else must be two
; numbers.
ADDSTR:         jsr     VIEW2           ; two strings?
                ldx     #0              ; (if not, FLOATOP's +)
                bcs     NUMOP
                jmp     CONCAT

; a - b: integers as a + ~b + 1 (in 24 bits, as two's complement: R1
; is complemented in place, all 3 bytes, from X = 2 down), anything else
; in floating point.
OPSUB:          jsr     BOTHINT
                ldx     #2              ; (if not, FLOATOP's -)
                bcs     NUMOP
@not:           lda     R1,x            ; ~b
                eor     #$FF
                sta     R1,x
                dex
                bpl     @not
                sec                     ; a + ~b + 1
                bra     ADDC

; a * b and a / b: always in floating point (FAC2VAL makes a whole
; result an integer again, so 6 / 2 is 3).  APPLY comes to each with X
; already FLOATOP's 4 or 6 (its OPTAB offset); OPMUL sets it, for
; math.floor's call (pkgs.s), but OPDIV has only APPLY's.
OPMUL:          ldx     #4
OPDIV:

; A floating-point operation (X as for FLOATOP).  FLOATOP checks that
; both are numbers itself: anything else is a type error there (VAL2FAC).
NUMOP:          jmp     FLOATOP
TYPERR3:        jmp     TYPERR

; ---------------------------------------------------------------------------
; Bitwise operators: on integers, as the 24-bit two's complement they
; are kept in, so signed, as in JavaScript: ~5 is -6, -1 & 255 is 255.

; & | ^: X is the operator's OPTAB offset (APPLY), 8, 10 or 12.  Both
; operands must be integers (a type error for anything else).  An
; integer's tag is its top byte, 0 or $FF (value.s), and & | ^ of two
; such bytes is 0 or $FF again, so the loop does all three bytes alike
; and the result is an integer in range (-65536 to 65535) with no more
; work.  It does the high byte first (X = 2), the tag last (X = 0).
; (Each $2C reads $05xx, the screen: it skips the next AND, ORA or EOR.
; Those are 2-byte zero-page,X instructions, whose operand byte is
; R1 = $05, so the BIT absolute swallows the opcode and that byte.)
                .assert R1 >= 4 && R1 < 8, error, "OPBIT's BITs"
OPBIT:          phx
                jsr     BOTHINT
                bcs     TYPERR3         ; (not two integers)
                ply                     ; Y = the operator
                ldx     #2
@loop:          lda     R0,x
                cpy     #(N_BOR - N_ADD) * 2
                beq     @or             ; Y = 10: |
                bcs     @xor            ; Y = 12: ^
                and     R1,x            ; Y = 8: &
                .byte   $2C
@or:            ora     R1,x
                .byte   $2C
@xor:           eor     R1,x
                sta     R0,x
                dex
                bpl     @loop
                rts

; ---------------------------------------------------------------------------
; Comparison.

; Compare R0 with R1 for <, >, <= and >=.  A is $FF if R0 < R1, 0 if they
; are equal, 1 if R0 > R1, with Z set from A.  Both must be numbers, or
; both strings (by character code: a string that is the start of another
; is less than it); anything else is a type error.
COMPARE:        jsr     BOTHINT
                bcs     @notint
; Two integers: the sign of the 24-bit R0 - R1 says which is less, and
; ORing its three bytes together says whether they are equal.
                sec                     ; R0 - R1 can't overflow 24 bits
                lda     R0 + 1
                sbc     R1 + 1
                sta     T0
                lda     R0 + 2
                sbc     R1 + 2
                ora     T0
                sta     T0              ; T0 = low | high
                lda     R0              ; the top byte: its sign
                sbc     R1
                bmi     CMPLT
                ora     T0
                bne     CMPGT
                rts                     ; all zero: equal (A = 0)
@notint:        jsr     BOTHNUM
                bcs     @strings
                jsr     LEFTRIGHT       ; floats
                jsr     WFSUB           ; left - right
                lda     X1              ; exponent 0: the FAC is 0
                beq     CMPEQ           ; (A = 0)
                lda     M1              ; the sign of the mantissa
                bmi     CMPLT
                bpl     CMPGT
@strings:       jsr     VIEW2
                bcs     TYPERR3
                                        ; (on into STRCMP)
; Compare the strings at SA and SB, giving A as for COMPARE.  Uses up
; the views (and T0).  (COMPARE shares its endings: CMPGT, CMPLT and
; CMPEQ give A = 1, $FF and A as it is.)
; HOT: 1.7% of the time in dict fields.  Measure before making it slower
; (docs/implementation.md, "Speed").
STRCMP:         jsr     GETCH0          ; the next character of a
                bcs     STRAEND
                sta     T0
                ldx     #SB - SA        ; and of b
                jsr     GETCH
                bcs     CMPGT           ; b ended first: a > b
                cmp     T0
                beq     STRCMP
                bcs     CMPLT           ; b's character is higher
CMPGT:          lda     #1
                rts
STRAEND:        ldx     #SB - SA        ; a ended: equal if b did too,
                jsr     GETCH           ; else a < b
CMPZ:           lda     #0              ; (EQUAL's too, with C set)
                bcs     CMPEQ           ; both ended: equal
CMPLT:          lda     #$FF
CMPEQ:          rts

; SA = the string R0 and SB = the string R1.  C set if either isn't one.
VIEW2:          jsr     VIEWR0
                bcs     CMPEQ           ; (an RTS)
                ldx     #R1
                ldy     #SB - SA
                jmp     VIEW

; For == and !=: A is 0 if R0 equals R1, else 1 or $FF, as COMPARE
; gives (so that the operators share its ending), with Z set from A.
; Numbers and strings compare by value.  Anything else is equal only to
; itself.  Values of different types are never equal; an integer and a
; float never are either, since numbers are canonical.
; (COMPARE and STRCMP set A, and Z from it.)  A string is only ever equal
; to another string, so if R0 is one and R1 isn't, their tags differ.
; A name (TG_NAME) counts as a string here, as VIEW reads it as one:
; that is how DFIND finds a name in the code among a dict's string keys.
; Never an error.  Uses SA, SB, T0, PTR2, and the FAC and ARG.
EQUAL:          lda     R0
                cmp     #TG_FLOAT
                bne     @notfloat
                cmp     R1              ; a float and anything else
                bne     CMPGT           ; (A = 1)
                bra     COMPARE         ; two floats
@notfloat:      jsr     VIEW2
                bcs     @other
                lda     SAL             ; two strings: of different
                cmp     SBL             ; lengths, they differ (most of
                bne     CMPGT           ; a dict's keys, as DFIND looks
                lda     SAL + 1         ; for one, are; A = 1)
                cmp     SBL + 1
                bne     CMPGT
                bra     STRCMP          ; the same length: compare them
@other:         ldx     #2              ; otherwise all 3 bytes must be
@same:          lda     R0,x            ; the same: the same integer or
                cmp     R1,x            ; constant, or the same object
                bne     CMPGT           ; (A = 1)
                dex
                bpl     @same
                bra     CMPZ            ; (A = 0: the last CMP set C)

; ==, !=, <, >, <= and >=: R0 = true or false.  X is the operator's
; offset in OPTAB (APPLY), 14 to 24 in that order, and EQUAL or COMPARE
; gives $FF, 0 or 1 (less, equal, greater: EQUAL's "not equal" is 1 or
; $FF, either of which makes != true and == false).  That, plus 1, picks
; a byte of CMPTAB, with a bit for each operator that it makes true, the
; operator at X in bit (X - 14) / 2; shifting the byte right that many
; times and once more leaves that bit in C, which makes C_FALSE (1) or
; C_TRUE (2).  (A 0 to 5 count, so that DEX and BPL end the loop and
; leave C alone.)
                .assert (N_EQ - N_ADD) * 2 = 14 && N_NE = N_EQ + 1 && N_LT = N_EQ + 2 && N_GE = N_EQ + 5, error, "CMPTAB"
                .assert C_FALSE = 1 && C_TRUE = 2, error, "CMPBIT"
OPEQ:
OPNE:           phx                     ; (the operator)
                jsr     EQUAL           ; 0 if equal, else 1 or $FF
                bra     CMPBIT
OPLT:
OPGT:
OPLE:
OPGE:           phx
                jsr     COMPARE         ; $FF, 0 or 1
CMPBIT:         tay                     ; Y = 0, 1 or 2
                iny
                pla                     ; X = (the operator - 14) / 2
                lsr     a               ; (C clear: it is even, so the
                sbc     #6              ; SBC takes 7)
                tax
                lda     CMPTAB,y
@bit:           lsr     a               ; shift out bit X
                dex
                bpl     @bit
                lda     #0              ; C_FALSE + C
                adc     #C_FALSE
                jmp     ECONST
        .pushseg
        .segment "LANGD1"               ; (for room: the Monitor's block,
                                        ; always there, edit.s)
; Bits 0 to 5: == != < > <= >=, true if R0 is less than R1, equal to it,
; or greater.
CMPTAB:         .byte   %010110, %110001, %101010
        .popseg

; ---------------------------------------------------------------------------
; Printing values.

; Print R0 as it would be typed: numbers as FOUT writes them, strings in
; quotes with escapes, constants and packages as their keywords, lists
; and dicts with their items, and functions as their code (PRFN, funcs.s).
; Printing allocates nothing.  The prompt, con.print, to.str (which
; captures the output) and Ctrl-E all come here.  Ctrl-C stops it (a
; break error), at each value and each character of a string.
PRVAL:          jsr     PRVCHK          ; (main.s: too complex when
                                        ; under $50 of the 6502 stack is
                                        ; left, as it recurses for lists
                                        ; in lists; then Ctrl-C: stop)
                lda     R0
                jsr     ISNUM
                bcs     @notnum
                jmp     LR0OUT          ; a number (listing.s)
@notnum:        jsr     VIEWR0
                bcc     PRQSTR          ; a string
                cmp     #TG_CONST       ; (VIEW, value.s, leaves A = the
                                        ; tag when it isn't a string: its
                                        ; @no; this counts on that)
                bne     @other
; A constant's payload, XORed with N_NULL ^ C_NULL, is its keyword's
; token (null, false, true, and the packages gr ... con; see defs.s).
                lda     R0 + 1          ; as its keyword
                eor     #N_NULL ^ C_NULL
                jmp     PRKW
@other:         and     #$FF ^ TG_LIST ^ TG_DICT ; a list or a dict
                cmp     #TG_LIST
                beq     PRLIST
                jmp     (PRHOOK)        ; a function (PRFN), or EDEN.SYSTEM's
                                        ; memory block (PRMEM)

; Print the SAL characters at SA in quotes, with escapes.
; A character in ESCTAB (pkgs.s: pairs of the letter after '\' and the
; character it stands for) prints as its escape, searching the table from
; the end; any other control character or one of $7F and up prints as
; \xHH; the rest as themselves.  (X is negative after searching ESCTAB
; in vain, and PRCH keeps it: so after the \ and the letter, the x of
; \xHH, it says the two hex digits are to follow.)
; When the rest of the string won't fit on the row (QSPLIT, edit.s),
; it goes on on the next: '" +', LBREAK's new row, and '"' again.  The
; pieces read back as the same string, joined by + (a Return after a +
; doesn't end a statement), and each row fits: on the screen, and for
; Ctrl-E's editing, and in what to.str and os.save write, which to.val
; and os.load read as rows of at most 255.
; QSPLIT is asked only for the characters printed with fewer than 8
; columns left.  A character prints as 4 columns at most (\xHH), so with
; R columns left, the next (R - 8) / 4 after this one have 8 or more
; left: QCNT counts them down, and when it is negative they are worked
; out again.
PRQSTR:         jsr     QUOTE 
                stz     QCNT            ; (work them out first)
@loop:          jsr     CHKBRK          ; (Ctrl-C: stop)
                dec     QCNT
                bpl     @char
                jsr     ROWROOM         ; how many have 8 or more left
                sec
                sbc     #8
                bcc     @ask            ; this one hasn't: ask QSPLIT
                lsr     a
                lsr     a
                sta     QCNT
                bra     @char
@ask:           jsr     QSPLIT          ; (C set: split here)
                bcc     @char
                jsr     QUOTE           ; '" +' (PROPSP: the space and
                lda     #N_ADD          ; the +, listing.s)
                jsr     PROPSP
                jsr     LBREAK          ; a new row
                jsr     QUOTE           ; (QCNT is negative: it works
                                        ; them out again)
@char:          jsr     GETCH0
                bcs     @end
                ldx     #ESCEND - ESCTAB - 2 ; the last pair
@esc:           cmp     ESCTAB + 1,x    ; what it stands for
                beq     @escape
                dex
                dex
                bpl     @esc
                cmp     #' '
                bcc     @hex
                cmp     #$7F
                bcs     @hex
                jsr     PRCH
                bra     @loop
@hex:           pha                     ; (X negative)
                lda     #'x'
                bra     @bs
@escape:        lda     ESCTAB,x        ; the letter (\n for $0D: ESCTAB
@bs:            pha                     ; has it after \r)
                lda     #'\'
                jsr     PRCH
                pla
                jsr     PRCH
                txa                     ; an escape: done
                bpl     @loop
                pla                     ; \xHH: the hex digits
                jsr     PRBYTE          ; (the Monitor's)
                bra     @loop
@end:           jmp     QUOTE

; Print the list or dict in R0: [a, b, …] or {k: v, …}.
; A dict's entries block is a list of values too, key then value, so the
; same loop prints both, an item or a key at a time: in a dict, after
; the key it prints ": " and the value (PRDVAL), at the odd IDX.  The
; opening bracket stays on the 6502 stack, to tell which it is and to
; print the closing one.  Each item is printed by PRVAL, recursively, so
; IDX and OBJ are saved on the 6502 stack around it, and the length is
; read from the object each time, as LEN is not saved.
                .assert TG_DICT = TG_LIST | $10 && (TG_LIST & $10) = 0 && '{' - '[' = $20, error, "PRLIST"
PRLIST:         jsr     LISTINFO
                inc     LDEP            ; (a function in it is indented
                                        ; inside it: LISTFROM)
                lda     LROWS           ; the rows begun so far, for the
                pha                     ; closing }
                lda     R0              ; '[' for a list, '{' for a dict
                and     #TG_LIST ^ TG_DICT
                asl     a
                ora     #'['
                pha                     ; ('[' + 2 is ']', '{' + 2 is '}')
                jsr     PRCH
                stz     IDX
                stz     IDX + 1
@item:          lda     IDX             ; IDX < length?
                ldy     #L_LEN + 1
                cmp     (OBJ),y
                lda     IDX + 1
                iny
                sbc     (OBJ),y
                bcs     @end
; A list's item, or a dict's key.  If the item (the key's value, the
; next element) is a list, a dict or a function, it starts a new row,
; the first too; else the first follows the bracket, and the others
; follow a ", ", or a "," and a new row if they don't fit (measuring the
; item, or the key and the value: MENTRY).
                pla                     ; a list or a dict? (C set: a
                pha                     ; dict)
                cmp     #'{'
                jsr     NESTQ           ; (C clear: a list, dict or
                lda     IDX             ; function; Z set: the first)
                ora     IDX + 1
                bcs     @flat
                sec                     ; a list, dict or function: a
                bne     @sep            ; "," and a new row,
                jsr     LBREAK          ; or a new row alone for the first
                bra     @first
@flat:          beq     @first          ; the first: no separator
                lda     #<MENTRY        ; measure it (and ", " before it,
                ldx     #>MENTRY        ; and a "," or a closing bracket
                ldy     #3              ; after it)
                jsr     MEASURE         ; (C set: it doesn't fit)
@sep:           jsr     COMMA           ; (C set: "," and a new row)
@first:         jsr     PRITEM          ; the item or key
                pla                     ; a dict: ": " and the value
                pha
                cmp     #'{'
                bne     @next
                jsr     PRDVAL          ; (IDX is now the value's)
@next:          inc     IDX
                bne     @item
                inc     IDX + 1
                bra     @item
; A list or dict that took more than one row (one in it did, as LROWS
; shows) ends with its ] or } on a row of its own, as a block does
; (inside one the end of a row reads back as a space: SEMIQ, lex.s).
@end:           dec     LDEP
                pla                     ; the bracket
                ply                     ; and the rows before it
                cpy     LROWS
                beq     @close          ; one row: ] or } there
                pha
                jsr     LBREAK
                pla
@close:         inc     a
                inc     a
                jmp     PRCH

        .pushseg
        .segment "LANG"                 ; (for room)
; For PRLIST: C clear if item IDX of the list at OBJ (C clear), or the
; value after it, IDX + 1 (C set: a dict's key), is a list, a dict or
; a function (TG_LIST, TG_DICT and TG_FUNC: $A0, $B0, $C0).
; Adding $60 and C (whichever it is) takes those to $00-$21, and every
; other tag (defs.s) to $32 or more, wrapping past $FF; so the CMP sets
; C for those only.
                .assert TG_LIST = $A0 && TG_DICT = $B0 && TG_FUNC = $C0, error, "NESTQ"
                .assert TG_MEM = $D2 && TG_FLOAT = $80 && TG_STR = $90 && TG_LSTR = $92 && TG_BLK = $F0 && TG_BYTES = $F2, error, "NESTQ"
NESTQ:          ldy     #3              ; (the next element)
                bcs     @tag
                ldy     #0
@tag:           phy
                jsr     ELEMAT
                ply
                lda     (PTR2),y        ; its tag
                adc     #$60
                cmp     #$22
                rts

        .popseg

        .pushseg
        .segment "LANGM1"               ; (for room)
; Print a '"' (PRQSTR).
QUOTE:          lda     #'"'
                jmp     PRCH
        .popseg

; For MEASURE, from PRLIST: print item IDX of the list at OBJ, or if
; it is a dict, key IDX, ": " and its value (PRDVAL: ": " and the value
; after the key at IDX, from PRLIST too).  Each is printed as deep in
; the 6502 stack as PRLIST prints it (PRVCHK checks the depth): a list's
; item by a branch into PRITEM, a key by a JSR, and the value on into
; PRITEM.
MENTRY:         lda     (OBJ)           ; the header's type
                cmp     #TG_DICT
                bne     PRITEM          ; a list's item
                jsr     PRITEM          ; the key
PRDVAL:         lda     #':'
                jsr     PRCHSP
                inc     IDX             ; (even: no carry)
                                        ; (on into PRITEM: the value)

; Print item IDX of the list or dict at OBJ (PRLIST, MENTRY and PRDVAL).
; The item may be a list too: IDX and OBJ are kept on the 6502 stack
; meanwhile.
                .assert OBJ = IDX + 2, error, "PRITEM saves IDX and OBJ as 4 bytes"
PRITEM:         jsr     GETELEM         ; R0 = item IDX
                ldx     #3
@save:          lda     IDX,x           ; save IDX and OBJ
                pha
                dex
                bpl     @save
                jsr     PRVAL
                ldx     #$FC            ; X = -4 up to -1
@rest:          pla
                sta     IDX + 4,x       ; (wraps in zero page)
                inx
                bne     @rest
                rts
