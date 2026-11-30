// =============================================================================
// xgmii_legality_checker.sv
//
// Monitor procedural del flujo XGMII (infraestructura del TB, NO es RTL).
// Verifica que las palabras generadas sean legales segun IEEE 802.3 Cl.46/49:
//   * /S/ solo en lane 0 o 4, nunca dentro de una trama;
//   * despues de /S/ solo datos (o /T/);
//   * /T/ solo dentro de una trama, con al menos un byte de datos;
//   * despues de /T/ solo idles;
//   * fuera de trama solo idles u ordered sets;
//   * codigos de control conocidos (Tabla 49-1).
//
// Prefijo de log: XGMII_LEG
// =============================================================================
`timescale 1ns / 1ps
`default_nettype none

module xgmii_legality_checker
  import eth_phy_10g_tb_pkg::*;
#(
  parameter int PRINT_FIRST_N = 0     // imprime las primeras N palabras
) (
  input  wire logic        clk,
  input  wire logic        rst,
  input  wire logic        enable,
  input  wire logic [63:0] xgmii_txd,
  input  wire logic [7:0]  xgmii_txc,

  output logic        in_frame,
  output logic [31:0] errors,
  output logic [31:0] frames_started,
  output logic [31:0] frames_terminated
);

  int  print_count = 0;
  int  err_print   = 0;

  always_ff @(posedge clk or posedge rst) begin
    int  st;
    int  start_lane;
    int  term_lane;
    bit  bad;
    bit  is_ctrl;
    logic [7:0] b;

    if (rst) begin
      in_frame          <= 1'b0;
      errors            <= '0;
      frames_started    <= '0;
      frames_terminated <= '0;
      print_count        = 0;
      err_print          = 0;
    end else if (enable) begin
      st         = in_frame ? 1 : 0;
      start_lane = -1;
      term_lane  = -1;
      bad        = 1'b0;

      for (int lane = 0; lane < 8; lane++) begin
        is_ctrl = xgmii_txc[lane];
        b       = xgmii_txd[lane*8 +: 8];

        if (!is_ctrl) begin
          // lane de datos: solo legal dentro de una trama (despues de /S/)
          if (st != 1) begin
            $display("XGMII_LEG : ERROR: dato fuera de trama en lane %0d | d=%016h c=%02h",
                     lane, xgmii_txd, xgmii_txc);
            bad = 1'b1;
          end
        end else begin
          case (b)
            CTRL_IDLE: begin
              if (st == 1) begin
                $display("XGMII_LEG : ERROR: idle dentro de trama en lane %0d | d=%016h c=%02h",
                         lane, xgmii_txd, xgmii_txc);
                bad = 1'b1;
              end
            end
            CTRL_START: begin
              if (st != 0) begin
                $display("XGMII_LEG : ERROR: /S/ dentro de trama en lane %0d | d=%016h c=%02h",
                         lane, xgmii_txd, xgmii_txc);
                bad = 1'b1;
              end
              if (lane != 0 && lane != 4) begin
                $display("XGMII_LEG : ERROR: /S/ en lane ilegal %0d | d=%016h c=%02h",
                         lane, xgmii_txd, xgmii_txc);
                bad = 1'b1;
              end
              if (start_lane >= 0) begin
                $display("XGMII_LEG : ERROR: dos /S/ en la misma palabra | d=%016h c=%02h",
                         xgmii_txd, xgmii_txc);
                bad = 1'b1;
              end
              start_lane = lane;
              st         = 1;
            end
            CTRL_TERMINATE: begin
              if (st != 1) begin
                $display("XGMII_LEG : ERROR: /T/ fuera de trama en lane %0d | d=%016h c=%02h",
                         lane, xgmii_txd, xgmii_txc);
                bad = 1'b1;
              end
              if (term_lane >= 0) begin
                $display("XGMII_LEG : ERROR: dos /T/ en la misma palabra | d=%016h c=%02h",
                         xgmii_txd, xgmii_txc);
                bad = 1'b1;
              end
              term_lane = lane;
              st        = 2;
            end
            CTRL_SEQ_OS, CTRL_SIG_OS: begin
              if (st != 0) begin
                $display("XGMII_LEG : ERROR: ordered set dentro de trama en lane %0d | d=%016h c=%02h",
                         lane, xgmii_txd, xgmii_txc);
                bad = 1'b1;
              end
              if (lane != 0 && lane != 4) begin
                $display("XGMII_LEG : ERROR: ordered set en lane ilegal %0d | d=%016h c=%02h",
                         lane, xgmii_txd, xgmii_txc);
                bad = 1'b1;
              end
            end
            CTRL_LPI, CTRL_ERROR, CTRL_RES_0, CTRL_RES_1, CTRL_RES_2,
            CTRL_RES_3, CTRL_RES_4, CTRL_RES_5: begin
              // Legales en la Tabla 49-1, pero no se esperan en el estimulo 1A/1B
              $display("XGMII_LEG : AVISO: codigo de control 0x%02h en lane %0d (no esperado en este test)",
                       b, lane);
            end
            default: begin
              $display("XGMII_LEG : ERROR: codigo de control ilegal 0x%02h en lane %0d | c=%02h",
                       b, lane, xgmii_txc);
              bad = 1'b1;
            end
          endcase
        end
      end

      // /T/ inmediatamente despues de /S/ en la misma palabra => sin payload
      if (term_lane >= 0 && start_lane >= 0 && term_lane == start_lane + 1) begin
        $display("XGMII_LEG : ERROR: /T/ sin byte de payload despues de /S/ | d=%016h c=%02h",
                 xgmii_txd, xgmii_txc);
        bad = 1'b1;
      end

      if (bad) errors <= errors + 1;

      if (start_lane >= 0) frames_started    <= frames_started + 1;
      if (term_lane  >= 0) frames_terminated <= frames_terminated + 1;

      in_frame <= (st == 1);

      if (print_count < PRINT_FIRST_N) begin
        $display("XGMII_LEG : [Palabra %0d] d=%016h c=%02h start=%0d term=%0d in_frame=%0d - %s",
                 print_count, xgmii_txd, xgmii_txc, start_lane, term_lane,
                 in_frame, bad ? "MAL" : "OK");
        print_count = print_count + 1;
      end
    end
  end

endmodule

`default_nettype wire
