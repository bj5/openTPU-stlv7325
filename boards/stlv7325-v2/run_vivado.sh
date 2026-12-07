#!/usr/bin/env bash
# Build the openTPU bitstream for the Sitlinv STLV7325 v2 in Vivado batch mode.
#
#   ./run_vivado.sh [1600|1066]
#   TARGET=stlv7325-v2:m2 ./run_vivado.sh
#   CORE_MHZ=100 FAST=1 ./run_vivado.sh
#   PCIE_GEN=1 ./run_vivado.sh
#   STEP=impl ./run_vivado.sh
set -euo pipefail
here="$(cd "$(dirname "$0")" && pwd)"
root="$(cd "$here/../.." && pwd)"
speed="${1:-1600}"
out="${OUT_DIR:-$root/build/vivado_stlv7325_v2}"
jobs="${JOBS:-8}"
target="${TARGET:-stlv7325-v2}"
if tenv="$(PYTHONPATH="$root" python3 -m opentpu.target env "$target" 2>/dev/null)"; then
  eval "$tenv"
else
  echo "run_vivado: python3 -m opentpu.target env $target failed: built-in defaults" >&2
fi
mcols="${MCOLS:-${T_MCOLS:-4}}"
vpu_cl="${VPU_CL:-${T_VPU_CL:-2}}"
lanes="${LANES:-${T_LANES:-8}}"
act_rows="${ACT_ROWS:-${T_ACT_ROWS:-16}}"
mxu_e="${MXU_E:-${T_MXU_E:-4}}"
dstep="${DSTEP:-${T_DSTEP:-1}}"
seq_wc="${SEQ_WC:-${T_SEQ_WC:-1}}"
tmem_impl="${TMEM_IMPL:-${T_TMEM_IMPL:-3}}"
tmem_rq="${TMEM_RQ:-0}"
tmem_x="${TMEM_X:-}"
if [[ -z "${TMEM_X:-}" && "$tmem_impl" == 3 ]]; then
  for k in NSB SBP SBH RPL TDP GST PMP PRK SDM; do
    v="T_TMEM_$k"
    if [[ -n "${!v:-}" ]]; then tmem_x="${tmem_x:+$tmem_x,}$k=${!v}"; fi
  done
fi
mxu="$([[ "${T_MXU_IMPL:-2}" == 0 ]] && echo tree || echo systolic)"
core_mhz="${CORE_MHZ:-${T_CORE_MHZ:-100.0}}"
platform="${T_PLATFORM:-8}"
export TMEM_WORDS="${TMEM_WORDS:-${T_TMEM_WORDS:-65536}}"
export PCIE_GEN="${PCIE_GEN:-2}"
export TRACE_DEPTH="${TRACE_DEPTH:-${T_TRACE_DEPTH:-16384}}"
export COLL_GATHER="${COLL_GATHER:-0}"
if [[ "$seq_wc" == "1" ]]; then export OTPU_SEQ_WC_GEN=1; else export OTPU_SEQ_WC_GEN=0; fi
if [[ "${FAST:-0}" == "1" ]]; then export OTPU_FAST=1; fi

arch_hash="$(PYTHONPATH="$root" python3 -m opentpu.target hash "$target" MCOLS="$mcols" \
  LANES="$lanes" ACT_ROWS="$act_rows" TMEM_WORDS="$TMEM_WORDS" DSTEP="$dstep" SEQ_WC="$seq_wc" \
  2>/dev/null || echo 4ffd1e17)"
build_id="${BUILD_ID:-$(git -C "$root" rev-parse HEAD 2>/dev/null | cut -c1-8)}"
build_id="${build_id:-0}"

if [[ "$speed" != 1600 && "$speed" != 1066 ]]; then
  echo "DDR3-$speed: expected 1600 or 1066" >&2
  exit 2
fi

run() {
  local script="$1"; shift
  if [[ -n "${VIVADO_DOCKER:-}" ]]; then
    local as_user=() shell=(bash)
    if [[ -n "${VIVADO_AS_USER:-}" ]]; then
      as_user=(--user "$(id -u):$(id -g)" -e "HOME=$out/.home" --entrypoint bash); shell=()
      mkdir -p "$out/.home"
    fi
    docker run --rm \
      -v "$root:$root" -w "$root" \
      ${VIVADO_MAC:+--mac-address "$VIVADO_MAC"} \
      ${XILINXD_LICENSE_FILE:+-v "$XILINXD_LICENSE_FILE:$XILINXD_LICENSE_FILE:ro" -e "XILINXD_LICENSE_FILE=$XILINXD_LICENSE_FILE"} \
      ${VIVADO_MOUNT:+-v "$VIVADO_MOUNT"} \
      ${as_user[@]+"${as_user[@]}"} \
      "$VIVADO_DOCKER" \
      ${shell[@]+"${shell[@]}"} -lc "source ${VIVADO_SETTINGS:-/tools/Xilinx/Vivado/2026.1/settings64.sh} && \
                vivado -mode batch -nojournal -log $out/$(basename "$script" .tcl).log \
                -source $script -tclargs $*"
  else
    vivado -mode batch -nojournal -log "$out/$(basename "$script" .tcl).log" \
      -source "$script" -tclargs "$@"
  fi
}

mkdir -p "$out"
if [[ "${STEP:-full}" != "impl" ]]; then
  run "$here/vivado/create_project.tcl" \
    "$speed" "$out" "$mcols" "$core_mhz" "$build_id" "$vpu_cl" "$lanes" "$act_rows" "$dstep" \
    "$mxu" "$platform" "$arch_hash" "$mxu_e" "$tmem_impl" "$tmem_rq" "$tmem_x"
  run "$here/vivado/build.tcl" "$out" "$jobs" full "${IMPL_STRATEGY:-}"
else
  run "$here/vivado/build.tcl" "$out" "$jobs" impl "${IMPL_STRATEGY:-}"
fi
