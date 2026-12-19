# 1_project.tcl - ECE 520 final project: Vivado project + block design, from scratch.
# AI assistance: written by Claude (Anthropic) for Andres Riano, 12/6/2026.
#
# How to run (Vivado 2023.2 Tcl Console, or a terminal):
#   cd C:/Users/andre/ece520-final
#   source build/1_project.tcl        (in the Vivado Tcl Console)
# It makes  vivado/hz_final.xpr. Then simulate tb_hz_axi, then  source build/2_bitstream.tcl
# Block design: ZYNQ7 Processing System (Zybo Z7-10 preset) + hz_axi (RTL module reference),
# FCLK_CLK0 = 40 MHz (50 MHz missed timing by 1.5 ns, 12/6), AXI-Lite through an AXI interconnect, base address 0x43C0_0000.

set root [file normalize [file dirname [info script]]/..]
set proj hz_final
set bd   hz_bd

# ---- project ----
set board [lindex [lsort [get_board_parts -quiet *zybo-z7-10*]] end]
if {$board eq ""} { error "Zybo Z7-10 board files not found. Install Digilent board files (Lab 1 setup)." }
create_project $proj $root/vivado -part xc7z010clg400-1 -force
set_property board_part $board [current_project]
set_property target_language Verilog [current_project]
add_files -norecurse [list $root/src/hz_engine.v $root/src/hz_axi.v]
add_files -fileset sim_1 -norecurse [list $root/sim/tb_hz_full.v $root/sim/tb_hz_axi.v]
if {[file exists $root/sim/tb_hz_tiny.v]} { add_files -fileset sim_1 -norecurse $root/sim/tb_hz_tiny.v }
add_files -fileset sim_1 -norecurse [list $root/sim/grids_64.hex $root/sim/golden_64.hex]
set_property top tb_hz_axi [get_filesets sim_1]
update_compile_order -fileset sources_1

# ---- block design ----
create_bd_design $bd
set ps [create_bd_cell -type ip -vlnv xilinx.com:ip:processing_system7 ps7]
apply_bd_automation -rule xilinx.com:bd_rule:processing_system7 \
    -config {make_external "FIXED_IO, DDR" apply_board_preset "1" Master "Disable" Slave "Disable"} $ps
set_property CONFIG.PCW_FPGA0_PERIPHERAL_FREQMHZ {40} $ps
create_bd_cell -type module -reference hz_axi hz_axi_0
apply_bd_automation -rule xilinx.com:bd_rule:axi4 \
    -config {Clk_master {Auto} Clk_slave {Auto} Clk_xbar {Auto} Master {/ps7/M_AXI_GP0} Slave {/hz_axi_0/s_axi} ddr_seg {Auto} intc_ip {New AXI Interconnect} master_apm {0}} \
    [get_bd_intf_pins hz_axi_0/s_axi]
set seg [get_bd_addr_segs -of_objects [get_bd_addr_spaces ps7/Data] -filter {NAME =~ "*hz_axi*"}]
set_property range 4K $seg
set_property offset 0x43C00000 $seg
validate_bd_design
save_bd_design
make_wrapper -files [get_files $bd.bd] -top
add_files -norecurse [glob $root/vivado/$proj.gen/sources_1/bd/$bd/hdl/${bd}_wrapper.v]
set_property top ${bd}_wrapper [current_fileset]
update_compile_order -fileset sources_1
puts "PROJECT_OK: now Run Behavioral Simulation (top = tb_hz_axi), then: source build/2_bitstream.tcl"
