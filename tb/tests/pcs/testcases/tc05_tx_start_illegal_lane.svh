// --------------------- tc05_tx_start_illegal_lane.svh ---------------------
// CSV: TC5 / tx_start_illegal_lane / TC5_pcs_tx_start_illegal_lane_rejection
//
// Estimulo: /S/ en las lanes 1,2,3,5,6,7 (lane 4 es legal y se cubre en TC04).
// Check:    el PCS TX no puede codificar la palabra: emite EBLOCK_T o /E/
//           inline, activa tx_bad_block y se recupera con una trama legal.
// ---------------------
task automatic tc05_tx_start_illegal_lane();
  reset_bench(1'b0, 1'b0);
  begin_tx_case("TC05 tx_start_illegal_lane");

  // Warm-up legal para que Checker 1 se alinee antes de las palabras raras.
  gen1.push_prbs_frame(16, 0, 1'b1);
  gen1.push_idles(4);
  gen1.wait_done();
  repeat (10) @(posedge clk);

  // A partir de aca el checker debe comparar tambien los bloques de error.
  expect_errors = 1'b1;
  for (int lane = 1; lane < 8; lane++) begin
    if (lane == 4) continue;          // lane 4 es un Start legal
    gen1.push_start_at(lane);
    gen1.push_idles(4);
  end
  gen1.wait_done();
  repeat (20) @(posedge clk);

  gen1.push_prbs_frame(32, 0, 1'b1);  // recuperacion
  end_tx_error_case("TC05 tx_start_illegal_lane");
endtask
