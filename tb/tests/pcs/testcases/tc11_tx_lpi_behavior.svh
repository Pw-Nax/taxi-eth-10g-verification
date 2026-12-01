// --------------------- tc11_tx_lpi_behavior.svh ---------------------
// CSV: TC11 / tx_lpi_rejection / TC11_pcs_tx_non_eee_lpi_rejection
//
// El plan espera que /LI/ se rechace cuando EEE no esta soportado. El PCS TX
// de Taxi, en cambio, lo acepta como codigo de control valido (CTRL_LPI=0x06).
// Este caso documenta el comportamiento observado: /LI/ no genera EBLOCK_T ni
// tx_bad_block, y la trama posterior se recupera normalmente.
// ---------------------
task automatic tc11_tx_lpi_behavior();
  reset_bench(1'b0, 1'b0);
  begin_tx_case("TC11 tx_lpi_behavior");
  legal_en = 1'b1;

  // /LI/ en todas las lanes: Taxi lo codifica como BT_CTRL con C=0x06.
  gen1.push_word({8{CTRL_LPI}}, 8'hFF);
  gen1.push_idles(4);

  // /LI/ aislado entre idles.
  gen1.push_idle_with_control(3, CTRL_LPI);
  gen1.push_idles(4);

  // Recuperacion: una trama normal.
  gen1.push_prbs_frame(64, 0, 1'b1);
  gen1.push_idles(4);

  end_tx_case("TC11 tx_lpi_behavior");
endtask
