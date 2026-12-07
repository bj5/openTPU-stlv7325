# openTPU on the Sitlinv STLV7325 v2 (xc7k325tffg676-2).
#   make lint       offline checks: Tcl syntax, XDC + MIG pins vs top, Verilator lint
#   make bit        Vivado batch build (TARGET=stlv7325-v2[:m4|m2], DDR=1600|1066, CORE_MHZ=100, FAST=1)
#   make impl       rerun implementation only on the existing project
#   make program    JTAG load (openFPGALoader; BIT=path)
#   make flash      write SPIx4 16 MiB flash (MCS=path)
ROOT := $(abspath ../..)
DDR ?= 1600
ifeq ($(FAST),1)
CORE_MHZ ?= 100
else
CORE_MHZ ?= 100
endif
MCOLS ?=
VPU_CL ?=
LANES ?=
ACT_ROWS ?=
MXU_E ?=
RTL := $(addprefix $(ROOT)/rtl/, vpu/otpu_fp.sv vpu/otpu_fpipe.sv top/otpu_pkg.sv \
  mem/otpu_tmem.sv mem/otpu_actram.sv seq/otpu_seq.sv vpu/otpu_vtree.sv \
  dma/otpu_dma.sv mxu/otpu_mxu.sv tech/xilinx7/otpu_tech_dsp.sv tech/generic/otpu_tech_ram.sv \
  vpu/otpu_quant.sv vpu/otpu_se_comp.sv vpu/otpu_se_tail.sv vpu/otpu_vpu.sv \
  top/otpu_coll.sv top/otpu_slice.sv \
  shell/otpu_ctrl.sv shell/otpu_trace.sv shell/otpu_board.sv \
  mem/otpu_native_dram.sv mem/otpu_xstg.sv shell/otpu_afifo.sv shell/otpu_mem_ch.sv \
  shell/otpu_axi_split2.sv \
  mem/otpu_hbm_ch.sv mem/otpu_axi_rs.sv \
  boards/bcu1525/otpu_mig_pair.sv boards/bcu1525/otpu_mig_hmux.sv \
  boards/bcu1525/otpu_axi_off.sv boards/stlv7325-v2/otpu_stlv_sys.sv)
MXU_IMPL ?= 2
LINT := verilator --lint-only -Wno-fatal -Wno-WIDTHEXPAND -Wno-WIDTHTRUNC -Wno-UNUSEDSIGNAL \
  -Wno-UNUSEDPARAM -DSYNTHESIS -DOTPU_FPGA_INIT $(if $(MCOLS),-GMCOLS=$(MCOLS)) $(if $(ACT_ROWS),-GACT_ROWS=$(ACT_ROWS)) $(if $(MXU_E),-GMXU_E=$(MXU_E)) \
  $(if $(VPU_CL),-GVPU_CL=$(VPU_CL)) $(if $(LANES),-GLANES=$(LANES)) $(if $(TMEM_WORDS),-GTMEM_WORDS=$(TMEM_WORDS)) \
  -GMXU_IMPL=$(MXU_IMPL) sim/unisim_dsp48e1_stub.sv

.PHONY: lint bit impl program program-vivado flash
lint:
	python3 scripts/check_offline.py
	$(LINT) --top-module otpu_fpga_top_stlv $(RTL) \
	  sim/otpu_bd_stlv_wrapper_stub.sv $(ROOT)/rtl/boards/stlv7325-v2/otpu_fpga_top_stlv.sv

bit:
	$(if $(TARGET),TARGET=$(TARGET)) $(if $(MCOLS),MCOLS=$(MCOLS)) $(if $(ACT_ROWS),ACT_ROWS=$(ACT_ROWS)) $(if $(MXU_E),MXU_E=$(MXU_E)) $(if $(VPU_CL),VPU_CL=$(VPU_CL)) $(if $(LANES),LANES=$(LANES)) CORE_MHZ=$(CORE_MHZ) $(if $(TMEM_IMPL),TMEM_IMPL=$(TMEM_IMPL)) $(if $(TMEM_RQ),TMEM_RQ=$(TMEM_RQ)) $(if $(TMEM_X),TMEM_X=$(TMEM_X)) $(if $(TMEM_WORDS),TMEM_WORDS=$(TMEM_WORDS)) $(if $(BUILD_ID),BUILD_ID=$(BUILD_ID)) ./run_vivado.sh $(DDR)

impl:
	STEP=impl ./run_vivado.sh $(DDR)

program:
	./program.sh $(BIT)

program-vivado:
	./program.sh --vivado $(BIT)

flash:
	./program.sh --flash $(MCS)
