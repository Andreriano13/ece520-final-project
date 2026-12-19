# 2_bitstream.tcl - ECE 520 final project: synth + impl + bitstream + .xsa + reports.
# AI assistance: written by Claude (Anthropic) for Andres Riano, 12/6/2026.
# Run AFTER 1_project.tcl, with the project open:   source build/2_bitstream.tcl
set root [file normalize [file dirname [info script]]/..]
set proj hz_final
reset_run synth_1
launch_runs impl_1 -to_step write_bitstream -jobs 4
wait_on_run impl_1
if {[get_property PROGRESS [get_runs impl_1]] ne "100%"} { error "implementation failed - open the project and read the run log" }
open_run impl_1
report_utilization    -file $root/vivado/utilization.txt
report_timing_summary -file $root/vivado/timing.txt
write_hw_platform -fixed -include_bit -force -file $root/vivado/$proj.xsa
puts "DONE: $root/vivado/$proj.xsa  (WNS and utilization in vivado/timing.txt, vivado/utilization.txt)"
