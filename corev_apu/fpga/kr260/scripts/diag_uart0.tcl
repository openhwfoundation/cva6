# xsdb script: is PS UART0 clocked, out of reset and set up?
# Usage: xsdb scripts/diag_uart0.tcl
# Reads registers only; the running program is not stopped.

source [file join [file dirname [file normalize [info script]]] kr260_ps.tcl]
kr260_connect
targets -set -filter {name =~ "APU*"}

proc rd {addr} { return [mrd -force -value $addr] }

set ref [rd 0xFF5E0074]
set rst [rd 0xFF5E0238]
puts [format "UART0_REF_CTRL 0xFF5E0074 = 0x%08x  (expect 0x01010a00: clock on, IOPLL/10)" $ref]
puts [format "  CLKACT = %d" [expr {($ref >> 24) & 1}]]
puts [format "RST_LPD_IOU2   0xFF5E0238 = 0x%08x" $rst]
puts [format "  UART0 reset = %d, UART1 reset = %d  (expect 0, 0)" \
    [expr {($rst >> 1) & 1}] [expr {($rst >> 2) & 1}]]

foreach {name base} {UART0 0xFF000000 UART1 0xFF010000} {
    puts [format "%s: CR = 0x%08x  MR = 0x%08x  BAUDGEN = %d  BAUDDIV = %d  SR = 0x%08x" $name \
        [rd [expr {$base + 0x00}]] [rd [expr {$base + 0x04}]] \
        [rd [expr {$base + 0x18}]] [rd [expr {$base + 0x34}]] [rd [expr {$base + 0x2C}]]]
}
puts "(after the forwarder's setup: CR = 0x14, MR = 0x20 or 0x220 in loopback, BAUDGEN = 124, BAUDDIV = 6)"
