# Clock-domain crossings of otpu_fpga_top_stlv outside otpu_hbm_cs (whose own are in
# boards/bcu1525/constraints/otpu_hbm_ch.tcl). Unmanaged Tcl, read late in implementation.
set c_core [get_clocks -quiet -of_objects [get_pins -quiet u_sys/u_ch0.u_br/clk]]
if {[llength $c_core] != 1} {
  set c_core [get_clocks -quiet -of_objects [get_pins -quiet u_sys/clk]]
}
set c_ui [get_clocks -quiet -of_objects [get_pins -quiet u_sys/aclk]]
set c_x  [get_clocks -quiet -of_objects [get_cells -quiet u_bd/xdma_0/* -filter {IS_SEQUENTIAL}]]
if {[llength $c_x] == 0} {
  set c_x [get_clocks -quiet -filter {NAME =~ *userclk* || NAME =~ *axi_aclk*}]
}

set t_core [expr {[llength $c_core] == 1 ? [get_property -quiet -min PERIOD $c_core] : 10.0}]

# MIG calibration flag (mig_ui_clk -> core_clk 2-FF synchronizer in otpu_board)
set cal_s1 [get_cells -quiet -hier -filter {NAME =~ *u_board/cal_s1_reg*}]
if {[llength $cal_s1] && [llength $c_ui] == 1 && [llength $c_core] == 1} {
  set_max_delay -datapath_only -from $c_ui -to $cal_s1 $t_core
} else {
  puts "CRITICAL WARNING: \[otpu_top_stlv.tcl\] calibration sync: [llength $cal_s1] cells, ui '$c_ui', core '$c_core'"
}

# XDMA reset synchronized into core_clk (lrs1 / lrs2 for otpu_axil_iso)
set lrs1 [get_cells -quiet lrs1_reg]
if {[llength $lrs1] && [llength $c_x] >= 1 && [llength $c_core] == 1} {
  set_max_delay -datapath_only -from [lindex $c_x 0] -to $lrs1 $t_core
} else {
  puts "CRITICAL WARNING: \[otpu_top_stlv.tcl\] control master reset sync: [llength $lrs1] cells, x '$c_x', core '$c_core'"
}

# Bridge reset synchronizer (mig_ui_clk -> aclk is synchronous, core_rst -> a_rs1 in otpu_hbm_ch.tcl)
if {[catch {create_waiver -type METHODOLOGY -id {TIMING-9} -user "otpu_stlv_sys" -description "otpu_hbm_cs FIFO heads (distributed RAM read asynchronously across clocks, guarded by gray pointers); waived per crossing in otpu_hbm_ch.tcl"} msg]} {
  puts "CRITICAL WARNING: \[otpu_top_stlv.tcl\] TIMING-9 waiver not created: $msg"
}
