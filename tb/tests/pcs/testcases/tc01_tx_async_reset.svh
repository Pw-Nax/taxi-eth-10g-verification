// --------------------- tc01_tx_async_reset.svh ---------------------
// CSV: TC1 / tx_async_reset / TC1_pcs_tx_async_reset
//
// Estimulo: se corta una trama a mitad del payload con un reset asincrono del
//           DUT_TX (y del agente/checker). Despues se envia una trama legal.
// Check:    tras el reset el checker se re-alinea y la trama de recuperacion
//           se compara sin mismatch ni tx_bad_block.
// ---------------------
task automatic tc01_tx_async_reset();
  reset_bench(1'b0, 1'b0);
  begin_tx_case("TC01 tx_async_reset (pre)");
  legal_en = 1'b1;
  gen1.push_prbs_frame(64, 0, 1'b1);

  // Dejamos correr 12 ciclos: la trama queda abierta a mitad de payload.
  repeat (12) @(posedge clk);

  // Reset asincrono: DUT_TX, agente y Checker 1 vuelven a cero. El RX ya
  // estaba en reset para este caso.
  tx_rst = 1'b1;
  wait_cycles(4);
  tx_rst = 1'b0;
  wait_cycles(8);
  gen1.init();

  // Nueva foto de contadores y trama de recuperacion.
  begin_tx_case("TC01 tx_async_reset (recovery)");
  legal_en = 1'b1;
  gen1.push_prbs_frame(64, 0, 1'b1);
  gen1.push_idles(4);
  end_tx_case("TC01 tx_async_reset");
endtask
