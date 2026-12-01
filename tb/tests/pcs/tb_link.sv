// --------------------- tb_link.sv ---------------------
// Top unico del test plan de PCS con DOS instancias separadas del DUT.
//
//   Gen1 (XGMII) ──► DUT_TX ──serdes_tx──┬──► Checker 1
//                                        │
//                                        ▼
//                                   mux de fuente
//                          (DUT_TX loopback | Gen2)
//                                        │
//                                        ▼
//                                   PMA channel
//                                  (skew/bitslip)
//                                        │
//                                        ▼
//                                 DUT_RX ──XGMII──► Checker 2
//                                                └──► Checker 3
//
// Gen1 arma tramas XGMII (casos TX y loopback). Gen2 arma bloques 66b
// independientes (casos RX negativos y de secuencia).
//
// Los 20 casos del "Test Plan - Ethernet - PCS" viven en testcases/*.svh y se
// invocan desde aca con +CASE=<nombre>. Cada caso se ejecuta sobre el mismo
// modulo, sin recompilar.
//
// Plusargs:
//   +CASE=<TCxx|nombre>   ejecuta un caso (default: all)
//   +LIST                 imprime el catalogo y termina
//   +FULL_SWEEP           TC20 barre los 66 offsets de skew (0..65)
//   +XGMII_TX_TRACE       traza palabra por palabra del agente
//
// Nota sobre los negativos RX: el DUT_RX se elabora con SCRAMBLER_DISABLE=0.
// Gen2 inyecta los bloques con raw=0, de modo que los scramblea y el RX los
// descramblea al valor que queremos provocar (BT reservado, C/O code invalido).
// Asi no hace falta una segunda instancia del RX ni una segunda elaboracion.
// ---------------------
`timescale 1ns / 1ps
`default_nettype none

module tb_link;
  import eth_phy_10g_tb_pkg::*;

  // Se importan solo los nombres de pcs_ref_pkg que no colisionan con
  // eth_phy_10g_tb_pkg (BT_CTRL, SYNC_DATA y SYNC_CTRL ya vienen del paquete
  // de TB y valen lo mismo).
  import pcs_ref_pkg::xgmii_w_t;
  import pcs_ref_pkg::pcs_blk_t;
  import pcs_ref_pkg::encode_word;
  import pcs_ref_pkg::X_IDLE;
  import pcs_ref_pkg::X_START;
  import pcs_ref_pkg::X_SEQ;
  import pcs_ref_pkg::BT_S0;
  import pcs_ref_pkg::BT_C4_S4;
  import pcs_ref_pkg::BT_O0_C4;
  import pcs_ref_pkg::BT_O0_O4;
  import pcs_ref_pkg::BT_C4_O4;
  import pcs_ref_pkg::BT_T;

  localparam int CLK_HALF_NS = 5;      // 100 MHz
  parameter  time WATCHDOG_TIMEOUT = 20ms;

  // ---- reloj / resets / control ---------------------------------------------
  logic clk = 1'b0;
  always #(CLK_HALF_NS) clk = ~clk;

  logic tx_rst       = 1'b1;
  logic rx_rst       = 1'b1;
  logic checker_rst  = 1'b1;
  logic clear_errors = 1'b0;
  logic stick_clr    = 1'b0;
  logic rx_src_sel   = 1'b0;   // 0 = Gen2, 1 = DUT_TX (loopback)
  logic [6:0] skew   = 7'd0;

  logic c1_enable    = 1'b0;
  logic expect_errors = 1'b0;
  logic legal_en     = 1'b0;

  // ---- XGMII de Gen1 ---------------------------------------------------------
  logic [63:0] xgmii_txd;
  logic [7:0]  xgmii_txc;
  logic        xgmii_tx_valid;

  // ---- XGMII del DUT_RX ------------------------------------------------------
  logic [63:0] xgmii_rxd;
  logic [7:0]  xgmii_rxc;
  logic        xgmii_rx_valid;

  // ---- SerDes del DUT_TX -----------------------------------------------------
  logic [63:0] serdes_tx_data;
  logic        serdes_tx_data_valid;
  logic [1:0]  serdes_tx_hdr;
  logic        serdes_tx_hdr_valid;

  // ---- SerDes hacia el DUT_RX ------------------------------------------------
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

  // ---- Mux de fuente del PMA ------------------------------------------------
  logic [63:0] src_data;
  logic [1:0]  src_hdr;
  logic        src_data_valid;
  logic        src_hdr_valid;

  // ---- Estado del DUT_TX / DUT_RX -------------------------------------------
  logic        tx_bad_block;

  logic        rx_block_lock;
  logic        rx_bad_block;
  logic [6:0]  rx_error_count;
  logic        rx_sequence_error;
  logic        rx_high_ber;
  logic        rx_status;

  logic [6:0]  pma_slip_count;
  logic [6:0]  pma_skew_eff;

  // ---- Checker 1: PCS TX -----------------------------------------------------
  logic [31:0] c1_blocks_seen, c1_blocks_checked, c1_hdr_errors, c1_mismatch_errors;
  logic [31:0] c1_unmatched_blocks, c1_stim_illegal, c1_zero_rec_errors, c1_zero_rec_blocks;
  logic [31:0] c1_error_blocks_checked, c1_error_mismatch;
  logic        c1_aligned, c1_all_ok;

  // ---- Checker 2: XGMII RX ---------------------------------------------------
  logic        c2_in_frame;
  logic [31:0] c2_frame_count, c2_payload_byte_count, c2_agent_error_count;
  logic        c2_prbs_locked, c2_frame_bad, c2_full_error, c2_partial_error;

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
  // DUT_TX: instancia independiente del PCS TX
  // ---------------------------------------------------------------------------
  taxi_eth_phy_10g_tx #(
    .DATA_W            (64),
    .CTRL_W            (8),
    .HDR_W             (2),
    .GBX_IF_EN         (1'b0),
    .BIT_REVERSE       (1'b0),
    .SCRAMBLER_DISABLE (1'b0),
    .PRBS31_EN         (1'b0),
    .SERDES_PIPELINE   (0)
  ) dut_tx (
    .clk                    (clk),
    .rst                    (tx_rst),
    .xgmii_txd              (xgmii_txd),
    .xgmii_txc              (xgmii_txc),
    .xgmii_tx_valid         (xgmii_tx_valid),
    .tx_gbx_req_sync        (),
    .tx_gbx_req_stall       (),
    .tx_gbx_sync            (1'b0),
    .serdes_tx_data         (serdes_tx_data),
    .serdes_tx_data_valid   (serdes_tx_data_valid),
    .serdes_tx_hdr          (serdes_tx_hdr),
    .serdes_tx_hdr_valid    (serdes_tx_hdr_valid),
    .serdes_tx_gbx_req_sync (1'b0),
    .serdes_tx_gbx_req_stall(1'b0),
    .serdes_tx_gbx_sync     (),
    .tx_bad_block           (tx_bad_block),
    .cfg_tx_prbs31_enable   (1'b0)
  );

  // ---------------------------------------------------------------------------
  // DUT_RX: instancia independiente del PCS RX
  // ---------------------------------------------------------------------------
  taxi_eth_phy_10g_rx #(
    .DATA_W             (64),
    .CTRL_W             (8),
    .HDR_W              (2),
    .GBX_IF_EN          (1'b0),
    .BIT_REVERSE        (1'b0),
    .SCRAMBLER_DISABLE  (1'b0),
    .PRBS31_EN          (1'b0),
    .SERDES_PIPELINE    (0),
    .BITSLIP_HIGH_CYCLES(1),
    .BITSLIP_LOW_CYCLES (7),
    .COUNT_125US        (512.0)
  ) dut_rx (
    .clk                    (clk),
    .rst                    (rx_rst),
    .xgmii_rxd              (xgmii_rxd),
    .xgmii_rxc              (xgmii_rxc),
    .xgmii_rx_valid         (xgmii_rx_valid),
    .rx_gbx_sync            (),
    .serdes_rx_data         (serdes_rx_data),
    .serdes_rx_data_valid   (serdes_rx_data_valid),
    .serdes_rx_hdr          (serdes_rx_hdr),
    .serdes_rx_hdr_valid    (serdes_rx_hdr_valid),
    .serdes_rx_gbx_sync     (1'b0),
    .serdes_rx_bitslip      (serdes_rx_bitslip),
    .serdes_rx_reset_req    (serdes_rx_reset_req),
    .rx_error_count         (rx_error_count),
    .rx_bad_block           (rx_bad_block),
    .rx_sequence_error      (rx_sequence_error),
    .rx_block_lock          (rx_block_lock),
    .rx_high_ber            (rx_high_ber),
    .rx_status              (rx_status),
    .cfg_rx_prbs31_enable   (1'b0)
  );

  // ---------------------------------------------------------------------------
  // Mux de fuente RX: 0 = Gen2, 1 = DUT_TX (loopback)
  // ---------------------------------------------------------------------------
  assign src_data       = rx_src_sel ? serdes_tx_data       : gen2_data;
  assign src_hdr        = rx_src_sel ? serdes_tx_hdr        : gen2_hdr;
  assign src_data_valid = rx_src_sel ? serdes_tx_data_valid : gen2_valid;
  assign src_hdr_valid  = rx_src_sel ? serdes_tx_hdr_valid  : gen2_valid;

  // ---------------------------------------------------------------------------
  // Canal PMA entre la fuente y el DUT_RX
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
    .expect_errors   (expect_errors),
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
    .error_blocks_checked(c1_error_blocks_checked),
    .error_mismatch  (c1_error_mismatch),
    .aligned         (c1_aligned),
    .all_ok          (c1_all_ok)
  );

  // ---------------------------------------------------------------------------
  // Checker 2: XGMII RX del DUT_RX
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
  // Checker 3: block lock y bitslip del DUT_RX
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
  // Contador de tx_bad_block y monitores sticky del RX
  // ---------------------------------------------------------------------------
  int unsigned tx_bad_blocks = 0;
  always @(posedge clk) begin
    if (tx_rst) tx_bad_blocks <= 0;
    else if (tx_bad_block) tx_bad_blocks <= tx_bad_blocks + 1;
  end

  logic pcs_bad_seen;
  logic pcs_seq_seen;
  logic lock_lost_seen;

  always_ff @(posedge clk) begin
    if (stick_clr) begin
      pcs_bad_seen  <= 1'b0;
      pcs_seq_seen  <= 1'b0;
      lock_lost_seen <= 1'b0;
    end else begin
      if (rx_bad_block)      pcs_bad_seen  <= 1'b1;
      if (rx_sequence_error) pcs_seq_seen  <= 1'b1;
      if (!rx_block_lock)    lock_lost_seen <= 1'b1;
    end
  end

  // ---------------------------------------------------------------------------
  // Contabilidad y helpers del banco
  // ---------------------------------------------------------------------------
  int    errors = 0;
  int    sent_frames = 0;
  string case_name = "all";

  task automatic fail(input string msg);
    $display("[TESTPLAN] ERROR: %s", msg);
    errors++;
  endtask

  task automatic wait_cycles(input int n);
    repeat (n) @(posedge clk);
  endtask

  // Reset comun del banco.
  //   start_rx=0 -> el DUT_RX queda en reset (casos TX).
  //   use_loopback=1 -> el PMA toma la salida del DUT_TX; 0 -> toma Gen2.
  // El TX/Gen se liberan primero para que la ventana del PMA tenga bloques
  // reales cuando arranca el RX.
  task automatic reset_bench(input bit start_rx, input bit use_loopback);
    tx_rst        = 1'b1;
    rx_rst        = 1'b1;
    checker_rst   = 1'b1;
    clear_errors  = 1'b0;
    stick_clr     = 1'b0;
    c1_enable     = 1'b0;
    expect_errors = 1'b0;
    legal_en      = 1'b0;
    rx_src_sel    = use_loopback;
    skew          = 7'd0;

    gen1.init();
    gen2.init();
    wait_cycles(4);

    tx_rst = 1'b0;
    wait_cycles(30);

    if (start_rx) begin
      rx_rst = 1'b0;
      wait_cycles(4);
    end

    checker_rst = 1'b0;
    wait_cycles(4);
  endtask

  // Reset solo de los checkers XGMII (no toca los DUT ni el PMA).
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

  // Limpia los eventos sticky del DUT_RX (bad block, sequence error, lock).
  task automatic rx_clear_stickies();
    stick_clr = 1'b1;
    wait_cycles(1);
    stick_clr = 1'b0;
    wait_cycles(1);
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

  task automatic send_frame(input int nbytes);
    gen1.push_prbs_frame(nbytes, 0, 1'b1);
    gen1.wait_done();
    sent_frames++;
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

  // Envia una trama y verifica simultaneamente TX (Checker 1) y RX
  // (Checker 2) sobre el mismo enlace. Checker 3 vigila el lock.
  task automatic run_frame(input int nbytes, input string label);
    int fc0, pb0, loss0;
    int c1_bc0, c1_mm0, c1_hd0, c1_um0, c1_si0, tb0;

    fc0   = c2_frame_count;
    pb0   = c2_payload_byte_count;
    loss0 = c3_lock_losses;

    c1_bc0 = c1_blocks_checked;
    c1_mm0 = c1_mismatch_errors;
    c1_hd0 = c1_hdr_errors;
    c1_um0 = c1_unmatched_blocks;
    c1_si0 = c1_stim_illegal;
    tb0    = tx_bad_blocks;

    send_frame(nbytes);
    wait_rx_frame(nbytes, fc0, pb0);

    // ---- Checker 1 (TX) ----
    if (c1_aligned !== 1'b1) fail({label, ": Checker 1 no quedo alineado"});
    if (c1_blocks_checked <= c1_bc0)
      fail({label, ": Checker 1 no comparo ningun bloque"});
    if (c1_mismatch_errors != c1_mm0)
      fail($sformatf("%s: Checker 1 mismatch_errors=%0d", label, c1_mismatch_errors - c1_mm0));
    if (c1_hdr_errors != c1_hd0)
      fail($sformatf("%s: Checker 1 hdr_errors=%0d", label, c1_hdr_errors - c1_hd0));
    if (c1_unmatched_blocks != c1_um0)
      fail($sformatf("%s: Checker 1 unmatched_blocks=%0d", label, c1_unmatched_blocks - c1_um0));
    if (c1_stim_illegal != c1_si0)
      fail($sformatf("%s: Checker 1 stim_illegal=%0d", label, c1_stim_illegal - c1_si0));
    if (tx_bad_blocks != tb0)
      fail($sformatf("%s: tx_bad_block se activo %0d vez/veces", label, tx_bad_blocks - tb0));

    // ---- Checker 3 (lock) ----
    if ((c3_lock_losses - loss0) != 0)
      fail($sformatf("%s: perdida de lock (%0d)", label, c3_lock_losses - loss0));
    if (c3_lock_criteria_errors != 0)
      fail($sformatf("%s: criterio de lock violado (%0d)", label, c3_lock_criteria_errors));
    if (c3_bitslip_timing_errors != 0)
      fail($sformatf("%s: timing de bitslip (%0d)", label, c3_bitslip_timing_errors));
    if (c3_bitslip_while_locked != 0)
      fail($sformatf("%s: bitslip con lock activo (%0d)", label, c3_bitslip_while_locked));
    if (c3_lock_acquisitions == 0)
      fail({label, ": Checker 3 no vio la adquisicion de lock"});
    if (rx_block_lock !== 1'b1)
      fail($sformatf("%s: rx_block_lock=%b al terminar", label, rx_block_lock));

    $display("[TESTPLAN] %s: bytes=%0d c1_checked=+%0d lock=%0b slip=%0d skew_eff=%0d",
             label, nbytes, c1_blocks_checked - c1_bc0,
             rx_block_lock, pma_slip_count, pma_skew_eff);
  endtask

  // ---------------------------------------------------------------------------
  // Casos del test plan (un archivo por TC)
  // ---------------------------------------------------------------------------
  `include "pcs/testcases/tc_common.svh"

  `include "pcs/testcases/tc00_tx_sanity.svh"
  `include "pcs/testcases/tc01_tx_async_reset.svh"
  `include "pcs/testcases/tc02_tx_data_block.svh"
  `include "pcs/testcases/tc03_tx_start_lane0.svh"
  `include "pcs/testcases/tc04_tx_start_lane4.svh"
  `include "pcs/testcases/tc05_tx_start_illegal_lane.svh"
  `include "pcs/testcases/tc06_tx_terminate_sweep.svh"
  `include "pcs/testcases/tc07_tx_ordered_set_lane0.svh"
  `include "pcs/testcases/tc08_tx_ordered_set_illegal.svh"
  `include "pcs/testcases/tc09_tx_error_char.svh"
  `include "pcs/testcases/tc10_tx_reserved_control.svh"
  `include "pcs/testcases/tc11_tx_lpi_behavior.svh"
  `include "pcs/testcases/tc12_rx_start_inside_packet.svh"
  `include "pcs/testcases/tc13_tx_scrambler_poly.svh"
  `include "pcs/testcases/tc15_rx_invalid_sync.svh"
  `include "pcs/testcases/tc16_rx_reserved_block.svh"
  `include "pcs/testcases/tc17_rx_invalid_control.svh"
  `include "pcs/testcases/tc18_rx_invalid_ordered_set.svh"
  `include "pcs/testcases/tc19_rx_wrong_header.svh"
  `include "pcs/testcases/tc20_rx_skew.svh"

  // ---------------------------------------------------------------------------
  // Catalogo y despacho por +CASE=
  // ---------------------------------------------------------------------------
  task automatic print_catalog();
    $display("[TESTPLAN] Catalogo de casos (20):");
    $display("[TESTPLAN]   TC00  tx_sanity                    tc00_tx_sanity.svh");
    $display("[TESTPLAN]   TC01  tx_async_reset              tc01_tx_async_reset.svh");
    $display("[TESTPLAN]   TC02  tx_data_block               (alias TC00)");
    $display("[TESTPLAN]   TC03  tx_start_lane0              (alias TC00)");
    $display("[TESTPLAN]   TC04  tx_start_lane4              tc04_tx_start_lane4.svh");
    $display("[TESTPLAN]   TC05  tx_start_illegal_lane       tc05_tx_start_illegal_lane.svh");
    $display("[TESTPLAN]   TC06  tx_terminate_sweep          tc06_tx_terminate_sweep.svh");
    $display("[TESTPLAN]   TC07  tx_ordered_set_lane0       tc07_tx_ordered_set_lane0.svh");
    $display("[TESTPLAN]   TC08  tx_ordered_set_illegal     tc08_tx_ordered_set_illegal.svh");
    $display("[TESTPLAN]   TC09  tx_error_char              tc09_tx_error_char.svh");
    $display("[TESTPLAN]   TC10  tx_reserved_control        tc10_tx_reserved_control.svh");
    $display("[TESTPLAN]   TC11  tx_lpi_behavior            tc11_tx_lpi_behavior.svh");
    $display("[TESTPLAN]   TC12  tx_start_in_packet         tc12_rx_start_inside_packet.svh");
    $display("[TESTPLAN]   TC13  tx_scrambler               (alias TC00)");
    $display("[TESTPLAN]   TC15  rx_invalid_sync            tc15_rx_invalid_sync.svh");
    $display("[TESTPLAN]   TC16  rx_reserved_block          tc16_rx_reserved_block.svh");
    $display("[TESTPLAN]   TC17  rx_invalid_control         tc17_rx_invalid_control.svh");
    $display("[TESTPLAN]   TC18  rx_invalid_ordered_set     tc18_rx_invalid_ordered_set.svh");
    $display("[TESTPLAN]   TC19  rx_wrong_header            (alias TC16)");
    $display("[TESTPLAN]   TC20  rx_skew                    tc20_rx_skew.svh");
  endtask

  task automatic run_named(input string n);
    if      (n == "TC00" || n == "tc00" || n == "tx_sanity"        || n == "tc00_tx_sanity")        tc00_tx_sanity();
    else if (n == "TC01" || n == "tc01" || n == "tx_async_reset"   || n == "tc01_tx_async_reset")   tc01_tx_async_reset();
    else if (n == "TC02" || n == "tc02" || n == "tx_data_block"    || n == "tc02_tx_data_block")    tc02_tx_data_block();
    else if (n == "TC03" || n == "tc03" || n == "tx_start_lane0"   || n == "tc03_tx_start_lane0")   tc03_tx_start_lane0();
    else if (n == "TC04" || n == "tc04" || n == "tx_start_lane4"   || n == "tc04_tx_start_lane4")   tc04_tx_start_lane4();
    else if (n == "TC05" || n == "tc05" || n == "tx_start_illegal_lane" || n == "tc05_tx_start_illegal_lane") tc05_tx_start_illegal_lane();
    else if (n == "TC06" || n == "tc06" || n == "tx_terminate_sweep"    || n == "tc06_tx_terminate_sweep")    tc06_tx_terminate_sweep();
    else if (n == "TC07" || n == "tc07" || n == "tx_ordered_set_lane0"  || n == "tc07_tx_ordered_set_lane0")  tc07_tx_ordered_set_lane0();
    else if (n == "TC08" || n == "tc08" || n == "tx_ordered_set_illegal"|| n == "tc08_tx_ordered_set_illegal")tc08_tx_ordered_set_illegal();
    else if (n == "TC09" || n == "tc09" || n == "tx_error_char"    || n == "tc09_tx_error_char")    tc09_tx_error_char();
    else if (n == "TC10" || n == "tc10" || n == "tx_reserved_control" || n == "tc10_tx_reserved_control") tc10_tx_reserved_control();
    else if (n == "TC11" || n == "tc11" || n == "tx_lpi_behavior"  || n == "tc11_tx_lpi_behavior")  tc11_tx_lpi_behavior();
    else if (n == "TC12" || n == "tc12" || n == "tx_start_in_packet" || n == "tc12_rx_start_inside_packet") tc12_rx_start_inside_packet();
    else if (n == "TC13" || n == "tc13" || n == "tx_scrambler"     || n == "tc13_tx_scrambler_poly") tc13_tx_scrambler_poly();
    else if (n == "TC15" || n == "tc15" || n == "rx_invalid_sync"  || n == "tc15_rx_invalid_sync")  tc15_rx_invalid_sync();
    else if (n == "TC16" || n == "tc16" || n == "rx_reserved_block"|| n == "tc16_rx_reserved_block")tc16_rx_reserved_block();
    else if (n == "TC17" || n == "tc17" || n == "rx_invalid_control" || n == "tc17_rx_invalid_control") tc17_rx_invalid_control();
    else if (n == "TC18" || n == "tc18" || n == "rx_invalid_ordered_set" || n == "tc18_rx_invalid_ordered_set") tc18_rx_invalid_ordered_set();
    else if (n == "TC19" || n == "tc19" || n == "rx_wrong_header"  || n == "tc19_rx_wrong_header")  tc19_rx_wrong_header();
    else if (n == "TC20" || n == "tc20" || n == "rx_skew"          || n == "tc20_rx_skew")          tc20_rx_skew();
    else begin
      $display("[TESTPLAN] ERROR: caso desconocido: %s", n);
      errors++;
    end
  endtask

  // ---------------------------------------------------------------------------
  // Main
  // ---------------------------------------------------------------------------
  initial begin
    if (!$value$plusargs("CASE=%s", case_name))
      case_name = "all";

    print_catalog();

    if ($test$plusargs("LIST")) begin
      $display("[TESTPLAN] (+LIST: solo catalogo, no se ejecuta ningun caso)");
      $finish;
    end

    $display("[TESTPLAN] DUT_TX=taxi_eth_phy_10g_tx  DUT_RX=taxi_eth_phy_10g_rx  caso=%s",
             case_name);

    if (case_name == "all" || case_name == "ALL") begin
      tc00_tx_sanity();
      tc01_tx_async_reset();
      tc02_tx_data_block();
      tc03_tx_start_lane0();
      tc04_tx_start_lane4();
      tc05_tx_start_illegal_lane();
      tc06_tx_terminate_sweep();
      tc07_tx_ordered_set_lane0();
      tc08_tx_ordered_set_illegal();
      tc09_tx_error_char();
      tc10_tx_reserved_control();
      tc11_tx_lpi_behavior();
      tc12_rx_start_inside_packet();
      tc13_tx_scrambler_poly();
      tc15_rx_invalid_sync();
      tc16_rx_reserved_block();
      tc17_rx_invalid_control();
      tc18_rx_invalid_ordered_set();
      tc19_rx_wrong_header();
      tc20_rx_skew();
    end else begin
      run_named(case_name);
    end

    $display("[TESTPLAN] errores=%0d", errors);
    $display("[TESTPLAN] RESULTADO: %s", (errors == 0) ? "PASS" : "FAIL");
    $finish;
  end

  // ---------------------------------------------------------------------------
  // Watchdog
  // ---------------------------------------------------------------------------
  initial begin
    #(WATCHDOG_TIMEOUT);
    $display("[TESTPLAN] ERROR: timeout de simulacion");
    $display("[TESTPLAN] RESULTADO: FAIL");
    $finish;
  end

endmodule

`default_nettype wire
