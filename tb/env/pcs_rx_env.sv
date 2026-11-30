// =============================================================================
// pcs_rx_env.sv  (interfaz Taxi)
//
// Entorno híbrido para verificar el PCS RX de taxi_eth_phy_10g.
//
//   fuente RX = rx_src_sel ? DUT TX (loopback) : pcs_block_gen (independiente)
//        │
//        ▼
//   [ pcs_pma_channel ] (skew 0..65 + bitslip + reset_req)
//        │ serdes_rx_data/hdr + valid
//        ▼
//   [ taxi_eth_phy_10g ] ──XGMII──► xgmii_rx_agent (Checker 2)
//        │ status
//        └── bitslip/reset_req ──► pma
//   [ pcs_block_lock_checker ] (Checker 3) mira el stream y rx_block_lock
// =============================================================================
`timescale 1ns / 1ps
`default_nettype none

module pcs_rx_env
  import eth_phy_10g_tb_pkg::*;
#(
  parameter logic SCRAMBLER_DISABLE   = 1'b0,
  parameter logic PRBS31_EN           = 1'b0,
  parameter int   BITSLIP_HIGH_CYCLES = 1,
  parameter int   BITSLIP_LOW_CYCLES  = 7,
  parameter real  COUNT_125US         = 512.0
) (
  input  wire logic        clk,
  input  wire logic        tx_rst,
  input  wire logic        rx_rst,
  input  wire logic        checker_rst,
  input  wire logic        clear_errors,

  input  wire logic        rx_src_sel,
  input  wire logic [6:0]  skew,

  // Checker 2 (XGMII RX)
  output logic             in_frame,
  output logic [31:0]      frame_count,
  output logic [31:0]      payload_byte_count,
  output logic             prbs_locked,
  output logic             frame_bad,
  output logic [31:0]      agent_error_count,
  output logic             full_rx_error_detected,
  output logic             partial_rx_error_detected,

  // DUT status
  output logic             rx_block_lock,
  output logic             rx_bad_block,
  output logic [6:0]       rx_error_count,
  output logic             rx_sequence_error,
  output logic             rx_high_ber,
  output logic             rx_status,
  output logic             tx_bad_block,

  // Checker 3 (block lock)
  output logic [31:0]      blk_valid_hdr_count,
  output logic [31:0]      blk_invalid_hdr_count,
  output logic [31:0]      blk_lock_acquisitions,
  output logic [31:0]      blk_lock_losses,
  output logic [31:0]      blk_lock_criteria_errors,
  output logic [31:0]      blk_bitslip_pulses,
  output logic [31:0]      blk_bitslip_timing_errors,
  output logic [31:0]      blk_bitslip_while_locked,
  output logic [31:0]      blk_reset_req_pulses,
  output logic [6:0]       blk_min_low_gap,
  output logic             blk_all_ok,

  // PMA
  output logic [6:0]       pma_slip_count,
  output logic [6:0]       pma_skew_eff,

  // XGMII RX
  output logic [63:0]      xgmii_rxd,
  output logic [7:0]       xgmii_rxc
);

  // ---- XGMII TX ------------------------------------------------------------
  logic [63:0] xgmii_txd;
  logic [7:0]  xgmii_txc;
  logic        xgmii_tx_valid;

  // ---- SerDes TX del DUT ---------------------------------------------------
  logic [63:0] serdes_tx_data;
  logic        serdes_tx_data_valid;
  logic [1:0]  serdes_tx_hdr;
  logic        serdes_tx_hdr_valid;

  // ---- SerDes RX hacia el DUT ----------------------------------------------
  logic [63:0] serdes_rx_data;
  logic        serdes_rx_data_valid;
  logic [1:0]  serdes_rx_hdr;
  logic        serdes_rx_hdr_valid;
  logic        serdes_rx_bitslip;
  logic        serdes_rx_reset_req;

  // ---- Generador 2 ---------------------------------------------------------
  logic [63:0] gen_data;
  logic [1:0]  gen_hdr;
  logic        gen_valid;
  logic [31:0] gen_blocks_sent;

  // ---- Mux de fuente -------------------------------------------------------
  logic [63:0] src_data;
  logic [1:0]  src_hdr;
  logic        src_data_valid;
  logic        src_hdr_valid;

  // ---------------------------------------------------------------------------
  // Agente XGMII TX (loopback)
  // ---------------------------------------------------------------------------
  xgmii_tx_agent #(
    .DATA_W(64),
    .CTRL_W(8)
  ) tx_agent (
    .clk           (clk),
    .rst           (tx_rst),
    .xgmii_txd     (xgmii_txd),
    .xgmii_txc     (xgmii_txc),
    .xgmii_tx_valid(xgmii_tx_valid)
  );

  // ---------------------------------------------------------------------------
  // Generador 2 (bloques 66b independientes)
  // ---------------------------------------------------------------------------
  pcs_block_gen #(
    .DATA_W            (64),
    .HDR_W             (2),
    .SCRAMBLER_DISABLE (SCRAMBLER_DISABLE)
  ) gen (
    .clk        (clk),
    .rst        (tx_rst),
    .blk_data   (gen_data),
    .blk_hdr    (gen_hdr),
    .blk_valid  (gen_valid),
    .blocks_sent(gen_blocks_sent)
  );

  assign src_data       = rx_src_sel ? serdes_tx_data       : gen_data;
  assign src_hdr        = rx_src_sel ? serdes_tx_hdr        : gen_hdr;
  assign src_data_valid = rx_src_sel ? serdes_tx_data_valid : gen_valid;
  assign src_hdr_valid  = rx_src_sel ? serdes_tx_hdr_valid  : gen_valid;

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
  // DUT
  // ---------------------------------------------------------------------------
  taxi_eth_phy_10g #(
    .DATA_W             (64),
    .CTRL_W             (8),
    .HDR_W              (2),
    .TX_GBX_IF_EN       (1'b0),
    .RX_GBX_IF_EN       (1'b0),
    .BIT_REVERSE        (1'b0),
    .SCRAMBLER_DISABLE  (SCRAMBLER_DISABLE),
    .PRBS31_EN          (PRBS31_EN),
    .TX_SERDES_PIPELINE (0),
    .RX_SERDES_PIPELINE (0),
    .BITSLIP_HIGH_CYCLES(BITSLIP_HIGH_CYCLES),
    .BITSLIP_LOW_CYCLES (BITSLIP_LOW_CYCLES),
    .COUNT_125US        (COUNT_125US)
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

  // ---------------------------------------------------------------------------
  // Checker 2: XGMII RX
  // ---------------------------------------------------------------------------
  xgmii_rx_agent #(
    .DATA_W(64),
    .CTRL_W(8)
  ) rx_agent (
    .clk                      (clk),
    .rst                      (rx_rst | checker_rst),
    .xgmii_rxd                (xgmii_rxd),
    .xgmii_rxc                (xgmii_rxc),
    .in_frame                 (in_frame),
    .frame_count              (frame_count),
    .payload_byte_count       (payload_byte_count),
    .prbs_locked              (prbs_locked),
    .frame_bad                (frame_bad),
    .error_count              (agent_error_count),
    .full_rx_error_detected   (full_rx_error_detected),
    .partial_rx_error_detected(partial_rx_error_detected),
    .clear_errors             (clear_errors)
  );

  // ---------------------------------------------------------------------------
  // Checker 3: block lock
  // ---------------------------------------------------------------------------
  pcs_block_lock_checker #(
    // El frame_sync de Taxi deja el bitslip alto HIGH_CYCLES+1 ciclos
    .HIGH_CYCLES(BITSLIP_HIGH_CYCLES + 1),
    .LOW_CYCLES (BITSLIP_LOW_CYCLES)
  ) blk_lock_chk (
    .clk                     (clk),
    .rst                     (rx_rst),
    .clear_errors            (clear_errors),
    .serdes_rx_hdr           (serdes_rx_hdr),
    .serdes_rx_hdr_valid     (serdes_rx_hdr_valid),
    .serdes_rx_bitslip       (serdes_rx_bitslip),
    .serdes_rx_reset_req     (serdes_rx_reset_req),
    .rx_block_lock           (rx_block_lock),
    .valid_hdr_count         (blk_valid_hdr_count),
    .invalid_hdr_count       (blk_invalid_hdr_count),
    .lock_acquisitions       (blk_lock_acquisitions),
    .lock_losses             (blk_lock_losses),
    .lock_criteria_errors    (blk_lock_criteria_errors),
    .bitslip_pulses          (blk_bitslip_pulses),
    .bitslip_timing_errors   (blk_bitslip_timing_errors),
    .bitslip_while_locked    (blk_bitslip_while_locked),
    .reset_req_pulses        (blk_reset_req_pulses),
    .min_low_gap             (blk_min_low_gap),
    .all_ok                  (blk_all_ok)
  );

endmodule

`default_nettype wire
