// =============================================================================
// pcs_block_lock_checker.sv  (Checker 3, interfaz Taxi)
//
// Monitor pasivo del block lock (IEEE 802.3 Cl.49, Fig. 49-14).
// Verifica propiedades en los flancos de rx_block_lock:
//   - adquisición: los últimos 64 headers PROCESADOS son válidos;
//   - pérdida: >=16 inválidos en los últimos 64 procesados;
//   - timing del bitslip (alto/bajo) y que no se pida con lock activo.
//
// "Procesado" = serdes_rx_hdr_valid && !bitslip && !hold_bajo.
// =============================================================================
`timescale 1ns / 1ps
`default_nettype none

module pcs_block_lock_checker #(
  parameter int HIGH_CYCLES = 1,
  parameter int LOW_CYCLES  = 7
) (
  input  wire logic        clk,
  input  wire logic        rst,
  input  wire logic        clear_errors,

  input  wire logic [1:0]  serdes_rx_hdr,
  input  wire logic        serdes_rx_hdr_valid,
  input  wire logic        serdes_rx_bitslip,
  input  wire logic        serdes_rx_reset_req,
  input  wire logic        rx_block_lock,

  output logic [31:0]      valid_hdr_count,
  output logic [31:0]      invalid_hdr_count,
  output logic [31:0]      lock_acquisitions,
  output logic [31:0]      lock_losses,
  output logic [31:0]      lock_criteria_errors,
  output logic [31:0]      bitslip_pulses,
  output logic [31:0]      bitslip_timing_errors,
  output logic [31:0]      bitslip_while_locked,
  output logic [31:0]      reset_req_pulses,
  output logic [6:0]       min_low_gap,
  output logic             all_ok
);

  logic        hdr_ok;
  logic        prev_lock;
  logic        prev_bitslip;
  logic        prev_reset_req;

  logic [63:0] valid_hist;
  int unsigned hist_cnt;
  logic [3:0]  ignore_cnt;

  int unsigned high_cnt;
  int unsigned low_cnt;
  bit          seen_pulse;
  int unsigned min_low;

  int unsigned vh_cnt;
  int unsigned ih_cnt;
  int unsigned acq_cnt;
  int unsigned loss_cnt;
  int unsigned crit_err;
  int unsigned pulse_cnt;
  int unsigned timing_err;
  int unsigned slip_locked;
  int unsigned reset_cnt;

  assign hdr_ok = (serdes_rx_hdr == 2'b10) || (serdes_rx_hdr == 2'b01);

  wire ignore    = serdes_rx_bitslip || (ignore_cnt != 0);
  wire processed = serdes_rx_hdr_valid && !ignore;

  wire [63:0] hist_eff = processed ? {valid_hist[62:0], hdr_ok} : valid_hist;
  wire [6:0]  cnt_eff  = (processed && hist_cnt < 64) ? (hist_cnt + 1) : hist_cnt;

  function automatic int unsigned count_ones(input logic [63:0] v);
    int unsigned c;
    c = 0;
    for (int i = 0; i < 64; i++) c += v[i];
    return c;
  endfunction

  wire [63:0] mask = (cnt_eff >= 64) ? '1 : ((64'd1 << cnt_eff) - 64'd1);
  wire [31:0] inv_last = count_ones(~hist_eff & mask);

  always_ff @(posedge clk or posedge rst) begin
    if (rst) ignore_cnt <= '0;
    else if (serdes_rx_bitslip) ignore_cnt <= 4'(LOW_CYCLES);
    else if (ignore_cnt != 0)   ignore_cnt <= ignore_cnt - 1'b1;
  end

  always_ff @(posedge clk or posedge rst) begin
    if (rst) begin
      valid_hist <= '0;
      hist_cnt   <= 0;
      prev_lock  <= 1'b0;
      vh_cnt     <= 0;
      ih_cnt     <= 0;
      acq_cnt    <= 0;
      loss_cnt   <= 0;
      crit_err   <= 0;
    end else begin
      if (processed) begin
        valid_hist <= hist_eff;
        hist_cnt   <= cnt_eff;
        if (hdr_ok) vh_cnt <= vh_cnt + 1'b1;
        else        ih_cnt <= ih_cnt + 1'b1;
      end

      if (clear_errors) begin
        vh_cnt <= 0;
        ih_cnt <= 0;
      end

      if (rx_block_lock && !prev_lock) begin
        acq_cnt <= acq_cnt + 1'b1;
        if (cnt_eff >= 64 && hist_eff != '1) begin
          crit_err <= crit_err + 1'b1;
          $display("[BLK_LOCK_CHK] t=%0t lock con headers invalidos en los ultimos 64 procesados", $time);
        end
      end

      if (!rx_block_lock && prev_lock) begin
        loss_cnt <= loss_cnt + 1'b1;
        if (inv_last < 16) begin
          crit_err <= crit_err + 1'b1;
          $display("[BLK_LOCK_CHK] t=%0t perdida con solo %0d invalidos en los ultimos 64", $time, inv_last);
        end
      end

      prev_lock <= rx_block_lock;
    end
  end

  always_ff @(posedge clk or posedge rst) begin
    if (rst) begin
      prev_bitslip   <= 1'b0;
      prev_reset_req <= 1'b0;
      high_cnt       <= 0;
      low_cnt        <= 0;
      seen_pulse     <= 1'b0;
      min_low        <= 7'h7F;
      pulse_cnt      <= 0;
      timing_err     <= 0;
      slip_locked    <= 0;
      reset_cnt      <= 0;
    end else begin
      if (serdes_rx_reset_req && !prev_reset_req)
        reset_cnt <= reset_cnt + 1'b1;

      if (serdes_rx_bitslip && !prev_bitslip) begin
        pulse_cnt <= pulse_cnt + 1'b1;
        if (seen_pulse && ((low_cnt + 1) < LOW_CYCLES)) begin
          timing_err <= timing_err + 1'b1;
          $display("[BLK_LOCK_CHK] t=%0t bitslip con separacion baja %0d (min %0d)",
                   $time, low_cnt + 1, LOW_CYCLES);
        end
        if (seen_pulse && ((low_cnt + 1) < min_low)) min_low <= low_cnt + 1;
        high_cnt <= 1;
        low_cnt  <= 0;
        if (rx_block_lock) begin
          slip_locked <= slip_locked + 1'b1;
          $display("[BLK_LOCK_CHK] t=%0t bitslip con rx_block_lock=1", $time);
        end
      end else if (serdes_rx_bitslip) begin
        high_cnt <= high_cnt + 1;
      end else if (prev_bitslip) begin
        if (high_cnt != HIGH_CYCLES) begin
          timing_err <= timing_err + 1'b1;
          $display("[BLK_LOCK_CHK] t=%0t bitslip alto %0d ciclos (esperado %0d)",
                   $time, high_cnt, HIGH_CYCLES);
        end
        seen_pulse <= 1'b1;
        low_cnt    <= 0;
      end else if (seen_pulse) begin
        low_cnt <= low_cnt + 1;
      end

      prev_bitslip   <= serdes_rx_bitslip;
      prev_reset_req <= serdes_rx_reset_req;
    end
  end

  assign valid_hdr_count       = vh_cnt;
  assign invalid_hdr_count     = ih_cnt;
  assign lock_acquisitions     = acq_cnt;
  assign lock_losses           = loss_cnt;
  assign lock_criteria_errors  = crit_err;
  assign bitslip_pulses        = pulse_cnt;
  assign bitslip_timing_errors = timing_err;
  assign bitslip_while_locked  = slip_locked;
  assign reset_req_pulses      = reset_cnt;
  assign min_low_gap           = (min_low == 7'h7F) ? 7'h7F : min_low[6:0];

  assign all_ok = (crit_err == 0) && (timing_err == 0) && (slip_locked == 0);

endmodule

`default_nettype wire
