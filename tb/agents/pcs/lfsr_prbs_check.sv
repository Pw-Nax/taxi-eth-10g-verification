// =============================================================================
// lfsr_prbs_check.sv
//
// Checker de PRBS31 para payload XGMII (infraestructura del TB, NO es RTL).
// Lo instancia agents_reference/xgmii_rx_agent.sv.
//
// Funcionamiento:
//   * byte_valid[lane] marca las lanes que son payload (ctrl = 0).
//   * restart_mask[lane] reinicia el LFSR al seed en esa lane (tipicamente la
//     lane del /S/ aceptado), de modo que el primer byte util es el siguiente.
//   * Compara cada byte valido contra el siguiente byte del PRBS31
//     (G(x) = x^31 + x^28 + 1, LSB = primer bit transmitido).
//   * locked = 1 tras LOCK_MATCH_BYTES bytes consecutivos correctos; se pierde
//     con un mismatch o un restart.
// =============================================================================
`timescale 1ns / 1ps
`default_nettype none

module lfsr_prbs_check #(
  parameter int DATA_W           = 64,
  parameter int LOCK_MATCH_BYTES = 3
) (
  input  wire logic                clk,
  input  wire logic                rst,
  input  wire logic                enable,
  input  wire logic [DATA_W-1:0]   data_in,
  input  wire logic [DATA_W/8-1:0] byte_valid,
  input  wire logic                restart,
  input  wire logic [DATA_W/8-1:0] restart_mask,
  input  wire logic                clear_errors,

  output logic                     locked,
  output logic                     error_pulse,
  output logic [31:0]              error_count,
  output logic [DATA_W/8-1:0]      byte_errors
);

  localparam int LANES = DATA_W/8;

  logic [30:0] lfsr_state_reg;
  logic [31:0] err_count_reg;
  logic [31:0] match_count_reg;
  logic        locked_reg;

  logic [30:0] lfsr_next;
  logic [31:0] err_count_next;
  logic [31:0] match_count_next;
  logic        locked_next;
  logic [LANES-1:0] byte_err_comb;
  logic        err_pulse_comb;

  always_comb begin
    logic [30:0] st;
    logic [38:0] step;
    logic [31:0] ec;
    logic [31:0] mc;
    logic        lk;
    logic [7:0]  exp_byte;

    st = lfsr_state_reg;
    ec = err_count_reg;
    mc = match_count_reg;
    lk = locked_reg;

    byte_err_comb  = '0;
    err_pulse_comb = 1'b0;

    if (clear_errors) ec = '0;

    if (restart) begin
      st = lfsr_prbs_pkg::PRBS31_DEFAULT_SEED;
      lk = 1'b0;
      mc = '0;
    end

    for (int lane = 0; lane < LANES; lane++) begin
      if (restart_mask[lane]) begin
        st = lfsr_prbs_pkg::PRBS31_DEFAULT_SEED;
        lk = 1'b0;
        mc = '0;
      end else if (enable && byte_valid[lane]) begin
        step     = lfsr_prbs_pkg::prbs31_step_8b(st);
        st       = step[38:8];
        exp_byte = step[7:0];

        if (data_in[lane*8 +: 8] !== exp_byte) begin
          byte_err_comb[lane] = 1'b1;
          err_pulse_comb      = 1'b1;
          ec                  = ec + 1'b1;
          mc                  = '0;
          lk                  = 1'b0;
        end else begin
          if (mc < LOCK_MATCH_BYTES) mc = mc + 1'b1;
          if (mc >= LOCK_MATCH_BYTES) lk = 1'b1;
        end
      end
    end

    lfsr_next        = st;
    err_count_next   = ec;
    match_count_next = mc;
    locked_next      = lk;
    byte_errors      = byte_err_comb;
    error_pulse      = err_pulse_comb;
  end

  assign locked      = locked_reg;
  assign error_count = err_count_reg;

  always_ff @(posedge clk or posedge rst) begin
    if (rst) begin
      lfsr_state_reg  <= lfsr_prbs_pkg::PRBS31_DEFAULT_SEED;
      err_count_reg   <= '0;
      match_count_reg <= '0;
      locked_reg      <= 1'b0;
    end else begin
      lfsr_state_reg  <= lfsr_next;
      err_count_reg   <= err_count_next;
      match_count_reg <= match_count_next;
      locked_reg      <= locked_next;
    end
  end

endmodule

`default_nettype wire
