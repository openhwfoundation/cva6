# PMU firmware

`pmufw.elf` (gitignored) is the PMU MicroBlaze firmware that `scripts/kr260_boot.tcl` loads before `psu_init`. Get it with `./fetch.sh` (or `make firmware` one level up), which also checks the sha256.

- **Source:** https://github.com/Xilinx/soc-prebuilt-firmware, branch `xlnx_rel_v2023.1`, folder `kr260-kria/`, built by AMD from the KR260 PetaLinux 2023.1 BSP.
- **sha256:** `359a57db19e72cb59a88c082ee671ab82705867ee950ae7b8128687e02312aa9`
- **Version:** 2023.1, used with the `psu_init.tcl` from Vivado 2022.2. Tested on the board with every CVA6 boot so far, including Linux.
