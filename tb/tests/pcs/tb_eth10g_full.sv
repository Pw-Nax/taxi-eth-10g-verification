// --------------------- tb_eth10g_full.sv ---------------------
// banco único de integración del PHY 10G de Taxi
//
// Reutiliza los mismos agentes/checkers que los tests por partes, pero en un
// solo top con casos seleccionables (+CASE=<nombre>, default "all"):
//
//   agent        Gen1 -> monitor XGMII + legalidad Clause 46 (sin DUT RX)
//   tx           Gen1 -> DUT TX -> Checker 1
//   rx_gen2      Gen2 -> PMA -> DUT RX -> Checker 2 + Checker 3
//   rx_loopback  Gen1 -> DUT TX -> PMA -> DUT RX -> Checker 2 + Checker 3
//   long_frame   Gen2 -> PMA -> DUT RX, trama de 300 bytes con lock estable
//
// El banco es intencionalmente un superset: el DUT TX y el DUT RX siempre
// existen, pero cada caso habilita/resetea solo lo que necesita. Así se evita
// duplicar el wiring del DUT y se conserva la posibilidad de correr un caso
// aislado para debug.
//
// Nota: los casos negativos (BT reservado, control ilegal, headers 00/11,
// /T/ sin /S/) siguen en tb_step2_negative porque necesitan
// SCRAMBLER_DISABLE=1, que es un parametro de elaboracion y no una señal de
// runtime. Incluirlos aca requeriria una segunda instancia del DUT o una
// segunda elaboracion.
// ---------------------
`timescale 1ns / 1ps
`default_nettype none

module tb_eth10g_full;
  import eth_phy_10g_tb_pkg::*;

  localparam int CLK_HALF_NS = 5;      // 100 MHz
  parameter  time WATCHDOG_TIMEOUT = 20ms;

  // ---- reloj / resets / control ---------------------------------------------
  logic clk = 1'b0;
  always #(CLK_HALF_NS) clk = ~clk;

  logic tx_rst      = 1'b1;
  logic rx_rst      = 1'b1;
  logic checker_rst = 1'b1;
  logic clear_errors = 1'b0;
  logic rx_src_sel  = 1'b0;
  logic [6:0] skew  = 7'd0;
  logic legal_en    = 1'b0;
  logic c1_enable   = 1'b0;   // Checker 1 solo se usa en el caso tx

  // ---- XGMII Gen1 ------------------------------------------------------------
  logic [63:0] xgmii_txd;
  logic [7:0]  xgmii_txc;
  logic        xgmii_tx_valid;

  // ---- XGMII DUT RX ----------------------------------------------------------
  logic [63:0] xgmii_rxd;
  logic [7:0]  xgmii_rxc;
  logic        xgmii_rx_valid;

  // ---- SerDes TX del DUT -----------------------------------------------------
  logic [63:0] serdes_tx_data;
  logic        serdes_tx_data_valid;
  logic [1:0]  serdes_tx_hdr;
  logic        serdes_tx_hdr_valid;

  // ---- SerDes RX hacia el DUT ------------------------------------------------
  logic [63:0] serdes_rx_data;
  logic        serdes_rx_data_valid;
  logic [1:0]  serdes_rx_hdr;
  logic        serdes_rx_hdr_valid;
  logic        serdes_rx_bitslip;
  logic        serdes_rx_reset_req;

  // ---- Gen2 (bloques 66b independientes) -------------------------------------
  logic [63:0] gen2_data;
  logic [1:0]  gen2_hdr;
  logic        gen2_valid;
  logic [31:0] gen2_blocks_sent;

  // ---- Mux de fuente del PMA -------------------------------------------------
  logic [63:0] src_data;
  logic [1:0]  src_hdr;
  logic        src_data_valid;
  logic        src_hdr_valid;

  // ---- Estado del DUT --------------------------------------------------------
  logic        rx_block_lock;
  logic        rx_bad_block;
  logic [6:0]  rx_error_count;
  logic        rx_sequence_error;
  logic        rx_high_ber;
  logic        rx_status;
  logic        tx_bad_block;

  // ---- PMA -------------------------------------------------------------------
  logic [6:0]  pma_slip_count;
  logic [6:0]  pma_skew_eff;

  // ---- Checker 1: PCS TX -----------------------------------------------------
  logic [31:0] c1_blocks_seen, c1_blocks_checked, c1_hdr_errors, c1_mismatch_errors;
  logic [31:0] c1_unmatched_blocks, c1_stim_illegal, c1_zero_rec_errors, c1_zero_rec_blocks;
  logic        c1_aligned, c1_all_ok;

  // ---- Checker 2: XGMII RX ---------------------------------------------------
  logic        c2_in_frame;
  logic [31:0] c2_frame_count, c2_payload_byte_count, c2_agent_error_count;
  logic        c2_prbs_locked, c2_frame_bad, c2_full_error, c2_partial_error;

  // ---- Monitor del Gen1 (para el caso agent) ---------------------------------
  logic        m1_in_frame;
  logic [31:0] m1_frame_count, m1_payload_byte_count, m1_agent_error_count;
  logic        m1_prbs_locked, m1_frame_bad, m1_full_error, m1_partial_error;

  // ---- Checker 3: block lock ------------------------------------------------
  logic [31:0] c3_valid_hdr_count, c3_invalid_hdr_count;
  logic [31:0] c3_lock_acquisitions, c3_lock_losses, c3_lock_criteria_errors;
  logic [31:0] c3_bitslip_pulses, c3_bitslip_timing_errors;
  logic [31:0] c3_bitslip_while_locked, c3_reset_req_pulses;
  logic [6:0]  c3_min_low_gap;
  logic        c3_all_ok;

  // ---- Legalidad XGMII -------------------------------------------------------
  logic        leg_in_frame;
  logic [31:0] leg_errors, leg_frames_started, leg_frames_terminated;

  // ---------------------------------------------------------------------------
  // Generador 1: XGMII TX
  // ---------------------------------------------------------------------------
  xgmii_tx_agent #(
    .DATA_W(64),
    .CTRL_W(8)
  ) gen1 (
    .clk           (clk),
    .rst           (tx_rst),
    .xgmii_txd     (xgmii_txd),
    .xgmii_txc     (xgmii_txc),
    .xgmii_tx_valid(xgmii_tx_valid)
  );

  // ---------------------------------------------------------------------------
  // Generador 2: bloques 66b
  // ---------------------------------------------------------------------------
  pcs_block_gen #(
    .DATA_W            (64),
    .HDR_W             (2),
    .SCRAMBLER_DISABLE (1'b0)
  ) gen2 (
    .clk        (clk),
    .rst        (tx_rst),
    .blk_data   (gen2_data),
    .blk_hdr    (gen2_hdr),
    .blk_valid  (gen2_valid),
    .blocks_sent(gen2_blocks_sent)
  );

  // ---------------------------------------------------------------------------
  // Mux de fuente RX: 0 = Gen2, 1 = DUT TX (loopback)
  // ---------------------------------------------------------------------------
  assign src_data       = rx_src_sel ? serdes_tx_data       : gen2_data;
  assign src_hdr        = rx_src_sel ? serdes_tx_hdr        : gen2_hdr;
  assign src_data_valid = rx_src_sel ? serdes_tx_data_valid : gen2_valid;
  assign src_hdr_valid  = rx_src_sel ? serdes_tx_hdr_valid  : gen2_valid;

  // ---------------------------------------------------------------------------
  // Canal PMA
  // ---------------------------------------------------------------------------
  pcs_pma_channel #(
    .DATA_W  (64),
    .HDR_W   (2),
    .SKEW_MAX(65)
  ) pma (
    .clk                 (clk),
    .rst                 (tx_rst),
    .rx_rst              (rx_rst),
    .tx_data             (src_data),
    .tx_hdr              (src_hdr),
    .tx_data_valid       (src_data_valid),
    .tx_hdr_valid        (src_hdr_valid),
    .skew                (skew),
    .serdes_rx_bitslip   (serdes_rx_bitslip),
    .serdes_rx_reset_req (serdes_rx_reset_req),
    .rx_data             (serdes_rx_data),
    .rx_hdr              (serdes_rx_hdr),
    .rx_data_valid       (serdes_rx_data_valid),
    .rx_hdr_valid        (serdes_rx_hdr_valid),
    .slip_count          (pma_slip_count),
    .skew_eff            (pma_skew_eff)
  );

  // ---------------------------------------------------------------------------
  // DUT completo (TX + RX)
  // ---------------------------------------------------------------------------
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
    .rx_rst                 (rx_rst),
    .tx_clk                 (clk),
    .tx_rst                 (tx_rst),
    .xgmii_txd              (xgmii_txd),
    .xgmii_txc              (xgmii_txc),
    .xgmii_tx_valid         (xgmii_tx_valid),
    .xgmii_rxd              (xgmii_rxd),
    .xgmii_rxc              (xgmii_rxc),
    .xgmii_rx_valid         (xgmii_rx_valid),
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

  wire serdes_tx_valid = serdes_tx_data_valid & serdes_tx_hdr_valid;

  // ---------------------------------------------------------------------------
  // Checker 1: PCS TX
  // ---------------------------------------------------------------------------
  pcs_tx_checker #(
    .SYNC_DATA     (2'b10),
    .SYNC_CTRL     (2'b01),
    .DEBUG_FIRST_N (0)
  ) chk1 (
    .clk             (clk),
    .rst             (tx_rst),
    .enable          (c1_enable),
    .expect_errors   (1'b0),
    .xgmii_txd       (xgmii_txd),
    .xgmii_txc       (xgmii_txc),
    .xgmii_tx_valid  (xgmii_tx_valid),
    .serdes_tx_data  (serdes_tx_data),
    .serdes_tx_hdr   (serdes_tx_hdr),
    .serdes_tx_valid (serdes_tx_valid),
    .blocks_seen     (c1_blocks_seen),
    .blocks_checked  (c1_blocks_checked),
    .hdr_errors      (c1_hdr_errors),
    .mismatch_errors (c1_mismatch_errors),
    .unmatched_blocks(c1_unmatched_blocks),
    .stim_illegal    (c1_stim_illegal),
    .zero_rec_errors (c1_zero_rec_errors),
    .zero_rec_blocks (c1_zero_rec_blocks),
    .aligned         (c1_aligned),
    .all_ok          (c1_all_ok)
  );

  // ---------------------------------------------------------------------------
  // Checker 2: XGMII RX del DUT
  // ---------------------------------------------------------------------------
  xgmii_rx_agent #(
    .DATA_W(64),
    .CTRL_W(8)
  ) chk2 (
    .clk                      (clk),
    .rst                      (rx_rst | checker_rst),
    .xgmii_rxd                (xgmii_rxd),
    .xgmii_rxc                (xgmii_rxc),
    .in_frame                 (c2_in_frame),
    .frame_count              (c2_frame_count),
    .payload_byte_count       (c2_payload_byte_count),
    .prbs_locked              (c2_prbs_locked),
    .frame_bad                (c2_frame_bad),
    .error_count              (c2_agent_error_count),
    .full_rx_error_detected   (c2_full_error),
    .partial_rx_error_detected(c2_partial_error),
    .clear_errors             (clear_errors)
  );

  // ---------------------------------------------------------------------------
  // Monitor del Gen1 (caso agent)
  // ---------------------------------------------------------------------------
  xgmii_rx_agent #(
    .DATA_W(64),
    .CTRL_W(8)
  ) mon_gen1 (
    .clk                      (clk),
    .rst                      (tx_rst | checker_rst),
    .xgmii_rxd                (xgmii_txd),
    .xgmii_rxc                (xgmii_txc),
    .in_frame                 (m1_in_frame),
    .frame_count              (m1_frame_count),
    .payload_byte_count       (m1_payload_byte_count),
    .prbs_locked              (m1_prbs_locked),
    .frame_bad                (m1_frame_bad),
    .error_count              (m1_agent_error_count),
    .full_rx_error_detected   (m1_full_error),
    .partial_rx_error_detected(m1_partial_error),
    .clear_errors             (clear_errors)
  );

  // ---------------------------------------------------------------------------
  // Checker 3: block lock y bitslip
  // ---------------------------------------------------------------------------
  pcs_block_lock_checker #(
    .HIGH_CYCLES(2),   // el frame_sync de Taxi deja el bitslip HIGH+1 ciclos
    .LOW_CYCLES (7)
  ) chk3 (
    .clk                     (clk),
    .rst                     (rx_rst),
    .clear_errors            (clear_errors),
    .serdes_rx_hdr           (serdes_rx_hdr),
    .serdes_rx_hdr_valid     (serdes_rx_hdr_valid),
    .serdes_rx_bitslip       (serdes_rx_bitslip),
    .serdes_rx_reset_req     (serdes_rx_reset_req),
    .rx_block_lock           (rx_block_lock),
    .valid_hdr_count         (c3_valid_hdr_count),
    .invalid_hdr_count       (c3_invalid_hdr_count),
    .lock_acquisitions       (c3_lock_acquisitions),
    .lock_losses             (c3_lock_losses),
    .lock_criteria_errors    (c3_lock_criteria_errors),
    .bitslip_pulses          (c3_bitslip_pulses),
    .bitslip_timing_errors   (c3_bitslip_timing_errors),
    .bitslip_while_locked    (c3_bitslip_while_locked),
    .reset_req_pulses        (c3_reset_req_pulses),
    .min_low_gap             (c3_min_low_gap),
    .all_ok                  (c3_all_ok)
  );

  // ---------------------------------------------------------------------------
  // Legalidad XGMII (Clause 46) sobre el estimulo de Gen1
  // ---------------------------------------------------------------------------
  xgmii_legality_checker #(
    .PRINT_FIRST_N(0)
  ) legal (
    .clk              (clk),
    .rst              (tx_rst),
    .enable           (legal_en),
    .xgmii_txd        (xgmii_txd),
    .xgmii_txc        (xgmii_txc),
    .in_frame         (leg_in_frame),
    .errors           (leg_errors),
    .frames_started   (leg_frames_started),
    .frames_terminated(leg_frames_terminated)
  );

  // ---------------------------------------------------------------------------
  // Contador de tx_bad_block
  // ---------------------------------------------------------------------------
  int unsigned tx_bad_blocks = 0;
  always @(posedge clk) begin
    if (tx_rst) tx_bad_blocks <= 0;
    else if (tx_bad_block) tx_bad_blocks <= tx_bad_blocks + 1;
  end

  // ---------------------------------------------------------------------------
  // Contabilidad y helpers
  // ---------------------------------------------------------------------------
  int          errors = 0;
  string       case_name = "all";

  task automatic fail(input string msg);
    $display("[FULL] ERROR: %s", msg);
    errors++;
  endtask

  task automatic wait_cycles(input int n);
    repeat (n) @(posedge clk);
  endtask

  // Reset comun. start_rx=0 deja el DUT RX en reset (casos agent/tx).
  // use_loopback elige la fuente del PMA antes de liberar rx_rst.
  task automatic reset_bench(input bit start_rx, input bit use_loopback);
    tx_rst       = 1'b1;
    rx_rst       = 1'b1;
    checker_rst  = 1'b1;
    clear_errors = 1'b0;
    legal_en     = 1'b0;
    c1_enable    = 1'b0;
    rx_src_sel   = use_loopback;
    skew         = 7'd0;

    gen1.init();
    gen2.init();
    wait_cycles(4);

    // Primero TX/gen: llena la ventana del PMA con bloques reales.
    tx_rst = 1'b0;
    wait_cycles(30);

    // Despues RX: arranca con la ventana ya primada.
    if (start_rx) begin
      rx_rst = 1'b0;
      wait_cycles(4);
    end

    checker_rst = 1'b0;
    wait_cycles(4);
  endtask

  // Reset solo de los checkers XGMII (no toca el DUT ni el PMA).
  task automatic reset_rx_checkers();
    checker_rst = 1'b1;
    wait_cycles(2);
    checker_rst = 1'b0;
    wait_cycles(2);
    clear_errors = 1'b1;
    wait_cycles(1);
    clear_errors = 1'b0;
    wait_cycles(2);
  endtask

  task automatic wait_lock(input int timeout);
    int n = 0;
    while (rx_block_lock !== 1'b1 && n < timeout) begin
      @(posedge clk);
      n++;
    end
    if (rx_block_lock !== 1'b1)
      fail($sformatf("sin block lock tras %0d ciclos", n));
  endtask

  task automatic send_frame(input int nbytes, input bit loopback);
    if (loopback) begin
      gen1.push_prbs_frame(nbytes, 0, 1'b1);
      gen1.wait_done();
    end else begin
      gen2.push_prbs_frame(nbytes, 0, 1'b1);
      gen2.wait_done();
    end
  endtask

  task automatic wait_rx_frame(input int nbytes, input int fc0, input int pb0);
    int n = 0;
    while ((c2_frame_count == fc0 || c2_in_frame) && n < 8000) begin
      @(posedge clk);
      n++;
    end

    if (c2_frame_count != fc0 + 1)
      fail($sformatf("frame_count=%0d esperado=%0d (timeout=%0d)",
                     c2_frame_count, fc0 + 1, n));
    if ((c2_payload_byte_count - pb0) != nbytes)
      fail($sformatf("payload bytes=%0d esperado=%0d",
                     c2_payload_byte_count - pb0, nbytes));
    if (c2_frame_bad !== 1'b0) fail("frame_bad=1");
    if (c2_agent_error_count != 0)
      fail($sformatf("agent_error_count=%0d", c2_agent_error_count));
    if (c2_prbs_locked !== 1'b1) fail("PRBS no lockeo");
    if (c2_in_frame !== 1'b0) fail("quedo in_frame=1");
    if (rx_bad_block !== 1'b0) fail("rx_bad_block=1");
    if (rx_sequence_error !== 1'b0) fail("rx_sequence_error=1");
  endtask

  task automatic check_lock_stable(input int loss0, input string label);
    if ((c3_lock_losses - loss0) != 0)
      fail($sformatf("%s: perdida de lock (%0d)", label, c3_lock_losses - loss0));
    if (rx_block_lock !== 1'b1)
      fail($sformatf("%s: rx_block_lock=%b", label, rx_block_lock));
  endtask

  // ---------------------------------------------------------------------------
  // Caso agent: Gen1 -> monitor + legalidad
  // ---------------------------------------------------------------------------
  task automatic case_agent();
    int sent_frames = 0;
    int sent_bytes  = 0;

    $display("[FULL] ===== caso agent =====");
    reset_bench(1'b0, 1'b0);
    legal_en = 1'b1;
    wait_cycles(4);

    gen1.push_idles(8);
    gen1.push_prbs_frame(64, 0, 1'b1); sent_frames++; sent_bytes += 64;
    gen1.push_idles(4);
    gen1.push_prbs_frame(64, 4, 1'b1); sent_frames++; sent_bytes += 64;
    gen1.push_idles(4);

    // sweep de /T/ en lane 0 (start 0, longitudes 7..14)
    for (int n = 7; n <= 14; n++) begin
      gen1.push_prbs_frame(n, 0, 1'b1); sent_frames++; sent_bytes += n;
      gen1.push_idles(2);
    end
    // sweep de /T/ en lane 0 (start 4, longitudes 3..10)
    for (int n = 3; n <= 10; n++) begin
      gen1.push_prbs_frame(n, 4, 1'b1); sent_frames++; sent_bytes += n;
      gen1.push_idles(2);
    end

    // back-to-back sin idles
    gen1.push_prbs_frame(64, 0, 1'b1); sent_frames++; sent_bytes += 64;
    gen1.push_prbs_frame(63, 0, 1'b1); sent_frames++; sent_bytes += 63;

    gen1.push_idles(40);
    gen1.push_prbs_frame(32, 4, 1'b1); sent_frames++; sent_bytes += 32;
    gen1.push_idles(32);
    gen1.wait_done();
    wait_cycles(20);

    if (m1_frame_count != sent_frames)
      fail($sformatf("agent: tramas enviadas=%0d recibidas=%0d",
                     sent_frames, m1_frame_count));
    if (m1_payload_byte_count != sent_bytes)
      fail($sformatf("agent: bytes enviados=%0d recibidos=%0d",
                     sent_bytes, m1_payload_byte_count));
    if (m1_agent_error_count != 0)
      fail($sformatf("agent: error_count=%0d", m1_agent_error_count));
    if (m1_frame_bad !== 1'b0) fail("agent: frame_bad=1");
    if (m1_prbs_locked !== 1'b1) fail("agent: PRBS no lockeo");
    if (m1_in_frame !== 1'b0) fail("agent: monitor quedo in_frame=1");
    if (m1_full_error !== 1'b0 || m1_partial_error !== 1'b0)
      fail("agent: /E/ en el flujo");
    if (leg_errors != 0)
      fail($sformatf("agent: legalidad XGMII con %0d error(es)", leg_errors));
    if (leg_frames_started != sent_frames)
      fail($sformatf("agent: legalidad vio %0d inicios, esperados %0d",
                     leg_frames_started, sent_frames));
    if (leg_frames_terminated != sent_frames)
      fail($sformatf("agent: legalidad vio %0d terminaciones, esperadas %0d",
                     leg_frames_terminated, sent_frames));
    if (leg_in_frame !== 1'b0) fail("agent: legalidad quedo in_frame=1");

    $display("[FULL] agent: tramas=%0d bytes=%0d leg_errors=%0d",
             m1_frame_count, m1_payload_byte_count, leg_errors);
  endtask

  // ---------------------------------------------------------------------------
  // Caso tx: Gen1 -> DUT TX -> Checker 1
  // ---------------------------------------------------------------------------
  task automatic case_tx();
    $display("[FULL] ===== caso tx =====");
    reset_bench(1'b0, 1'b0);
    c1_enable = 1'b1;
    wait_cycles(4);

    gen1.push_idles(8);
    gen1.push_prbs_frame(64, 0, 1'b1);
    gen1.push_idles(4);
    gen1.push_prbs_frame(64, 4, 1'b1);
    gen1.push_idles(4);
    gen1.push_prbs_frame(300, 0, 1'b1);
    gen1.push_idles(4);
    gen1.push_prbs_frame(7, 0, 1'b1);
    gen1.push_idles(32);
    gen1.wait_done();
    wait_cycles(20);

    if (c1_aligned !== 1'b1) fail("tx: Checker 1 no quedo alineado");
    if (c1_blocks_checked == 0) fail("tx: Checker 1 no comparo ningun bloque");
    if (c1_mismatch_errors != 0)
      fail($sformatf("tx: mismatch_errors=%0d", c1_mismatch_errors));
    if (c1_hdr_errors != 0)
      fail($sformatf("tx: hdr_errors=%0d", c1_hdr_errors));
    if (c1_unmatched_blocks != 0)
      fail($sformatf("tx: unmatched_blocks=%0d", c1_unmatched_blocks));
    if (c1_stim_illegal != 0)
      fail($sformatf("tx: stim_illegal=%0d", c1_stim_illegal));
    if (c1_zero_rec_errors != 0)
      fail($sformatf("tx: zero_rec_errors=%0d", c1_zero_rec_errors));
    if (tx_bad_blocks != 0)
      fail($sformatf("tx: tx_bad_block se activo %0d vez/veces", tx_bad_blocks));

    $display("[FULL] tx: checked=%0d mismatch=%0d hdr=%0d",
             c1_blocks_checked, c1_mismatch_errors, c1_hdr_errors);
  endtask

  // ---------------------------------------------------------------------------
  // Caso rx_gen2: Gen2 -> PMA -> DUT RX
  // ---------------------------------------------------------------------------
  task automatic case_rx_gen2();
    int fc0, pb0, loss0;

    $display("[FULL] ===== caso rx_gen2 =====");
    reset_bench(1'b1, 1'b0);
    wait_lock(8000);
    if (rx_block_lock !== 1'b1) begin
      $display("[FULL] rx_gen2: sin lock, se omite la trama");
      return;
    end

    reset_rx_checkers();
    fc0   = c2_frame_count;
    pb0   = c2_payload_byte_count;
    loss0 = c3_lock_losses;

    send_frame(100, 1'b0);
    wait_rx_frame(100, fc0, pb0);
    check_lock_stable(loss0, "rx_gen2");

    $display("[FULL] rx_gen2: lock=1 slip=%0d skew_eff=%0d",
             pma_slip_count, pma_skew_eff);
  endtask

  // ---------------------------------------------------------------------------
  // Caso rx_loopback: Gen1 -> DUT TX -> PMA -> DUT RX
  // ---------------------------------------------------------------------------
  task automatic case_rx_loopback();
    int fc0, pb0, loss0;

    $display("[FULL] ===== caso rx_loopback =====");
    reset_bench(1'b1, 1'b1);
    wait_lock(8000);
    if (rx_block_lock !== 1'b1) begin
      $display("[FULL] rx_loopback: sin lock, se omite la trama");
      return;
    end

    reset_rx_checkers();
    fc0   = c2_frame_count;
    pb0   = c2_payload_byte_count;
    loss0 = c3_lock_losses;

    send_frame(100, 1'b1);
    wait_rx_frame(100, fc0, pb0);
    check_lock_stable(loss0, "rx_loopback");

    $display("[FULL] rx_loopback: lock=1 slip=%0d skew_eff=%0d",
             pma_slip_count, pma_skew_eff);
  endtask

  // ---------------------------------------------------------------------------
  // Caso long_frame: trama larga con lock estable (cobertura de M06)
  // ---------------------------------------------------------------------------
  task automatic case_long_frame();
    int fc0, pb0, loss0;

    $display("[FULL] ===== caso long_frame =====");
    reset_bench(1'b1, 1'b0);
    wait_lock(8000);
    if (rx_block_lock !== 1'b1) begin
      $display("[FULL] long_frame: sin lock, se omite la trama");
      return;
    end

    reset_rx_checkers();
    fc0   = c2_frame_count;
    pb0   = c2_payload_byte_count;
    loss0 = c3_lock_losses;

    send_frame(300, 1'b0);
    wait_rx_frame(300, fc0, pb0);
    check_lock_stable(loss0, "long_frame");

    $display("[FULL] long_frame: 300 bytes, lock estable");
  endtask

  // ---------------------------------------------------------------------------
  // Main
  // ---------------------------------------------------------------------------
  initial begin
    if (!$value$plusargs("CASE=%s", case_name))
      case_name = "all";

    $display("[FULL] DUT=taxi_eth_phy_10g  caso=%s", case_name);

    if (case_name == "all" || case_name == "agent")        case_agent();
    if (case_name == "all" || case_name == "tx")           case_tx();
    if (case_name == "all" || case_name == "rx_gen2")      case_rx_gen2();
    if (case_name == "all" || case_name == "rx_loopback")  case_rx_loopback();
    if (case_name == "all" || case_name == "long_frame")   case_long_frame();

    if (case_name != "all" && case_name != "agent" && case_name != "tx" &&
        case_name != "rx_gen2" && case_name != "rx_loopback" &&
        case_name != "long_frame") begin
      $display("[FULL] ERROR: caso desconocido: %s", case_name);
      errors++;
    end

    $display("[FULL] errores=%0d", errors);
    $display("[FULL] RESULTADO: %s", (errors == 0) ? "PASS" : "FAIL");
    $finish;
  end

  // ---------------------------------------------------------------------------
  // Watchdog
  // ---------------------------------------------------------------------------
  initial begin
    #(WATCHDOG_TIMEOUT);
    $display("[FULL] ERROR: timeout de simulacion");
    $display("[FULL] RESULTADO: FAIL");
    $finish;
  end

endmodule

`default_nettype wire
