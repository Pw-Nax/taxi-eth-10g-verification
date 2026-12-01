// --------------------- tc17_rx_invalid_control.svh ---------------------
// CSV: TC17 / rx_invalid_control / TC17_pcs_rx_invalid_control_code
//
// Estimulo: bloque de control BT_CTRL con C0 = 0x7F (codigo no definido).
// Check:    /E/ parcial en la lane 0, rx_bad_block = 1, lock estable.
// ---------------------
task automatic tc17_rx_invalid_control();
  reset_bench(1'b1, 1'b0);
  begin_rx_case("TC17 rx_invalid_control");

  // bits [7:0] = block type; bits [14:8] = C0.
  rx_push_decoded(SYNC_CTRL, {49'h0, 7'h7F, BT_CTRL});

  check_rx_case("TC17 rx_invalid_control",
                1'b1, 1'b0, 1'b0, 1'b1, 1'b0, 1'b1);
endtask
