# Zynq UltraScale+ PS of the Kria KR260 (K26 SOM) as a small block design.
# Sourced by `./cook.py vivado-fpga-build --board kr260` (the BlockDesign of
# the kr260 entry of flows/utils/fpga_board.py); the block design top
# (xlnx_kr260_ps) is instantiated directly in ariane_xilinx.sv.
#
# PS settings come from the KR260 SOM + carrier board presets (DDR4, MIO,
# UART1 console on MIO 36..37). PL-facing ports:
#
#   S_AXI_HP0   slave, AXI4 64-bit data, 49-bit address, 6-bit ID -> PS DDR
#   GPIO_0      EMIO GPIO, 1 bit (bank 3 pin 78): CVA6 reset, driven by the PS
#   UART_0      PS UART0 on EMIO, wired to CVA6's UART (console bridge)
#   pl_clk0     CVA6 clock, clock_hz of the board entry; also clocks HP0
#   pl_resetn   active-low reset, synchronised to pl_clk0

proc kr260_ps_board {} {
    set_property board_connections { \
        som240_1_connector xilinx.com:kr260_carrier:som240_1_connector:1.0 \
        som240_2_connector xilinx.com:kr260_carrier:som240_2_connector:1.0 \
    } [current_project]
}

proc kr260_ps_bd {name pl_mhz} {
    create_bd_design $name

    set ps [create_bd_cell -type ip -vlnv xilinx.com:ip:zynq_ultra_ps_e zynq_ultra_ps_e_0]
    apply_bd_automation -rule xilinx.com:bd_rule:zynq_ultra_ps_e -config {apply_board_preset "1"} $ps

    set_property -dict [list \
        CONFIG.PSU__USE__M_AXI_GP0                 {0}  \
        CONFIG.PSU__USE__M_AXI_GP1                 {0}  \
        CONFIG.PSU__USE__M_AXI_GP2                 {0}  \
        CONFIG.PSU__USE__S_AXI_GP2                 {1}  \
        CONFIG.PSU__SAXIGP2__DATA_WIDTH            {64} \
        CONFIG.PSU__GPIO_EMIO__PERIPHERAL__ENABLE  {1}  \
        CONFIG.PSU__GPIO_EMIO__PERIPHERAL__IO      {1}  \
        CONFIG.PSU__UART0__PERIPHERAL__ENABLE      {1}  \
        CONFIG.PSU__UART0__PERIPHERAL__IO          {EMIO} \
        CONFIG.PSU__USE__IRQ0                      {0}  \
        CONFIG.PSU__FPGA_PL0_ENABLE                {1}  \
        CONFIG.PSU__CRL_APB__PL0_REF_CTRL__FREQMHZ $pl_mhz \
        CONFIG.PSU__FPGA_PL1_ENABLE                {0}  \
    ] $ps

    # No GTR (SERDES) lanes: their reference clocks come from the carrier and
    # lane 3's PLL does not lock in a JTAG boot, which stops psu_init. This
    # turns off SGMII, DisplayPort and USB 3.0; USB 2.0 and RGMII stay.
    set_property -dict [list \
        CONFIG.PSU__ENET0__PERIPHERAL__ENABLE       {0} \
        CONFIG.PSU__DISPLAYPORT__PERIPHERAL__ENABLE {0} \
        CONFIG.PSU__DPAUX__PERIPHERAL__ENABLE       {0} \
        CONFIG.PSU__USB3_0__PERIPHERAL__ENABLE      {0} \
        CONFIG.PSU__USB3_1__PERIPHERAL__ENABLE      {0} \
    ] $ps

    set rst [create_bd_cell -type ip -vlnv xilinx.com:ip:proc_sys_reset proc_sys_reset_0]
    connect_bd_net [get_bd_pins $ps/pl_clk0] [get_bd_pins $ps/saxihp0_fpd_aclk] \
        [get_bd_pins $rst/slowest_sync_clk]
    connect_bd_net [get_bd_pins $ps/pl_resetn0] [get_bd_pins $rst/ext_reset_in]

    create_bd_port -dir O -type clk pl_clk0
    connect_bd_net [get_bd_pins $ps/pl_clk0] [get_bd_ports pl_clk0]
    create_bd_port -dir O -type rst pl_resetn
    connect_bd_net [get_bd_pins $rst/peripheral_aresetn] [get_bd_ports pl_resetn]

    make_bd_intf_pins_external [get_bd_intf_pins $ps/S_AXI_HP0_FPD]
    set_property name S_AXI_HP0 [get_bd_intf_ports S_AXI_HP0_FPD_0]
    make_bd_intf_pins_external [get_bd_intf_pins $ps/GPIO_0]
    set_property name GPIO_0 [get_bd_intf_ports GPIO_0_0]
    make_bd_intf_pins_external [get_bd_intf_pins $ps/UART_0]
    set_property name UART_0 [get_bd_intf_ports UART_0_0]

    set_property CONFIG.ASSOCIATED_BUSIF {S_AXI_HP0} [get_bd_ports pl_clk0]
    set_property CONFIG.ASSOCIATED_RESET {pl_resetn} [get_bd_ports pl_clk0]

    # HP0 sees DDR only
    assign_bd_address -target_address_space [get_bd_addr_spaces S_AXI_HP0] \
        [get_bd_addr_segs $ps/SAXIGP2/HP0_DDR_LOW]
    assign_bd_address -target_address_space [get_bd_addr_spaces S_AXI_HP0] \
        [get_bd_addr_segs $ps/SAXIGP2/HP0_DDR_HIGH]

    validate_bd_design
    save_bd_design
    # Synthesise with the top level instead of per IP out of context: the
    # build elaborates the whole design (synth_design -rtl) before synth_1.
    set_property synth_checkpoint_mode None [get_files $name.bd]
    generate_target all [get_files $name.bd]
}

# psu_init.tcl (PS setup for xsdb, see scripts/kr260_boot.tcl) to <dest>
proc kr260_ps_write_psu_init {name dest} {
    set dir [get_property DIRECTORY [current_project]]
    set prj [get_property NAME [current_project]]
    set psu [lindex [glob -nocomplain $dir/$prj.gen/sources_1/bd/$name/ip/*/psu_init.tcl] 0]
    if {$psu eq ""} {
        error "psu_init.tcl not generated"
    }
    file copy -force $psu $dest
}
