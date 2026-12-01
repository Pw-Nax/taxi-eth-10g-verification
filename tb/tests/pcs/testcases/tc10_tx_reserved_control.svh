// --------------------- tc10_tx_reserved_control.svh ---------------------
// CSV: TC10 / tx_reserved_control / TC10_pcs_tx_reserved_control_rejection
//
// Estimulo: codigo de control no definido (0x55), en una palabra todo-control
//           y mezclado con datos.
// Check:    todo-control -> reemplaza solo esa lane por /E/;
//           mezclado con datos -> no hay formato y emite EBLOCK_T.
//           En ambos casos tx_bad_block = 1.
// ---------------------
task automatic tc10_tx_reserved_control();
  reset_bench(1'b0, 1'b0);
  begin_tx_case("TC10 tx_reserved_control");

  gen1.push_prbs_frame(16, 0, 1'b1);
  gen1.push_idles(4);
  gen1.wait_done();
  repeat (10) @(posedge clk);

  expect_errors = 1'b1;
  gen1.push_idle_with_control(2, 8'h55);          // 0x55 no es C code
  gen1.push_idles(4);
  gen1.push_short_frame_with_control(4, 8'h55);   // mezclado con datos
  gen1.push_idles(8);
  gen1.wait_done();
  repeat (20) @(posedge clk);

  gen1.push_prbs_frame(32, 0, 1'b1);              // recuperacion
  end_tx_error_case("TC10 tx_reserved_control");
endtask
