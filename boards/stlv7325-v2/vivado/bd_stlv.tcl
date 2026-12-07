# Block design "otpu_bd_stlv" for the Sitlinv STLV7325 v2 (create_project.tcl, otpu_fpga_top_stlv):
#   - PCIe Gen2 (or Gen1) x4 (XDMA, 128-bit @ 125 MHz at Gen2; 64-bit @ 125 MHz at Gen1)
#   - Core clocks: 50 MHz -> clk_wiz_0 (core_clk, and core_clk2x at CLK2X 1)
#   - Memory: 200 MHz diff -> mig_7series_0 (4 GiB 64-bit DDR3 SO-DIMM, 512-bit AXI4 @ mig_ui_clk)
#   - XADC die temperature (BAR0 0x30000), feeding device_temp and mig_7series_0/device_temp_i
#
# External interfaces:
#   M_AXI_CTL   AXI4-Lite master -> accelerator control registers (BAR0 0x00000, core_clk)
#   M_AXI_H0    AXI4 master, 512-bit, 32-bit addr -> otpu_axi_off -> remap -> otpu_mig_hmux (mig_ui_clk)
#   S_AXI_P0    AXI4 slave,  512-bit, 32-bit addr, IDW 4 -> mig_7series_0/S_AXI (mig_ui_clk)
#   ddr3        DDR3 SO-DIMM pads
#   sys_clk_200 200 MHz differential clock for MIG
#
# Variables (set before sourcing): DDR_SPEED (1600 or 1066), CORE_MHZ, CLK2X.
# Environment: PCIE_GEN (2 default, or 1).

proc ip_vlnv {name} {
  set defs [lsort -decreasing [get_ipdefs -all "xilinx.com:ip:${name}:*"]]
  if {[llength $defs] == 0} { error "IP $name not found in this Vivado installation" }
  return [lindex $defs 0]
}

create_bd_design otpu_bd_stlv
current_bd_design otpu_bd_stlv

set here [file normalize [file dirname [info script]]]
if {![info exists DDR_SPEED]} { set DDR_SPEED 1600 }
if {$DDR_SPEED ni {1600 1066}} { error "bd_stlv.tcl: DDR_SPEED $DDR_SPEED (1600 or 1066)" }
set mig_prj "$here/mig_ddr3_${DDR_SPEED}.prj"
if {![file exists $mig_prj]} { error "bd_stlv.tcl: missing MIG project $mig_prj" }

if {![info exists CORE_MHZ]} { set CORE_MHZ 100 }
if {![info exists CLK2X]} { set CLK2X 1 }
source "$here/core_clock.tcl"
lassign [core_mmcm $CORE_MHZ $CLK2X] VCO CORE_DIV
set CORE_MHZ_ACT [format %.3f [expr {double($VCO) / $CORE_DIV}]]
set CORE_HZ [expr {int(floor($VCO * 1.0e6 / $CORE_DIV))}]
puts "core_clk: $CORE_MHZ_ACT MHz (MMCM VCO $VCO MHz, divide $CORE_DIV)"
if {$CLK2X && ($CORE_DIV != floor($CORE_DIV) || int($CORE_DIV) % 2)} {
  error "bd_stlv.tcl: CLK2X needs an even MMCM divide for core_clk, not $CORE_DIV"
}
set CLK2X_HZ [expr {$CLK2X ? int(floor($VCO * 1.0e6 / ($CORE_DIV / 2))) : $CORE_HZ}]
if {$CLK2X} { puts "core_clk2x: [expr {$CLK2X_HZ / 1.0e6}] MHz (MMCM divide [expr {int($CORE_DIV) / 2}])" }

set PCIE_GEN [expr {[info exists ::env(PCIE_GEN)] && $::env(PCIE_GEN) ne "" ? $::env(PCIE_GEN) : 2}]
if {$PCIE_GEN ni {1 2}} { error "bd_stlv.tcl: PCIE_GEN $PCIE_GEN (1 or 2)" }
set XDMA_DW [expr {$PCIE_GEN == 2 ? "128_bit" : "64_bit"}]
set XDMA_MHZ 125
set XDMA_HZ [expr {$XDMA_MHZ * 1000000}]
set UI_HZ [expr {$DDR_SPEED == 1600 ? 200000000 : 133333333}]
puts "PCIe: Gen$PCIE_GEN x4 ($XDMA_DW, xdma_aclk $XDMA_MHZ MHz), DDR3-$DDR_SPEED"

# ------------------------------------------------------------------ external ports
create_bd_port -dir I -type clk -freq_hz 50000000 sys_clk_50
set pcie_refclk [create_bd_intf_port -mode Slave -vlnv xilinx.com:interface:diff_clock_rtl:1.0 pcie_refclk]
set_property CONFIG.FREQ_HZ 100000000 $pcie_refclk
create_bd_port -dir I -type rst pcie_perstn
set_property CONFIG.POLARITY ACTIVE_LOW [get_bd_ports pcie_perstn]
create_bd_port -dir O -type clk core_clk
create_bd_port -dir O -type clk core_clk2x
create_bd_port -dir O -type rst core_rstn
create_bd_port -dir O -type clk xdma_aclk
create_bd_port -dir O -type rst xdma_aresetn
create_bd_port -dir O -type clk mig_ui_clk
create_bd_port -dir O -type rst mig_ui_rst
create_bd_port -dir O -type rst mig_aresetn
create_bd_port -dir O mig_calib
create_bd_port -dir O -from 11 -to 0 device_temp
create_bd_port -dir O pcie_link_up

set m_ctl [create_bd_intf_port -mode Master -vlnv xilinx.com:interface:aximm_rtl:1.0 M_AXI_CTL]
set_property -dict [list CONFIG.PROTOCOL AXI4LITE CONFIG.DATA_WIDTH 32 CONFIG.ADDR_WIDTH 32 \
  CONFIG.HAS_BURST 0 CONFIG.HAS_LOCK 0 CONFIG.HAS_PROT 0 CONFIG.HAS_CACHE 0 CONFIG.HAS_QOS 0 \
  CONFIG.HAS_REGION 0 CONFIG.FREQ_HZ $CORE_HZ] $m_ctl

set m_h0 [create_bd_intf_port -mode Master -vlnv xilinx.com:interface:aximm_rtl:1.0 M_AXI_H0]
set_property -dict [list CONFIG.PROTOCOL AXI4 CONFIG.DATA_WIDTH 512 CONFIG.ADDR_WIDTH 32 \
  CONFIG.ID_WIDTH 0 CONFIG.HAS_BURST 0 CONFIG.HAS_LOCK 0 CONFIG.HAS_PROT 0 CONFIG.HAS_CACHE 0 \
  CONFIG.HAS_QOS 0 CONFIG.HAS_REGION 0 CONFIG.SUPPORTS_NARROW_BURST 0 \
  CONFIG.FREQ_HZ $UI_HZ] $m_h0

set s_p0 [create_bd_intf_port -mode Slave -vlnv xilinx.com:interface:aximm_rtl:1.0 S_AXI_P0]
set_property -dict [list CONFIG.PROTOCOL AXI4 CONFIG.DATA_WIDTH 512 CONFIG.ADDR_WIDTH 32 \
  CONFIG.ID_WIDTH 4 CONFIG.HAS_BURST 1 CONFIG.HAS_LOCK 0 CONFIG.HAS_PROT 0 CONFIG.HAS_CACHE 0 \
  CONFIG.HAS_QOS 0 CONFIG.HAS_REGION 0 CONFIG.FREQ_HZ $UI_HZ] $s_p0

set_property CONFIG.ASSOCIATED_BUSIF {M_AXI_CTL} [get_bd_ports core_clk]
set_property CONFIG.ASSOCIATED_RESET {core_rstn} [get_bd_ports core_clk]
set_property CONFIG.FREQ_HZ $CORE_HZ [get_bd_ports core_clk]
set_property CONFIG.FREQ_HZ $CLK2X_HZ [get_bd_ports core_clk2x]
set_property CONFIG.ASSOCIATED_RESET {xdma_aresetn} [get_bd_ports xdma_aclk]
set_property CONFIG.FREQ_HZ $XDMA_HZ [get_bd_ports xdma_aclk]
set_property CONFIG.ASSOCIATED_BUSIF {M_AXI_H0:S_AXI_P0} [get_bd_ports mig_ui_clk]
set_property CONFIG.ASSOCIATED_RESET {mig_aresetn:mig_ui_rst} [get_bd_ports mig_ui_clk]
set_property CONFIG.FREQ_HZ $UI_HZ [get_bd_ports mig_ui_clk]
set_property CONFIG.POLARITY ACTIVE_HIGH [get_bd_ports mig_ui_rst]
set_property CONFIG.POLARITY ACTIVE_LOW [get_bd_ports mig_aresetn]

# ------------------------------------------------------------------ core clocks and reset
set clk [create_bd_cell -type ip -vlnv [ip_vlnv clk_wiz] clk_wiz_0]
set_property -dict [list \
  CONFIG.PRIM_IN_FREQ {50.000} CONFIG.PRIM_SOURCE {No_buffer} \
  CONFIG.USE_RESET {false} CONFIG.USE_LOCKED {true} \
  CONFIG.CLKOUT1_REQUESTED_OUT_FREQ $CORE_MHZ_ACT CONFIG.NUM_OUT_CLKS {1} \
  CONFIG.MMCM_DIVCLK_DIVIDE {1} \
  CONFIG.MMCM_CLKFBOUT_MULT_F [format %.3f [expr {$VCO / 50.0}]] \
  CONFIG.MMCM_CLKOUT0_DIVIDE_F $CORE_DIV CONFIG.CLK_OUT1_PORT {core_clk} \
] $clk
connect_bd_net [get_bd_ports sys_clk_50] [get_bd_pins clk_wiz_0/clk_in1]
connect_bd_net [get_bd_pins clk_wiz_0/core_clk] [get_bd_ports core_clk]
if {$CLK2X} {
  set_property -dict [list CONFIG.NUM_OUT_CLKS {2} CONFIG.CLKOUT2_USED {true} \
    CONFIG.CLKOUT2_REQUESTED_OUT_FREQ [format %.3f [expr {$CLK2X_HZ / 1.0e6}]] \
    CONFIG.CLKOUT2_REQUESTED_PHASE {0.000} CONFIG.CLK_OUT2_PORT {core_clk2x}] $clk
  set_property -dict [list CONFIG.OVERRIDE_MMCM {true} CONFIG.MMCM_DIVCLK_DIVIDE {1} \
    CONFIG.MMCM_CLKFBOUT_MULT_F [format %.3f [expr {$VCO / 50.0}]] \
    CONFIG.MMCM_CLKOUT0_DIVIDE_F $CORE_DIV CONFIG.MMCM_CLKOUT1_DIVIDE [expr {int($CORE_DIV) / 2}]] $clk
  connect_bd_net [get_bd_pins clk_wiz_0/core_clk2x] [get_bd_ports core_clk2x]
  set f2 [get_property CONFIG.FREQ_HZ [get_bd_pins clk_wiz_0/core_clk2x]]
  if {$f2 != $CLK2X_HZ} { error "bd_stlv.tcl: core_clk2x is $f2 Hz, expected $CLK2X_HZ" }
} else {
  connect_bd_net [get_bd_pins clk_wiz_0/core_clk] [get_bd_ports core_clk2x]
}
if {[get_property CONFIG.FREQ_HZ [get_bd_pins clk_wiz_0/core_clk]] != $CORE_HZ} {
  set_property -dict [list CONFIG.OVERRIDE_MMCM {true} CONFIG.MMCM_DIVCLK_DIVIDE {1} \
    CONFIG.MMCM_CLKFBOUT_MULT_F [format %.3f [expr {$VCO / 50.0}]] \
    CONFIG.MMCM_CLKOUT0_DIVIDE_F $CORE_DIV] $clk
}
set f [get_property CONFIG.FREQ_HZ [get_bd_pins clk_wiz_0/core_clk]]
if {$f != $CORE_HZ} { error "bd_stlv.tcl: core_clk is $f Hz, expected $CORE_HZ" }

set rst_core [create_bd_cell -type ip -vlnv [ip_vlnv proc_sys_reset] rst_core]
connect_bd_net [get_bd_pins clk_wiz_0/core_clk] [get_bd_pins rst_core/slowest_sync_clk]
connect_bd_net [get_bd_pins clk_wiz_0/locked] [get_bd_pins rst_core/dcm_locked]
connect_bd_net [get_bd_ports pcie_perstn] [get_bd_pins rst_core/ext_reset_in]
connect_bd_net [get_bd_pins rst_core/peripheral_aresetn] [get_bd_ports core_rstn]

# ------------------------------------------------------------------ PCIe: XDMA Gen2 (or Gen1) x4
set ibuf [create_bd_cell -type ip -vlnv [ip_vlnv util_ds_buf] refclk_buf]
set_property CONFIG.C_BUF_TYPE {IBUFDSGTE} $ibuf
connect_bd_intf_net $pcie_refclk [get_bd_intf_pins refclk_buf/CLK_IN_D]

set xdma [create_bd_cell -type ip -vlnv [ip_vlnv xdma] xdma_0]
set_property -dict [list \
  CONFIG.mode_selection {Advanced} \
  CONFIG.pl_link_cap_max_link_width {X4} \
  CONFIG.pl_link_cap_max_link_speed [expr {$PCIE_GEN == 2 ? "5.0_GT/s" : "2.5_GT/s"}] \
  CONFIG.axi_data_width $XDMA_DW \
  CONFIG.axisten_freq $XDMA_MHZ \
  CONFIG.ref_clk_freq {100_MHz} \
  CONFIG.pf0_device_id {7024} \
  CONFIG.pf0_class_code_base {12} CONFIG.pf0_class_code_sub {00} \
  CONFIG.pf0_class_code_interface {00} \
  CONFIG.pf0_subsystem_vendor_id {10EE} CONFIG.pf0_subsystem_id {4F54} \
  CONFIG.pf0_revision_id {01} \
  CONFIG.xdma_rnum_chnl {1} CONFIG.xdma_wnum_chnl {1} CONFIG.xdma_rnum_rids {8} \
  CONFIG.axilite_master_en {true} CONFIG.axilite_master_size {1} \
  CONFIG.axilite_master_scale {Megabytes} \
  CONFIG.pciebar2axibar_axil_master {0x00000000} \
  CONFIG.xdma_axi_intf_mm {AXI_Memory_Mapped} \
  CONFIG.plltype {QPLL1} \
] $xdma
connect_bd_net [get_bd_pins refclk_buf/IBUF_OUT] [get_bd_pins xdma_0/sys_clk]
connect_bd_net [get_bd_ports pcie_perstn] [get_bd_pins xdma_0/sys_rst_n]
make_bd_intf_pins_external [get_bd_intf_pins xdma_0/pcie_mgt]
set_property NAME pcie_mgt [get_bd_intf_ports -of [get_bd_intf_nets -of [get_bd_intf_pins xdma_0/pcie_mgt]]]
connect_bd_net [get_bd_pins xdma_0/user_lnk_up] [get_bd_ports pcie_link_up]
connect_bd_net [get_bd_pins xdma_0/axi_aclk] [get_bd_ports xdma_aclk]
connect_bd_net [get_bd_pins xdma_0/axi_aresetn] [get_bd_ports xdma_aresetn]

# ------------------------------------------------------------------ XADC (die temperature)
set XADC_DCLK_MHZ [expr {int(ceil($CORE_HZ / 1.0e6))}]
set xadc [create_bd_cell -type ip -vlnv [ip_vlnv xadc_wiz] xadc_temp]
set_property -dict [list CONFIG.INTERFACE_SELECTION {Enable_AXI} CONFIG.DCLK_FREQUENCY $XADC_DCLK_MHZ \
  CONFIG.XADC_STARUP_SELECTION {single_channel} CONFIG.SINGLE_CHANNEL_SELECTION {TEMPERATURE} \
  CONFIG.TIMING_MODE {Continuous} CONFIG.ENABLE_TEMP_BUS {true} \
  CONFIG.OT_ALARM {false} CONFIG.USER_TEMP_ALARM {false} CONFIG.VCCINT_ALARM {false} \
  CONFIG.VCCAUX_ALARM {false} CONFIG.CHANNEL_ENABLE_VP_VN {false}] $xadc
connect_bd_net [get_bd_pins clk_wiz_0/core_clk] [get_bd_pins xadc_temp/s_axi_aclk]
connect_bd_net [get_bd_pins rst_core/peripheral_aresetn] [get_bd_pins xadc_temp/s_axi_aresetn]
connect_bd_net [get_bd_pins xadc_temp/temp_out] [get_bd_ports device_temp]

# ------------------------------------------------------------------ MIG 7-Series (64-bit DDR3)
set mig [create_bd_cell -type ip -vlnv [ip_vlnv mig_7series] mig_7series_0]
set_property -dict [list \
  CONFIG.XML_INPUT_FILE $mig_prj \
  CONFIG.RESET_BOARD_INTERFACE {Custom} \
  CONFIG.MIG_DONT_TOUCH_PARAM {Custom} \
  CONFIG.BOARD_MIG_PARAM {Custom} \
] $mig
set mig_rst_hi [create_bd_cell -type ip -vlnv [ip_vlnv xlconstant] mig_sys_rst_hi]
set_property -dict [list CONFIG.CONST_WIDTH {1} CONFIG.CONST_VAL {1}] $mig_rst_hi
connect_bd_net [get_bd_pins mig_sys_rst_hi/dout] [get_bd_pins mig_7series_0/sys_rst]
connect_bd_net [get_bd_pins xadc_temp/temp_out] [get_bd_pins mig_7series_0/device_temp_i]

make_bd_intf_pins_external [get_bd_intf_pins mig_7series_0/SYS_CLK]
set_property NAME sys_clk_200 [get_bd_intf_ports -of [get_bd_intf_nets -of [get_bd_intf_pins mig_7series_0/SYS_CLK]]]
set_property CONFIG.FREQ_HZ 200000000 [get_bd_intf_ports sys_clk_200]

make_bd_intf_pins_external [get_bd_intf_pins mig_7series_0/DDR3]
set_property NAME ddr3 [get_bd_intf_ports -of [get_bd_intf_nets -of [get_bd_intf_pins mig_7series_0/DDR3]]]

set rst_mig [create_bd_cell -type ip -vlnv [ip_vlnv proc_sys_reset] rst_mig]
connect_bd_net [get_bd_pins mig_7series_0/ui_clk] [get_bd_pins rst_mig/slowest_sync_clk]
connect_bd_net [get_bd_pins mig_7series_0/ui_clk_sync_rst] [get_bd_pins rst_mig/ext_reset_in]
connect_bd_net [get_bd_pins mig_7series_0/mmcm_locked] [get_bd_pins rst_mig/dcm_locked]
connect_bd_net [get_bd_pins rst_mig/peripheral_aresetn] [get_bd_pins mig_7series_0/aresetn]
connect_bd_net [get_bd_pins mig_7series_0/ui_clk] [get_bd_ports mig_ui_clk]
connect_bd_net [get_bd_pins mig_7series_0/ui_clk_sync_rst] [get_bd_ports mig_ui_rst]
connect_bd_net [get_bd_pins rst_mig/peripheral_aresetn] [get_bd_ports mig_aresetn]
connect_bd_net [get_bd_pins mig_7series_0/init_calib_complete] [get_bd_ports mig_calib]

connect_bd_intf_net [get_bd_intf_ports S_AXI_P0] [get_bd_intf_pins mig_7series_0/S_AXI]

# ------------------------------------------------------------------ control + DMA interconnects
set scl [create_bd_cell -type ip -vlnv [ip_vlnv smartconnect] sc_ctl]
set_property -dict [list CONFIG.NUM_SI {1} CONFIG.NUM_MI {2} CONFIG.NUM_CLKS {2}] $scl
connect_bd_net [get_bd_pins xdma_0/axi_aclk] [get_bd_pins sc_ctl/aclk]
connect_bd_net [get_bd_pins clk_wiz_0/core_clk] [get_bd_pins sc_ctl/aclk1]
connect_bd_net [get_bd_pins xdma_0/axi_aresetn] [get_bd_pins sc_ctl/aresetn]
connect_bd_intf_net [get_bd_intf_pins xdma_0/M_AXI_LITE] [get_bd_intf_pins sc_ctl/S00_AXI]
connect_bd_intf_net [get_bd_intf_pins sc_ctl/M00_AXI] [get_bd_intf_ports M_AXI_CTL]
connect_bd_intf_net [get_bd_intf_pins sc_ctl/M01_AXI] [get_bd_intf_pins xadc_temp/s_axi_lite]

set sdma [create_bd_cell -type ip -vlnv [ip_vlnv smartconnect] sc_dma]
set_property -dict [list CONFIG.NUM_SI {1} CONFIG.NUM_MI {1} CONFIG.NUM_CLKS {2}] $sdma
connect_bd_net [get_bd_pins mig_7series_0/ui_clk] [get_bd_pins sc_dma/aclk]
connect_bd_net [get_bd_pins xdma_0/axi_aclk] [get_bd_pins sc_dma/aclk1]
connect_bd_net [get_bd_pins rst_mig/peripheral_aresetn] [get_bd_pins sc_dma/aresetn]
connect_bd_intf_net [get_bd_intf_pins xdma_0/M_AXI] [get_bd_intf_pins sc_dma/S00_AXI]
connect_bd_intf_net [get_bd_intf_pins sc_dma/M00_AXI] [get_bd_intf_ports M_AXI_H0]

# ------------------------------------------------------------------ address map
set lite [get_bd_addr_spaces xdma_0/M_AXI_LITE]
assign_bd_address -offset 0x00000000 -range 64K -target_address_space $lite [get_bd_addr_segs M_AXI_CTL/Reg] -force
assign_bd_address -offset 0x00030000 -range 64K -target_address_space $lite \
  [get_bd_addr_segs -of [get_bd_intf_pins xadc_temp/s_axi_lite]] -force

assign_bd_address -offset 0x00000000 -range 4G -target_address_space [get_bd_addr_spaces xdma_0/M_AXI] \
  [get_bd_addr_segs M_AXI_H0/Reg] -force
assign_bd_address -offset 0x00000000 -range 4G -target_address_space [get_bd_addr_spaces S_AXI_P0] \
  [get_bd_addr_segs mig_7series_0/S_AXI/memaddr] -force

validate_bd_design

foreach p {pcie_mgt pcie_refclk sys_clk_200 ddr3 M_AXI_CTL M_AXI_H0 S_AXI_P0} {
  if {[get_bd_intf_ports $p] eq ""} { error "block design port $p missing" }
}
if {[llength [get_bd_nets -of [get_bd_ports device_temp]]] == 0} { error "device_temp has no driver" }
foreach {cell want} {rst_core 0 rst_mig 1} {
  set got [get_property CONFIG.C_EXT_RESET_HIGH [get_bd_cells $cell]]
  if {$got != $want} { error "$cell: C_EXT_RESET_HIGH is $got, expected $want" }
}
foreach {k want} [list pf0_device_id 7024 pf0_class_code 120000 pf0_subsystem_id 4F54 \
                       pf0_revision_id 01 axisten_freq $XDMA_MHZ] {
  set got [get_property CONFIG.$k [get_bd_cells xdma_0]]
  if {$got ne $want} { error "xdma_0: $k is $got, expected $want" }
}
save_bd_design
