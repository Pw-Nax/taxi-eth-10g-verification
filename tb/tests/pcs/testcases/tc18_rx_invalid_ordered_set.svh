// --------------------- tc18_rx_invalid_ordered_set.svh ---------------------
// CSV: TC18 / rx_invalid_ordered_set / TC18_pcs_rx_invalid_ordered_set_code
//
// Estimulo: ordered set /Q/ en lane 0 (BT 0x4B) con el O code forzado a 0x1,
//           que no es un valor definido (validos: 0x0 y 0xF).
// Check:    /E/ parcial en la lane del ordered set, rx_bad_block = 1, lock
//           estable.
// ---------------------
task automatic tc18_rx_invalid_ordered_set();
  xgmii_w_t w;
  pcs_blk_t eb;

  reset_bench(1'b1, 1'b0);
  begin_rx_case("TC18 rx_invalid_ordered_set");

  // /Q/ en lane 0, datos en 1..3, idles en 4..7.
  w = '0;
  w.c = 8'hF1;
  w.d[7:0]   = X_SEQ;
  w.d[15:8]  = 8'hA5;
  w.d[23:16] = 8'h5A;
  w.d[31:24] = 8'h3C;
  for (int ln = 4; ln < 8; ln++)
    w.d[8*ln +: 8] = X_IDLE;

  eb = encode_word(w, 1'b0);
  eb.payload[35:32] = 4'h1;   // O code invalido

  rx_push_decoded(SYNC_CTRL, eb.payload);

  check_rx_case("TC18 rx_invalid_ordered_set",
                1'b1, 1'b0, 1'b0, 1'b1, 1'b0, 1'b1);
endtask
