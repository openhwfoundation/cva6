# Boot CVA6 on the KR260 over JTAG: PS setup, bitstream, console bridge,
# optional DRAM image, then release CVA6 from reset.
# Usage (from any folder): xsdb scripts/kr260_boot.tcl [image [fit.itb]]
#   or from corev_apu/fpga/kr260: make run IMAGE=<image> [FIT=<fit.itb>]
#   image: program loaded at CVA6 0x8000_0000 (PS 0x8_0000_0000), where the
#   bootrom jumps after "Hello World!". Either an ELF (checked: RISC-V,
#   entry and first segment at 0x8000_0000, all inside DRAM; turned into a
#   raw image in build/) or a raw binary meant for 0x8000_0000. Without it,
#   DRAM holds whatever was there and CVA6 runs it; halt it from OpenOCD
#   (corev_apu/fpga/kr260.cfg).
#   fit.itb: for Linux, the FIT image (kernel, DTB, initramfs) loaded at CVA6
#   0x9000_0000 (PS 0x8_1000_0000), where U-Boot's bootcmd expects it
#   (`bootm 0x90000000`). image.bin is then OpenSBI + U-Boot (fw_payload.bin):
#     xsdb scripts/kr260_boot.tcl fw_payload.bin fitImage.itb
# Precondition: board powered, J4 connected; console open (J4 USB interface 1,
# see README.md):
#   picocom -b 115200 --imap lfcrlf /dev/serial/by-id/usb-Xilinx_KR_Carrier_Card_*-if01-port0
# Files (override with environment variables):
#   KR260_BIT       CVA6 bitstream  (<repo>/build/<target>/fpga/kr260/ariane_xilinx.bit,
#                   from `./cook.py vivado-fpga-build -t <target> --board kr260`)
#   KR260_PSU_INIT  PS setup        (psu_init.tcl, same build directory)
#   KR260_TARGET    <target> of the two above (default fpga_linux_cv64a6)
#   KR260_BRIDGE    console bridge  (bridge/bridge.elf, `make bridge`)
#   PMU firmware: firmware/pmufw.elf (`make firmware`)

source [file join [file dirname [file normalize [info script]]] kr260_ps.tcl]

proc env_or {name default} {
    if {[info exists ::env($name)]} { return [file normalize $::env($name)] }
    return [file normalize $default]
}
set bit    [env_or KR260_BIT    "$kr260_work/ariane_xilinx.bit"]
set bridge [env_or KR260_BRIDGE "$kr260_root/bridge/bridge.elf"]
set image  [expr {$argc > 0 ? [file normalize [lindex $argv 0]] : ""}]
set fit    [expr {$argc > 1 ? [file normalize [lindex $argv 1]] : ""}]
if {$argc > 2} { error "usage: xsdb kr260_boot.tcl \[image \[fit.itb\]\]" }

# PS address = CVA6 address + 0x7_8000_0000: CVA6 DRAM 0x8000_0000-0xFFFF_FFFF
# is PS DDR bank 1, 0x8_0000_0000-0x8_7FFF_FFFF. Past the end of bank 1 the DDR
# controller wraps around into bank 0 (where the bridge runs), so the PS
# addresses are computed, never written by hand.
proc cva6_to_ps {a} {
    if {$a < 0x80000000 || $a > 0xFFFFFFFF} {
        error [format "CVA6 address 0x%x is outside DRAM 0x8000_0000-0xFFFF_FFFF" $a]
    }
    return [expr {$a + 0x780000000}]
}
set image_cva6 0x80000000
set fit_cva6   0x90000000
set image_ps   [cva6_to_ps $image_cva6]
set fit_ps     [cva6_to_ps $fit_cva6]

foreach f [list $bit $kr260_psu_init_default $kr260_pmufw_default $bridge {*}$image {*}$fit] {
    if {![file exists $f]} { error "missing $f" }
}
# An ELF is checked and turned into the raw image the PS loads.
if {$image ne ""} {
    if {[kr260_type_marker_hex $image] eq $kr260_elf_marker_hex} {
        set image_elf $image
        set image [kr260_elf_to_bin $image_elf \
            [file join $kr260_root build [file rootname [file tail $image_elf]].bin]]
        puts "ELF $image_elf -> $image"
    }
}
# image.bin must end below the FIT image
if {$fit ne "" && [file size $image] > $fit_cva6 - $image_cva6} {
    error [format "%s (%d bytes) runs into the FIT image at 0x%08x" \
        $image [file size $image] $fit_cva6]
}
# A FIT image is a flattened device tree: it starts with d0 0d fe ed
if {$fit ne ""} {
    set type_marker_hex [kr260_type_marker_hex $fit]
    if {$type_marker_hex ne $kr260_fit_marker_hex} {
        error "$fit is not a FIT image (starts with 0x$type_marker_hex, not 0x$kr260_fit_marker_hex)"
    }
}
# A LOOPBACK=1 bridge never passes CVA6's bytes on: refuse it.
set fh [open $bridge rb]
set elf [read $fh]
close $fh
if {[string first "local loopback" $elf] >= 0} {
    error "$bridge is the LOOPBACK build; rebuild it: make clean && make"
}

kr260_connect
kr260_jtag_boot
kr260_fpga     $bit
kr260_pmufw    $kr260_pmufw_default
kr260_psu_init $kr260_psu_init_default

# psu_init releases pl_resetn; CVA6 also waits for EMIO GPIO 78, which must
# stay low until the bridge runs and the image is in DRAM.
kr260_emio_set 0 0
puts "CVA6 held in reset (EMIO GPIO 78 = [kr260_emio_get 0])"

# Console bridge on A53 #0, started first so the bootrom's output is not lost.
kr260_select "APU*"
mwr -force 0xffff0000 0x14000000          ;# bootloop at the A53 reset vector
kr260_select "Cortex-A53 #0"
rst -processor
after 500
catch {stop}
dow $bridge
con
after 1000
stop
set status [print bridge_status]
con
if {![string match "*3021827584*" $status]} {
    error "bridge not running: $status (3021856429 = 0xB41DDEAD: UART0 dead, check psu_init)"
}
puts "bridge running: $bridge"

# Through the APU target (debug access port): the writes go straight to DDR,
# and CVA6's caches are empty until it leaves reset.
if {$image ne ""} {
    kr260_select "APU*"
    dow -data $image $image_ps
    puts [format "image loaded at 0x%08x: %s (%d bytes), first word 0x%08x" \
        $image_cva6 $image [file size $image] [mrd -force -value $image_ps]]
}
if {$fit ne ""} {
    kr260_select "APU*"
    dow -data $fit $fit_ps
    # mrd reads little-endian: the FIT image's first bytes d0 0d fe ed show as 0xedfe0dd0
    puts [format "FIT loaded at 0x%08x: %s (%d bytes), first word 0x%08x (0xedfe0dd0 expected)" \
        $fit_cva6 $fit [file size $fit] [mrd -force -value $fit_ps]]
}

# The loads go through the same DDR as the bridge: make sure it still runs
# before CVA6 starts printing.
if {$image ne "" || $fit ne ""} {
    kr260_select "Cortex-A53 #0"
    stop
    set status [print bridge_status]
    con
    if {![string match "*3021827584*" $status]} {
        error "bridge stopped after loading the images: $status"
    }
}

kr260_emio_set 0 1
after 100
puts "CVA6 released (EMIO GPIO 78 = [kr260_emio_get 0]); bootrom output on the J4 console (USB interface 1)"

disconnect
puts "KR260_BOOT done. OpenOCD on the HS2 can start now (corev_apu/fpga/kr260.cfg); the hw_server above uses only the J4 cable."
