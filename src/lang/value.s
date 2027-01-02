; Values: the value stack, the heap allocator, strings and numbers, with
; the arithmetic operators, and type checks.  (The other operators and
; printing values are in ops.s.)
;
; A value is 3 bytes: a tag, then two payload bytes (docs/values.md and
; the TG_ constants in defs.s).  In zero page a value register is laid
; out the same way, so R0 = tag, R0 + 1 = low, R0 + 2 = high:
;
;   integer      $00 or $FF, low, high   (24-bit two's complement whose
;                                         top byte is the tag: -65536 to
;                                         65535)
;   inline str   $04-$06, chars          (0, 1 or 2 characters: the
;                                         length is tag - $04)
;   constant     $07, n, 0               (null, false, true, packages)
;   name         $08, addr               (a name in the code, internal)
;   heap object  tag, addr               (float, string, list, dict,
;                                         function, block: addr points
;                                         at the object's header)
;
; A heap object starts with a 3-byte header: its type (the same as the
; tag of values that point to it), then its size in bytes, header
; included, low byte first.  HDRLEN = 3.
;
; The value registers R0, R1 and R2 and the value stack are the roots the
; garbage collector (gc.s) knows about.  By convention a routine takes its
; operand in R0 (and R1, R2) and leaves its result in R0.
;
; Memory, as built: the heap grows up from HEAPLO ($1F00), with HEAPNX
; the next free byte; the value stack grows down from the top of memory
; (VSTOP, $C000, or lower under EDEN.SYSTEM) towards it, with VSP the
; address of the value on top.
;
; EDEN.SYSTEM's memory blocks (fixed memory that a heap object stands
; for) may be anywhere between: the heap goes round them.  HEAPLIM is the
; page that objects must end below (the page before the next block above
; HEAPNX, or $FF): an object that doesn't fit there goes past the block,
; and HOLEHK (EDEN.SYSTEM's) makes the space up to the block's end a
; dead object, which the heap's walks step over like any other.  VSFLR
; is the page the value stack must stay at or above (the end of the
; highest block, or 0).  Without EDEN.SYSTEM there are no blocks.

; ---------------------------------------------------------------------------
; The value stack.  VSP points at the first byte of the value on top; the
; stack grows down, so the value under it is at VSP + 3, and the last
; byte of the value N down from the top is at VSP + 3 * N + 2.

; Push R0 on the value stack.  Out of memory if the stack would run into
; the heap.  Keeps X.
; HOT: 4% of the time in list indexing, and 1% or more in every
; benchmark profiled.  Measure before making it slower
; (docs/implementation.md, "Speed").
PUSH:           lda     #3
                jsr     VALLOC
                ldy     #2              ; copy tag, low and high
@copy:          lda     R0,y
                sta     (VSP),y
                dey
                bpl     @copy
                rts

; Make room for A bytes on the value stack: VSP -= A, and an out of
; memory error if VSP is then below HEAPNX (the stack has run into the
; heap) or below page VSFLR (into a memory block).  The new bytes are not
; cleared.  Keeps X and Y.
; HOT: 3% of the time in list indexing, and 1% or more in 10 of the 12
; benchmarks.  Measure before making it slower (docs/implementation.md,
; "Speed").
VALLOC:         eor     #$FF            ; VSP - A
                sec                     ; (VSP + ~A + 1 is VSP - A)
                adc     VSP
                sta     VSP
                bcs     @1              ; C clear: a borrow from the high
                dec     VSP + 1         ; byte
@1:             cmp     HEAPNX          ; mustn't run into the heap
                lda     VSP + 1         ; (A still held VSP's low byte:
                sbc     HEAPNX + 1      ; C clear if VSP < HEAPNX)
                bcc     MEMERR
                lda     VSP + 1         ; (a block ends at a page start)
                cmp     VSFLR
                bcc     MEMERR
                rts
; The out of memory error, shared by the allocator and the lists code.
MEMERR:         ldx     #ERRMEM
                jmp     ERROR

; Pop the value on top of the value stack into R0.
POP:            jsr     PEEK
                lda     #3              ; (and fall into DROP)
; Drop A bytes from the value stack: VSP += A.  Keeps X and Y.
DROP:           clc
                adc     VSP
                sta     VSP
                bcc     @1
                inc     VSP + 1
@1:             rts

; A and Y = where the value under the NARGS values on top of the value
; stack has its last byte, 3 * NARGS + 2, with C clear.  (NARGS is
; small: no carry from the ASL or the ADCs.)
NARGY:          lda     NARGS
                asl     a               ; 2 * NARGS
                adc     NARGS           ; 3 * NARGS
                adc     #2              ; its high byte
                tay
                rts
; R0 = that value (for a call, the function or the object a method is
; called on, which was pushed before its arguments).  The stack is not
; changed.
PEEKN:          jsr     NARGY
                .byte   $2C             ; (skip the LDY: a BIT of $02A0)
; R0 = the value on top of the value stack, or (PEEKY) the one whose last
; byte is Y bytes from the top (Y = 3 * N + 2 for the value N down).
; The stack is not changed.  Uses X and Y.
PEEK:           ldy     #2
; HOT: 4% of the time in list indexing, and 2% or more in every
; benchmark profiled.  Measure before making it slower
; (docs/implementation.md, "Speed").
PEEKY:          ldx     #2              ; copy the high byte first, down
@copy:          lda     (VSP),y         ; to the tag
                sta     R0,x
                dey
                dex
                bpl     @copy
                rts

; ---------------------------------------------------------------------------
; The heap: allocation moves HEAPNX up (past any memory block in the
; way), and when there is no room, the collector (gc.s) runs.  Anything that can allocate can move objects: see
; "Rules for the interpreter" in docs/values.md.  Only values in the
; roots (R0-R2, ENV, FENV, the value stack) and the raw pointers OBJ, SA
; and SB, which the collector moves with their objects, survive an
; allocation; any other pointer into the heap (PTR1, PTR2, ...) must be
; worked out again afterwards.

RESERVE         = $100                  ; kept free for the value stack

; Allocate a heap string of CNT characters (3 or more).  PTR1 is the
; object, and PTR2 is where the characters go.  (Here, before ALLOCH,
; in MEMERR's reach.)
; A short string has a 1-byte length and a long one 2; the high byte
; written for a short one is overwritten by its characters.
NEWSTR:         ldy     #TG_STR
                ldx     #HDRLEN + 1     ; where the characters go
                lda     CNT + 1
                beq     @short
                ldy     #TG_LSTR        ; 256 or more: a 2-byte length
                inx
@short:         phx                     ; (the offset; Y keeps the tag)
                txa                     ; T0, T1 = the size: the offset
                clc                     ; of the characters plus CNT
                adc     CNT
                sta     T0
                lda     CNT + 1
                adc     #0
                sta     T1
                bcs     MEMERR          ; (over 64K)
                tya                     ; the tag
                jsr     ALLOCH
                ldy     #HDRLEN         ; the length, after the header
                lda     CNT
                sta     (PTR1),y
                iny
                lda     CNT + 1
                sta     (PTR1),y
                pla                     ; PTR2 = PTR1 + the offset
                ldx     PTR1
                stx     PTR2
                ldx     PTR1 + 1
                stx     PTR2 + 1
; Add A to PTR2.
; HOT: 2% of the time in making garbage (2% in collecting with live
; data).  Measure before making it slower (docs/implementation.md,
; "Speed").
ADDP2:          clc
                adc     PTR2
                sta     PTR2
                bcc     @1
                inc     PTR2 + 1
@1:             rts

; Allocate an object of type A and size T0 (low), T1 (high), with its
; header and the rest zero (so its values are integers); it is at PTR1.
; Returns the type in A.  Keeps T0-T3 and PTR2 (which mustn't point into
; anything that can move: see gc.s).  Uses X and Y.
; It tries at HEAPNX (past memory blocks it doesn't fit below: ATRY); if
; there is no room it collects and tries again, and if there is still no
; room it is an out of memory error.  But while Ctrl-E's listing is
; printed (EDITF $43), which has pointers into the code it lists that
; the collector wouldn't move, it doesn't collect (edit.s, EPUSH).
; HOT: 4% of the time in making garbage (4% in collecting with live
; data).  Measure before making it slower (docs/implementation.md,
; "Speed").
ALLOCH:         pha                     ; save the type
                jsr     ATRY
                bcc     @fits
                lda     EDITF           ; (C set if it is $43)
                cmp     #$43
                beq     @full
                jsr     COLLECT
                jsr     ATRY
@full:          bcs     MEMERR
; Zero the new object, whole pages first and then the T0 bytes left.
@fits:          jsr     @here
                lda     #0
                tay
                ldx     T1              ; whole pages
                beq     @part
@page:          sta     (PTR1),y
                iny
                bne     @page
                inc     PTR1 + 1        ; (PTR1 is set again below)
                dex
                bne     @page
@part:          ldy     T0              ; then bytes T0 - 1 down to 0 of
                beq     @zeroed         ; what is left
@byte:          dey
                sta     (PTR1),y
                bne     @byte
@zeroed:        jsr     @here           ; PTR1 = the object again
                ldy     #1              ; write the header at PTR1: size
                lda     T0              ; T0 (low), T1 (high), each added
                sta     (PTR1),y        ; to HEAPNX as it goes, to move
                clc                     ; HEAPNX past it
                adc     HEAPNX
                sta     HEAPNX
                iny
                lda     T1
                sta     (PTR1),y
                adc     HEAPNX + 1
                sta     HEAPNX + 1
                pla                     ; and the type (which is returned
                sta     (PTR1)          ; in A)
                rts
@here:          lda     HEAPNX          ; PTR1 = where it goes
                sta     PTR1
                lda     HEAPNX + 1
                sta     PTR1 + 1
                rts
; C clear if the object (T0, T1 bytes) fits at HEAPNX.  If it doesn't,
; HOLEHK (defs.s) may step HEAPNX past the memory block above it (C
; clear: try again).  (The editor's EPUSH tries first, too.)
ATRY:           jsr     FITS
                bcc     @rts
                jsr     HOLEHK
                bcc     ATRY
@rts:           rts
; C clear if T0, T1 more bytes fit in the heap: ending below page HEAPLIM
; (before the next memory block), and leaving RESERVE for the value
; stack, HEAPNX + size + RESERVE < VSP.  Uses X.
FITS:           lda     HEAPNX
                clc
                adc     T0
                tax                     ; X, A = HEAPNX + size
                lda     HEAPNX + 1
                adc     T1
                bcs     @rts            ; past $FFFF
                cmp     HEAPLIM         ; (C clear: below it)
                bcs     @rts
                adc     #>RESERVE       ; (RESERVE is whole pages)
                bcs     @rts
                cpx     VSP             ; C clear if it is below VSP
                sbc     VSP + 1
@rts:           rts

; Collect garbage, with the internal $Cxxx ROM switched in.  Everything
; may move, the running code's block too: CODEP and TOKP, which point
; into it, are offsets in it while the collector runs (UNBASE), and
; addresses in it again after (REBASE), from CODEBV's new address (GC
; calls both, in the internal ROM, where there is room).
; Keeps T0-T3 (GC saves them, in the internal ROM too).
; GC itself is in the internal $Cxxx ROM (segment LANGCX), which is only
; visible while SETCXROM is on; CXCALL (pkgs.s) puts the switch back as
; it was, since a caller (a math handler, through MCALL) may already be
; running there.  (It calls through MH, the method handler, which nothing
; reads once the handler has been called.)
COLLECT:        lda     #<GC
                sta     MH
                lda     #>GC
                sta     MH + 1
                jsr     CXCALL
                jmp     (GCHOOK)        ; (an RTS, or EDEN.SYSTEM's
                                        ; MEMHOOK: it must keep T0-T3)

; UNBASE: CODEP and TOKP as offsets in the running code (less CODEBLK,
; SUBBASE, stmt.s); REBASE: as addresses again (ADDBASE).  Keep T0-T3.
; (C set for UNBASE, clear for REBASE: @one keeps it for the second.)
UNBASE:         sec
                .byte   $24             ; (skip the CLC: a BIT of $18)
REBASE:         clc
                ldx     #CODEP
                jsr     ONEBASE
                ldx     #TOKP
; ONEBASE: the same for the address at X (in page 0) alone.
ONEBASE:        php
                lda     0,x
                ldy     1,x
                bcc     @add
                jsr     SUBBASE
                bra     @put
@add:           jsr     ADDBASE
@put:           plp
PUTXY:          sta     0,x
                sty     1,x
                rts

; ---------------------------------------------------------------------------
; Strings.  A view of a string is a pointer and a 16-bit length: SA and
; SAL, or SB and SBL (SB - SA = 4).  Routines that take a view take X =
; 0 for SA or 4 for SB, and use (SA,X) and SAL,X to reach either one.
;
; A heap string is a header, then the length (1 byte for a short string,
; TG_STR, of 3-255 characters; 2 bytes, low first, for a long one,
; TG_LSTR, of 256 or more), then the characters.  A string of 0-2
; characters is always inline, and a short one is never long, so equal
; strings have one representation.

; Point SA/SAL (Y = 0) or SB/SBL (Y = 4) at the characters of the string
; in the register at X (VIEWR0: SA at R0).  C set if it isn't a string.
; A name (TG_NAME) counts as a string: it is laid out like a short one.
; For an inline string the view points at the register itself, so the
; register mustn't change while the view is used.  Uses X, and PTR2 for
; a heap string.
; (VIEW2, VIEWR1B and VIEWR0 are here, before VIEW, to reach it.)
;
; SA = the string R0 and SB = the string R1.  C set if either isn't one.
; (VIEWR1B: SB = the string R1 alone, for DFIND, dicts.s.)
VIEW2:          jsr     VIEWR0
                bcs     VIEWRTS
VIEWR1B:        ldx     #R1
                ldy     #SB - SA
                bra     VIEW
VIEWR0:         ldx     #R0
                ldy     #0
; HOT: 4% of the time in dict fields (2% in slicing strings).  Measure
; before making it slower (docs/implementation.md, "Speed").
VIEW:           lda     0,x
                cmp     #TG_STR0        ; below $04: not a string
                bcc     @no
                cmp     #TG_CONST       ; $04-$06: inline
                bcs     @heap
                .assert TG_STR0 & 3 = 0, error, "VIEW: TG_STR0"
                eor     #TG_STR0        ; inline: the length, 0-2 (C
                sta     SAL,y           ; stays clear, for the return)
                lda     #0
                sta     SAL + 1,y
                sta     SA + 1,y        ; (in zero page)
                inx                     ; characters are in the register
                txa
                sta     SA,y
                rts
; A heap tag, or TG_NAME: TG_STR and TG_LSTR differ only in bit 1, which
; no other tag of $07 and up has but TG_CONST, TG_MEM and TG_BYTES, and
; clearing it leaves those different from TG_STR and TG_NAME.  (So A is
; the tag with bit 1 clear at @no: PRVAL, ops.s, counts on that.)
                .assert TG_LSTR = TG_STR | 2 && (TG_STR & 2) = 0 && (TG_NAME & 2) = 0, error, "VIEW: TG_LSTR"
@heap:          and     #$FF ^ 2
                cmp     #TG_STR         ; (or TG_LSTR)
                beq     @str
                cmp     #TG_NAME        ; (laid out like a short string)
                bne     @no
@str:           lda     1,x             ; PTR2 = the object
                sta     PTR2
                lda     2,x
                sta     PTR2 + 1
                lda     0,x
                phy
                plx                     ; X = which view
                ldy     #HDRLEN
                cmp     #TG_LSTR        ; C set: a long string
                lda     (PTR2),y        ; length
                sta     SAL,x
                lda     #0              ; (a short string: high byte 0)
                bcc     @short
                iny
                lda     (PTR2),y
@short:         sta     SAL + 1,x
                lda     #HDRLEN + 1     ; the characters follow: past a
                adc     PTR2            ; 1-byte length, or 2 (C set by
                                        ; the CMP: a long string)
                sta     SA,x
                lda     PTR2 + 1        ; (no carry out: a string is
                adc     #0              ; never in page $FF, so C is
                sta     SA + 1,x        ; clear, for the return)
                rts
@no:            sec
VIEWRTS:        rts                     ; (VIEW2's too)

; The next character of view X (0 for SA, 4 for SB) in A, moving the view
; on.  C set if there are none left.  Keeps X.  (GETCH0: view SA.)
GETCH0:         ldx     #0
; HOT: 3% of the time in dict fields (2% in making garbage).  Measure
; before making it slower (docs/implementation.md, "Speed").
GETCH:          lda     SAL,x           ; one fewer left: the low byte
                bne     @1              ; is enough unless it is 0, and
                lda     SAL + 1,x       ; then the length is 0 (the end)
                sec                     ; if the high byte is 0 too
                beq     GETEND
                dec     SAL + 1,x
@1:             dec     SAL,x
                lda     (SA,x)          ; the character
                inc     SA,x            ; and move on past it
                bne     @2
                inc     SA + 1,x
@2:             clc
GETEND:         rts                     ; (COPYV's end too)

; Copy view SA, then view SB, to PTR2.
COPYAB:         jsr     COPYV0
                ldx     #SB - SA
                .byte   $2C             ; (skip the LDX: a BIT of $00A2)
; Copy the rest of view X (COPYV0: SA) to PTR2, moving PTR2 on.
COPYV0:         ldx     #0
COPYV:          jsr     GETCH
                bcs     GETEND
                sta     (PTR2)
                inc     PTR2
                bne     COPYV
                inc     PTR2 + 1
                bra     COPYV

; R0 = the integer A (low), X (high), 0-65535.
SETINT:         stz     R0
                sta     R0 + 1
                stx     R0 + 2
SETRTS:         rts                     ; (INTCHK's too)

; ---------------------------------------------------------------------------
; Numbers, and the arithmetic operators.  Integers are inline; floats
; are 4-byte Wozniak floats (fp.s), boxed on the heap (a header and the
; 4 bytes) whenever an operation gives one.  Arithmetic on floats is done
; in the FAC and ARG (fp.s) and the result turned back into a value by
; FAC2VAL, which keeps numbers canonical: a whole result from -65536 to
; 65535 is always an integer.
;
; + - * / (APPLY, expr.s, comes to OPADD ... OPDIV with the left operand
; in R0, the right in R1, and X = 0, 2, 4, 6: ops.s).  Two integers are
; added or subtracted as 24-bit numbers (the tag is the top byte), and
; the result becomes a float only if it leaves the integer range;
; everything else goes through floating point, but for + of two strings,
; which joins them.  There is no conversion between types: anything else
; is a type error.
;
; (The operators are here, among the routines they use, so that those
; are in a branch's reach: ADDC falls into INTCHK, OPMUL and OPDIV into
; FLOATOP, and the others branch to FLOATOP and CONCAT.)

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
                                        ; (on into INTCHK: a float if out
                                        ; of range)
; R0 holds a 24-bit result; if it is outside the integer range (its top
; byte isn't $00 or $FF), make it a float.
INTCHK:         lda     R0              ; (not ISINT: this is on every
                beq     SETRTS          ; integer result's path)
                cmp     #$FF
                beq     SETRTS
                ldx     #R0
                jsr     INT2FAC         ; (any 24-bit integer is exact)
                bra     FAC2VAL

; a - b: integers as a + ~b + 1 (in 24 bits, as two's complement: R1
; is complemented in place, all 3 bytes, from X = 2 down), anything else
; in floating point.
OPSUB:          jsr     BOTHINT
                ldx     #2              ; (if not, FLOATOP's -)
                bcs     FLOATOP
@not:           lda     R1,x            ; ~b
                eor     #$FF
                sta     R1,x
                dex
                bpl     @not
                sec                     ; a + ~b + 1
                bra     ADDC

; Make a string value in R0 from the view SA.
MKSTR:          stz     SBL             ; (SB empty: nothing to add)
                stz     SBL + 1
; R0 = the strings at SA and SB, one after the other.  The result is built
; in IV or on the heap before R0 is changed, since the views may point
; into R0 and R1.  A result of 0-2 characters is inline, 3-255 a short
; string, and 256 or more a long one; more than 65,535 is a string too
; long error.  May allocate (the collector moves SA and SB with it).
CONCAT:         lda     SAL             ; CNT = the total length
                clc
                adc     SBL
                sta     CNT
                lda     SAL + 1
                adc     SBL + 1
                sta     CNT + 1
                bcs     @long           ; over 65,535
                bne     @heap           ; 256 or more
                lda     CNT
                cmp     #3
                bcs     @heap
                adc     #TG_STR0        ; (C clear) inline
                sta     IV              ; tag $04 + length, payload zero
                stz     IV + 1          ; (unused bytes must be 0, so that
                stz     IV + 2          ; values compare bytewise)
                lda     #IV + 1         ; copy the characters into IV
                sta     PTR2
                stz     PTR2 + 1
                jsr     COPYAB
                bra     IVTOR0
@heap:          jsr     NEWSTR
                jsr     COPYAB
                lda     (PTR1)          ; the tag is the header's type
                bra     SETR0
@long:          jmp     LONGERR

; Point R0 at the heap object at PTR1, with tag A (ALLOCR0: a new one,
; from ALLOCH, of type A and size T0, T1).
ALLOCR0:        jsr     ALLOCH
SETR0:          sta     R0
                lda     PTR1
                sta     R0 + 1
                lda     PTR1 + 1
                sta     R0 + 2
                rts

; Not two integers: two strings are joined, anything else must be two
; numbers (FLOATOP's +, X = 0, skipping OPMUL's LDX with a $2C: a BIT of
; $04A2, the screen).
ADDSTR:         jsr     VIEW2           ; two strings?
                ldx     #0              ; (if not, FLOATOP's +)
                bcc     CONCAT
                .byte   $2C             ; (skip the LDX)
; a * b and a / b: always in floating point (FAC2VAL makes a whole
; result an integer again, so 6 / 2 is 3).  APPLY comes to each with X
; already FLOATOP's 4 or 6 (its OPTAB offset); OPMUL sets it, for
; math.floor's call (pkgs.s), but OPDIV has only APPLY's.
; (FLOATOP checks that both are numbers itself: anything else is a type
; error there, VAL2FAC.)
OPMUL:          ldx     #4
OPDIV:                                  ; (on into FLOATOP)
; Do a floating-point operation on R0 and R1: X is 0 (+), 2 (-), 4 (*)
; or 6 (/).  The result goes in R0 (FAC2VAL, which it falls into).  (Both
; must be numbers: VAL2FAC gives a type error otherwise.)
FLOATOP:        phx
                jsr     LEFTRIGHT
                plx
                jsr     FOPJMP
; Make the FAC a value in R0: an integer if it is a whole number in the
; integer range, otherwise a new float on the heap (which may collect:
; the FAC is not touched by the collector).
FAC2VAL:        jsr     FACINT          ; C set: the integer is in IV
                bcs     IVTOR0
                lda     #HDRLEN + 4     ; header and a 4-byte float
                sta     T0
                stz     T1
                lda     #TG_FLOAT
                jsr     ALLOCR0
                ldx     #R0
                jsr     PAYLD
                tax                     ; MOVMF wants X low, Y high
                jmp     MOVMF

; (Here, after FAC2VAL, so that it can branch to IVTOR0.)
;
; Copy a register to R0 (ENVTOR0, IVTOR0, R2TOR0, R1TOR0), or the register
; at X to the one at Y (MOVR: X and Y are zero-page addresses, and any
; 3 bytes can be copied this way).
; Each entry loads X and then skips the following LDX instructions: the
; $2C is the opcode of BIT absolute, which swallows the next LDX # (2
; bytes) as its operand and only reads memory, changing nothing but the
; flags.  (Each $2C reads an address $xxA2, where xx is the next register:
; not the I/O page.)
                .assert IV < $C0 && R2 < $C0 && R1 < $C0, error, "BIT of I/O"
ENVTOR0:        ldx     #ENV            ; R0 = the global environment
                .byte   $2C             ; (each skips the next LDX)
IVTOR0:         ldx     #IV             ; R0 = IV (a value built there)
                .byte   $2C
R2TOR0:         ldx     #R2
                .byte   $2C
R1TOR0:         ldx     #R1
                ldy     #R0
; There is no STA zp,Y, so the stores use absolute,Y addressing ("a:")
; on the zero-page address.
; HOT: 4% of the time in making garbage, and 1% or more in every
; benchmark profiled.  Measure before making it slower
; (docs/implementation.md, "Speed").
MOVR:           lda     0,x
                sta     a:0,y
                lda     1,x
                sta     a:1,y
                lda     2,x
                sta     a:2,y
                rts

; A (low), Y = where the payload of the object that the register at X
; points to starts, after its header.  (X may be any zero-page address
; whose next two bytes are the pointer: BLKSA, lists.s, passes
; PTR1 - 1.)  Keeps X.
PAYLD:          ldy     2,x
                lda     1,x
                clc
                adc     #HDRLEN
                bcc     @1
                iny
@1:             rts

; Left operand (R0) in the ARG, right operand (R1) in the FAC.
; (The FAC is the only register a number can be loaded into, so the left
; one is loaded there and swapped into the ARG: loading the right one
; then leaves the ARG alone.)
LEFTRIGHT:      ldx     #R0
                jsr     VAL2FAC
                jsr     WSWAP
                ldx     #R1             ; (falling into VAL2FAC)
; Load the number in the register at X (R0 or R1) into the FAC.  A type
; error if it isn't a number.
VAL2FAC:        lda     0,x             ; the tag plus 1: 1 or 0 for an
                inc     a               ; integer
                cmp     #2
                bcc     @int
                cmp     #TG_FLOAT + 1
                bne     TYPERR2
                jsr     PAYLD           ; the float is after the header
                jmp     MOVFM           ; (A low, Y high)
@int:           jmp     INT2FAC

; The routines of fp.s, each FAC = ARG op FAC, indexed by X in FLOATOP.
; (SCALE, fp.s, calls WFMUL and DIVIDE through FOPJMP too, with X = 4
; and 6.)
FOPTAB:         .word   WFADD, WFSUB, WFMUL, DIVIDE
FOPJMP:         jmp     (FOPTAB,x)

; ---------------------------------------------------------------------------
; Checking types.  (Here, last, so that TYPERR2 is in reach of
; VAL2FAC above and of the operators in ops.s, below.)

; R0 must be a boolean; return its payload (C_FALSE or C_TRUE) in A.
; Anything else (including null) is a type error.
                .assert C_TRUE = C_FALSE + 1 && C_FALSE = 1, error, "BOOLR0"
; (BOOLARG0: R0 = the first argument first.)
BOOLARG0:       jsr     ARG0R0
BOOLR0:         lda     R0
                cmp     #TG_CONST
                bne     TYPERR2
                lda     R0 + 1          ; 1 or 2, less 1, is 0 or 1; null
                dec     a               ; (0) becomes $FF, packages more
                cmp     #2
                bcs     TYPERR2         ; not false or true
                inc     a
                rts

; The register at X must be an integer; make it the unsigned 16-bit
; integer with the same low 16 bits (so -1 becomes 65535), for an address
; or a count (ARGINT, pkgs.s; gr.s).  A float is a type error.
INTX:           lda     0,x             ; the tag: 0 or $FF (negative:
                jsr     ISINT           ; drop the top byte)
                bcs     TYPERR2
                stz     0,x
                rts
TYPERR2:        jmp     TYPERR

; C clear if both R0 and R1 are integers.
BOTHINT:        lda     R0
                jsr     ISINT
                bcs     ISRTS
                lda     R1
                bra     ISINT

; C clear if the tag in A is a number (ISINT: an integer, 0 or $FF).
; Keeps X and Y.
ISNUM:          cmp     #TG_FLOAT
                bne     ISINT
                lda     #0              ; a float: as if an integer
; Map 0 and $FF to 0 and everything else to 1 or more: CMP #$FF sets C
; only for $FF, and adding that carry turns $FF into 0.
ISINT:          cmp     #$FF            ; ($FF + C is 0)
                adc     #0
                cmp     #1              ; C clear only for 0
ISRTS:          rts
