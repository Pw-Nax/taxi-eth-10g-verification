// =============================================================================
// pcs_pma_channel.sv
//
// Modelo del PMA/SerDes entre el PCS TX y el PCS RX (NO es RTL).
// Interfaz Taxi: data/hdr separados + valid.
//
//   - skew 0..65: límite de bloque corrido.
//   - cada flanco de serdes_rx_bitslip desplaza el stream 1 bit.
//   - serdes_rx_reset_req reinicia la búsqueda.
// =============================================================================
`timescale 1ns / 1ps
`default_nettype none

module pcs_pma_channel #(
  parameter int DATA_W   = 64,
  parameter int HDR_W    = 2,
  parameter int SKEW_MAX = 65
) (
  input  wire logic              clk,
  input  wire logic              rst,      // datapath (usar tx_rst)
  input  wire logic              rx_rst,   // reinicia la búsqueda (usar rx_rst)

  input  wire logic [DATA_W-1:0] tx_data,
  input  wire logic [HDR_W-1:0]  tx_hdr,
  input  wire logic              tx_data_valid,
  input  wire logic              tx_hdr_valid,

  input  wire logic [6:0]        skew,
  input  wire logic              serdes_rx_bitslip,
  input  wire logic              serdes_rx_reset_req,

  output logic [DATA_W-1:0]      rx_data,
  output logic [HDR_W-1:0]       rx_hdr,
  output logic                   rx_data_valid,
  output logic                   rx_hdr_valid,

  output logic [6:0]             slip_count,
  output logic [6:0]             skew_eff
);

  localparam int BLOCK_W = DATA_W + HDR_W;

  logic [BLOCK_W-1:0]   prev_word;
  logic [BLOCK_W-1:0]   curr_word;
  logic [2*BLOCK_W-1:0] window;
  logic [BLOCK_W-1:0]   rx_block;

  logic        in_valid;
  logic [1:0]  valid_pipe;
  logic [6:0]  slip_q;
  logic        bitslip_d;
  logic        reset_req_d;
  logic [6:0]  skew_eff_q;

  assign in_valid = tx_data_valid & tx_hdr_valid;

  always_ff @(posedge clk or posedge rst) begin
    if (rst) begin
      prev_word  <= '0;
      curr_word  <= '0;
      valid_pipe <= '0;
    end else if (in_valid) begin
      prev_word  <= curr_word;
      curr_word  <= {tx_hdr, tx_data};
      valid_pipe <= {valid_pipe[0], 1'b1};
    end else begin
      valid_pipe <= {valid_pipe[0], 1'b0};
    end
  end

  always_ff @(posedge clk or posedge rx_rst) begin
    if (rx_rst) begin
      slip_q      <= '0;
      bitslip_d   <= 1'b0;
      reset_req_d <= 1'b0;
    end else begin
      bitslip_d   <= serdes_rx_bitslip;
      reset_req_d <= serdes_rx_reset_req;

      if (serdes_rx_bitslip && !bitslip_d)
        slip_q <= (slip_q == SKEW_MAX) ? '0 : slip_q + 7'd1;

      if (serdes_rx_reset_req && !reset_req_d)
        slip_q <= '0;
    end
  end

  always_comb begin
    int unsigned skew_calc;
    skew_calc  = int'(skew) + BLOCK_W - int'(slip_q);
    skew_eff_q = 7'(skew_calc % BLOCK_W);
    if (skew_eff_q > SKEW_MAX) skew_eff_q = '0;
  end

  assign window   = {prev_word, curr_word};
  assign rx_block = window[(2*BLOCK_W-1) - skew_eff_q -: BLOCK_W];

  assign rx_hdr        = rx_block[BLOCK_W-1 -: HDR_W];
  assign rx_data       = rx_block[DATA_W-1:0];
  assign rx_data_valid = valid_pipe[1];
  assign rx_hdr_valid  = valid_pipe[1];

  assign slip_count = slip_q;
  assign skew_eff   = skew_eff_q;

endmodule

`default_nettype wire
