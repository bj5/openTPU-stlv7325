// FPGA top for the Sitlinv STLV7325 v2 (xc7k325tffg676-2, J4=3.3V) with AMD/Xilinx MIG 7-Series
// (create_project.tcl, bd_stlv.tcl):
//   - PCIe Gen2 x4 (XDMA, 128-bit @ 125 MHz)
//   - 50 MHz oscillator (F17) -> clk_wiz_0 (core_clk and core_clk2x for TMEM_PMP 1)
//   - 200 MHz diff oscillator (AB11/AC11) -> MIG 7-Series (64-bit 4 GiB DDR3 SO-DIMM, 512-bit AXI4)
//   - Virtual channel split: otpu_board (2 channels x 2 GiB, CB 64) -> 2x otpu_hbm_ch ->
//     otpu_mig_pair (4 KiB interleaved {a[30:12], s, a[11:0]}) -> otpu_mig_hmux (with XDMA's
//     512-bit DMA port behind otpu_axi_off + remap) -> mig_7series_0.
module otpu_fpga_top_stlv #(
  parameter int MCOLS = 4,
  parameter int ACT_ROWS = 16,
  parameter int VPU_CL = 2,
  parameter int MXU_IMPL = 2,
  parameter int MXU_E = 4,
  parameter int TMEM_IMPL = 3,
  parameter bit TMEM_RQ = 1'b0,
  parameter int TMEM_NSB = 2,
  parameter int TMEM_SBP = 3,
  parameter int TMEM_SBH = 0,
  parameter bit TMEM_RPL = 1'b1,
  parameter bit TMEM_TDP = 1'b1,
  parameter bit TMEM_GST = 1'b1,
  parameter int TMEM_PMP = 1,
  parameter int TMEM_PRK = 0,
  parameter int TMEM_SDM = -1,
  parameter int TMEM_WORDS = 1 << 16,
  parameter int LANES = 8,
  parameter int ULANES = 8,
  parameter int CORE_KHZ = 100000,
  parameter logic [31:0] BUILD_ID = 32'h0,
  parameter int DDR_MTS = 1600,
  parameter bit DSTEP = 1'b1,
  parameter int PCIE_GEN = 2,
  parameter bit SEQ_WC = 1'b1,
  parameter int PLATFORM = 8,
  parameter logic [31:0] ARCH_HASH = 32'h4ffd1e17,
  parameter int TRACE_DEPTH = 16384,
  parameter bit COLL_GATHER = 1'b0
) (
  // board
  input  logic        SYS_CLK,              // 50 MHz, F17 (LVCMOS33)
  input  logic        sys_clk_200_p,        // 200 MHz, AB11 (DIFF_SSTL15)
  input  logic        sys_clk_200_n,        // 200 MHz, AC11
  output logic [2:0]  led_n,                // AA2, AD5, W10 (active low, LVCMOS15)
  // I2C, open drain (U26/V26, LVCMOS33)
  inout  wire         i2c_scl,
  inout  wire         i2c_sda,
  // PCIe Gen2 x4
  input  logic        pcie_refclk_clk_p,    // H6 (MGTREFCLK0_115)
  input  logic        pcie_refclk_clk_n,    // H5
  input  logic        pcie_perstn,          // E17 (LVCMOS33)
  input  logic [3:0]  pcie_mgt_rxp,
  input  logic [3:0]  pcie_mgt_rxn,
  output logic [3:0]  pcie_mgt_txp,
  output logic [3:0]  pcie_mgt_txn,
  // DDR3 64-bit SO-DIMM (4 GiB, 1 rank)
  inout  wire  [63:0] ddr3_dq,
  inout  wire  [7:0]  ddr3_dqs_p,
  inout  wire  [7:0]  ddr3_dqs_n,
  output logic [15:0] ddr3_addr,
  output logic [2:0]  ddr3_ba,
  output logic        ddr3_ras_n,
  output logic        ddr3_cas_n,
  output logic        ddr3_we_n,
  output logic        ddr3_reset_n,
  output logic [0:0]  ddr3_ck_p,
  output logic [0:0]  ddr3_ck_n,
  output logic [0:0]  ddr3_cke,
  output logic [0:0]  ddr3_cs_n,
  output logic [7:0]  ddr3_dm,
  output logic [0:0]  ddr3_odt
);
  logic        clk50_ib, clk50;
  logic        core_clk, core_clk2x, core_rstn, xdma_aclk, xdma_aresetn, pcie_link_up;
  logic        mig_ui_clk, mig_ui_rst, mig_aresetn, mig_calib;
  logic [11:0] device_temp;

  IBUF u_ibuf50 (.I(SYS_CLK), .O(clk50_ib));
  BUFG u_bufg50 (.I(clk50_ib), .O(clk50));

  // ---- control (AXI4-Lite, BD master -> accelerator, core_clk)
  logic [31:0] ctl_awaddr, ctl_araddr, ctl_wdata, ctl_rdata;
  logic [3:0]  ctl_wstrb;
  logic [1:0]  ctl_bresp, ctl_rresp;
  logic ctl_awvalid, ctl_awready, ctl_wvalid, ctl_wready, ctl_bvalid, ctl_bready;
  logic ctl_arvalid, ctl_arready, ctl_rvalid, ctl_rready;

  // ---- host DMA (512-bit AXI4 from sc_dma in mig_ui_clk -> otpu_axi_off -> remap -> hmux)
  logic [31:0]  ha_awaddr, ha_araddr, hg_awaddr, hg_araddr;
  logic [7:0]   ha_awlen, ha_arlen, hg_awlen, hg_arlen;
  logic [511:0] ha_wdata, ha_rdata, hg_wdata, hg_rdata;
  logic [63:0]  ha_wstrb, hg_wstrb;
  logic [1:0]   ha_bresp, ha_rresp, hg_bresp, hg_rresp;
  logic ha_awvalid, ha_awready, ha_wvalid, ha_wready, ha_wlast, ha_bvalid, ha_bready;
  logic ha_arvalid, ha_arready, ha_rlast, ha_rvalid, ha_rready;
  logic hg_awvalid, hg_awready, hg_wvalid, hg_wready, hg_wlast, hg_bvalid, hg_bready;
  logic hg_arvalid, hg_arready, hg_rlast, hg_rvalid, hg_rready;

  // ---- accelerator pair -> hmux -> S_AXI_P0 (mig_ui_clk)
  logic [3:0]   p_awid, p_arid, p_bid, p_rid, sp_awid, sp_arid, sp_bid, sp_rid;
  logic [31:0]  p_awaddr, p_araddr, sp_awaddr, sp_araddr;
  logic [7:0]   p_awlen, p_arlen, sp_awlen, sp_arlen;
  logic [511:0] p_wdata, p_rdata, sp_wdata, sp_rdata;
  logic [63:0]  p_wstrb, sp_wstrb;
  logic [1:0]   p_bresp, p_rresp, sp_bresp, sp_rresp;
  logic p_awvalid, p_awready, p_wvalid, p_wready, p_wlast, p_bvalid, p_bready;
  logic p_arvalid, p_arready, p_rlast, p_rvalid, p_rready;
  logic sp_awvalid, sp_awready, sp_wvalid, sp_wready, sp_wlast, sp_bvalid, sp_bready;
  logic sp_arvalid, sp_arready, sp_rlast, sp_rvalid, sp_rready;

  // host DMA address remap: virtual channel bit 31 interleaved at 4 KiB ({a[30:12], a[31], a[11:0]})
  function automatic logic [31:0] remap(input logic [31:0] a);
    return {a[30:12], a[31], a[11:0]};
  endfunction

  otpu_bd_stlv_wrapper u_bd (
    .sys_clk_50(clk50),
    .sys_clk_200_clk_p(sys_clk_200_p), .sys_clk_200_clk_n(sys_clk_200_n),
    .pcie_refclk_clk_p, .pcie_refclk_clk_n, .pcie_perstn,
    .pcie_mgt_rxp, .pcie_mgt_rxn, .pcie_mgt_txp, .pcie_mgt_txn,
    .pcie_link_up, .core_clk, .core_clk2x, .core_rstn, .xdma_aclk, .xdma_aresetn,
    .mig_ui_clk, .mig_ui_rst, .mig_aresetn, .mig_calib, .device_temp,
    .ddr3_addr, .ddr3_ba, .ddr3_cas_n, .ddr3_ck_n, .ddr3_ck_p, .ddr3_cke, .ddr3_cs_n,
    .ddr3_dm, .ddr3_dq, .ddr3_dqs_n, .ddr3_dqs_p, .ddr3_odt, .ddr3_ras_n, .ddr3_reset_n,
    .ddr3_we_n,
    .M_AXI_CTL_awaddr(ctl_awaddr), .M_AXI_CTL_awvalid(ctl_awvalid),
    .M_AXI_CTL_awready(ctl_awready), .M_AXI_CTL_wdata(ctl_wdata), .M_AXI_CTL_wstrb(ctl_wstrb),
    .M_AXI_CTL_wvalid(ctl_wvalid), .M_AXI_CTL_wready(ctl_wready),
    .M_AXI_CTL_bresp(ctl_bresp), .M_AXI_CTL_bvalid(ctl_bvalid), .M_AXI_CTL_bready(ctl_bready),
    .M_AXI_CTL_araddr(ctl_araddr), .M_AXI_CTL_arvalid(ctl_arvalid),
    .M_AXI_CTL_arready(ctl_arready), .M_AXI_CTL_rdata(ctl_rdata), .M_AXI_CTL_rresp(ctl_rresp),
    .M_AXI_CTL_rvalid(ctl_rvalid), .M_AXI_CTL_rready(ctl_rready),
    .M_AXI_H0_awaddr(ha_awaddr), .M_AXI_H0_awlen(ha_awlen),
    .M_AXI_H0_awvalid(ha_awvalid), .M_AXI_H0_awready(ha_awready),
    .M_AXI_H0_wdata(ha_wdata), .M_AXI_H0_wstrb(ha_wstrb), .M_AXI_H0_wlast(ha_wlast),
    .M_AXI_H0_wvalid(ha_wvalid), .M_AXI_H0_wready(ha_wready),
    .M_AXI_H0_bresp(ha_bresp), .M_AXI_H0_bvalid(ha_bvalid), .M_AXI_H0_bready(ha_bready),
    .M_AXI_H0_araddr(ha_araddr), .M_AXI_H0_arlen(ha_arlen),
    .M_AXI_H0_arvalid(ha_arvalid), .M_AXI_H0_arready(ha_arready),
    .M_AXI_H0_rdata(ha_rdata), .M_AXI_H0_rresp(ha_rresp), .M_AXI_H0_rlast(ha_rlast),
    .M_AXI_H0_rvalid(ha_rvalid), .M_AXI_H0_rready(ha_rready),
    .S_AXI_P0_awid(sp_awid), .S_AXI_P0_awaddr(sp_awaddr), .S_AXI_P0_awlen(sp_awlen),
    .S_AXI_P0_awsize(3'd6), .S_AXI_P0_awburst(2'b01),
    .S_AXI_P0_awvalid(sp_awvalid), .S_AXI_P0_awready(sp_awready),
    .S_AXI_P0_wdata(sp_wdata), .S_AXI_P0_wstrb(sp_wstrb), .S_AXI_P0_wlast(sp_wlast),
    .S_AXI_P0_wvalid(sp_wvalid), .S_AXI_P0_wready(sp_wready),
    .S_AXI_P0_bid(sp_bid), .S_AXI_P0_bresp(sp_bresp), .S_AXI_P0_bvalid(sp_bvalid),
    .S_AXI_P0_bready(sp_bready),
    .S_AXI_P0_arid(sp_arid), .S_AXI_P0_araddr(sp_araddr), .S_AXI_P0_arlen(sp_arlen),
    .S_AXI_P0_arsize(3'd6), .S_AXI_P0_arburst(2'b01),
    .S_AXI_P0_arvalid(sp_arvalid), .S_AXI_P0_arready(sp_arready),
    .S_AXI_P0_rid(sp_rid), .S_AXI_P0_rdata(sp_rdata), .S_AXI_P0_rresp(sp_rresp),
    .S_AXI_P0_rlast(sp_rlast), .S_AXI_P0_rvalid(sp_rvalid), .S_AXI_P0_rready(sp_rready));

  // resets: synchronous, active high
  logic core_rst, xrst, mig_rst;
  always_ff @(posedge core_clk) core_rst <= !core_rstn;
  always_ff @(posedge xdma_aclk) xrst <= !xdma_aresetn;
  always_ff @(posedge mig_ui_clk) mig_rst <= mig_ui_rst || !mig_aresetn;

  // SmartConnect reset (xdma_aresetn) synchronized into core_clk for otpu_axil_iso
  (* ASYNC_REG = "TRUE" *) logic lrs1 = 1'b1, lrs2 = 1'b1;
  always_ff @(posedge core_clk) begin lrs1 <= xrst; lrs2 <= lrs1; end

  // I2C bus 0 (open drain)
  logic [3:0] i2c_lo;
  logic [1:0] i2c_lvl;
  IOBUF u_iob_scl (.IO(i2c_scl), .I(1'b0), .T(!i2c_lo[0]), .O(i2c_lvl[0]));
  IOBUF u_iob_sda (.IO(i2c_sda), .I(1'b0), .T(!i2c_lo[1]), .O(i2c_lvl[1]));

  // gate host DMA until MIG finishes calibration
  otpu_axi_off #(.AW(32), .DW(512), .NOUT(16)) u_hoff (
    .clk(mig_ui_clk), .rst(mig_rst), .off(!mig_calib), .dead(1'b0),
    .m_awaddr(ha_awaddr), .m_awlen(ha_awlen), .m_awvalid(ha_awvalid), .m_awready(ha_awready),
    .m_wdata(ha_wdata), .m_wstrb(ha_wstrb), .m_wlast(ha_wlast), .m_wvalid(ha_wvalid),
    .m_wready(ha_wready), .m_bresp(ha_bresp), .m_bvalid(ha_bvalid), .m_bready(ha_bready),
    .m_araddr(ha_araddr), .m_arlen(ha_arlen), .m_arvalid(ha_arvalid), .m_arready(ha_arready),
    .m_rdata(ha_rdata), .m_rresp(ha_rresp), .m_rlast(ha_rlast), .m_rvalid(ha_rvalid),
    .m_rready(ha_rready),
    .s_awaddr(hg_awaddr), .s_awlen(hg_awlen), .s_awvalid(hg_awvalid), .s_awready(hg_awready),
    .s_wdata(hg_wdata), .s_wstrb(hg_wstrb), .s_wlast(hg_wlast), .s_wvalid(hg_wvalid),
    .s_wready(hg_wready), .s_bresp(hg_bresp), .s_bvalid(hg_bvalid), .s_bready(hg_bready),
    .s_araddr(hg_araddr), .s_arlen(hg_arlen), .s_arvalid(hg_arvalid), .s_arready(hg_arready),
    .s_rdata(hg_rdata), .s_rresp(hg_rresp), .s_rlast(hg_rlast), .s_rvalid(hg_rvalid),
    .s_rready(hg_rready));

  // mux accelerator pair + remapped host DMA onto MIG S_AXI
  otpu_mig_hmux #(.IDW(4), .AW(32), .HB(2)) u_hmux (
    .clk(mig_ui_clk), .rst(mig_rst),
    .p_awvalid, .p_awready, .p_awid, .p_awaddr, .p_awlen,
    .p_wvalid, .p_wready, .p_wdata, .p_wstrb, .p_wlast,
    .p_bvalid, .p_bready, .p_bid, .p_bresp,
    .p_arvalid, .p_arready, .p_arid, .p_araddr, .p_arlen,
    .p_rvalid, .p_rready, .p_rid, .p_rdata, .p_rresp, .p_rlast,
    .h_awvalid(hg_awvalid), .h_awready(hg_awready), .h_awaddr(remap(hg_awaddr)), .h_awlen(hg_awlen),
    .h_wvalid(hg_wvalid), .h_wready(hg_wready), .h_wdata(hg_wdata), .h_wstrb(hg_wstrb),
    .h_wlast(hg_wlast), .h_bvalid(hg_bvalid), .h_bready(hg_bready), .h_bresp(hg_bresp),
    .h_arvalid(hg_arvalid), .h_arready(hg_arready), .h_araddr(remap(hg_araddr)), .h_arlen(hg_arlen),
    .h_rvalid(hg_rvalid), .h_rready(hg_rready), .h_rdata(hg_rdata), .h_rresp(hg_rresp),
    .h_rlast(hg_rlast),
    .m_awvalid(sp_awvalid), .m_awready(sp_awready), .m_awid(sp_awid), .m_awaddr(sp_awaddr),
    .m_awlen(sp_awlen), .m_wvalid(sp_wvalid), .m_wready(sp_wready), .m_wdata(sp_wdata),
    .m_wstrb(sp_wstrb), .m_wlast(sp_wlast), .m_bvalid(sp_bvalid), .m_bready(sp_bready),
    .m_bid(sp_bid), .m_bresp(sp_bresp), .m_arvalid(sp_arvalid), .m_arready(sp_arready),
    .m_arid(sp_arid), .m_araddr(sp_araddr), .m_arlen(sp_arlen), .m_rvalid(sp_rvalid),
    .m_rready(sp_rready), .m_rid(sp_rid), .m_rdata(sp_rdata), .m_rresp(sp_rresp),
    .m_rlast(sp_rlast));

  wire clk_f = TMEM_PMP == 1 ? core_clk2x : 1'b0;
  logic [2:0] board_led;
  otpu_stlv_sys #(
    .MCOLS(MCOLS), .ACT_ROWS(ACT_ROWS), .VPU_CL(VPU_CL), .MXU_IMPL(MXU_IMPL), .MXU_E(MXU_E),
    .TMEM_IMPL(TMEM_IMPL), .TMEM_RQ(TMEM_RQ),
    .TMEM_NSB(TMEM_NSB), .TMEM_SBP(TMEM_SBP), .TMEM_SBH(TMEM_SBH), .TMEM_RPL(TMEM_RPL),
    .TMEM_TDP(TMEM_TDP), .TMEM_GST(TMEM_GST), .TMEM_PMP(TMEM_PMP), .TMEM_PRK(TMEM_PRK),
    .TMEM_SDM(TMEM_SDM), .TMEM_WORDS(TMEM_WORDS),
    .LANES(LANES), .ULANES(ULANES), .CORE_KHZ(CORE_KHZ), .BUILD_ID(BUILD_ID),
    .DDR_MTS(DDR_MTS), .DSTEP(DSTEP), .SEQ_WC(SEQ_WC), .PLATFORM(PLATFORM),
    .ARCH_HASH(ARCH_HASH), .TRACE_DEPTH(TRACE_DEPTH), .COLL_GATHER(COLL_GATHER)
  ) u_sys (
    .clk(core_clk), .clk_f, .rst(core_rst), .ctl_mrst(lrs2),
    .aclk(mig_ui_clk), .arst(mig_rst), .calib(mig_calib),
    .temp(device_temp), .led(board_led), .i2c_lo, .i2c_pin({1'b1, 2'b11, i2c_lvl}),
    .s_ctl_awaddr(ctl_awaddr[11:0]), .s_ctl_awvalid(ctl_awvalid), .s_ctl_awready(ctl_awready),
    .s_ctl_wdata(ctl_wdata), .s_ctl_wstrb(ctl_wstrb), .s_ctl_wvalid(ctl_wvalid),
    .s_ctl_wready(ctl_wready), .s_ctl_bresp(ctl_bresp), .s_ctl_bvalid(ctl_bvalid),
    .s_ctl_bready(ctl_bready), .s_ctl_araddr(ctl_araddr[11:0]), .s_ctl_arvalid(ctl_arvalid),
    .s_ctl_arready(ctl_arready), .s_ctl_rdata(ctl_rdata), .s_ctl_rresp(ctl_rresp),
    .s_ctl_rvalid(ctl_rvalid), .s_ctl_rready(ctl_rready),
    .m_awvalid(p_awvalid), .m_awready(p_awready), .m_awid(p_awid), .m_awaddr(p_awaddr),
    .m_awlen(p_awlen), .m_wvalid(p_wvalid), .m_wready(p_wready), .m_wdata(p_wdata),
    .m_wstrb(p_wstrb), .m_wlast(p_wlast), .m_bvalid(p_bvalid), .m_bready(p_bready),
    .m_bid(p_bid), .m_bresp(p_bresp), .m_arvalid(p_arvalid), .m_arready(p_arready),
    .m_arid(p_arid), .m_araddr(p_araddr), .m_arlen(p_arlen), .m_rvalid(p_rvalid),
    .m_rready(p_rready), .m_rid(p_rid), .m_rdata(p_rdata), .m_rresp(p_rresp), .m_rlast(p_rlast));

  // active-low LEDs: led_n[0]=heartbeat, led_n[1]=PCIe link up & DDR3 calibrated, led_n[2]=running/halted
  assign led_n = ~{board_led[2] | board_led[1], pcie_link_up & mig_calib, board_led[0]};
endmodule
