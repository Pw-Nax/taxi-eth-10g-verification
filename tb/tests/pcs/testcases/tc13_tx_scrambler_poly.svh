// --------------------- tc13_tx_scrambler_poly.svh ---------------------
// CSV: TC13 / tx_scrambler / TC13_pcs_tx_scrambler_polynomial_verification
//
// Redundante con TC0: Checker 1 descramblea TODOS los bloques comparados con
// el polinomio G(x) = 1 + x^39 + x^58 y compara el payload contra el modelo.
// El barrido de payloads especiales (ceros, FF, AA/55) queda cubierto por el
// test de regresion step1b +CASE=zeros.
// ---------------------
task automatic tc13_tx_scrambler_poly();
  $display("[TESTPLAN] TC13 tx_scrambler_poly: alias de TC00 (Checker 1 valida el polinomio en cada bloque)");
  tc00_tx_sanity();
endtask
