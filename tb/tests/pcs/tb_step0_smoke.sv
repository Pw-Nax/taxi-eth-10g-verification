// =============================================================================
// tb_step0_smoke.sv — Paso 0: humo de INFRAESTRUCTURA (no verifica el PCS)
//
// Objetivo:
//   * compilar + elaborar + simular TODO el RTL (taxi_eth_phy_10g completo),
//   * compilar el modelo de referencia (pcs_ref_pkg) y correr su autotest,
//   * comprobar que el flujo xvlog/xelab/xsim y el parseo PASS/FAIL funcionan.
//
// No compara tramas ni valida el PCS: eso es 1A/1B.
// =============================================================================
`timescale 1ns / 1ps
`default_nettype none

module tb_step0_smoke;

  // ---- reloj / reset ---------------------------------------------------------
  logic clk = 1'b0;
  logic rst = 1'b1;
  always #5 clk = ~clk;   // 100 MHz (el DUT no depende de la frecuencia)

  // ---- estimulo XGMII: idles permanentes -------------------------------------
  logic [63:0] xgmii_txd = {8{8'h07}};
  logic [7:0]  xgmii_txc = 8'hFF;

  // ---- lado SerDes RX: sin valid, el RX espera ------------------------------
  wire [63:0] serdes_rx_data       = 64'h0;
  wire [1:0]  serdes_rx_hdr        = 2'b00;
  wire        serdes_rx_data_valid = 1'b0;
  wire        serdes_rx_hdr_valid  = 1'b0;

  // ---- cables del DUT --------------------------------------------------------
  wire [63:0] xgmii_rxd;
  wire [7:0]  xgmii_rxc;
  wire [63:0] serdes_tx_data;
  wire        serdes_tx_data_valid;
  wire [1:0]  serdes_tx_hdr;
  wire        serdes_tx_hdr_valid;
  wire        serdes_rx_bitslip;
  wire        serdes_rx_reset_req;
  wire        tx_bad_block;
  wire [6:0]  rx_error_count;
  wire        rx_bad_block;
  wire        rx_sequence_error;
  wire        rx_block_lock;
  wire        rx_high_ber;
  wire        rx_status;

  taxi_eth_phy_10g #(
    .DATA_W             (64),
    .CTRL_W             (8),
    .HDR_W              (2),
    .TX_GBX_IF_EN       (1'b0),
    .RX_GBX_IF_EN       (1'b0),
    .BIT_REVERSE        (1'b0),
    .SCRAMBLER_DISABLE  (1'b0),
    .PRBS31_EN          (1'b0),
    .TX_SERDES_PIPELINE (0),
    .RX_SERDES_PIPELINE (0),
    .BITSLIP_HIGH_CYCLES(1),
    .BITSLIP_LOW_CYCLES (7),
    .COUNT_125US        (512.0)
  ) dut (
    .rx_clk                 (clk),
    .rx_rst                 (rst),
    .tx_clk                 (clk),
    .tx_rst                 (rst),
    .xgmii_txd              (xgmii_txd),
    .xgmii_txc              (xgmii_txc),
    .xgmii_tx_valid         (1'b1),
    .xgmii_rxd              (xgmii_rxd),
    .xgmii_rxc              (xgmii_rxc),
    .xgmii_rx_valid         (),
    .tx_gbx_req_sync        (),
    .tx_gbx_req_stall       (),
    .tx_gbx_sync            (1'b0),
    .rx_gbx_sync            (),
    .serdes_tx_data         (serdes_tx_data),
    .serdes_tx_data_valid   (serdes_tx_data_valid),
    .serdes_tx_hdr          (serdes_tx_hdr),
    .serdes_tx_hdr_valid    (serdes_tx_hdr_valid),
    .serdes_tx_gbx_req_sync (1'b0),
    .serdes_tx_gbx_req_stall(1'b0),
    .serdes_tx_gbx_sync     (),
    .serdes_rx_data         (serdes_rx_data),
    .serdes_rx_data_valid   (serdes_rx_data_valid),
    .serdes_rx_hdr          (serdes_rx_hdr),
    .serdes_rx_hdr_valid    (serdes_rx_hdr_valid),
    .serdes_rx_gbx_sync     (1'b0),
    .serdes_rx_bitslip      (serdes_rx_bitslip),
    .serdes_rx_reset_req    (serdes_rx_reset_req),
    .tx_bad_block           (tx_bad_block),
    .rx_error_count         (rx_error_count),
    .rx_bad_block           (rx_bad_block),
    .rx_sequence_error      (rx_sequence_error),
    .rx_block_lock          (rx_block_lock),
    .rx_high_ber            (rx_high_ber),
    .rx_status              (rx_status),
    .cfg_tx_prbs31_enable   (1'b0),
    .cfg_rx_prbs31_enable   (1'b0)
  );

  // ---- checks ----------------------------------------------------------------
  int errors = 0;

  task automatic fail(input string msg);
    $display("[TB0] ERROR: %s", msg);
    errors++;
  endtask

  initial begin
    string msg;

    // 1) autotest del modelo de referencia (scrambler/descrambler)
    if (!pcs_ref_pkg::scrambler_selftest(msg))
      fail($sformatf("pcs_ref_pkg autotest: %s", msg));
    else
      $display("[TB0] pcs_ref_pkg autotest: %s", msg);

    // 2) reset
    repeat (5) @(posedge clk);
    rst <= 1'b0;
    repeat (6) @(posedge clk);

    // 3) con idles, el encoder debe emitir bloques de CONTROL (2'b01)
    if (serdes_tx_hdr !== 2'b01)
      fail($sformatf("con idle, serdes_tx_hdr=%b (esperado 01=control)", serdes_tx_hdr));

    // 4) estimulo legal => tx_bad_block debe quedar en 0
    if (tx_bad_block !== 1'b0)
      fail($sformatf("tx_bad_block=%b con estimulo idle legal", tx_bad_block));

    // 5) sin X en la salida TX
    if ((^{serdes_tx_hdr, serdes_tx_data}) === 1'bx)
      fail($sformatf("X en la salida TX: hdr=%b data=%h", serdes_tx_hdr, serdes_tx_data));

    // 6) el bloque de idle descrambleado debe ser 0x00..1E (control, BT_CTRL)
    //    Se valida en 1B con el checker; aca solo se reporta para inspeccion.
    $display("[TB0] tx idle: hdr=%b data=%016h", serdes_tx_hdr, serdes_tx_data);

    // 7) autotest del parser de run.sh: +FAIL_SMOKE debe producir FAIL (exit!=0)
    if ($test$plusargs("FAIL_SMOKE"))
      fail("fallo inyectado con +FAIL_SMOKE para validar el parseo PASS/FAIL");

    repeat (10) @(posedge clk);

    $display("[TB0] errores=%0d", errors);
    $display("[TB0] RESULTADO: %s", (errors == 0) ? "PASS" : "FAIL");
    $finish;
  end

  // watchdog de simulacion
  initial begin
    repeat (2000) @(posedge clk);
    $display("[TB0] ERROR: timeout de simulacion");
    $display("[TB0] RESULTADO: FAIL");
    $finish;
  end

endmodule

`default_nettype wire
