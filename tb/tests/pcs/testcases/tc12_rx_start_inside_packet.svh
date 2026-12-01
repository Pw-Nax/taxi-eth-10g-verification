// --------------------- tc12_rx_start_inside_packet.svh ---------------------
// CSV: TC12 / tx_start_in_packet / TC12_pcs_tx_start_inside_packet_error
//
// Aunque el plan lo rotula como TX, el sintoma se observa en el RX: dos /S/
// consecutivos sin /T/ entre medio. El segundo Start aparece dentro de una
// trama abierta y el PCS RX debe reportarlo con rx_sequence_error.
// ---------------------
task automatic tc12_rx_start_inside_packet();
  xgmii_w_t w;
  pcs_blk_t eb;

  reset_bench(1'b1, 1'b0);
  begin_rx_case("TC12 rx_start_inside_packet");

  // Palabra XGMII: /S/ en lane 0 + 7 bytes de datos.
  w = '0;
  w.c = 8'h01;
  w.d[7:0] = X_START;
  for (int ln = 1; ln < 8; ln++)
    w.d[8*ln +: 8] = 8'hA5;
  eb = encode_word(w, 1'b0);

  // Dos bloques Start consecutivos, sin /T/ intermedio. Se encolan juntos
  // para que no se cuele un idle entre ellos.
  gen2.push_block(SYNC_CTRL, eb.payload, 1'b0);
  gen2.push_block(SYNC_CTRL, eb.payload, 1'b0);
  gen2.wait_done();
  wait_cycles(50);

  check_rx_case("TC12 rx_start_inside_packet",
                1'b0, 1'b1, 1'b0, 1'b0, 1'b0, 1'b1);
endtask
