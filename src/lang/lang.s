; The new language: replaces Applesoft at $D000-$F7FF.
;
; Design: docs/values.md, docs/programs.md, docs/syntax.md and
; docs/implementation.md.  This is step 3 of docs/implementation.md: a
; prompt that tokenizes a line, lists it back and runs it, with lists,
; dicts, methods and global variables.  There is no garbage collector yet.

        .setcpu "65C02"
        .include "edasm.inc"

        .include "zp.s"

        .include "defs.s"

; ---------------------------------------------------------------------------

        .segment "LANGV"
; Applesoft's entry points: the Monitor's Ctrl-B and Ctrl-C, and the
; autostart ROM when there is no disk, come here.  $E006 is the checksum
; byte that tools/romsum.py fills in.
        jmp     COLD                    ; $E000
        jmp     WARM                    ; $E003
        .byte   0                       ; $E006

        .segment "LANG"
        .include "fp.s"
        .include "main.s"
        .include "lex.s"
        .include "listing.s"

        .segment "LANG2"
        .include "stmt.s"
        .include "funcs.s"
        .include "expr.s"
        .include "value.s"
        .include "ops.s"
        .include "lists.s"
        .include "dicts.s"
        .include "pkgs.s"

        .segment "LANGCX"
        .include "gc.s"

        .include "edit.s"

        .include "patches.s"
