# CVA6 hello world for the KR260 (bare metal, M-mode, from DRAM 0x8000_0000).
# build/hello.elf: run with `make run IMAGE=sw/hello/build/hello.elf` in
# corev_apu/fpga/kr260 (the PS loads it), or load it with gdb over OpenOCD.
# Toolchain: $(RISCV)/bin/riscv-none-elf-* if RISCV is set (as for the rest
# of cva6), else riscv-none-elf-* from PATH.
ifdef RISCV
CROSS   ?= $(RISCV)/bin/riscv-none-elf-
else
CROSS   ?= riscv-none-elf-
endif
CC      := $(CROSS)gcc
OBJCOPY := $(CROSS)objcopy
OBJDUMP := $(CROSS)objdump
SIZE    := $(CROSS)size

# No F/D: mstatus.FS is off at reset, so FP instructions would trap.
ARCH    := -march=rv64imac_zicsr -mabi=lp64 -mcmodel=medany
CFLAGS  := $(ARCH) -O2 -g -Wall -Wextra -ffreestanding -nostdlib -fno-builtin

# CVA6 clock in Hz: clock_hz of the kr260 entry of flows/utils/fpga_board.py,
# which the bitstream is built for. Pass CLK_HZ=<n> if that was changed.
CLK_HZ  ?= 76923076
CFLAGS  += -DCLK_HZ=$(CLK_HZ)u
# --no-warn-rwx-segments (binutils 2.39+) silences the RWX segment warning
# of a single-region bare-metal image; older linkers do not know the option.
NO_RWX_WARN := $(shell $(CC) -Wl,--help 2>/dev/null | grep -q -- --no-warn-rwx-segments && echo -Wl,--no-warn-rwx-segments)
LDFLAGS := $(ARCH) -nostdlib -T src/link.ld -Wl,--gc-sections \
           -Wl,-Map,build/hello.map $(NO_RWX_WARN)

SRCS    := src/start.S src/hello.c src/uart.c

all: build/hello.elf build/hello.bin build/hello.lst

build/hello.elf: $(SRCS) src/uart.h src/link.ld | build
	$(CC) $(CFLAGS) $(LDFLAGS) $(SRCS) -lgcc -o $@
	$(SIZE) $@

build/hello.bin: build/hello.elf
	$(OBJCOPY) -O binary $< $@

build/hello.lst: build/hello.elf
	$(OBJDUMP) -d -S $< > $@

build:
	mkdir -p $@

clean:
	rm -rf build

.PHONY: all clean
