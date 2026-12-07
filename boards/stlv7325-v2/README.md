# openTPU on the Sitlinv STLV7325 v2

Support for the **Sitlinv STLV7325 v2** (AliExpress `HPC-XC7K325T`, Xilinx Kintex-7
`xc7k325tffg676-2`, J4 jumper set to `3.3V`, 1 × 64-bit 4 GiB DDR3 SO-DIMM, PCIe Gen2 ×4).

## Architecture & Memory Map

- **Target**: `targets/stlv7325-v2.toml` (`platform_id = 8`).
  - Default variant `m4` (`MCOLS = 4, MXU_E = 4, TMEM_WORDS = 65536`) shares `ARCH_HASH = 0x4ffd1e17`
    with `ypcb-00338:m4`, so compiled programs are interchangeable.
  - Compact variant `m2` (`MCOLS = 2, MXU_E = 2, TMEM_WORDS = 65536`) is also defined.
  - Uses `TMEM_IMPL = 3` (no-copy pumped TMEM, 64 RAMB36) so the accelerator fits comfortably inside
    the `xc7k325t`'s 445 RAMB36.
- **DDR3 (AMD MIG 7-Series)**:
  - Tested module: **Crucial `CT51264BF160BJ.C8FPR`** (`4 GiB 1Rx8 DDR3L-1600 CL11`, Micron OEM
    equivalent `MT8KTF51264HZ-1G6`, 1.35V/1.5V dual-voltage operating on STLV7325 v2's `1.5V` DDR3
    rail, `50 Ohms` DCI, `RZQ/6` ODT, `SLEW=FAST`; defaults in `vivado/mig_ddr3_1600.prj`,
    DDR3-1066 fallback in `vivado/mig_ddr3_1066.prj`).
  - `otpu_board` presents 2 virtual 2 GiB channels (`NCH = 2, CB = 64`), bridged by `otpu_hbm_ch`
    and merged by `otpu_mig_pair` (4 KiB interleaved: `{a[30:12], s, a[11:0]}`) into `otpu_mig_hmux`
    alongside XDMA's remapped DMA master (`otpu_axi_off` gates host DMA until MIG calibration completes).
  - *Dual-rank SO-DIMMs* (e.g. `MT16JTF51264HZ-1G6`): STLV7325 v2 routes rank-1 pins to
    `cs_n[1]=AD13`, `ck_p[1]=AA9`, `ck_n[1]=AB9`, `cke[1]=AA10`, `odt[1]=Y13`.
- **Board revision notes (v2 vs v1)**:
  - STLV7325 v2 routes the 50 MHz oscillator to `F17` (`LVCMOS33`), I2C (`AT24C04`/`Si5338`) to
    `U26`/`V26`, and `ddr3_cke[0]` to `AB10` (v1 used `AB9`).

## Building & Programming

```sh
cd boards/stlv7325-v2
make lint                          # offline Tcl/XDC/MIG pin checks + Verilator lint
make bit                           # Vivado build (default: TARGET=stlv7325-v2, DDR=1600, CORE_MHZ=100)
make bit TARGET=stlv7325-v2:m2     # compact 2-column build
make bit FAST=1                    # faster Vivado default strategies
make program                       # load build/vivado_stlv7325_v2/otpu.bit via openFPGALoader
make flash                         # flash SPIx4 build/vivado_stlv7325_v2/otpu.bin
```

After programming over JTAG, rescan PCIe and verify the card on the Linux host:

```sh
sudo otpu-setup --rescan
otpu-selftest
otpu-chat --backend board
```
