# openTPU on the Sitlinv STLV7325 v2 (xc7k325tffg676-2, J4=3.3V) with AMD MIG 7-Series.
# DDR3 pins, I/O standards and DCI_CASCADE come from mig_ddr3_{1600,1066}.prj; late CDC
# constraints are in otpu_top_stlv.tcl, otpu_hbm_ch.tcl, and otpu_clk2x.tcl.

# ---------------------------------------------------------------- 50 MHz oscillator (Bank 15)
set_property PACKAGE_PIN F17 [get_ports SYS_CLK]
set_property IOSTANDARD LVCMOS33 [get_ports SYS_CLK]
create_clock -name sys_clk_50 -period 20.000 [get_ports SYS_CLK]

# ---------------------------------------------------------------- 200 MHz diff oscillator (Bank 33, MIG)
# Placed by MIG PRJ (AB11/AC11, DIFF_SSTL15); period declared by MIG IP XDC.

# ---------------------------------------------------------------- LEDs (active low, Bank 34/33)
set_property PACKAGE_PIN AA2 [get_ports {led_n[0]}]
set_property PACKAGE_PIN AD5 [get_ports {led_n[1]}]
set_property PACKAGE_PIN W10 [get_ports {led_n[2]}]
set_property IOSTANDARD LVCMOS15 [get_ports {led_n[*]}]
set_false_path -to [get_ports {led_n[*]}]

# ---------------------------------------------------------------- I2C (open drain, Bank 12)
set_property PACKAGE_PIN U26 [get_ports i2c_scl]
set_property PACKAGE_PIN V26 [get_ports i2c_sda]
set_property IOSTANDARD LVCMOS33 [get_ports {i2c_scl i2c_sda}]
set_property PULLUP true [get_ports {i2c_scl i2c_sda}]
set_property DRIVE 4 [get_ports {i2c_scl i2c_sda}]
set_property SLEW SLOW [get_ports {i2c_scl i2c_sda}]
set_false_path -to [get_ports {i2c_scl i2c_sda}]
set_false_path -from [get_ports {i2c_scl i2c_sda}]

# ---------------------------------------------------------------- PCIe Gen2 x4 (Bank 116, refclk 115)
set_property LOC GTXE2_CHANNEL_X0Y7 [get_cells -hier -filter {NAME =~ *pipe_lane?0?.gt_wrapper_i/gtx_channel.gtxe2_channel_i}]
set_property LOC GTXE2_CHANNEL_X0Y6 [get_cells -hier -filter {NAME =~ *pipe_lane?1?.gt_wrapper_i/gtx_channel.gtxe2_channel_i}]
set_property LOC GTXE2_CHANNEL_X0Y5 [get_cells -hier -filter {NAME =~ *pipe_lane?2?.gt_wrapper_i/gtx_channel.gtxe2_channel_i}]
set_property LOC GTXE2_CHANNEL_X0Y4 [get_cells -hier -filter {NAME =~ *pipe_lane?3?.gt_wrapper_i/gtx_channel.gtxe2_channel_i}]
set_property PACKAGE_PIN H6 [get_ports pcie_refclk_clk_p]
create_clock -name pcie_refclk -period 10.000 [get_ports pcie_refclk_clk_p]
set_property PACKAGE_PIN E17 [get_ports pcie_perstn]
set_property IOSTANDARD LVCMOS33 [get_ports pcie_perstn]
set_property PULLUP true [get_ports pcie_perstn]
set_false_path -from [get_ports pcie_perstn]

# ---------------------------------------------------------------- clock domain crossings
set_false_path -to [get_cells -hier -filter {NAME =~ *u_board/tmp_s1_reg*}]
set_false_path -to [get_cells -hier -filter {NAME =~ *u_board/i2c_s1_reg*}]

# ---------------------------------------------------------------- DCI cascade & configuration (J4 = 3.3V)
set_property DCI_CASCADE {32 34} [get_iobanks 33]
set_property CFGBVS VCCO [current_design]
set_property CONFIG_VOLTAGE 3.3 [current_design]
set_property BITSTREAM.GENERAL.COMPRESS TRUE [current_design]
set_property BITSTREAM.CONFIG.UNUSEDPIN PULLNONE [current_design]
set_property BITSTREAM.CONFIG.SPI_BUSWIDTH 4 [current_design]
set_property CONFIG_MODE SPIx4 [current_design]
