# hello

Bare-metal hello world for CVA6 on the KR260, and the quickest check of a new bitstream: M-mode, linked at DRAM `0x8000_0000`, console through CVA6's 16550 UART (`0x1000_0000`) and the A53 bridge to the J4 console (USB interface 1).

It prints a banner and `misa`, `mhartid`, `marchid`, then `tick N` once a second (from `mcycle`). Typed characters are echoed as `got 'x'`. A trap prints `mcause`, `mepc` and `mtval`.

## Build

`make` gives `build/hello.elf` (and `build/hello.bin`, `build/hello.lst`). Toolchain: `riscv-none-elf-gcc` from `$RISCV/bin` if `RISCV` is set, else from `PATH`; `-march=rv64imac_zicsr -mabi=lp64` (no FP: `mstatus.FS` is off at reset).

The tick rate comes from `CLK_HZ` (default 76923076, the `clock_hz` of the `kr260` entry in `flows/utils/fpga_board.py`). For a bitstream built for another clock: `make clean all CLK_HZ=<n>`.

## Run

Console first: `picocom -b 115200 --imap lfcrlf /dev/serial/by-id/usb-Xilinx_KR_Carrier_Card_*-if01-port0`.

**A. Loaded by the PS:** in `corev_apu/fpga/kr260`, `make hello-run` (or `make run IMAGE=sw/hello/build/hello.elf`).

The bootrom prints `Hello World!` and `KR260: booting from DRAM, first word: 30401073` (`csrw mie, zero`, the first instruction of `_start`), then this program's banner.

**B. Loaded by gdb:** with CVA6 already running (`make boot` or A):

```bash
openocd -f corev_apu/fpga/kr260.cfg
riscv-none-elf-gdb build/hello.elf -ex "target extended-remote :3333" -ex load -ex "break main" -ex continue
```

**Pass:** banner, a tick every second, typed characters echoed.
