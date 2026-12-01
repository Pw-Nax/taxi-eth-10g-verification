// --------------------- tc09_tx_error_char.svh ---------------------
// CSV: TC9 / tx_error_char / TC9_pcs_tx_error_char_injection
//
// Estimulo: /E/ dentro de una trama y /E/ entre idles.
// Check:    dentro de trama el PCS emite EBLOCK_T; entre idles propaga /E/
//           como codigo de control valido. En ambos casos tx_bad_block = 1.
// ---------------------
task automatic tc09_tx_error_char();
  reset_bench(1'b0, 1'b0);
  begin_tx_case("TC09 tx_error_char");

  gen1.push_prbs_frame(16, 0, 1'b1);
  gen1.push_idles(4);
  gen1.wait_done();
  repeat (10) @(posedge clk);

  expect_errors = 1'b1;
  // /E/ dentro de trama: la palabra no tiene formato valido -> EBLOCK_T.
  gen1.push_short_frame_with_control(4, CTRL_ERROR);
  gen1.push_idles(8);
  gen1.wait_done();
  repeat (20) @(posedge clk);

  // /E/ entre idles: todo-control, se propaga como control valido.
  gen1.push_idle_with_control(3, CTRL_ERROR);
  gen1.push_idles(4);

  gen1.push_prbs_frame(32, 0, 1'b1);
  end_tx_error_case("TC09 tx_error_char");
endtask
