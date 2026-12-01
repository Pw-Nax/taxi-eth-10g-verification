// --------------------- tc07_tx_ordered_set_lane0.svh ---------------------
// CSV: TC7 / tx_ordered_set_lane0 / TC7_pcs_tx_ordered_set_lane_0
//
// Estimulo: ordered sets /Q/ legales.
//   /Q/ en lane 0        -> BT 0x4B (O0 D1 D2 D3 C4 C5 C6 C7)
//   /Q/ en lane 0 y 4    -> BT 0x55 (O0 D1 D2 D3 O4 D5 D6 D7)
//   /Q/ en lane 4        -> BT 0x2D (C0 C1 C2 C3 O4 D5 D6 D7)
// Check:    los tres block types se comparan y no hay errores.
// ---------------------
task automatic tc07_tx_ordered_set_lane0();
  reset_bench(1'b0, 1'b0);
  begin_tx_case("TC07 tx_ordered_set_lane0");
  // No se habilita legal_en: xgmii_legality_checker no modela los 3 bytes de
  // datos que acompanan al O code dentro del ordered set (Cl.46) y los
  // reportaria como "dato fuera de trama". La codificacion la valida Checker 1.
  legal_en = 1'b0;

  gen1.push_ordered_set(1'b0);      // BT 0x4B
  gen1.push_idles(2);
  gen1.push_ordered_set(1'b1);      // BT 0x55
  gen1.push_idles(2);
  gen1.push_ordered_set_lane4();    // BT 0x2D
  gen1.push_idles(4);

  end_tx_case("TC07 tx_ordered_set_lane0");

  if (tx_bt_delta(BT_O0_C4) == 0) fail("TC07: no se comparo /Q/ en lane 0 (0x4B)");
  if (tx_bt_delta(BT_O0_O4) == 0) fail("TC07: no se comparo /Q/ en lanes 0 y 4 (0x55)");
  if (tx_bt_delta(BT_C4_O4) == 0) fail("TC07: no se comparo /Q/ en lane 4 (0x2D)");
endtask
