; Macros for writing VM code (docs/vm.md).  Register operands are the
; register numbers from zp.s (rACC, rCODEP, …).

; Register operations: the high 4 bits are the operation, the low 4 the
; register.
.macro  v_set   r, v                    ; Rr = v
        .byte   $10 | (r), <(v), >(v)
.endmacro
.macro  v_ld    r                       ; ACC = Rr
        .byte   $20 | (r)
.endmacro
.macro  v_st    r                       ; Rr = ACC
        .byte   $30 | (r)
.endmacro
.macro  v_ldb   r                       ; ACC = byte at Rr; Rr += 1
        .byte   $40 | (r)
.endmacro
.macro  v_stb   r                       ; byte at Rr = ACC; Rr += 1
        .byte   $50 | (r)
.endmacro
.macro  v_ldw   r                       ; ACC = word at Rr; Rr += 2
        .byte   $60 | (r)
.endmacro
.macro  v_stw   r                       ; word at Rr = ACC; Rr += 2
        .byte   $70 | (r)
.endmacro
.macro  v_ldo   r, o                    ; ACC = word at Rr + o
        .byte   $80 | (r), (o)
.endmacro
.macro  v_sto   r, o                    ; word at Rr + o = ACC
        .byte   $90 | (r), (o)
.endmacro
.macro  v_add   r                       ; ACC += Rr
        .byte   $A0 | (r)
.endmacro
.macro  v_sub   r                       ; ACC -= Rr
        .byte   $B0 | (r)
.endmacro
.macro  v_cpr   r                       ; compare ACC with Rr
        .byte   $C0 | (r)
.endmacro
.macro  v_inr   r                       ; Rr += 1
        .byte   $D0 | (r)
.endmacro
.macro  v_dcr   r                       ; Rr -= 1
        .byte   $E0 | (r)
.endmacro
.macro  v_call  n                       ; call 6502 routine n of VCALLS
        .assert (n) < 16, error, "VM call number too big"
        .byte   $F0 | (n)
.endmacro

; Other operations.
.macro  v_rtn                           ; go on in 6502 code after this
        .byte   $00
.endmacro
.macro  vbranch op, t
        .byte   op, <((t) - * - 1)
        .assert (t) - * >= -128 && (t) - * <= 127, error, "VM branch too far"
.endmacro
.macro  v_br    t                       ; branch always
        vbranch $01, t
.endmacro
.macro  v_bnc   t                       ; branch if carry clear
        vbranch $02, t
.endmacro
.macro  v_bc    t                       ; branch if carry set
        vbranch $03, t
.endmacro
.macro  v_bz    t                       ; branch if zero (or equal)
        vbranch $04, t
.endmacro
.macro  v_bnz   t                       ; branch if not zero
        vbranch $05, t
.endmacro
.macro  v_bs    addr                    ; call VM subroutine
        .byte   $06, <(addr), >(addr)
.endmacro
.macro  v_rs                            ; return from VM subroutine
        .byte   $07
.endmacro
.macro  v_nat   addr                    ; call 6502 routine at addr
        .byte   $08, <(addr), >(addr)
.endmacro
.macro  v_ldi   b                       ; ACC = byte b
        .byte   $09, (b)
.endmacro
.macro  v_cpi   b                       ; compare ACC's low byte with b
        .byte   $0A, (b)
.endmacro
.macro  v_pha                           ; push ACC on the 6502 stack
        .byte   $0B
.endmacro
.macro  v_pla                           ; pull ACC from it
        .byte   $0C
.endmacro
.macro  v_ldz   z                       ; ACC = the byte at zero page z
        .byte   $0D, (z)
.endmacro
.macro  v_stz   z                       ; zero page z = ACC's low byte
        .byte   $0E, (z)
.endmacro
.macro  v_prc   c                       ; print character c
        .byte   $0F, (c)
.endmacro
