// --------------------- tc06_tx_terminate_sweep.svh ---------------------
// CSV: TC6 / tx_terminate_sweep / TC6_pcs_tx_terminate_lane_sweep
//
// Estimulo: barrido de longitudes para que /T/ caiga en cada lane.
//   start 0, longitudes 7..14 -> /T/ en lanes 0..7
//   start 4, longitudes 3..10 -> /T/ en lanes 0..7
// Check:    Checker 1 debe comparar los 8 block types de Terminate (0x87..0xFF).
// ---------------------
task automatic tc06_tx_terminate_sweep();
  reset_bench(1'b0, 1'b0);
  begin_tx_case("TC06 tx_terminate_sweep");
  legal_en = 1'b1;

  for (int n = 7; n <= 14; n++) begin
    gen1.push_prbs_frame(n, 0, 1'b1);
    gen1.push_idles(2);
  end
  for (int n = 3; n <= 10; n++) begin
    gen1.push_prbs_frame(n, 4, 1'b1);
    gen1.push_idles(2);
  end

  end_tx_case("TC06 tx_terminate_sweep");

  for (int i = 0; i < 8; i++) begin
    if (tx_bt_delta(BT_T[i]) == 0)
      fail($sformatf("TC06: no se comparo el Terminate lane %0d (0x%02h)", i, BT_T[i]));
  end
endtask
