; Eden, the language in the ROM: the top-level file that ca65 assembles.
; It replaces Applesoft at $D000-$F7FF, and spills into blocks of the
; internal $Cxxx ROM and the Monitor that the stock firmware no longer
; needs (lang.cfg lists them, patches.s says what they were).
;
; The language is described in docs/reference.md, and its reasons in
; docs/syntax.md; docs/implementation.md describes the interpreter,
; docs/values.md how values look in memory and the collector, and
; docs/programs.md the tokenized code (docs/history.md is the log of how
; it was built).
;
; What is built: the prompt and its screen editor, numbers, strings,
; lists, dicts, methods, variables, blocks, if/else, both kinds of for,
; for in list and dict literals, functions and closures, the packages
; con, hw, to and math, and a compacting garbage collector.
;
; This file only includes the others, in the segments they go in.  How
; the pieces fit:
;
;   zp.s       zero page and fixed memory (no code)
;   defs.s     tags, tokens, error numbers, object layouts (no code)
;   fp.s       Wozniak's floating point, and decimal input and output
;   main.s     cold and warm start, the prompt loop, errors, messages
;   lex.s      the lexer, and NEXT, which gives every routine its tokens
;   listing.s  printing tokenized code back as text
;   stmt.s     statements and blocks (let, if/else, for, break...)
;   funcs.s    functions: parsing them, closures, calls, return
;   expr.s     expressions: one routine both checks and evaluates
;   value.s    the value stack, the heap allocator, numbers and strings
;   ops.s      the binary operators, and printing values
;   lists.s    lists, indexing, and the methods of lists and strings
;   dicts.s    dicts, variables and assignment
;   pkgs.s     the packages con, hw, to and math
;   gc.s       the garbage collector (in the internal $Cxxx ROM)
;   edit.s     the screen editor at the prompt
;   patches.s  the bytes of the stock firmware that change
;
; The segment named before an .include is only where that file starts:
; several files switch segments themselves to put a routine wherever
; there is room (lang.cfg has the full list).  Most switch back to the
; segment they were in; gc.s and edit.s, which come last, don't need to.
;
; Code in the internal $Cxxx ROM segments (LANGCX, LANGC3, LANGC8, ...)
; can only run while that ROM is switched in (SETCXROM): COLLECT
; (value.s) does that for the collector, and DOMCALL (lists.s) for a
; method handler below $D000; ERROR (main.s) switches it back out.

        .setcpu "65C02"
        .include "edasm.inc"            ; the ASCII/DCI string macros

        .include "zp.s"                 ; addresses only: no bytes

        .include "defs.s"               ; constants only: no bytes

; ---------------------------------------------------------------------------

        .segment "LANGV"
; Applesoft's entry points: the Monitor's Ctrl-B and Ctrl-C, and the
; autostart ROM when there is no disk, come here.  $E006 is the checksum
; byte that tools/romsum.py fills in.  EDEN.SYSTEM also reads the JMP's
; operand at $E001 to check that it was built for this ROM (its COLD).
        jmp     COLD                    ; $E000: cold start (main.s)
        jmp     WARM                    ; $E003: warm start, keeps variables
        .byte   0                       ; $E006: the checksum

; $D000-$DFFF: LANG must fit below LANGV at $E000 (lang.cfg), or ld65
; reports the overlap.  The floating point starts the ROM at $D000.
        .segment "LANG"
        .include "fp.s"
        .include "main.s"
        .include "lex.s"
        .include "listing.s"

; $E007-$F7FF: the rest of the language, after the entry points.
        .segment "LANG2"
        .include "stmt.s"
        .include "funcs.s"
        .include "expr.s"
        .include "value.s"
        .include "ops.s"
        .include "lists.s"
        .include "dicts.s"
        .include "pkgs.s"
        .include "lores.s"

; The collector starts in the internal ROM's $C4C8 block (where the
; self-test was).
        .segment "LANGCX"
        .include "gc.s"

; The editor sets its own segments (the disassembler's and the Monitor's
; free blocks, and LANG/LANG2), and patches.s has one segment a patch.
        .include "edit.s"

.ifndef RAMBUILD
        .include "patches.s"            ; (the RAM build changes no ROM)
.else
        .segment "RAMMAIN"
        .include "ramio.s"              ; (its code in main memory)
.endif
