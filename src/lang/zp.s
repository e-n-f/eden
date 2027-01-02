; Zero page, the input buffer and other fixed memory for the language.
;
; This file only defines addresses: it makes no bytes.  lang.s includes
; it, and so does EDEN.SYSTEM (src/system/system.s), which shares these
; locations with the ROM; tools/romsyms.py reads it (and defs.s) to know
; which names EDEN.SYSTEM already has, so every definition here must stay
; a plain "NAME = value" line.
;
; Who owns which part of zero page (docs/implementation.md has the map):
;
;   $00-$01    the collector's mark stack pointer (GSP)
;   $02-$14    the interpreter: value registers R0-R2, SKIPN, RNDS
;              (math.rnd's state), TOKP, IV, and the collector's GV
;   $15-$1F    gr: EDEN.SYSTEM's (src/system/gr.s), and the ROM's
;              lo-res (lores.s)
;   $20-$4F    the Monitor (cursor, prompt, A1-A4 and so on); ProDOS
;              uses $3A-$4F as scratch, so nothing kept between calls
;              may live there.  The collector borrows A1-A4, $40 and
;              $4C-$4D, which are only used while the Monitor runs.
;   $50-$87    the interpreter (Applesoft's old zero page), with the
;              collector's GTAG and GQ at $67-$69
;   $90-$B0    the floating-point routines (fp.s)
;   $B1-$C6    the parser, the editor, the lister and to.val
;   $C7-$CF    EDEN.SYSTEM (os.cat, gr)
;   $D0-$FF    the interpreter: pointers, the lexer, scratch
;
; A value is 3 bytes: a tag, then two payload bytes (docs/values.md).
; When a value is in zero page at v, v+1 and v+2 are a little-endian
; pointer for a heap value, so "lda (v+1),y" reads its object directly.
; R0, R1, R2, ENV and FENV are values, and are roots for the collector.

INDEX   = $5E                           ; a pointer for the floating point
                                        ; (MOVMF, LOADF: 2 bytes)

; ---------------------------------------------------------------------------
; Monitor locations.

CH      = $24                           ; cursor column (0-79 in 80
                                        ; columns: the firmware keeps it as
                                        ; its own OURCH, and takes a change)
CV      = $25                           ; the cursor's row
INVFLG  = $32                           ; COUT1's mask: $FF normal, $3F
                                        ; inverse (con.inverse)
PROMPT  = $33                           ; prompt character for GETLN
                                        ; (not used: the editor prints its
                                        ; own '>')
SOFTEV  = $03F2                         ; Reset vector
PWREDUP = $03F4                         ; Reset vector check byte: must be
                                        ; SOFTEV's high byte EOR $A5
IN      = $0200                         ; GETLN's input buffer: the row
                                        ; being lexed, zero-terminated

; The firmware's routines that the language and EDEN.SYSTEM call.  In
; the ROM build each is the routine itself.  In the RAM build (RAMBUILD:
; the language in the aux language card, for a stock ROM) each is a
; trampoline in main memory, FWT + FWSTEP * its number (ramio.s), that
; switches the language card to the ROM, calls the routine, and switches
; back: with the language card's RAM in, $D000-$FFFF is the language.
; FW_name is always the routine's own address.
FWT     = $BC00                         ; (RAMBUILD) the trampolines (ram.cfg's
                                        ; MAIN)
MIRLO   = $B000                         ; (RAMBUILD) EDEN.SYSTEM's MIRROR, in
                                        ; both memories, up to FWT
                                        ; (systemram.cfg)
FWSTEP  = 13                            ; (each one's length: ramio.s)
.macro  FWENTRY name, addr, num
        .ident(.concat("FW_", .string(name))) = addr
.ifdef RAMBUILD
        name = FWT + FWSTEP * (num)
.else
        name = addr
.endif
.endmacro
        FWENTRY HOME,    $FC58,  0      ; clear the screen, cursor top left
.ifndef RAMBUILD
SETVID  = $FE93                         ; output to the screen (CSW;
.endif                                  ; RAMBUILD: ramio.s's)
        FWENTRY SETTXT,  $FB39,  1      ; text, the whole screen as the
                                        ; window, the cursor on the bottom
        FWENTRY PREAD,   $FB1E,  2      ; Y = paddle X (0 to 255)
        FWENTRY GETLN,   $FD6A,  3      ; read a line into IN (X: length)
        FWENTRY GETLN1,  $FD6F,  4      ; GETLN without the prompt
        FWENTRY RDKEY,   $FD0C,  5      ; wait for a key, with the cursor
        FWENTRY CROUT,   $FD8E,  6      ; print a Return
        FWENTRY PRBYTE,  $FDDA,  7      ; print A as two hex digits
        FWENTRY MOVE,    $FE2C,  8      ; copy A1 through A2 to A4 (Y = 0):
                                        ; A2 is the LAST byte, inclusive
        FWENTRY BASCALC, $FBC1,  9      ; BASL for row A
        FWENTRY VTAB,    $FC22, 10      ; BASL for row CV
        FWENTRY SCROLL,  $FC70, 11      ; scroll the screen up a row
        FWENTRY CLREOP,  $FC42, 12      ; clear to the end of the screen
        FWENTRY BELL,    $FF3A, 13
        FWENTRY PRYX2,   $FD96, 14      ; a Return, then Y X in hex, '-'
        FWENTRY PRBL2,   $F94A, 15      ; print X spaces
        FWENTRY PLOT,    $F800, 16      ; lo-res: a block at y = A, x = Y
        FWENTRY CLRTOP,  $F836, 17      ; lo-res rows 0-39 to black
        FWENTRY SETCOL,  $F864, 18      ; COLOR = colour A, 0-15
        FWENTRY SCRN,    $F871, 19      ; A = the colour at y = A, x = Y
        FWENTRY SETWND,  $FB4B, 20      ; top row A; the cursor to the bottom
        FWENTRY WAIT,    $FCA8, 21      ; the Monitor's delay
        FWENTRY SETGR,   $FB40, 22      ; graphics, mixed, rows 0-39 black,
                                        ; the text window rows 20-23
FWN     = 23                            ; how many
COUT1   = $FDF0                         ; the screen's output routine
KEYIN   = $FD1B                         ; the keyboard's input routine
ROMIN   = $C082                         ; the language card: read the ROM
LCBANK1 = $C088                         ; read the card's RAM, bank 1
RDLCRAM = $C012                         ; bit 7 set: the card's RAM is read
RDRAMRD = $C013                         ; bit 7 set: aux memory is read
RDRAMWRT = $C014                        ; bit 7 set: aux memory is written
ALTZPOFF = $C008                        ; main zero page, stack and
ALTZPON = $C009                         ; language card; or aux's
RAMRDOFF = $C002                        ; $0200-$BFFF read from main
RAMRDON = $C003                         ; or from aux memory;
RAMWRTOFF = $C004                       ; written to main
RAMWRTON = $C005                        ; or to aux
STOR80OFF = $C000                       ; 80STORE: PAGE2 switches the
STOR80ON = $C001                        ; display page; or with PAGE2 off
                                        ; (LOWSCR), $0400-$07FF is main
                                        ; memory whatever RAMRD and RAMWRT
                                        ; say

LOWSCR  = $C054                         ; text or graphics page 1
SETALT  = $C00F                         ; the alternate character set:
                                        ; inverse lowercase, not flashing
.ifndef RAMBUILD
COUT    = $FDED                         ; print A (high bit set), via CSW
.endif                                  ; (RAMBUILD: pkgs.s, in RAM)
TXTCLR  = $C050                         ; graphics
FULSET  = $C052                         ; graphics on the whole screen
MIXSET  = $C053                         ; four rows of text at the bottom
LORES   = $C056                         ; lo-res
CLR80VID = $C00C                        ; 40-column video
SET80VID = $C00D                        ; 80-column video (double hi-res)
DHIRESON = $C05E                        ; (AN3 off) double hi-res
DHIRESOFF = $C05F                       ; (AN3 on) single hi-res
IOUDISON = $C07E                        ; (the //c's: $C05E-F are DHIRES)
RD80VID = $C01F                         ; bit 7 set: 80-column video
RD80COL = $C018                         ; bit 7 set: 80STORE on, which
                                        ; 80-column text has (con.text(80))
HIPAGE  = $C055                         ; page 2; with 80STORE, aux memory's
                                        ; $0400-$07FF (LOWSCR: main's)
WNDWDTH = $21                           ; the text window's width: 40, or
                                        ; 80 with 80-column video
MODE80  = $04FB                         ; the 80-column firmware's mode
                                        ; byte (a screen hole)
OURCH   = $057B                         ; and its cursor column, and the
OLDCH   = $047B                         ; CH it last left (ECOL, edit.s),
OURCV   = $05FB                         ; and its row
FWIN    = MIRLO                         ; (RAMBUILD) EDEN.SYSTEM's DFWIN and
FWOUT   = MIRLO + 3                     ; DFWOUT, for FWMAIN and FWBACK
                                        ; (ramio.s; dhgr.s)
KBD     = $C000                         ; the last key; bit 7 set: not
                                        ; yet taken
KBDSTRB = $C010                         ; take it (clears KBD's bit 7)
CLRCXROM = $C006                        ; slot ROMs at $C100-$CFFF
SETCXROM = $C007                        ; the internal $Cxxx ROM there
RDCXROM = $C015                         ; bit 7 set: the internal ROM
A1L     = $3C                           ; MOVE's source, its end, and its
A2L     = $3E                           ; destination (2 bytes each); the
CAPP    = $42                           ; (to.str: where the next character
                                        ; goes, while it prints; defs.s)
A4L     = $42                           ; collector uses them too

; ---------------------------------------------------------------------------
; The interpreter's own zero page.  The Monitor only uses $00-$01 (while
; it boots) and $20-$4F.

R0      = $02                           ; value registers: tag, low, high.
R1      = $05                           ; R0 is the main one: expressions
R2      = $08                           ; leave their value there, and the
                                        ; binary operators take their
                                        ; operands in R0 and R1
SKIPN   = $0B                           ; nonzero: check, don't evaluate
                                        ; (a count: each skip adds one)
RNDS    = $0C                           ; math.rnd's state (2 bytes:
                                        ; MRND, pkgs.s, which needs it
                                        ; just after SKIPN)
TOKP    = $0E                           ; the current token's operands in
                                        ; the code (2 bytes)
IV      = $12                           ; a scratch value (3 bytes)

; The ROM's lo-res (lores.s), in gr's zero page ($15-$1F), which
; EDEN.SYSTEM's gr (src/system/gr.s) uses too: neither keeps anything
; there from one call to the next.
LOX     = $15                           ; the current block: x (0-39)
LOY     = $16                           ; and y (0-47)
LODX    = $17                           ; a line's |x2 - x|
LODY    = $18                           ; and |y2 - y|
LOQD    = $19                           ; its directions: bit 7 right,
                                        ; bit 6 down
LOK     = $1A                           ; its K and its error term F
LOF     = $1B                           ; (LOLINE)
LONX    = $1C                           ; gr.plot's next argument

; Pointers and counts.  (Each of these is 2 bytes unless it says so.)
CODEP   = $D0                           ; reading code: the next token
CODEW   = $D2                           ; writing code: where the parser
                                        ; puts the next token (CODEW must
                                        ; follow CODEP: CODERUN, main.s)
PTR1    = $D4                           ; scratch pointers (ALLOCH leaves
PTR2    = $D6                           ; the new object in PTR1)
SA      = $D8                           ; string views: pointer, length
SAL     = $DA                           ; (SAL = SA + 2, SB = SA + 4)
SB      = $DC
SBL     = $DE
LEN     = $E0                           ; length of a list or string
JOINF   = $54                           ; to.str: bit 7 set for a.join()
IDX     = $E2                           ; an index into it
OBJ     = $E4                           ; the list being worked on
                                        ; (OBJ, SA and SB may point into
                                        ; an object: the collector fixes
                                        ; them up, gc.s)
CNT     = $E6                           ; a count of elements or bytes

VSP     = $F0                           ; value stack pointer (grows down
                                        ; from VSTOPH's page; points at the
                                        ; top value)
HEAPNX  = $F2                           ; next free byte of the heap
                                        ; (from HEAPLO up)
LEXP    = $F4                           ; lexer position in IN (1 byte)
TOK     = $F5                           ; current token (1 byte)
LHF     = $F6                           ; the lister: $80 after an if or
                                        ; a for, for its ( (was TOKX)
LROWS   = $59                           ; the lister: rows it has begun
                                        ; (LBREAK), for a dict's } (PRLIST)
LHB     = $6F                           ; the lister: a bit for each
                                        ; bracket open, 1 for an if's or
                                        ; a for's ( (listing.s)
TOKS    = $F7                           ; where the token started in IN
                                        ; (ERROR puts its ^ under it)
T0      = $F8                           ; scratch bytes (T0 and T1 are
T1      = $F9                           ; also an allocation's size, low
T2      = $FA                           ; and high, for ALLOCH)
T3      = $FB
LASTT   = $B1                           ; parsing: the last token
                                        ; (whether a { starts a block)
NESTN   = $B2                           ; parsing: brackets open, and a bit
NEST    = $B3                           ; for each (1: a block's {), 2 bytes
                                        ; (shifted in and out, newest in
                                        ; bit 0 of NEST: lex.s)
EMAX    = $87                           ; the editor: a row's last column
                                        ; (39, or 79 in 80 columns)
EDLT    = $EA                           ; EMOVE: how far the text moves
SCP     = $3C                           ; the editor's screen access (SCOL:
                                        ; A1L-A1H, free while it edits)
ETOPR   = $B5                           ; the editor (edit.s): its rows,
ELAST   = $B6                           ; the first and the last;
ELS     = $B7                           ; the next to run;
ERUN    = $B8                           ; nonzero: run the entry;
ETMP    = $B9                           ; scratch;
EEND    = $BA                           ; the row after an error message
ELEND   = $BB                           ; editing: one past a row's text;
ER      = $BD                           ; a row, or a column;
EWB     = $64                           ; EINDENT's last break (EWRAP)
EF      = $BE                           ; the first column to move
CSW     = $36                           ; the output routine (the Monitor's
                                        ; output hook, 2 bytes)
KSW     = $38                           ; the input routine (its input
                                        ; hook: os.read from a slot)
EDITF   = $BF                           ; Ctrl-E: $85, then halved by LOOP
                                        ; (so $42 while its entry runs,
                                        ; $43 while EPRE lists its value)
LTOK    = $C0                           ; the lister: the last token,
LMEAS   = $C1                           ; $FF while measuring
MLIM    = $BC                           ; MEASURE (listing.s): the room
MSP     = $5A                           ; left, and its stack pointer
QCNT    = $63                           ; PRQSTR: characters before it
                                        ; asks QSPLIT (edit.s), less 1
LDEP    = $EB                           ; the lister: brackets open, and
LBLK    = $EC                           ; a bit for each (1: a block's {)
VSRC    = $C3                           ; to.val: the rest of its string
VLEN    = $C5                           ; (a view, as SA and SAL are)
PARSING = $FD                           ; nonzero while parsing (for ^):
                                        ; $81 for an entry from the editor
                                        ; (bit 7: show a ^ under an error,
                                        ; and edit the entry again), $40
                                        ; for to.val's string (bit 6: its
                                        ; rows come from the string), 0
                                        ; while running

; Scratch in Applesoft's old TXTTAB...VARNAM ($67-$82), which the
; floating-point code doesn't use.  TMPF2 (defs.s) is $6B-$6E.
MNAME   = $70                           ; a method call: the name,
MLEN    = $72                           ; its length,
NARGS   = $73                           ; the number of arguments,
COL     = $74                           ; the receiver's kind (METHTAB),
MH      = $75                           ; and the handler (2 bytes)
MSTEP   = $6A                           ; the size of a table entry, less
                                        ; the name (and DFIND's flag,
                                        ; DFNS, dicts.s)
ENV     = $77                           ; the environment (a dict value):
                                        ; the global variables, made by
                                        ; COLD and kept across errors
STMTOK  = $7A                           ; set at the start of a statement
QUIET   = $7B                           ; set if a line has nothing to print
LOOPD   = $7C                           ; how many loops deep
LOOPF   = $7D                           ; T_BREAK or T_CONTINUE: on the way out
LETBASE = $7E                           ; ENV's count when the line started
                                        ; (a let may set a global added
                                        ; after that again: a loop's let)
LISTV   = $83                           ; for in a list literal: where the
                                        ; list is on the value stack (its
                                        ; low byte)
LISTK   = LISTV + 1                     ; and its closing token: T_RB for a
                                        ; list, T_RBRACE for a dict (0 when
                                        ; not in one: LOOP clears it)
FENV    = $80                           ; the running function's environment
                                        ; (a value: null at the prompt, or
                                        ; a block for an entry's locals)
TOKF    = $50                           ; a float literal from the lexer
                                        ; (4 bytes, packed: fp.s)
TMPF    = $55                           ; a float: x, in math.sqrt (pkgs.s)
                                        ; (4 bytes)
CODEPG  = $5B                           ; EMIT: pages the code may still
                                        ; start (LOOP, TVAL)
NNAMES  = $5C                           ; parsing: names in SCOPES,
FDEPTH  = $5D                           ; and how many functions deep
; The code being run.  Code runs from its code block, which the
; collector may move: places in it that are kept (loops, a call's frame,
; a TG_NAME value) are offsets from CODEBLK, which is 0 for code that
; isn't in the heap (an entry with no function, in CODEBUF), so that
; there they are its addresses.
CODEBV  = $60                           ; the code block being run, as a
CODEBLK = CODEBV + 1                    ; value (a root): TG_BYTES and the
                                        ; heap object, or 0 and 0 for an
                                        ; entry with no function, which
                                        ; has none; closures keep offsets
                                        ; into it
FRAMEV  = $65                           ; the value stack when the running
                                        ; function was called: its frame
LEND    = $EE                           ; where the lister stops
HASFN   = $FC                           ; parsing: the line has a function
                                        ; (then CODERUN copies it to a
                                        ; code block, for the closures,
                                        ; and runs it from there)

; The collector's zero page.  The Monitor's A1-A4 are free except while
; the Monitor itself runs, and MOVE uses A1, A2 and A4.
GSP     = $00                           ; the mark stack's top (2 bytes;
                                        ; the Monitor uses $00-$01 only
                                        ; while it boots)
GOVF    = $FF                           ; nonzero: the mark stack overflowed
GV      = $10                           ; walking the heap or value stack
GP      = A1L                           ; an object
GE      = A2L                           ; its end
GR      = $40                           ; the object a value points to
GF      = A4L                           ; where the next live object goes
GTAG    = $67                           ; a thread: the tag, then
GQ      = $68                           ; the value being looked at
ENA     = $AB                           ; the editor (edit.s): how many of
ENB     = ENA + 3                       ; the entry's rows are above the
                                        ; screen's, and how many below
                                        ; (3 apart, as EUP and EDN are:
                                        ; ENA,x and EUP,x go together;
                                        ; free bytes of fp.s's)
HEAPLIM = $85                           ; the heap's objects must end
                                        ; below this page: $FF, or the
                                        ; page before the next memory
                                        ; block above HEAPNX (EDEN.SYSTEM)
VSFLR   = $86                           ; the value stack mustn't go below
                                        ; this page: 0, or the end of the
                                        ; highest memory block
NEWA    = $4C                           ; where the object at GV goes

; ---------------------------------------------------------------------------
; Memory.
;
;   $0800-$0FFF  CODEBUF: the tokens of the entry being typed and run
;   $1000-$10FF  SCOPES: while parsing, the names of the locals
;   $1100-$110F  FBASE: while parsing, where each function's names start
;   $1180-$1196  the collector's variables (DSLOT to GT)
;   $1197-$119C  the editor's rows off the screen (EUP, EDN): roots
;   $1200-$1EFF  MSTK: the collector's mark stack
;   $1F00-...    HEAPLO: the heap, growing up, and
;   ...-$BFFF    the value stack, growing down from VSTOPH's page
;
; Memory blocks (EDEN.SYSTEM's) may be in the heap's memory, which then
; goes round them.  None of $0800-$1EFF is in the heap, so the collector
; can keep its own state there while it moves objects.  (The heap starts
; a page below the hi-res pages so that there is always room before a
; block at $2000 for the object that the heap steps over it with.)

CODEBUF = $0800                         ; tokenized code for the prompt
CODEEND = $1000                         ; EMIT's limit: "too complex" past
                                        ; it.  (to.val's code goes after
                                        ; the entry's, at CODEW)
SCOPES  = $1000                         ; parsing: the names of the locals
                                        ; (their addresses in the code,
                                        ; low bytes, then high at +$80),
                                        ; NNAMES of them, up to 128
FBASE   = $1100                         ; and where each function's start
                                        ; (FBASE,d: NNAMES when the
                                        ; function at depth d began; 0
                                        ; for the entry; up to MAXFN)
MSTK    = $1200                         ; the collector's mark stack
MSTKEND = $1F00                         ; (1,664 object addresses);
DSLOT   = $1180                         ; OBJ, SA and SB as values
DOFLO   = DSLOT + 9                     ; (the objects they point into)
DOFHI   = DOFLO + 3                     ; and offsets into them;
GS      = DOFHI + 3                     ; an object's size;
GVEC    = GS + 2                        ; what to do with each value
                                        ; of an object or root,
WVEC    = GVEC + 2                      ; and each object in the heap;
GT      = WVEC + 2                      ; and scratch (2 bytes)
EUP     = GT + 2                        ; the editor's rows off the screen
EDN     = EUP + 3                       ; (edit.s): the last kept above it
                                        ; and below it, values the
                                        ; collector sees as roots (ROOTLO)
HEAPLO  = $1F00                         ; the heap, upwards from here
.ifdef RAMBUILD
VSTOP   = FWT                           ; value stack, downwards from here
                                        ; (RAMBUILD: below ramio.s's code)
.else
VSTOP   = $C000                         ; value stack, downwards from here
.endif
                                        ; (VSTOPH: under the .system file)
