// --------------------- tc16_rx_reserved_block.svh ---------------------
// CSV: TC16 / rx_reserved_block / TC16_pcs_rx_reserved_block_type
//
// Estimulo: un bloque de control con block type reservado 0x00.
// Check:    rx_bad_block = 1, /E/ full en XGMII, lock estable.
//
// Gen2 scramblea el bloque con raw=0 y el RX normal lo descramblea; asi se
// provoca el BT reservado sin necesitar SCRAMBLER_DISABLE=1.
// ---------------------
task automatic tc16_rx_reserved_block();
  reset_bench(1'b1, 1'b0);
  begin_rx_case("TC16 rx_reserved_block");

  rx_push_decoded(SYNC_CTRL, 64'h0);   // BT 0x00 reservado

  check_rx_case("TC16 rx_reserved_block",
                1'b1, 1'b0, 1'b1, 1'b0, 1'b0, 1'b1);
endtask
