# xsdb procs: bring up the KR260 PS over JTAG with our own psu_init and PMU
# firmware, without the factory boot (no FSBL, ATF or U-Boot).
#
#   source scripts/kr260_ps.tcl
#   kr260_connect                   ;# own hw_server, J4 cable only (HS2 stays free)
#   kr260_jtag_boot                 ;# JTAG boot mode + system reset
#   kr260_fpga     <bitstream.bit>  ;# optional: program the PL
#   kr260_pmufw    <pmufw.elf>
#   kr260_psu_init <psu_init.tcl>   ;# clocks, MIO, DDR, PS-PL interfaces
#   kr260_uart_init                 ;# console UART1 at 115200 8N1
#   kr260_ddr_test <addr> <words>   ;# returns the number of bad words
#   kr260_elf_to_bin <elf> <bin>    ;# check a CVA6 ELF and make the raw image

# Default locations. kr260_root is corev_apu/fpga/kr260; the FPGA build
# (`./cook.py vivado-fpga-build -t <target> --board kr260`) leaves the
# bitstream and psu_init.tcl in build/<target>/fpga/kr260 of the repository,
# <target> being fpga_linux_cv64a6 unless KR260_TARGET says otherwise.
# psu_init.tcl is that build's PS setup: UART0 on EMIO (console bridge), HP0
# and the EMIO GPIO. Override with the KR260_PSU_INIT environment variable.
set kr260_root [file dirname [file dirname [file normalize [info script]]]]
set kr260_target [expr {[info exists ::env(KR260_TARGET)] ? $::env(KR260_TARGET) : "fpga_linux_cv64a6"}]
set kr260_work [file join [file dirname [file dirname [file dirname $kr260_root]]] \
    build $kr260_target fpga kr260]
if {[info exists ::env(KR260_PSU_INIT)]} {
    set kr260_psu_init_default [file normalize $::env(KR260_PSU_INIT)]
} else {
    set kr260_psu_init_default "$kr260_work/psu_init.tcl"
}
set kr260_pmufw_default    "$kr260_root/firmware/pmufw.elf"

# JTAG server for the board's own cable only (J4, "Xilinx/SCK-KR"). A plain
# `connect` starts hw_server without a filter, and that hw_server also claims
# the Digilent JTAG-HS2 on PMOD1: OpenOCD then fails with LIBUSB_ERROR_BUSY.
# With the filter, xsdb and OpenOCD (HS2, CVA6 debug) can run at the same time.
#   KR260_JTAG_FILTER  hw_server jtag-port-filter: comma-separated
#                      vendor/product[/serial] prefixes, as `jtag targets`
#                      names the cables (one board: Xilinx/SCK-KR/<serial>).
#                      Empty: no filter (all cables).
#   KR260_HW_SERVER    host:port of the hw_server (default localhost:3121)
# The hw_server started here exits after 30 s without connections, so it does
# not stay in the way of the Vivado Hardware Manager. One that is already
# running is used as it is, with a warning: it may hold the HS2.
set kr260_jtag_filter_default "Xilinx/SCK-KR"

proc kr260_hw_server_listening {host port} {
    if {[catch {socket $host $port} sock]} { return 0 }
    close $sock
    return 1
}

proc kr260_connect {} {
    global kr260_jtag_filter_default
    set url [expr {[info exists ::env(KR260_HW_SERVER)] ? $::env(KR260_HW_SERVER) : "localhost:3121"}]
    lassign [split $url :] host port
    set filter [expr {[info exists ::env(KR260_JTAG_FILTER)] ? $::env(KR260_JTAG_FILTER) : $kr260_jtag_filter_default}]
    if {[kr260_hw_server_listening $host $port]} {
        puts "WARNING: using the hw_server already running at $url. If it was not started\
            with a JTAG filter (e.g. by Vivado), it also holds the HS2; exit it to let\
            this script start a filtered one."
    } elseif {$host ne "localhost" && $host ne "127.0.0.1"} {
        error "no hw_server at $url, and it can only be started here on this host"
    } else {
        set hw_server [auto_execok hw_server]
        if {$hw_server eq ""} { error "hw_server not found: source <Vivado>/settings64.sh" }
        set args [list -d -q -I30 -s tcp::$port]
        if {$filter ne ""} { lappend args -e "set jtag-port-filter $filter" }
        exec {*}$hw_server {*}$args
        for {set i 0} {$i < 50 && ![kr260_hw_server_listening $host $port]} {incr i} { after 200 }
        if {![kr260_hw_server_listening $host $port]} { error "hw_server did not start on port $port" }
        puts "hw_server started at $url, JTAG filter: [expr {$filter eq "" ? "none" : $filter}]"
    }
    connect -url tcp:$host:$port
    # The PSU/APU subtree appears 1-3 s after connect.
    after 3000
    if {[jtag targets] eq ""} {
        error "no JTAG cable found (filter: $filter): check the J4 USB cable, the cable drivers and KR260_JTAG_FILTER"
    }
}

proc kr260_select {pattern} {
    targets -set -nocase -filter "name =~ \"$pattern\""
}

# Switch the boot mode to JTAG and reset the whole PS (not the PL, not the
# SOM power). The BootROM then does nothing: no FSBL, ATF or U-Boot runs, the
# A53s stay in reset and DDR is not initialised until psu_init.
proc kr260_jtag_boot {} {
    kr260_select "PSU"
    puts "boot mode pins (BOOT_MODE_POR) = [format 0x%x [mrd -value 0xff5e0204]]"
    # CRL_APB.BOOT_MODE_USER: use_alt = 1, alt_boot_mode = 0 (JTAG)
    mwr 0xff5e0200 0x0100
    rst -system
    after 2000
    kr260_select "PSU"
    puts "BOOT_MODE_USER = [format 0x%x [mrd -value 0xff5e0200]] (expect 0x100)"
}

# The PMU MicroBlaze is hidden from JTAG until CSU.JTAG_SEC enables it.
proc kr260_pmufw {elf} {
    kr260_select "PSU"
    mwr 0xffca0038 0x1ff
    after 500
    kr260_select "MicroBlaze PMU"
    catch {stop}
    dow $elf
    con
    after 500
    puts "PMU firmware running: $elf"
}

proc kr260_psu_init {file} {
    kr260_select "APU*"
    # psu_init.tcl keeps its register tables in global variables (`set` at
    # file level, `variable` inside its procs): source it at global scope.
    uplevel #0 [list source $file]
    psu_init
    after 1000
    psu_ps_pl_isolation_removal
    after 1000
    psu_ps_pl_reset_config
    puts "psu_init done: $file"
}

# Program the PL over JTAG. After `rst -system` the PL is cleared, so do it
# after kr260_jtag_boot and before psu_init (which releases the PL resets).
proc kr260_fpga {bit} {
    kr260_select "PSU"
    fpga -file $bit
    puts "PL programmed: $bit"
}

# EMIO GPIO pin <n> (0..31 = GPIO bank 3, pins 78..109) as an output at <val>.
proc kr260_emio_set {n val} {
    set g 0xff0a0000
    set bit [expr {1 << $n}]
    kr260_select "APU*"
    mwr -force [expr {$g + 0x2c4}] [expr {[mrd -force -value [expr {$g + 0x2c4}]] | $bit}] ;# DIRM_3
    mwr -force [expr {$g + 0x2c8}] [expr {[mrd -force -value [expr {$g + 0x2c8}]] | $bit}] ;# OEN_3
    set d [mrd -force -value [expr {$g + 0x4c}]]                                             ;# DATA_3
    set d [expr {$val ? ($d | $bit) : ($d & ~$bit)}]
    mwr -force [expr {$g + 0x4c}] $d
}

proc kr260_emio_get {n} {
    kr260_select "APU*"
    return [expr {([mrd -force -value 0xff0a006c] >> $n) & 1}]             ;# DATA_3_RO
}

# UART1 (console, 0xFF010000), 115200 8N1 from the 100 MHz reference clock set
# by psu_init: baud = 100 MHz / (BAUDGEN * (BDIV + 1)) = 100e6 / (124 * 7).
# FSBL normally does this; psu_init only sets the clock and the pins.
proc kr260_uart_init {} {
    set u 0xff010000
    mwr [expr {$u + 0x00}] 0x28     ;# CR: TX and RX disabled
    mwr [expr {$u + 0x04}] 0x20     ;# MR: 8 data bits, no parity, 1 stop bit
    mwr [expr {$u + 0x18}] 124      ;# BAUDGEN
    mwr [expr {$u + 0x34}] 6        ;# BAUD_RATE_DIVIDER
    mwr [expr {$u + 0x00}] 0x17     ;# CR: reset TX/RX FIFOs, enable TX and RX
    puts "UART1 set to 115200 8N1"
}

# Write a unique pattern to <words> 32-bit words at <addr>, read it back.
# The pattern depends on the full 64-bit address, so two regions that alias
# each other (e.g. bank 1 wrapping onto bank 0) read back wrong.
proc kr260_ddr_pattern {addr i seed} {
    set a [expr {$addr + 4 * $i}]
    return [expr {(($a & 0xffffffff) ^ (($a >> 32) * 0x9e3779b9) ^ $seed) & 0xffffffff}]
}

proc kr260_ddr_write {addr words {seed 0}} {
    set data {}
    for {set i 0} {$i < $words} {incr i} {
        lappend data [kr260_ddr_pattern $addr $i $seed]
    }
    mwr -force $addr $data
}

proc kr260_ddr_check {addr words {seed 0}} {
    set got [mrd -force -value $addr $words]
    set bad 0
    for {set i 0} {$i < $words} {incr i} {
        set exp [kr260_ddr_pattern $addr $i $seed]
        set act [lindex $got $i]
        if {$act != $exp} {
            if {$bad < 4} {
                puts [format "  MISMATCH @0x%x: expected 0x%08x, got 0x%08x" \
                    [expr {$addr + 4 * $i}] $exp $act]
            }
            incr bad
        }
    }
    return $bad
}

proc kr260_ddr_test {addr words {seed 0}} {
    kr260_ddr_write $addr $words $seed
    return [kr260_ddr_check $addr $words $seed]
}

# CVA6 DRAM as seen by CVA6: 0x8000_0000-0xFFFF_FFFF (2 GiB). The bootrom
# jumps to its start.
set kr260_dram_base 0x80000000
set kr260_dram_end  0x100000000

# First 4 bytes of a file, as hex, that identify its type. Compared as hex
# because Tcl 8.5 (xsdb) reads a "\x7f..." escape greedily.
set kr260_elf_marker_hex 7f454c46          ;# ELF: 0x7f 'E' 'L' 'F'
set kr260_fit_marker_hex d00dfeed          ;# FIT image (flattened device tree), big-endian

proc kr260_type_marker_hex {file} {
    set fh [open $file rb]
    binary scan [read $fh 4] H8 type_marker_hex
    close $fh
    return $type_marker_hex
}

# Check that <elf> is a 64-bit RISC-V ELF that the bootrom can start, then
# write the raw image the PS loads at 0x8000_0000 to <bin>. Returns <bin>.
# The checks use the allocated sections, which is what objcopy -O binary
# copies (a program's first LOAD segment often also covers the ELF headers,
# below its first section):
#   - entry point and lowest section with data at 0x8000_0000
#   - every allocated section, .bss included, inside DRAM
#   - load address = run address (objcopy places data by load address)
# objcopy: $KR260_OBJCOPY, else $RISCV/bin/riscv-none-elf-objcopy if RISCV
# is set, else riscv-none-elf-objcopy from PATH.
proc kr260_elf_to_bin {elf bin} {
    global kr260_dram_base kr260_dram_end kr260_elf_marker_hex
    set elf [file normalize $elf]
    set bin [file normalize $bin]
    set fh [open $elf rb]
    set data [read $fh]
    close $fh
    if {[kr260_type_marker_hex $elf] ne $kr260_elf_marker_hex} { error "$elf is not an ELF file" }
    binary scan $data @4cu@5cu@18su@24wu@32wu@40wu@54su@56su@58su@60su \
        class endian machine entry phoff shoff phentsize phnum shentsize shnum
    if {$class != 2 || $endian != 1 || $machine != 243} {
        error "$elf is not a 64-bit little-endian RISC-V ELF (class $class, machine $machine)"
    }
    if {$entry != $kr260_dram_base} {
        error [format "%s: entry 0x%x, but the bootrom jumps to 0x%x; link it there or load it with gdb" \
            $elf $entry $kr260_dram_base]
    }
    for {set i 0} {$i < $phnum} {incr i} {
        set o [expr {$phoff + $i * $phentsize}]
        binary scan $data @${o}iu@[expr {$o + 16}]wu@[expr {$o + 24}]wu@[expr {$o + 32}]wu \
            type vaddr paddr filesz
        if {$type == 1 && $filesz > 0 && $vaddr != $paddr} {
            error [format "%s: segment loaded at 0x%x but run at 0x%x; not supported, load it with gdb" \
                $elf $paddr $vaddr]
        }
    }
    set low ""
    for {set i 0} {$i < $shnum} {incr i} {
        set o [expr {$shoff + $i * $shentsize}]
        binary scan $data @[expr {$o + 4}]iu@[expr {$o + 8}]wu@[expr {$o + 16}]wu@[expr {$o + 32}]wu \
            type flags addr size
        if {!($flags & 0x2) || $size == 0} { continue }          ;# SHF_ALLOC only
        if {$addr < $kr260_dram_base || $addr + $size > $kr260_dram_end} {
            error [format "%s: section at 0x%x-0x%x is outside DRAM 0x%x-0x%x" $elf \
                $addr [expr {$addr + $size}] $kr260_dram_base $kr260_dram_end]
        }
        if {$type != 8 && ($low eq "" || $addr < $low)} { set low $addr }   ;# not NOBITS
    }
    if {$low eq ""} { error "$elf has nothing to load" }
    if {$low != $kr260_dram_base} {
        error [format "%s: lowest section at 0x%x, the image must start at 0x%x" \
            $elf $low $kr260_dram_base]
    }
    if {[info exists ::env(KR260_OBJCOPY)]} {
        set objcopy $::env(KR260_OBJCOPY)
    } else {
        set objcopy riscv-none-elf-objcopy
        if {[info exists ::env(RISCV)]} {
            set objcopy "$::env(RISCV)/bin/riscv-none-elf-objcopy"
        }
    }
    if {[auto_execok $objcopy] eq ""} {
        error "$objcopy not found: set RISCV (toolchain root), put riscv-none-elf-objcopy on PATH, or set KR260_OBJCOPY"
    }
    file mkdir [file dirname $bin]
    exec $objcopy -O binary $elf $bin
    return $bin
}
