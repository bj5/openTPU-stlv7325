# The TMEM's knobs of the STLV7325 v2 build, sourced by create_project.tcl.
if {$TMEM_IMPL ni {0 1 3}} { error "TMEM_IMPL $TMEM_IMPL: 0, 1 or 3" }
array unset TX
array set TX {NSB 8 SBP 3 SBH 0 RPL 0 TDP 0 GST 0 PMP 0 PRK 0 SDM -1}
if {$TMEM_IMPL == 3} { array set TX {NSB 2 RPL 1 TDP 1 GST 1 PMP 1} }
if {$TMEM_X ne "" && $TMEM_IMPL != 3} { error "TMEM_X '$TMEM_X': with TMEM_IMPL 3 only" }
foreach kv [split $TMEM_X ,] {
  if {$kv eq ""} { continue }
  if {![regexp {^([A-Z]+)=(-?[0-9]+)$} $kv -> k v] || ![info exists TX($k)]} {
    error "TMEM_X: '$kv' is not NAME=integer with NAME one of [lsort [array names TX]]"
  }
  set TX($k) $v
}
if {$TX(PMP) ni {0 1}} { error "TMEM_X PMP $TX(PMP): 0 or 1 on a board" }
if {$TX(PMP) == 1 && !$TX(TDP)} { error "TMEM_X PMP 1 needs TDP 1 (the pumped RAMs are true dual-port)" }
set TMEM_GEN ""
if {$TMEM_IMPL == 3} {
  foreach k {NSB SBP SBH PMP PRK} { append TMEM_GEN " TMEM_$k=$TX($k)" }
  foreach k {RPL TDP GST} { append TMEM_GEN " TMEM_$k=1'b$TX($k)" }
  if {$TX(SDM) >= 0} { append TMEM_GEN " TMEM_SDM=$TX(SDM)" }
}
set CLK2X [expr {$TX(PMP) == 1 || ([info exists ::env(CLK2X)] && $::env(CLK2X) eq "1") ? 1 : 0}]
puts "TMEM_IMPL $TMEM_IMPL:$TMEM_GEN; CLK2X $CLK2X"
