// --------------------- tc20_rx_skew.svh ---------------------
// CSV: TC20 / rx_skew / TC20_skew
//
// Estimulo: loopback DUT_TX -> PMA -> DUT_RX con skew de 0..65 bits.
// Check:    por cada skew el PMA debe recuperar la fase (slip_count == skew),
//           Checker 3 no debe ver perdida de lock ni bitslip fuera de tiempo,
//           y Checker 1/2 deben decodificar la trama completa.
//
// Con +FULL_SWEEP se barren los 66 offsets; si no, una lista representativa.
// ---------------------
task automatic tc20_rx_skew();
  int skews[];

  $display("[TESTPLAN] ---- TC20 rx_skew ----");

  skews = '{0, 1, 2, 3, 7, 13, 16, 31, 32, 33, 63, 64, 65};
  if ($test$plusargs("FULL_SWEEP")) begin
    skews = new[66];
    foreach (skews[i]) skews[i] = i;
  end

  // TX y Gen1 vivos; el RX arranca en reset para liberar cada skew con la
  // fase correcta. Fuente = DUT TX (loopback real de 2 instancias).
  reset_bench(1'b0, 1'b1);
  wait_cycles(4);

  foreach (skews[i]) begin
    skew = skews[i];
    $display("[TESTPLAN] TC20 rx_skew: ---- skew=%0d ----", skew);

    // Reset del RX (y de la busqueda del PMA). El TX sigue emitiendo.
    rx_rst = 1'b1;
    wait_cycles(2);
    rx_rst = 1'b0;

    wait_lock(8000);
    wait_cycles(2);

    if (rx_block_lock === 1'b1 && pma_slip_count !== skew)
      fail($sformatf("TC20: skew=%0d slip_count=%0d (esperado %0d)",
                     skew, pma_slip_count, skew));

    reset_rx_checkers();

    // Checker 1 se habilita recien antes de la primera trama para no acumular
    // miles de idles durante el wait_lock.
    if (i == 0) begin
      c1_enable = 1'b1;
      legal_en  = 1'b1;
      wait_cycles(2);
    end

    run_frame(100, $sformatf("TC20 skew%0d", skew));
    if (skew == 0)
      run_frame(300, "TC20 skew0-long");
  end

  gen1.push_idles(32);
  gen1.wait_done();
  wait_cycles(20);
  c1_enable = 1'b0;
endtask
