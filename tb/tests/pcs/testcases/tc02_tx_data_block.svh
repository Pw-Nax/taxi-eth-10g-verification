// --------------------- tc02_tx_data_block.svh ---------------------
// CSV: TC2 / tx_data_block / TC2_pcs_tx_data_block_format
//
// Este caso es redundante con TC0: la trama de TC00 ya ejercita bloques de
// datos (sync header de datos + payload PRBS descrambleado). Se mantiene como
// alias para que el catalogo muestre las 20 entradas del plan.
// ---------------------
task automatic tc02_tx_data_block();
  $display("[TESTPLAN] TC02 tx_data_block: alias de TC00 (Checker 1 valida los bloques de datos)");
  tc00_tx_sanity();
endtask
