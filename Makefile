# Eden: a language for the Apple //e, in place of Applesoft.
#
# The ROM is the stock Enhanced //e ROM with Eden laid over it: ld65 makes
# Eden's parts (lang.cfg, src/lang/patches.s) and tools/overlay.py puts
# them into a copy of the stock image, which scripts/fetch-support-roms.sh
# downloads into roms/ (not committed).  Nothing of Apple's is built here.

CA65   ?= ca65
LD65   ?= ld65
PYTHON ?= python3
CAFLAGS := --ignore-case -g

BUILD := build
STOCK := roms/stock/apple2e-enhanced.rom
ROM   := $(BUILD)/eden.rom
CD    := $(BUILD)/mame/apple2ee/342-0304-a.e10
EF    := $(BUILD)/mame/apple2ee/342-0303-a.e8

.PHONY: all rom disk ram runram testram ramaux testramaux clean run run-nodisk rundisk test

all: rom disk

rom: $(ROM) $(CD) $(EF)

$(STOCK):
	@echo "$(STOCK) is missing: run scripts/fetch-support-roms.sh" >&2; exit 1

$(BUILD)/eden.o: src/lang/*.s src/include/*.inc
	@mkdir -p $(BUILD)
	$(CA65) $(CAFLAGS) -I src/include -I src/lang -l $(BUILD)/eden.lst -o $@ src/lang/lang.s

# ld65 writes each part as $(BUILD)/part.XXXX (lang.cfg).
$(BUILD)/nosum.rom: $(BUILD)/eden.o lang.cfg tools/overlay.py $(STOCK)
	rm -f $(BUILD)/part.*
	$(LD65) -C lang.cfg -o $(BUILD)/part -m $(BUILD)/eden.map -Ln $(BUILD)/eden.lbl $(BUILD)/eden.o
	$(PYTHON) tools/overlay.py $(STOCK) $@ $(BUILD)/part.*

$(ROM): $(BUILD)/nosum.rom tools/romsum.py
	$(PYTHON) tools/romsum.py $< $@

# MAME wants the image as the two 8K chips.
$(CD): $(ROM)
	@mkdir -p $(dir $@)
	head -c 8192 $< > $@

$(EF): $(ROM)
	@mkdir -p $(dir $@)
	tail -c 8192 $< > $@

# EDEN.SYSTEM (src/system: Extended Eden's os, gr and more of math), built
# for this ROM, and a ProDOS disk that boots it.  ProDOS itself comes from
# the ProDOS 2.4.3 disk that scripts/fetch-support-roms.sh downloads.
SYS    := $(BUILD)/eden.system
DISK   := $(BUILD)/eden.po
PRODOS := roms/disks/ProDOS_2_4_3.po

$(BUILD)/rom.inc: $(BUILD)/nosum.rom tools/romsyms.py src/lang/zp.s src/lang/defs.s
	$(PYTHON) tools/romsyms.py $(BUILD)/eden.lbl $@ src/lang/zp.s src/lang/defs.s

$(BUILD)/system.o: src/system/*.s src/lang/zp.s src/lang/defs.s $(BUILD)/rom.inc
	$(CA65) $(CAFLAGS) -I src/include -I src/lang -I $(BUILD) -l $(BUILD)/system.lst -o $@ src/system/system.s

$(SYS): $(BUILD)/system.o system.cfg
	$(LD65) -C system.cfg -o $@ $<

# Eden code for the disk: disk/NAME.eden becomes the text file NAME, with
# a Return ending each line, which os.load reads (let qsort =
# os.load("QSORT")).
DISKSRC := $(wildcard disk/*.eden)
DISKTXT := $(patsubst disk/%.eden,$(BUILD)/disk/%,$(DISKSRC))

# Binary data for the disk: disk/NAME.bin becomes the binary file NAME
# (type $06), as it is.  Its aux type, a binary file's load address, is
# 0, as these files' addresses aren't known: os.readfile("NAME") gives it as
# a string, and os.bload("NAME", address) loads it where it is wanted
# (os.bload("NAME") alone is a memory in use error, as $0000 isn't
# free).
DISKBIN := $(wildcard disk/*.bin)

$(BUILD)/disk/%: disk/%.eden
	@mkdir -p $(dir $@)
	tr '\n' '\r' < $< > $@

$(DISK): $(SYS) tools/prodos.py $(DISKTXT) $(DISKBIN) $(PRODOS)
	$(PYTHON) tools/prodos.py new $@ EDEN --boot $(PRODOS) --copy PRODOS --add EDEN.SYSTEM=$(SYS),FF,2000 \
	    $(foreach f,$(DISKTXT),--add $(shell echo $(notdir $(f)) | tr a-z A-Z)=$(f),04) \
	    $(foreach f,$(DISKBIN),--add $(shell echo $(basename $(notdir $(f))) | tr a-z A-Z)=$(f),06,0000)

disk: $(DISK)

# The RAM build (make ram): the whole language in the aux language card,
# for a stock Enhanced //e or //c with 128K, loaded by its own EDEN.SYSTEM
# (ram.cfg, src/lang/ramio.s, src/system/ramload.s).  The same sources,
# assembled with RAMBUILD, into build/ram.
RAMB := $(BUILD)/ram

$(RAMB)/eden.o: src/lang/*.s src/include/*.inc
	@mkdir -p $(RAMB)
	$(CA65) $(CAFLAGS) -D RAMBUILD -I src/include -I src/lang -l $(RAMB)/eden.lst -o $@ src/lang/lang.s

$(RAMB)/part.lce: $(RAMB)/eden.o ram.cfg
	rm -f $(RAMB)/part.*
	$(LD65) -C ram.cfg -o $(RAMB)/part -m $(RAMB)/eden.map -Ln $(RAMB)/eden.lbl $(RAMB)/eden.o

$(RAMB)/rom.inc: $(RAMB)/part.lce tools/romsyms.py src/lang/zp.s src/lang/defs.s
	$(PYTHON) tools/romsyms.py $(RAMB)/eden.lbl $@ src/lang/zp.s src/lang/defs.s

$(RAMB)/system.o: src/system/*.s src/lang/zp.s src/lang/defs.s $(RAMB)/rom.inc $(RAMB)/part.lce
	$(CA65) $(CAFLAGS) -D RAMBUILD -I src/include -I src/lang -I $(RAMB) --bin-include-dir $(RAMB) -l $(RAMB)/system.lst -o $@ src/system/system.s

$(RAMB)/eden.system: $(RAMB)/system.o system.cfg
	$(LD65) -C system.cfg -o $@ $<

$(RAMB)/eden.po: $(RAMB)/eden.system tools/prodos.py $(DISKTXT) $(DISKBIN) $(PRODOS)
	$(PYTHON) tools/prodos.py new $@ EDEN --boot $(PRODOS) --copy PRODOS --add EDEN.SYSTEM=$(RAMB)/eden.system,FF,2000 \
	    $(foreach f,$(DISKTXT),--add $(shell echo $(notdir $(f)) | tr a-z A-Z)=$(f),04) \
	    $(foreach f,$(DISKBIN),--add $(shell echo $(basename $(notdir $(f))) | tr a-z A-Z)=$(f),06,0000)

ram: $(RAMB)/eden.po

# The tests on the RAM build: the language's tests, and the disk's, on
# the stock Enhanced //e.
testram: ram
	EDEN_TESTROMS=roms/stock EDEN_TESTDISK=$(RAMB)/eden.po EDEN_TESTBOOT=14 \
	    EDEN_TESTRAM=1 scripts/testlang.sh

# The RAM build with its heap in aux memory (make ramaux; AUXHEAP): the
# language runs with aux memory switched in, its heap, data and value
# stack there, and EDEN.SYSTEM in main memory, with memory blocks and
# file buffers (ram.cfg, systemx.cfg, src/lang/ramio.s,
# src/system/auxcalls.s, src/system/ramload.s).  The same sources,
# assembled with RAMBUILD and AUXHEAP, into build/ramaux; make testramaux
# runs the tests on it.
RAMX := $(BUILD)/ramaux

$(RAMX)/eden.o: src/lang/*.s src/include/*.inc
	@mkdir -p $(RAMX)
	$(CA65) $(CAFLAGS) -D RAMBUILD -D AUXHEAP -I src/include -I src/lang -l $(RAMX)/eden.lst -o $@ src/lang/lang.s

$(RAMX)/part.lce: $(RAMX)/eden.o ram.cfg
	rm -f $(RAMX)/part.*
	$(LD65) -C ram.cfg -D __MAINSTART__=0xBC00 -D __MAINSIZE__=0x300 -o $(RAMX)/part -m $(RAMX)/eden.map -Ln $(RAMX)/eden.lbl $(RAMX)/eden.o

$(RAMX)/rom.inc: $(RAMX)/part.lce tools/romsyms.py src/lang/zp.s src/lang/defs.s
	$(PYTHON) tools/romsyms.py --prefix L_ $(RAMX)/eden.lbl $@ src/lang/zp.s src/lang/defs.s

$(RAMX)/system.o: src/system/*.s src/lang/zp.s src/lang/defs.s $(RAMX)/rom.inc $(RAMX)/part.lce
	$(CA65) $(CAFLAGS) -D RAMBUILD -D AUXHEAP -I src/include -I src/lang -I $(RAMX) --bin-include-dir $(RAMX) -l $(RAMX)/system.lst -o $@ src/system/system.s

$(RAMX)/eden.system: $(RAMX)/system.o systemx.cfg
	$(LD65) -C systemx.cfg -o $@ -m $(RAMX)/system.map $<

$(RAMX)/eden.po: $(RAMX)/eden.system tools/prodos.py $(DISKTXT) $(DISKBIN) $(PRODOS)
	$(PYTHON) tools/prodos.py new $@ EDEN --boot $(PRODOS) --copy PRODOS --add EDEN.SYSTEM=$(RAMX)/eden.system,FF,2000 \
	    $(foreach f,$(DISKTXT),--add $(shell echo $(notdir $(f)) | tr a-z A-Z)=$(f),04) \
	    $(foreach f,$(DISKBIN),--add $(shell echo $(basename $(notdir $(f))) | tr a-z A-Z)=$(f),06,0000)

ramaux: $(RAMX)/eden.po

testramaux: ramaux
	EDEN_TESTROMS=roms/stock EDEN_TESTDISK=$(RAMX)/eden.po EDEN_TESTBOOT=14 \
	    EDEN_TESTRAM=1 EDEN_TESTAUX=1 scripts/testlang.sh


# The RAM build's disk on a stock Enhanced //e (MAME with only the stock
# ROMs).
runram: ram
	EDEN_MAMEDIR=roms/stock scripts/mame.sh -flop1 $(RAMB)/eden.po

run: rom
	scripts/mame.sh

run-nodisk: rom
	scripts/mame.sh -sl6 ""

rundisk: rom disk
	scripts/mame.sh -flop1 $(DISK)

test: rom disk
	scripts/testlang.sh

clean:
	rm -rf $(BUILD)
