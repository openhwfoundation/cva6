# CoreMark for CVA6 on the KR260, built from the CVA6 CoreMark sources
# (verif/tests/custom/coremark) like `./cook.py coremark`, but for the board:
# the report is printed on the console, the run is long enough to be valid
# (CoreMark asks for at least 10 s), and .bss is cleared at startup.
# build/coremark.elf: run with `make coremark-run` in corev_apu/fpga/kr260.
# The score is the "CoreMark/MHz" line, from the cycle counter; the "Total
# time (secs)" and "Iterations/Sec" lines assume a 1 MHz clock, ignore them.
# Toolchain: $(RISCV)/bin/riscv-none-elf-* if RISCV is set (as for the rest
# of cva6), else riscv-none-elf-* from PATH.
ifdef RISCV
CROSS   ?= $(RISCV)/bin/riscv-none-elf-
else
CROSS   ?= riscv-none-elf-
endif
CC      := $(CROSS)gcc
SIZE    := $(CROSS)size

ROOT    := ../../../../..
CM      := $(ROOT)/verif/tests/custom/coremark
COMMON  := $(ROOT)/verif/tests/custom/common

# ISA of the fpga_linux_cv64a6 target (config/target/fpga_linux_cv64a6/isa.yml)
MARCH   ?= rv64gc_zba_zbb_zbs_zbc_zbkb
MABI    ?= lp64d
# 3000 iterations: about 18 s at 76.9 MHz
ITERATIONS ?= 3000

# The flags of the CVA6 CoreMark build, printed in the report
OPT     := -O3 -g -fno-tree-loop-distribute-patterns -static -mcmodel=medany \
           -fvisibility=hidden -nostdlib -nostartfiles -funroll-all-loops \
           -ffunction-sections -fdata-sections -Wl,-gc-sections \
           -falign-jumps=4 -falign-functions=16
CFLAGS  := -march=$(MARCH) -mabi=$(MABI) -std=gnu17 $(OPT) \
           -Wno-implicit-function-declaration -Wno-implicit-int \
           -DCOMPILER_FLAGS='"$(strip $(OPT))"' -DITERATIONS=$(ITERATIONS) \
           -DPERFORMANCE_RUN -DSKIP_TIME_CHECK \
           -I$(ROOT)/verif/tests/custom/env -I$(COMMON) -I$(CM)
# --no-warn-rwx-segments (binutils 2.39+) silences the RWX segment warning
# of a single-region bare-metal image; older linkers do not know the option.
NO_RWX_WARN := $(shell $(CC) -Wl,--help 2>/dev/null | grep -q -- --no-warn-rwx-segments && echo -Wl,--no-warn-rwx-segments)
LDFLAGS := -T src/link.ld -Wl,-Map,build/coremark.map $(NO_RWX_WARN)

SRCS    := $(CM)/coremark_main.c $(CM)/core_list_join.c $(CM)/core_matrix.c \
           $(CM)/core_portme.c $(CM)/core_state.c $(CM)/core_util.c \
           $(CM)/uart.c $(COMMON)/syscalls.c src/crt_bss.S

all: build/coremark.elf

build/coremark.elf: $(SRCS) src/link.ld Makefile | build
	$(CC) $(CFLAGS) $(LDFLAGS) $(SRCS) -lgcc -o $@
	$(SIZE) $@

build:
	mkdir -p $@

clean:
	rm -rf build

.PHONY: all clean
