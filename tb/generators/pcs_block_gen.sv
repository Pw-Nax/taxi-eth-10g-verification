// --------------------- pcs_block_gen.sv ---------------------
// GENERADOR 2: fuente de bloques 66b independiente del DUT TX.
// Interfaz Taxi: blk_data / blk_hdr / blk_valid.
//
// Usa pcs_ref_pkg (encoder 64b/66b + scrambler de referencia).
// Cuando la cola esta vacia emite un bloque de IDLE de control.
// ---------------------
`timescale 1ns / 1ps
`default_nettype none

module pcs_block_gen
  import pcs_ref_pkg::*;
  import lfsr_prbs_pkg::*;
#(
  parameter int   DATA_W            = 64,
  parameter int   HDR_W             = 2,
  parameter logic SCRAMBLER_DISABLE = 1'b0
) (
  input  wire logic              clk,
  input  wire logic              rst,

  output logic [DATA_W-1:0]      blk_data,
  output logic [HDR_W-1:0]       blk_hdr,
  output logic                   blk_valid,
  output logic [31:0]            blocks_sent
);

  localparam int BLOCK_W = DATA_W + HDR_W;

  localparam logic [1:0] SYNC_DATA = 2'b10;
  localparam logic [1:0] SYNC_CTRL = 2'b01;

  typedef struct packed {
    logic [HDR_W-1:0]  hdr;
    logic [DATA_W-1:0] data;
    logic              raw;
  } gen_blk_t;

  gen_blk_t    blk_q[$];
  logic [57:0] scr_st;
  logic [30:0] prbs_lfsr;
  bit          ref_in_frame;
  logic [31:0] blocks_sent_q;

  initial begin
    if (DATA_W != 64 || HDR_W != 2) $fatal(1, "pcs_block_gen: DATA_W/HDR_W 64/2");
  end

  always_ff @(posedge clk or posedge rst) begin
    logic [57:0] st;
    gen_blk_t    b;

    if (rst) begin
      scr_st        <= {58{1'b1}};  // mismo estado inicial que el RTL de Taxi
      blk_data      <= '0;
      blk_hdr       <= '0;
      blocks_sent_q <= '0;
    end else begin
      st = scr_st;

      if (blk_q.size() > 0) begin
        // --------------------- bloque pedido por el test ---------------------
        // raw=1 saltea el scrambler (solo para inyectar errores).
        b = blk_q.pop_front();
        blk_hdr  <= b.hdr;
        blk_data <= (b.raw || SCRAMBLER_DISABLE) ? b.data : scramble(b.data, st);
      end else begin
        // --------------------- cola vacia: idle automatico ---------------------
        // Asi el PMA y el RX siempre tienen un flujo continuo de bloques.
        blk_hdr  <= SYNC_CTRL;
        blk_data <= SCRAMBLER_DISABLE ? IDLE_BLOCK_PAYLOAD
                                      : scramble(IDLE_BLOCK_PAYLOAD, st);
      end

      scr_st        <= st;             // el estado avanza un bloque por ciclo
      blocks_sent_q <= blocks_sent_q + 1'b1;
    end
  end

  assign blk_valid   = 1'b1;
  assign blocks_sent = blocks_sent_q;

  task automatic init();
    blk_q.delete();
    scr_st        = {58{1'b1}};
    prbs_lfsr     = PRBS31_DEFAULT_SEED;
    ref_in_frame  = 1'b0;
    blocks_sent_q = '0;
  endtask

  task automatic push_block(input logic [HDR_W-1:0] hdr,
                            input logic [DATA_W-1:0] data,
                            input bit raw);
    gen_blk_t b;
    b.hdr  = hdr;
    b.data = data;
    b.raw  = raw;
    blk_q.push_back(b);
  endtask

  task automatic push_idles(input int n);
    repeat (n) push_block(SYNC_CTRL, IDLE_BLOCK_PAYLOAD, 1'b0);
  endtask

  task automatic push_raw(input logic [BLOCK_W-1:0] block);
    push_block(block[BLOCK_W-1 -: HDR_W], block[DATA_W-1:0], 1'b1);
  endtask

  task automatic push_bad_hdr(input logic [HDR_W-1:0] hdr, input int n);
    repeat (n) push_block(hdr, IDLE_BLOCK_PAYLOAD, 1'b0);
  endtask

  task automatic push_xgmii_word(input logic [63:0] d, input logic [7:0] c);
    xgmii_w_t w;
    pcs_blk_t eb;

    w.d = d;
    w.c = c;
    eb  = encode_word(w, ref_in_frame);

    if (!eb.legal) begin
      ref_in_frame = 1'b0;
      $warning("[PCS_BLOCK_GEN] palabra XGMII ilegal (d=%h c=%h): EBLOCK_T", d, c);
      push_block(SYNC_CTRL, {{8{7'h1E}}, BT_CTRL}, 1'b0);
      return;
    end

    ref_in_frame = eb.in_frame_next;
    push_block(eb.is_data ? SYNC_DATA : SYNC_CTRL, eb.payload, 1'b0);
  endtask

  task automatic push_frame(input logic [7:0] payload[],
                            input int        start_lane = 0,
                            input bit        terminate  = 1'b1);
    logic [63:0] d;
    logic [7:0]  c;
    int          lane;

    d = {8{X_IDLE}};
    c = 8'hFF;

    d[start_lane*8 +: 8] = X_START;
    c[start_lane]        = 1'b1;
    lane = start_lane + 1;

    foreach (payload[i]) begin
      if (lane == 8) begin
        push_xgmii_word(d, c);
        d    = {8{X_IDLE}};
        c    = 8'hFF;
        lane = 0;
      end
      d[lane*8 +: 8] = payload[i];
      c[lane]        = 1'b0;
      lane++;
    end

    if (lane == 8) begin
      push_xgmii_word(d, c);
      d    = {8{X_IDLE}};
      c    = 8'hFF;
      lane = 0;
    end

    if (terminate) begin
      d[lane*8 +: 8] = X_TERM;
      c[lane]        = 1'b1;
    end
    push_xgmii_word(d, c);
  endtask

  task automatic push_prbs_frame(input int num_bytes,
                                 input int start_lane = 0,
                                 input bit terminate  = 1'b1);
    logic [7:0]  b[];
    logic [38:0] step;

    prbs_lfsr = PRBS31_DEFAULT_SEED;
    b = new[num_bytes];
    for (int i = 0; i < num_bytes; i++) begin
      step      = prbs31_step_8b(prbs_lfsr);
      b[i]      = step[7:0];
      prbs_lfsr = step[38:8];
    end
    push_frame(b, start_lane, terminate);
  endtask

  task automatic wait_done();
    while (blk_q.size() > 0) @(posedge clk);
    @(posedge clk);
  endtask

endmodule

`default_nettype wire
