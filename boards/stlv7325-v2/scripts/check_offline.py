#!/usr/bin/env python3
"""Offline checks of the STLV7325 v2 Vivado flow (no Vivado needed):
  - every Tcl script is complete (balanced braces/quotes, via tclsh `info complete`);
  - every proc_sys_reset in bd_stlv.tcl has its derived reset polarity checked;
  - every port otpu_top_stlv.xdc constrains exists on otpu_fpga_top_stlv, with valid bit indices;
  - both MIG PRJs (mig_ddr3_1600.prj, mig_ddr3_1066.prj) parse cleanly, disable XADC, match 4 GiB,
    and map every DDR3 + 200 MHz clock port cleanly without duplicate or invalid pins;
  - every top-level port bit has a location (except pcie_mgt_* and pcie_refclk_clk_n);
  - no package pin is assigned twice, and every pin exists in the xc7k325t-ffg676 IOB map.
"""
from __future__ import annotations

import argparse
import re
import subprocess
import sys
import xml.etree.ElementTree as ET
from pathlib import Path

HERE = Path(__file__).resolve().parent
BOARD = HERE.parent
ROOT = BOARD.parent.parent
TOP = ROOT / "rtl/boards/stlv7325-v2/otpu_fpga_top_stlv.sv"
XDC = BOARD / "constraints/otpu_top_stlv.xdc"
PRJS = [BOARD / "vivado/mig_ddr3_1600.prj", BOARD / "vivado/mig_ddr3_1066.prj"]
GT_PINS = {"H6", "H5"}  # MGTREFCLK: GTX bank, not user HR/HP IOB


def top_ports(top: Path) -> dict[str, int]:
    src = top.read_text()
    i = src.index("module " + top.stem)
    hdr = src[i:src.index(");", i)]
    ports = {}
    for m in re.finditer(r"(input|output|inout)\s+(?:logic|wire)\s*(\[(\d+):(\d+)\])?\s*(\w+)", hdr):
        ports[m[5]] = int(m[3]) - int(m[4]) + 1 if m[2] else 0  # 0: scalar
    return ports


def mig_pin_map(prj: Path, ports: dict[str, int], bad: list[str]) -> dict[str, str]:
    root = ET.parse(prj).getroot()
    if root.findtext("XADC_En") != "Disabled":
        bad.append(f"{prj.name}: XADC_En must be Disabled (xadc_temp drives device_temp_i)")
    if root.findtext("dci_hr_inouts_inputs") != "50 Ohms":
        bad.append(f"{prj.name}: dci_hr_inouts_inputs must be 50 Ohms")
    ctrl = root.find("Controller")
    if ctrl is None or ctrl.findtext("C0_MEM_SIZE") != "4294967296":
        bad.append(f"{prj.name}: C0_MEM_SIZE must be 4294967296 (4 GiB)")
    if ctrl is not None:
        expected = {
            "MemoryDevice": "DDR3_SDRAM/SODIMMs/MT8KTF51264HZ-1G6",
            "MemoryVoltage": "1.5V",
            "RowAddress": "16",
            "ColAddress": "10",
            "BankAddress": "3",
            "DataWidth": "64",
            "emrRTT": "RZQ/6",
        }
        for tag, want in expected.items():
            got = ctrl.findtext(tag)
            if got != want:
                bad.append(f"{prj.name}: {tag} is {got!r}, expected {want!r}")
    pins: dict[str, str] = {}
    for el in root.findall(".//PinSelection/Pin"):
        name, pad = el.attrib["name"], el.attrib["PADName"]
        slew = el.attrib.get("SLEW", "")
        if name.startswith("ddr3_"):
            if slew != "FAST":
                bad.append(f"{prj.name}: {name} SLEW is {slew!r}, expected 'FAST'")
        elif slew != "":
            bad.append(f"{prj.name}: {name} SLEW is {slew!r}, expected ''")
        if name == "sys_clk_p":
            bit = "sys_clk_200_p"
        elif name == "sys_clk_n":
            bit = "sys_clk_200_n"
        else:
            bit = name
        base = bit.split("[")[0]
        if base not in ports:
            bad.append(f"{prj.name}: unknown top port {bit}")
            continue
        if "[" in bit:
            idx = int(bit.split("[")[1].rstrip("]"))
            if not (0 <= idx < max(ports[base], 1)):
                bad.append(f"{prj.name}: {bit} out of range")
        pins[bit] = pad
    return pins


def main() -> int:
    argparse.ArgumentParser(description="offline checks of the STLV7325 v2 Vivado flow").parse_args()
    bad: list[str] = []

    # ---- Tcl syntax
    tcls = (
        sorted((BOARD / "vivado").glob("*.tcl"))
        + sorted((BOARD / "constraints").glob("*.tcl"))
        + [ROOT / "boards/bcu1525/constraints/otpu_hbm_ch.tcl",
           ROOT / "boards/ypcb-00338/constraints/otpu_clk2x.tcl"]
    )
    for tcl in tcls:
        r = subprocess.run(
            ["tclsh"],
            input=f"set f [open {{{tcl}}}]; set s [read $f]; puts [info complete $s]",
            capture_output=True,
            text=True,
        )
        ok = r.stdout.strip() == "1"
        print(f"tcl {tcl.name}: {'ok' if ok else 'INCOMPLETE ' + r.stderr}")
        if not ok:
            bad.append(tcl.name)

    # ---- proc_sys_reset polarity checks in bd_stlv.tcl
    bd = (BOARD / "vivado/bd_stlv.tcl").read_text()
    chk = re.search(r"foreach \{cell want\} \{([^}]*)\}", bd)
    checked = set(chk[1].split()[0::2]) if chk else set()
    for m in re.finditer(r"proc_sys_reset\] (\w+)", bd):
        if m[1] not in checked:
            bad.append(f"bd_stlv.tcl: proc_sys_reset {m[1]} has no post-validation polarity check")
    if "C_EXT_RESET_HIGH {" in bd:
        bad.append("bd_stlv.tcl: C_EXT_RESET_HIGH is read-only in IP integrator; set source POLARITY")

    # ---- Ports + XDC + MIG PRJ pin checks
    ports = top_ports(TOP)
    sites = {l.split()[0] for l in (HERE / "xc7k325t_ffg676_iob.txt").read_text().splitlines() if l}

    xdc_placed: dict[str, str] = {}
    for n, line in enumerate(XDC.read_text().splitlines(), 1):
        if line.lstrip().startswith("#"):
            continue
        for m in re.finditer(r"get_ports \{?([\w]+)(?:\[(\d+|\*)\])?\}?", line):
            name, idx = m[1], m[2]
            if name not in ports:
                bad.append(f"{XDC.name}:{n}: no port {name}")
                continue
            if idx not in (None, "*") and not (0 <= int(idx) < max(ports[name], 1)):
                bad.append(f"{XDC.name}:{n}: {name}[{idx}] out of range")
            pm = re.search(r"(?:PACKAGE_PIN|LOC) (\w+)", line)
            if pm:
                bit = f"{name}[{idx}]" if idx is not None else name
                xdc_placed[bit] = pm[1]

    prj_maps = [mig_pin_map(p, ports, bad) for p in PRJS]
    if len(prj_maps) == 2 and prj_maps[0] != prj_maps[1]:
        bad.append("mig_ddr3_1600.prj and mig_ddr3_1066.prj pin maps differ")

    placed: set[str] = set()
    pads: dict[str, str] = {}
    for src_name, mapping in [(XDC.name, xdc_placed), (PRJS[0].name, prj_maps[0])]:
        for bit, pad in mapping.items():
            placed.add(bit)
            if pad in pads and pads[pad] != bit:
                bad.append(f"{src_name}: pin {pad} on both {pads[pad]} and {bit}")
            pads[pad] = bit
            if pad not in sites and pad not in GT_PINS:
                bad.append(f"{src_name}: pin {pad} ({bit}) is not a user IO of xc7k325tffg676")

    for name, w in ports.items():
        if name.startswith("pcie_mgt_") or name == "pcie_refclk_clk_n":
            continue
        bits = [name] if w == 0 else [f"{name}[{i}]" for i in range(w)]
        for b in bits:
            if b not in placed:
                bad.append(f"port {b} has no PACKAGE_PIN / MIG PinSelection")

    print(f"xdc+mig: {len(ports)} top ports, {len(pads)} placed pins")
    for b in bad:
        print("  ERROR", b)
    print("offline checks:", "FAILED" if bad else "ok")
    return 1 if bad else 0


if __name__ == "__main__":
    sys.exit(main())
