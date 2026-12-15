; The VM: a compact 16-bit interpreter in the spirit of Sweet 16, for the
; parts of the interpreter where size matters more than speed
; (docs/vm.md).  Its registers are the word variables at REGS, shared
; with the 6502 code.
;
; 6502 code starts VM code with JSR VM; the VM code that follows ends
; with RTN, and the 6502 code goes on after that.  VM code can be
; entered again from 6502 code that VM code called: VM keeps the outer
; program counter on the 6502 stack.

VM:             pla                     ; the VM code follows the JSR
                tay
                pla
                tax
                lda     VPC + 1         ; keep the outer program counter
                pha
                lda     VPC
                pha
                sty     VPC
                stx     VPC + 1
; Do the next operation.  VPC points at the last byte used.
VNEXT:          jsr     VFETCH
                cmp     #$10
                bcc     @other
                tay
                and     #$0F            ; X = the register
                asl     a
                tax
                tya
                lsr     a               ; the operation
                lsr     a
                lsr     a
                and     #$1E
                tay
                lda     VREGOPS - 1,y
                pha
                lda     VREGOPS - 2,y
                pha
                rts
@other:         asl     a
                tax
                jmp     (VOPS,x)

; The next byte of VM code in A.  Keeps X and Y.
VFETCH:         inc     VPC
                bne     @1
                inc     VPC + 1
@1:             lda     (VPC)
                rts

; Set the carry from C, and zero from ACC.
VSETZC:         php
                pla
                sta     VC
; Set zero from ACC.
VSETZ:          lda     ACC
                ora     ACC + 1
                sta     VZ
                jmp     VNEXT

; Set zero from A, and carry from the flags on the stack.
VFLAGS:         sta     VZ
                pla
                sta     VC
                jmp     VNEXT

VSET:           jsr     VFETCH
                sta     REGS,x
                jsr     VFETCH
                sta     REGS + 1,x
                jmp     VNEXT

VLD:            lda     REGS,x
                sta     ACC
                lda     REGS + 1,x
                sta     ACC + 1
                bra     VSETZ

VST:            lda     ACC
                sta     REGS,x
                lda     ACC + 1
                sta     REGS + 1,x
                jmp     VNEXT

VLDB:           lda     (REGS,x)
                sta     ACC
                stz     ACC + 1
                jsr     VINC
                bra     VSETZ

VSTB:           lda     ACC
                sta     (REGS,x)
                jsr     VINC
                jmp     VNEXT

VLDW:           lda     (REGS,x)
                sta     ACC
                jsr     VINC
                lda     (REGS,x)
                sta     ACC + 1
                jsr     VINC
                bra     VSETZ

VSTW:           lda     ACC
                sta     (REGS,x)
                jsr     VINC
                lda     ACC + 1
                sta     (REGS,x)
                jsr     VINC
                jmp     VNEXT

; Add 1 to register X.
VINC:           inc     REGS,x
                bne     @1
                inc     REGS + 1,x
@1:             rts

VLDO:           jsr     VADDR
                lda     (VP)
                sta     ACC
                ldy     #1
                lda     (VP),y
                sta     ACC + 1
                bra     VSETZ

VSTO:           jsr     VADDR
                lda     ACC
                sta     (VP)
                ldy     #1
                lda     ACC + 1
                sta     (VP),y
                jmp     VNEXT

; VP = register X + the next byte.
VADDR:          jsr     VFETCH
                clc
                adc     REGS,x
                sta     VP
                lda     REGS + 1,x
                adc     #0
                sta     VP + 1
                rts

VADD:           lda     ACC
                clc
                adc     REGS,x
                sta     ACC
                lda     ACC + 1
                adc     REGS + 1,x
                sta     ACC + 1
                jmp     VSETZC

VSUB:           lda     ACC
                sec
                sbc     REGS,x
                sta     ACC
                lda     ACC + 1
                sbc     REGS + 1,x
                sta     ACC + 1
                jmp     VSETZC

VCPR:           lda     ACC
                sec
                sbc     REGS,x
                sta     VP
                lda     ACC + 1
                sbc     REGS + 1,x
                php
                ora     VP
                jmp     VFLAGS

VINR:           jsr     VINC
                bra     VREGZ

VDCR:           lda     REGS,x
                bne     @1
                dec     REGS + 1,x
@1:             dec     REGS,x
; Set zero from register X.
VREGZ:          lda     REGS,x
                ora     REGS + 1,x
                sta     VZ
                jmp     VNEXT

; Call a 6502 routine: A = ACC low, X = ACC high.  It returns ACC's new
; low byte in A (the high byte becomes 0) and the carry in C.
VCALL:          lda     VCALLS,x
                sta     VP
                lda     VCALLS + 1,x
                sta     VP + 1
VCALLP:         lda     ACC
                ldx     ACC + 1
                jsr     @go
                sta     ACC
                stz     ACC + 1
                jmp     VSETZC
@go:            jmp     (VP)

VNAT:           jsr     VFETCH
                sta     VP
                jsr     VFETCH
                sta     VP + 1
                bra     VCALLP

; Back to 6502 code, after this byte.
VRTN:           lda     VPC
                sta     VP
                lda     VPC + 1
                sta     VP + 1
                pla                     ; the outer program counter
                sta     VPC
                pla
                sta     VPC + 1
                inc     VP
                bne     @1
                inc     VP + 1
@1:             jmp     (VP)

; Branches: a signed offset from the next operation.
VBNC:           lda     VC
                lsr     a
                bcc     VBR
VSKIP:          jsr     VFETCH
                jmp     VNEXT
VBC:            lda     VC
                lsr     a
                bcc     VSKIP
VBR:            jsr     VFETCH
                ldx     #0
                cmp     #$80
                bcc     @fwd
                dex
@fwd:           clc
                adc     VPC
                sta     VPC
                txa
                adc     VPC + 1
                sta     VPC + 1
                jmp     VNEXT
VBZ:            lda     VZ
                beq     VBR
                bra     VSKIP
VBNZ:           lda     VZ
                bne     VBR
                bra     VSKIP

; Subroutines: the return address goes on the 6502 stack.
VBS:            jsr     VFETCH          ; the address
                sta     VP
                jsr     VFETCH
                sta     VP + 1
                lda     VPC + 1         ; where to come back to
                pha
                lda     VPC
                pha
                lda     VP              ; go there (minus 1)
                sec
                sbc     #1
                sta     VPC
                lda     VP + 1
                sbc     #0
                sta     VPC + 1
                jmp     VNEXT
VRS:            pla
                sta     VPC
                pla
                sta     VPC + 1
                jmp     VNEXT

VLDI:           jsr     VFETCH
                sta     ACC
                stz     ACC + 1
                jmp     VSETZ

; Compare ACC's low byte with the next byte.
VCPI:           jsr     VFETCH
                sta     VP
                lda     ACC
                sec
                sbc     VP
                php
                jmp     VFLAGS

VPHA:           lda     ACC + 1
                pha
                lda     ACC
                pha
                jmp     VNEXT

VPLA:           pla
                sta     ACC
                pla
                sta     ACC + 1
                jmp     VSETZ

VLDZ:           jsr     VFETCH
                tax
                lda     0,x
                sta     ACC
                stz     ACC + 1
                jmp     VSETZ

VSTZ:           jsr     VFETCH
                tax
                lda     ACC
                sta     0,x
                jmp     VNEXT

VPRC:           jsr     VFETCH
                jsr     PRCH
                jmp     VNEXT

; Register operations, from $1x (minus 1, for RTS).
VREGOPS:        .word   VSET - 1, VLD - 1, VST - 1, VLDB - 1, VSTB - 1
                .word   VLDW - 1, VSTW - 1, VLDO - 1, VSTO - 1, VADD - 1
                .word   VSUB - 1, VCPR - 1, VINR - 1, VDCR - 1, VCALL - 1

; The others, $00-$0F.
VOPS:           .word   VRTN, VBR, VBNC, VBC, VBZ, VBNZ, VBS, VRS
                .word   VNAT, VLDI, VCPI, VPHA, VPLA, VLDZ, VSTZ, VPRC

; 6502 routines that VM code calls with v_call.
VCALLS:         .word   GETB, PRCH, COMMA, PRSPC, LINPRTW, LCHK
                .word   TIMES3, ALLOCBLK, ARGCLAMP
VC_GETB         = 0
VC_PRCH         = 1
VC_COMMA        = 2
VC_PRSPC        = 3
VC_LINPRT       = 4
VC_LCHK         = 5
VC_TIMES3       = 6
VC_ALLOCBLK     = 7
VC_ARGCLAMP     = 8
