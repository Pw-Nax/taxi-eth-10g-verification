// --------------------- tc00_tx_sanity.svh ---------------------
// CSV: TC0 / tx_sanity / TC0_pcs_tx_sanity
//
// Estimulo: una trama PRBS de 63 bytes con /S/ en lane 0 y /T/ en lane 0.
//           (63 bytes hace que el /T/ caiga justo en lane 0: BT 0x87.)
// Check:    Checker 1 compara sync header, payload descrambleado y tipos de
//           bloque; el estimulo es legal (Clause 46); tx_bad_block = 0.
// ---------------------
task automatic tc00_tx_sanity();
  reset_bench(1'b0, 1'b0);
  begin_tx_case("TC00 tx_sanity");
  legal_en = 1'b1;
  gen1.push_prbs_frame(63, 0, 1'b1);
  gen1.push_idles(4);
  end_tx_case("TC00 tx_sanity");

  // Cobertura minima: el Start (0x78) y el Terminate (0x87) tienen que haber
  // pasado por el comparador de Checker 1.
  if (tx_bt_delta(BT_S0) == 0)
    fail("TC00: no se comparo el bloque Start 0x78");
  if (tx_bt_delta(BT_T[0]) == 0)
    fail("TC00: no se comparo el bloque Terminate 0x87");
endtask
