// --------------------- tc04_tx_start_lane4.svh ---------------------
// CSV: TC4 / tx_start_lane4 / TC4_pcs_tx_start_delimiter_lane_4
//
// Estimulo: trama PRBS con /S/ en lane 4 (las lanes 0..3 quedan idle).
// Check:    el bloque de inicio debe ser BT_C4_S4 (0x33) y el resto de la
//           trama se compara igual que en TC00.
// ---------------------
task automatic tc04_tx_start_lane4();
  reset_bench(1'b0, 1'b0);
  begin_tx_case("TC04 tx_start_lane4");
  legal_en = 1'b1;
  gen1.push_prbs_frame(64, 4, 1'b1);
  gen1.push_idles(4);
  end_tx_case("TC04 tx_start_lane4");

  if (tx_bt_delta(BT_C4_S4) == 0)
    fail("TC04: no se comparo el Start en lane 4 (0x33)");
endtask
