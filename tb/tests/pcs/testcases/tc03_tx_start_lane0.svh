// --------------------- tc03_tx_start_lane0.svh ---------------------
// CSV: TC3 / tx_start_lane0 / TC3_pcs_tx_start_delimiter_lane_0
//
// Redundante con TC0: la trama de TC00 arranca con /S/ en lane 0 y Checker 1
// verifica el bloque Start 0x78. Se mantiene como alias del caso canonico.
// ---------------------
task automatic tc03_tx_start_lane0();
  $display("[TESTPLAN] TC03 tx_start_lane0: alias de TC00 (el Start cae en lane 0)");
  tc00_tx_sanity();
endtask
