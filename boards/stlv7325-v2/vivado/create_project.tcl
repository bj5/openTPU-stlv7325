# Create the Vivado project for openTPU on the Sitlinv STLV7325 v2 (xc7k325tffg676-2).
#   vivado -mode batch -source create_project.tcl -tclargs [DDR_SPEED] [OUT_DIR] [MCOLS] [CORE_MHZ] [BUILD_ID] [VPU_CL] [LANES] [ACT_ROWS] [DSTEP] [MXU] [PLATFORM] [ARCH_HASH] [MXU_E] [TMEM_IMPL] [TMEM_RQ] [TMEM_X]
set here [file normalize [file dirname [info script]]]
set root [file normalize $here/../../..]

proc hexarg {i} {
  if {[llength $::argv] > $i} { return [lindex $::argv $i] }
  return ""
}

set DDR_SPEED [expr {[llength $argv] > 0 ? [lindex $argv 0] : 1600}]
if {$DDR_SPEED ni {1600 1066}} { error "DDR3-$DDR_SPEED: expected 1600 or 1066" }
set out [expr {[llength $argv] > 1 ? [file normalize [lindex $argv 1]] : "$root/build/vivado_stlv7325_v2"}]
set MCOLS [expr {[llength $argv] > 2 ? [lindex $argv 2] : 4}]
set CORE_MHZ [expr {[llength $argv] > 3 ? [lindex $argv 3] : 100.0}]
set BUILD_ID [hexarg 4]
set VPU_CL [expr {[llength $argv] > 5 ? [lindex $argv 5] : 2}]
set LANES [expr {[llength $argv] > 6 ? [lindex $argv 6] : 8}]
set ACT_ROWS [expr {[llength $argv] > 7 ? [lindex $argv 7] : 16}]
set DSTEP [expr {[llength $argv] > 8 ? [lindex $argv 8] : 1}]
set MXU [expr {[llength $argv] > 9 ? [lindex $argv 9] : "systolic"}]
if {$MXU ne "systolic"} { error "MXU $MXU: the systolic MXU is the only one" }
set MXU_IMPL 2
set PLATFORM [expr {[llength $argv] > 10 ? [lindex $argv 10] : 8}]
set ARCH_HASH [hexarg 11]
if {$ARCH_HASH eq ""} { set ARCH_HASH 4ffd1e17 }
set MXU_E [expr {[llength $argv] > 12 ? [lindex $argv 12] : $MCOLS}]
if {![regexp {^[0-9a-fA-F]{1,8}$} $ARCH_HASH]} { error "ARCH_HASH $ARCH_HASH: 1 to 8 hex digits" }

set TRACE_DEPTH [expr {[info exists ::env(TRACE_DEPTH)] && $::env(TRACE_DEPTH) ne "" ? $::env(TRACE_DEPTH) : 16384}]
if {![regexp {^[0-9]+$} $TRACE_DEPTH] || ($TRACE_DEPTH != 0 && ($TRACE_DEPTH & ($TRACE_DEPTH - 1)))} {
  error "TRACE_DEPTH $TRACE_DEPTH: a power of two, or 0"
}
set COLL_GATHER [expr {[info exists ::env(COLL_GATHER)] && $::env(COLL_GATHER) ne "" ? $::env(COLL_GATHER) : 0}]
if {$COLL_GATHER ni {0 1}} { error "COLL_GATHER $COLL_GATHER: 0 or 1" }
set TMEM_WORDS [expr {[info exists ::env(TMEM_WORDS)] && $::env(TMEM_WORDS) ne "" ? $::env(TMEM_WORDS) : 65536}]
if {![regexp {^[0-9]+$} $TMEM_WORDS] || $TMEM_WORDS < 1024 || ($TMEM_WORDS & ($TMEM_WORDS - 1))} {
  error "TMEM_WORDS $TMEM_WORDS: a power of two, 1024 or more"
}
set TMEM_IMPL [expr {[llength $argv] > 13 ? [lindex $argv 13] : 3}]
set TMEM_RQ [expr {[llength $argv] > 14 ? [lindex $argv 14] : 0}]
if {$TMEM_RQ ni {0 1}} { error "TMEM_RQ $TMEM_RQ: 0 or 1" }
set TMEM_X [expr {[llength $argv] > 15 ? [lindex $argv 15] : ""}]
source $here/tmem_knobs.tcl

if {$BUILD_ID eq ""} {
  if {[catch {exec git -C $root rev-parse HEAD} BUILD_ID]} { set BUILD_ID 0 }
  set BUILD_ID [string range $BUILD_ID 0 7]
}
if {![regexp {^[0-9a-fA-F]{1,8}$} $BUILD_ID]} { error "BUILD_ID $BUILD_ID: 1 to 8 hex digits" }

source $here/core_clock.tcl
lassign [core_mmcm $CORE_MHZ $CLK2X] VCO CORE_DIV
set CORE_KHZ [expr {round($VCO * 1000.0 / $CORE_DIV)}]
puts "CORE_KHZ $CORE_KHZ, BUILD_ID $BUILD_ID, MXU_IMPL $MXU_IMPL, MXU_E $MXU_E, TMEM_IMPL $TMEM_IMPL, PLATFORM $PLATFORM, ARCH_HASH $ARCH_HASH, TRACE_DEPTH $TRACE_DEPTH, COLL_GATHER $COLL_GATHER, TMEM_WORDS $TMEM_WORDS"

create_project -force otpu $out -part xc7k325tffg676-2
if {[info exists ::env(OTPU_IP_CACHE)] && $::env(OTPU_IP_CACHE) ne ""} {
  file mkdir $::env(OTPU_IP_CACHE)
  config_ip_cache -use_cache_location $::env(OTPU_IP_CACHE)
}
set_property target_language Verilog [current_project]
set_property default_lib xil_defaultlib [current_project]

# ---- RTL (matches opentpu.target.sources("stlv7325-v2"))
set rtl [list \
  rtl/vpu/otpu_fp.sv rtl/vpu/otpu_fpipe.sv rtl/top/otpu_pkg.sv \
  rtl/mem/otpu_tmem.sv rtl/mem/otpu_actram.sv \
  rtl/seq/otpu_seq.sv rtl/vpu/otpu_vtree.sv rtl/dma/otpu_dma.sv \
  rtl/mxu/otpu_mxu.sv rtl/tech/xilinx7/otpu_tech_dsp.sv rtl/tech/generic/otpu_tech_ram.sv \
  rtl/vpu/otpu_quant.sv rtl/vpu/otpu_se_comp.sv rtl/vpu/otpu_se_tail.sv rtl/vpu/otpu_vpu.sv \
  rtl/top/otpu_coll.sv rtl/top/otpu_slice.sv \
  rtl/shell/otpu_ctrl.sv rtl/shell/otpu_trace.sv rtl/shell/otpu_board.sv \
  rtl/mem/otpu_native_dram.sv rtl/mem/otpu_xstg.sv rtl/shell/otpu_afifo.sv \
  rtl/shell/otpu_mem_ch.sv rtl/shell/otpu_axi_split2.sv \
  rtl/mem/otpu_hbm_ch.sv rtl/mem/otpu_axi_rs.sv \
  rtl/boards/bcu1525/otpu_mig_pair.sv rtl/boards/bcu1525/otpu_mig_hmux.sv \
  rtl/boards/bcu1525/otpu_axi_off.sv \
  rtl/boards/stlv7325-v2/otpu_stlv_sys.sv \
  rtl/boards/stlv7325-v2/otpu_fpga_top_stlv.sv]
foreach f $rtl {
  add_files -norecurse $root/$f
  set_property file_type SystemVerilog [get_files $root/$f]
}
set_property verilog_define {SYNTHESIS OTPU_FPGA_INIT} [get_filesets sources_1]

# ---- block design
source $here/bd_stlv.tcl
make_wrapper -files [get_files otpu_bd_stlv.bd] -top
add_files -norecurse [glob $out/otpu.gen/sources_1/bd/otpu_bd_stlv/hdl/otpu_bd_stlv_wrapper.v]
set_property top otpu_fpga_top_stlv [current_fileset]
set SEQ_WC [expr {[info exists ::env(OTPU_SEQ_WC_GEN)] && $::env(OTPU_SEQ_WC_GEN) eq "1" ? 1 : 0}]
set_property generic "SEQ_WC=1'b$SEQ_WC MCOLS=$MCOLS ACT_ROWS=$ACT_ROWS VPU_CL=$VPU_CL LANES=$LANES CORE_KHZ=$CORE_KHZ BUILD_ID=32'h$BUILD_ID DDR_MTS=$DDR_SPEED DSTEP=1'b$DSTEP MXU_IMPL=$MXU_IMPL MXU_E=$MXU_E TMEM_IMPL=$TMEM_IMPL TMEM_RQ=1'b$TMEM_RQ PCIE_GEN=$PCIE_GEN PLATFORM=$PLATFORM ARCH_HASH=32'h$ARCH_HASH TRACE_DEPTH=$TRACE_DEPTH COLL_GATHER=1'b$COLL_GATHER TMEM_WORDS=$TMEM_WORDS$TMEM_GEN" [current_fileset]

# ---- constraints
set cons $root/boards/stlv7325-v2/constraints
set hbm_tcl $root/boards/bcu1525/constraints/otpu_hbm_ch.tcl
set clk2x_tcl $root/boards/ypcb-00338/constraints/otpu_clk2x.tcl
add_files -fileset constrs_1 -norecurse [list $cons/otpu_top_stlv.xdc]
set late [list $hbm_tcl $cons/otpu_top_stlv.tcl]
if {$CLK2X} { lappend late $clk2x_tcl }
add_files -fileset constrs_1 -norecurse $late
set_property SCOPED_TO_REF otpu_hbm_cs [get_files $hbm_tcl]
set_property PROCESSING_ORDER LATE [get_files $late]
set_property USED_IN_SYNTHESIS false [get_files $late]
foreach f $late {
  if {![string match -nocase *tcl* [get_property FILE_TYPE [get_files $f]]]} {
    error "$f: FILE_TYPE [get_property FILE_TYPE [get_files $f]], expected TCL (unmanaged)"
  }
}

# ---- strategies
if {[info exists ::env(OTPU_FAST)] && $::env(OTPU_FAST) eq "1"} {
  set_property strategy {Vivado Synthesis Defaults} [get_runs synth_1]
  set_property strategy {Vivado Implementation Defaults} [get_runs impl_1]
} else {
  set_property strategy Flow_PerfOptimized_high [get_runs synth_1]
  set_property STEPS.SYNTH_DESIGN.ARGS.RETIMING true [get_runs synth_1]
  set_property strategy Performance_ExplorePostRoutePhysOpt [get_runs impl_1]
}
set_property report_strategy {No Reports} [get_runs synth_1]
set_property report_strategy {No Reports} [get_runs impl_1]

puts "project created in $out (STLV7325 v2, DDR3-$DDR_SPEED, MIG)"
