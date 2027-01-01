#!/bin/sh
# Download the PMU firmware (AMD prebuilt, 2023.1, KR260) and check it.
# Source and reasons: README.md in this folder.
set -e
cd "$(dirname "$0")"
curl -fL -o pmufw.elf \
    https://raw.githubusercontent.com/Xilinx/soc-prebuilt-firmware/xlnx_rel_v2023.1/kr260-kria/pmufw.elf
echo "359a57db19e72cb59a88c082ee671ab82705867ee950ae7b8128687e02312aa9  pmufw.elf" | sha256sum -c
