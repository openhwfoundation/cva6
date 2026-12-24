# Run software on CVA6 on the AMD Kria KR260, with the PS as loader and
# console bridge. Needs the FPGA build first, from the cva6 root:
#   ./cook.py fpga-bootrom -t fpga_linux_cv64a6 -c <toolchain> --board kr260
#   ./cook.py vivado-fpga-build -t fpga_linux_cv64a6 --board kr260
# (bitstream and psu_init.tcl in build/fpga_linux_cv64a6/fpga/kr260; another
# target: KR260_TARGET=<target>). See README.md.
#
#   make                  bridge, PMU firmware and the hello world
#   make run IMAGE=<elf or bin> [FIT=<fit.itb>]
#   make boot             boot CVA6 without an image (e.g. to load with gdb)
#   make hello-run        build and run sw/hello
#   make coremark-run     build and run sw/coremark (score on the console)
#   make diag-uart0       read-only check of PS UART0 (console bridge)
#   make clean            bridge, hello, coremark and build/ (keeps the PMU firmware)

XSDB ?= xsdb

all: bridge firmware hello

bridge:
	$(MAKE) -C bridge

firmware: firmware/pmufw.elf

firmware/pmufw.elf:
	firmware/fetch.sh

hello:
	$(MAKE) -C sw/hello

coremark:
	$(MAKE) -C sw/coremark

run: bridge firmware
	@test -n "$(IMAGE)" || { echo "usage: make run IMAGE=<elf or bin> [FIT=<fit.itb>]"; exit 1; }
	$(XSDB) scripts/kr260_boot.tcl $(abspath $(IMAGE)) $(if $(FIT),$(abspath $(FIT)))

boot: bridge firmware
	$(XSDB) scripts/kr260_boot.tcl

hello-run: hello
	$(MAKE) run IMAGE=sw/hello/build/hello.elf

coremark-run: coremark
	$(MAKE) run IMAGE=sw/coremark/build/coremark.elf

diag-uart0:
	$(XSDB) scripts/diag_uart0.tcl

clean:
	$(MAKE) -C bridge clean
	$(MAKE) -C sw/hello clean
	$(MAKE) -C sw/coremark clean
	rm -rf build

.PHONY: all bridge firmware hello coremark run boot hello-run coremark-run diag-uart0 clean
