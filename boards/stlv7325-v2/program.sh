#!/usr/bin/env bash
# Load or flash the bitstream on the Sitlinv STLV7325 v2.
#
#   ./program.sh [bitfile]              # openFPGALoader (-b stlv7325)
#   ./program.sh --vivado [bitfile]     # Vivado hardware manager
#   ./program.sh --flash [binfile]      # write SPIx4 flash (otpu.bin)
set -euo pipefail
here="$(cd "$(dirname "$0")" && pwd)"
root="$(cd "$here/../.." && pwd)"
mode=ofl
case "${1:-}" in
  --vivado) mode=vivado; shift ;;
  --flash) mode=flash; shift ;;
esac
if [[ $mode == flash ]]; then
  bit="${1:-$root/build/vivado_stlv7325_v2/otpu.bin}"
else
  bit="${1:-$root/build/vivado_stlv7325_v2/otpu.bit}"
fi

case $mode in
  ofl)
    openFPGALoader -b stlv7325 "$bit" ;;
  flash)
    openFPGALoader -b stlv7325 -f "$bit" ;;
  vivado)
    tcl="$(mktemp "${TMPDIR:-/tmp}/otpu_prog.XXXXXX")"
    trap 'rm -f "$tcl"' EXIT
    cat > "$tcl" <<EOF
open_hw_manager
connect_hw_server -allow_non_jtag
open_hw_target
set dev [lindex [get_hw_devices xc7k325t*] 0]
current_hw_device \$dev
set_property PROGRAM.FILE {$bit} \$dev
program_hw_devices \$dev
close_hw_manager
EOF
    vivado -mode batch -nojournal -nolog -source "$tcl" ;;
esac
echo "programmed. PCIe: on the host PC run: sudo otpu-setup --rescan"
