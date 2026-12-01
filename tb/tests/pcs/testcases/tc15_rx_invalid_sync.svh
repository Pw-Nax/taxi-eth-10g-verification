// --------------------- tc15_rx_invalid_sync.svh ---------------------
// CSV: TC15 / rx_invalid_sync / TC15_pcs_rx_invalid_sync_header
// (la fila del CSV tiene indice 14; el nombre del plan es TC15, por eso el
//  archivo se llama tc15 y no tc14)
//
// Estimulo: un header invalido aislado 00 y otro 11, separados por idles.
// Check:    rx_bad_block = 1, /E/ full en XGMII; un unico header invalido no
//           alcanza para perder block lock.
// ---------------------
task automatic tc15_rx_invalid_sync();
  reset_bench(1'b1, 1'b0);
  begin_rx_case("TC15 rx_invalid_sync");

  rx_push_bad_hdr(2'b00, 1);   // header 00 aislado
  rx_push_bad_hdr(2'b11, 1);   // header 11 aislado

  check_rx_case("TC15 rx_invalid_sync",
                1'b1, 1'b0, 1'b1, 1'b0, 1'b0, 1'b1);
endtask
