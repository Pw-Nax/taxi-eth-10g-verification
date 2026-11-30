// =============================================================================
// tb_step1a_agent.sv — Paso 1A: verificar el AGENTE XGMII (sin DUT)
//
//   xgmii_tx_agent -- XGMII --+--> xgmii_rx_agent      (monitor de tramas/PRBS)
//                              +--> xgmii_legality_checker
//
// Objetivo: demostrar que el estimulo XGMII es legal y correcto ANTES de
// ponerlo frente al PCS. No hay DUT en este test.
//
// Plusargs:
//   +NCYCLES=n         ciclos extra de drenaje (default 40)
//   +XGMII_TX_TRACE    imprime cada palabra que el agente pone en el bus
// =============================================================================
`timescale 1ns / 1ps
`default_nettype none

module tb_step1a_agent;
  import eth_phy_10g_tb_pkg::*;

  // ---- reloj / reset ---------------------------------------------------------
  logic clk = 1'b0;
  logic rst = 1'b1;
  always #5 clk = ~clk;

  // ---- bus XGMII compartido (TX agent -> RX agent / checker) -----------------
  logic [63:0] xgmii_txd;
  logic [7:0]  xgmii_txc;
  logic        xgmii_tx_valid;

  // ---- Generador 1 -----------------------------------------------------------
  xgmii_tx_agent #(
    .DATA_W(64),
    .CTRL_W(8)
  ) gen1 (
    .clk           (clk),
    .rst           (rst),
    .xgmii_txd     (xgmii_txd),
    .xgmii_txc     (xgmii_txc),
    .xgmii_tx_valid(xgmii_tx_valid)
  );

  // ---- Checker 2 (monitor XGMII) --------------------------------------------
  logic        rx_in_frame;
  logic [31:0] rx_frame_count;
  logic [31:0] rx_payload_bytes;
  logic        rx_prbs_locked;
  logic        rx_frame_bad;
  logic [31:0] rx_error_count;
  logic        rx_full_error;
  logic        rx_partial_error;

  xgmii_rx_agent #(
    .DATA_W(64),
    .CTRL_W(8)
  ) mon1 (
    .clk                      (clk),
    .rst                      (rst),
    .xgmii_rxd                (xgmii_txd),
    .xgmii_rxc                (xgmii_txc),
    .in_frame                 (rx_in_frame),
    .frame_count              (rx_frame_count),
    .payload_byte_count       (rx_payload_bytes),
    .prbs_locked              (rx_prbs_locked),
    .frame_bad                (rx_frame_bad),
    .error_count              (rx_error_count),
    .full_rx_error_detected   (rx_full_error),
    .partial_rx_error_detected(rx_partial_error),
    .clear_errors             (1'b0)
  );

  // ---- Checker de legalidad XGMII -------------------------------------------
  logic        leg_in_frame;
  logic [31:0] leg_errors;
  logic [31:0] leg_frames_started;
  logic [31:0] leg_frames_terminated;

  xgmii_legality_checker #(
    .PRINT_FIRST_N(24)
  ) leg (
    .clk              (clk),
    .rst              (rst),
    .enable           (xgmii_tx_valid),
    .xgmii_txd        (xgmii_txd),
    .xgmii_txc        (xgmii_txc),
    .in_frame         (leg_in_frame),
    .errors           (leg_errors),
    .frames_started   (leg_frames_started),
    .frames_terminated(leg_frames_terminated)
  );

  // ---- contabilidad del estimulo --------------------------------------------
  int unsigned sent_frames     = 0;
  int unsigned sent_bytes      = 0;
  int unsigned start_lane_mask = 0;
  int unsigned term_lane_mask  = 0;

  task automatic send_prbs(input int nbytes, input int start_lane);
    gen1.push_prbs_frame(nbytes, start_lane, 1'b1);
    sent_frames++;
    sent_bytes += nbytes;
    start_lane_mask |= (1 << start_lane);
    term_lane_mask  |= (1 << ((start_lane + 1 + nbytes) % 8));
  endtask

  // ---- secuencia de test -----------------------------------------------------
  int unsigned ncycles = 40;
  int          errors  = 0;

  task automatic fail(input string msg);
    $display("[TB1A] ERROR: %s", msg);
    errors++;
  endtask

  initial begin
    void'($value$plusargs("NCYCLES=%d", ncycles));

    gen1.init();
    gen1.tx_word_trace = $test$plusargs("XGMII_TX_TRACE");

    repeat (20) @(posedge clk);
    rst <= 1'b0;
    repeat (4) @(posedge clk);

    $display("[TB1A] ---- inicio del estimulo ----");

    gen1.push_idles(8);

    // tramas con start en lane 0 y lane 4
    send_prbs(64, 0);
    gen1.push_idles(4);
    send_prbs(64, 4);
    gen1.push_idles(4);

    // sweep de /T/ en cada lane, start_lane = 0 (len 7..14)
    for (int n = 7; n <= 14; n++) begin
      send_prbs(n, 0);
      gen1.push_idles(2);
    end

    // sweep de /T/ en cada lane, start_lane = 4 (len 3..10)
    for (int n = 3; n <= 10; n++) begin
      send_prbs(n, 4);
      gen1.push_idles(2);
    end

    // back-to-back con gap minimo (sin idles entre tramas)
    send_prbs(64, 0);
    send_prbs(63, 0);
    send_prbs(64, 4);

    // gap largo
    gen1.push_idles(40);
    send_prbs(32, 4);

    // drenaje
    gen1.push_idles(20 + ncycles);

    gen1.wait_done();
    repeat (20) @(posedge clk);

    // ---- checks --------------------------------------------------------------
    if (leg_errors !== 0)
      fail($sformatf("legalidad XGMII: %0d palabra(s) con error", leg_errors));
    if (rx_frame_count !== sent_frames)
      fail($sformatf("tramas: enviadas=%0d recibidas=%0d", sent_frames, rx_frame_count));
    if (rx_payload_bytes !== sent_bytes)
      fail($sformatf("bytes payload: enviados=%0d recibidos=%0d", sent_bytes, rx_payload_bytes));
    if (rx_error_count !== 0)
      fail($sformatf("rx_error_count=%0d (esperado 0)", rx_error_count));
    if (rx_frame_bad !== 1'b0)
      fail("frame_bad=1 en la ultima trama");
    if (rx_prbs_locked !== 1'b1)
      fail("prbs_locked nunca se alcanzo");
    if (rx_in_frame !== 1'b0)
      fail("el monitor quedo dentro de una trama");
    if (leg_in_frame !== 1'b0)
      fail("el checker de legalidad quedo dentro de una trama");
    if (rx_full_error !== 1'b0 || rx_partial_error !== 1'b0)
      fail("el monitor detecto /E/ en el flujo");
    if (term_lane_mask !== 8'hFF)
      fail($sformatf("no se cubrieron todas las lanes de /T/: mask=0x%02h", term_lane_mask));

    // ---- reporte -------------------------------------------------------------
    $display("[TB1A] tramas enviadas=%0d recibidas=%0d", sent_frames, rx_frame_count);
    $display("[TB1A] bytes payload enviados=%0d recibidos=%0d", sent_bytes, rx_payload_bytes);
    $display("[TB1A] legalidad: errores=%0d started=%0d terminated=%0d",
             leg_errors, leg_frames_started, leg_frames_terminated);
    $display("[TB1A] rx: error_count=%0d frame_bad=%0b prbs_locked=%0b full_E=%0b partial_E=%0b",
             rx_error_count, rx_frame_bad, rx_prbs_locked, rx_full_error, rx_partial_error);
    $display("[TB1A] start_lanes=0x%02h term_lanes=0x%02h (bit k = lane k)",
             start_lane_mask, term_lane_mask);
    $display("[TB1A] errores=%0d", errors);
    $display("[TB1A] RESULTADO: %s", (errors == 0) ? "PASS" : "FAIL");
    $finish;
  end

  // ---- watchdog --------------------------------------------------------------
  initial begin
    repeat (50000) @(posedge clk);
    $display("[TB1A] ERROR: timeout de simulacion");
    $display("[TB1A] RESULTADO: FAIL");
    $finish;
  end

endmodule

`default_nettype wire
