// The accelerator and two channel bridges on one 4 GiB 64-bit DDR3 SO-DIMM (Sitlinv STLV7325 v2,
// otpu_fpga_top_stlv): otpu_board (S = 1, NCH = 2, CB = 64, two 2 GiB virtual channels) ->
// two otpu_hbm_ch bridges (CB = 64, CAW = 25, OAW = 34, PC = 0) -> one otpu_mig_pair (CL = 31,
// NC = 2: 4 KiB interleaved {a[30:12], s, a[11:0]}) onto one 512-bit AXI4 port m_* in aclk
// (MIG ui_clk) for otpu_mig_hmux.
//
// Parameters match targets/stlv7325-v2.toml defaults (variant m4: MCOLS 4, MXU_E 4, TMEM_IMPL 3,
// TMEM_WORDS 65536, SEQ_WC 1, PLATFORM 8, ARCH_HASH 32'h4ffd1e17).
module otpu_stlv_sys #(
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
  parameter bit SEQ_WC = 1'b1,
  parameter int PLATFORM = 8,
  parameter logic [31:0] ARCH_HASH = 32'h4ffd1e17,
  parameter int TRACE_DEPTH = 16384,
  parameter bit COLL_GATHER = 1'b0,
  parameter int MWAIT = 8
) (
  // core clock, 2x pump clock, synchronous resets, MIG UI clock and reset
  input  logic         clk,
  input  logic         clk_f,
  input  logic         rst,
  input  logic         ctl_mrst,
  input  logic         aclk,
  input  logic         arst,
  // board status and I2C (open-drain IOBUFs in the top)
  input  logic         calib,
  input  logic [11:0]  temp,
  output logic [2:0]   led,
  output logic [3:0]   i2c_lo,
  input  logic [4:0]   i2c_pin,
  // control registers: AXI4-Lite slave, core clock (BAR0 0x0)
  input  logic [11:0]  s_ctl_awaddr,
  input  logic         s_ctl_awvalid,
  output logic         s_ctl_awready,
  input  logic [31:0]  s_ctl_wdata,
  input  logic [3:0]   s_ctl_wstrb,
  input  logic         s_ctl_wvalid,
  output logic         s_ctl_wready,
  output logic [1:0]   s_ctl_bresp,
  output logic         s_ctl_bvalid,
  input  logic         s_ctl_bready,
  input  logic [11:0]  s_ctl_araddr,
  input  logic         s_ctl_arvalid,
  output logic         s_ctl_arready,
  output logic [31:0]  s_ctl_rdata,
  output logic [1:0]   s_ctl_rresp,
  output logic         s_ctl_rvalid,
  input  logic         s_ctl_rready,
  // merged accelerator memory port (otpu_mig_pair m_* -> otpu_mig_hmux p_*), AXI4 512-bit, aclk
  output logic         m_awvalid,
  input  logic         m_awready,
  output logic [3:0]   m_awid,
  output logic [31:0]  m_awaddr,
  output logic [7:0]   m_awlen,
  output logic         m_wvalid,
  input  logic         m_wready,
  output logic [511:0] m_wdata,
  output logic [63:0]  m_wstrb,
  output logic         m_wlast,
  input  logic         m_bvalid,
  output logic         m_bready,
  input  logic [3:0]   m_bid,
  input  logic [1:0]   m_bresp,
  output logic         m_arvalid,
  input  logic         m_arready,
  output logic [3:0]   m_arid,
  output logic [31:0]  m_araddr,
  output logic [7:0]   m_arlen,
  input  logic         m_rvalid,
  output logic         m_rready,
  input  logic [3:0]   m_rid,
  input  logic [511:0] m_rdata,
  input  logic [1:0]   m_rresp,
  input  logic         m_rlast
);
  localparam int NCH = 2;
  localparam int CB  = 64;
  localparam int CAW = 25;   // 2^25 beats x 64 B = 2 GiB per virtual channel
  localparam int CL  = 31;   // 2 GiB byte address bits (31 + log2(2) = 32 -> 4 GiB SO-DIMM)

  // native masters (otpu_board <-> otpu_hbm_ch)
  logic [NCH-1:0]        n_cvalid, n_cready, n_cwe, n_wvalid, n_wready, n_rvalid, n_err;
  logic [NCH-1:0][CAW-1:0] n_caddr;
  logic [NCH-1:0][511:0] n_wdata, n_rdata;
  logic [NCH-1:0][63:0]  n_wmask;
  logic [NCH-1:0][15:0]  n_wdone;
  logic [NCH-1:0][1:0]   n_csrc;
  logic [NCH-1:0][9:0]   n_cslot;

  otpu_board #(
    .S(1), .D(128), .MCOLS(MCOLS), .ACT_BLOCKS(128), .ACT_ROWS(ACT_ROWS),
    .TMEM_WORDS(TMEM_WORDS), .IMEM_WORDS(32768), .FIFO_DEPTH(1024),
    .LANES(LANES), .WIN(16), .RPB(8 * LANES), .WPB(1),
    .TMEM_IMPL(TMEM_IMPL), .TMEM_RQ(TMEM_RQ),
    .TMEM_NSB(TMEM_NSB), .TMEM_SBP(TMEM_SBP), .TMEM_SBH(TMEM_SBH), .TMEM_RPL(TMEM_RPL),
    .TMEM_TDP(TMEM_TDP), .TMEM_GST(TMEM_GST), .TMEM_PMP(TMEM_PMP), .TMEM_PRK(TMEM_PRK),
    .TMEM_SDM(TMEM_SDM), .MXU_IMPL(MXU_IMPL), .MXU_CL(16), .MXU_E(MXU_E),
    .VPU_CL(VPU_CL), .ULANES(ULANES), .CORE_KHZ(CORE_KHZ), .BUILD_ID(BUILD_ID),
    .DDR_MTS(DDR_MTS), .TRACE_DEPTH(TRACE_DEPTH), .PQ_WIN(1024),
    .HAS_I2C(1'b1), .CHASH(1'b1), .DSTEP(DSTEP), .HOSTCAL(1'b0),
    .COLL_GATHER(COLL_GATHER), .SEQ_WC(SEQ_WC), .PLATFORM(PLATFORM), .ARCH_HASH(ARCH_HASH),
    .NCH(NCH), .CB(CB), .DRAM_LOG2(32), .CH_LOG2(CL)
  ) u_board (
    .clk, .clk_f, .rst, .ctl_mrst, .calib({NCH{calib}}), .ded('0), .temp, .led, .i2c_lo, .i2c_pin,
    .x2_s_tdata(), .x2_s_tvalid(), .x2_s_tlast(), .x2_s_tready('0),
    .x2_m_tdata('0), .x2_m_tvalid('0), .x2_m_tlast('0), .x2_m_thdr('0), .x2_m_tready(),
    .x2_up('0), .x2_rx_err('0), .x2_abort_in('0), .x2_abort(), .x2_rst(),
    .x2_card(), .x2_ncards(), .x2_c_we(), .x2_c_addr(), .x2_c_wd(), .x2_c_rd('0),
    .s_ctl_awaddr, .s_ctl_awvalid, .s_ctl_awready, .s_ctl_wdata, .s_ctl_wstrb, .s_ctl_wvalid,
    .s_ctl_wready, .s_ctl_bresp, .s_ctl_bvalid, .s_ctl_bready, .s_ctl_araddr, .s_ctl_arvalid,
    .s_ctl_arready, .s_ctl_rdata, .s_ctl_rresp, .s_ctl_rvalid, .s_ctl_rready,
    .n_cvalid, .n_cready, .n_cwe, .n_caddr, .n_wvalid, .n_wready, .n_wdata, .n_wmask,
    .n_rvalid, .n_rdata, .n_wdone, .n_wfree('0), .n_err,
    .n_csrc, .n_cslot, .p_clk(clk), .p_we('0), .p_q('0), .p_slot('0), .p_d('0), .p_cntg('0));

  // synchronized reset in aclk for the bridges and pair
  (* ASYNC_REG = "TRUE" *) logic [1:0] ars = 2'b11;
  always_ff @(posedge aclk) ars <= {ars[0], arst};

  logic [NCH-1:0]        b_awvalid, b_awready, b_wvalid, b_wready, b_wlast, b_bvalid, b_bready;
  logic [NCH-1:0]        b_arvalid, b_arready, b_rvalid, b_rready, b_rlast;
  logic [NCH-1:0][33:0]  b_awaddr, b_araddr;
  logic [NCH-1:0][3:0]   b_awlen, b_arlen;
  logic [NCH-1:0][255:0] b_wdata, b_rdata;
  logic [NCH-1:0][31:0]  b_wstrb;
  logic [NCH-1:0][1:0]   b_bresp, b_rresp;

  for (genvar j = 0; j < NCH; j++) begin : g_ch
    (* keep = "true", shreg_extract = "no" *) logic wrs_b = 1'b1;
    always_ff @(posedge aclk) wrs_b <= ars[1];
    (* keep_hierarchy = "yes" *)
    otpu_hbm_ch #(
      .CB(CB), .CAW(CAW), .PC(5'd0), .OAW(34), .ARD(32), .WDD(32), .WPOST(1'b0),
      .N(0), .WH(1'b0), .AWD(32), .PST(1), .XSW(10), .RHB(1'b0), .WHB(1'b0), .BHW(0), .CPY(1'b0)
    ) u_br (
      .clk, .rst,
      .n_cvalid(n_cvalid[j]), .n_cready(n_cready[j]), .n_cwe(n_cwe[j]), .n_caddr(n_caddr[j]),
      .n_csrc(n_csrc[j]), .n_cslot(n_cslot[j]),
      .n_wvalid(n_wvalid[j]), .n_wready(n_wready[j]), .n_wfree(),
      .n_wdata(n_wdata[j]), .n_wmask(n_wmask[j]),
      .n_rvalid(n_rvalid[j]), .n_rdata(n_rdata[j]), .n_wdone(n_wdone[j]), .n_err(n_err[j]),
      .p_we(), .p_q(), .p_slot(), .p_d(), .p_cntg(),
      .aclk, .arst(wrs_b), .mwait(6'(MWAIT)),
      .m_awvalid(b_awvalid[j]), .m_awready(b_awready[j]), .m_awaddr(b_awaddr[j]),
      .m_awlen(b_awlen[j]),
      .m_wvalid(b_wvalid[j]), .m_wready(b_wready[j]), .m_wdata(b_wdata[j]),
      .m_wstrb(b_wstrb[j]), .m_wlast(b_wlast[j]),
      .m_bvalid(b_bvalid[j]), .m_bready(b_bready[j]), .m_bresp(b_bresp[j]),
      .m_arvalid(b_arvalid[j]), .m_arready(b_arready[j]), .m_araddr(b_araddr[j]),
      .m_arlen(b_arlen[j]),
      .m_rvalid(b_rvalid[j]), .m_rready(b_rready[j]), .m_rdata(b_rdata[j]),
      .m_rresp(b_rresp[j]), .m_rlast(b_rlast[j]), .ev(), .ev_n());
  end

  logic [1:0] pair_bresp;
  (* keep = "true", shreg_extract = "no" *) logic wrs_p = 1'b1;
  always_ff @(posedge aclk) wrs_p <= ars[1];
  (* keep_hierarchy = "yes" *)
  otpu_mig_pair #(.IDW(4), .RD(32), .CL(CL), .NC(NCH), .BHW(0), .WOC(1), .RS(1'b0)) u_pair (
    .clk(aclk), .rst(wrs_p),
    .s_awvalid(b_awvalid), .s_awready(b_awready), .s_awaddr(b_awaddr), .s_awlen(b_awlen),
    .s_wvalid(b_wvalid), .s_wready(b_wready), .s_wdata(b_wdata), .s_wstrb(b_wstrb),
    .s_wlast(b_wlast), .s_bvalid(b_bvalid), .s_bready(b_bready), .s_bresp(pair_bresp),
    .s_arvalid(b_arvalid), .s_arready(b_arready), .s_araddr(b_araddr), .s_arlen(b_arlen),
    .s_rvalid(b_rvalid), .s_rready(b_rready), .s_rdata(b_rdata), .s_rresp(b_rresp),
    .s_rlast(b_rlast),
    .m_awvalid, .m_awready, .m_awid, .m_awaddr, .m_awlen,
    .m_wvalid, .m_wready, .m_wdata, .m_wstrb, .m_wlast,
    .m_bvalid, .m_bready, .m_bid, .m_bresp,
    .m_arvalid, .m_arready, .m_arid, .m_araddr, .m_arlen,
    .m_rvalid, .m_rready, .m_rid, .m_rdata, .m_rresp, .m_rlast);
  assign b_bresp[0] = pair_bresp;
  assign b_bresp[1] = pair_bresp;
endmodule
