// --------------------- tc08_tx_ordered_set_illegal.svh ---------------------
// CSV: TC8 / tx_ordered_set_illegal / TC8_pcs_tx_ordered_set_illegal_lane_rejection
//
// Estimulo: /Q/ en lanes 1,2,3,5,6,7 (lane 4 es legal y se cubre en TC07).
// Check:    palabra no codificable -> EBLOCK_T / /E/ inline, tx_bad_block = 1
//           y recuperacion con una trama legal.
// ---------------------
task automatic tc08_tx_ordered_set_illegal();
  reset_bench(1'b0, 1'b0);
  begin_tx_case("TC08 tx_ordered_set_illegal");

  gen1.push_prbs_frame(16, 0, 1'b1);   // warm-up para alinear Checker 1
  gen1.push_idles(4);
  gen1.wait_done();
  repeat (10) @(posedge clk);

  expect_errors = 1'b1;
  for (int lane = 1; lane < 8; lane++) begin
    if (lane == 4) continue;           // lane 4 es un /Q/ legal
    gen1.push_ordered_set_at(lane);
    gen1.push_idles(4);
  end
  gen1.wait_done();
  repeat (20) @(posedge clk);

  gen1.push_prbs_frame(32, 0, 1'b1);   // recuperacion
  end_tx_error_case("TC08 tx_ordered_set_illegal");
endtask
