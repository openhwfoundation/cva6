# CVA6 console bridge for the KR260 PS (A53 #0, bare metal).
# Toolchain: Arm GNU Toolchain aarch64-none-elf.
CROSS   ?= aarch64-none-elf-
CC      := $(CROSS)gcc
OBJDUMP := $(CROSS)objdump

# MMU off, so no unaligned accesses and no FP.
CFLAGS  := -O2 -g -Wall -Wextra -ffreestanding -nostdlib \
           -mcpu=cortex-a53 -mstrict-align -mgeneral-regs-only
# make LOOPBACK=1: UART0 in local loopback, for testing without CVA6
ifeq ($(LOOPBACK),1)
CFLAGS  += -DUART0_LOOPBACK
endif
# --no-warn-rwx-segments (binutils 2.39+) silences the RWX segment warning
# of a single-region bare-metal image; older linkers do not know the option.
NO_RWX_WARN := $(shell $(CC) -Wl,--help 2>/dev/null | grep -q -- --no-warn-rwx-segments && echo -Wl,--no-warn-rwx-segments)
LDFLAGS := -nostdlib -T link.ld -Wl,--gc-sections -Wl,-Map,bridge.map \
           $(NO_RWX_WARN)

all: bridge.elf bridge.lst

bridge.elf: start.S bridge.c link.ld
	$(CC) $(CFLAGS) $(LDFLAGS) start.S bridge.c -lgcc -o $@

bridge.lst: bridge.elf
	$(OBJDUMP) -d -S $< > $@

clean:
	rm -f bridge.elf bridge.lst bridge.map

.PHONY: all clean
