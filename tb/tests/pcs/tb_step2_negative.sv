// --------------------- tb_step2_negative.sv ---------------------
// Casos negativos del PCS RX con SCRAMBLER_DISABLE=1 para inyectar bloques
// 66b "en claro". La fuente es pcs_block_gen (independiente), skew=0.
//
// Casos:
//   1. block type reservado (0x00)      -> rx_bad_block + /E/ full
//   2. codigo de control ilegal (7'h7F) -> rx_bad_block + /E/ parcial
//   3. sync headers invalidos (00/11)   -> rx_bad_block + perdida de lock + /E/ full
//   4. /T/ sin /S/                      -> rx_sequence_error
//   5. un solo sync header invalido     -> rx_bad_block, lock se mantiene
//   6. ordered set con O code invalido  -> /E/ parcial, lock se mantiene
//   7. /S/ dentro de una trama          -> rx_sequence_error
//   8. recovery: trama legal posterior
//
// Nota: la deteccion de estos errores es del PCS (Clause 49). XGMII solo
// muestra el sintoma (/E/ o delimitador invalido).
// ---------------------
`timescale 1ns / 1ps
`default_nettype none

module tb_step2_negative;
  import pcs_ref_pkg::*;

  localparam logic [1:0] SYNC_CTRL = 2'b01;  // header de control en [1:0]

  localparam int  CLK_HALF_NS      = 5;
  parameter  time WATCHDOG_TIMEOUT = 10ms;

  logic clk = 1'b0;
  logic tx_rst = 1'b1;
  logic rx_rst = 1'b1;
  logic checker_rst = 1'b1;
  logic clear_errors = 1'b0;
  logic rx_src_sel = 1'b0;
  logic [6:0] skew = 7'd0;
  logic stick_clr = 1'b0;

  logic        in_frame;
  logic [31:0] frame_count;
  logic [31:0] payload_byte_count;
  logic        prbs_locked;
  logic        frame_bad;
  logic [31:0] agent_error_count;
  logic        full_rx_error_detected;
  logic        partial_rx_error_detected;

  logic        rx_block_lock;
  logic        rx_bad_block;
  logic [6:0]  rx_error_count;
  logic        rx_sequence_error;
  logic        rx_high_ber;
  logic        rx_status;
  logic        tx_bad_block;

  logic [31:0] blk_valid_hdr_count, blk_invalid_hdr_count;
  logic [31:0] blk_lock_acquisitions, blk_lock_losses;
  logic [31:0] blk_lock_criteria_errors;
  logic [31:0] blk_bitslip_pulses, blk_bitslip_timing_errors, blk_bitslip_while_locked;
  logic [6:0]  blk_min_low_gap;
  logic        blk_all_ok;

  logic [6:0]  pma_slip_count, pma_skew_eff;

  logic [63:0] xgmii_rxd;
  logic [7:0]  xgmii_rxc;

  always #(CLK_HALF_NS) clk = ~clk;

  initial begin
    #(WATCHDOG_TIMEOUT);
    $fatal(1, "[TIMEOUT] [%m] limite global de simulacion");
  end

  pcs_rx_env #(
    .SCRAMBLER_DISABLE  (1'b1),
    .PRBS31_EN      (1'b0),
    .BITSLIP_HIGH_CYCLES(1),
    .BITSLIP_LOW_CYCLES (7),
    .COUNT_125US        (512.0)
  ) env (
    .clk                      (clk),
    .tx_rst                   (tx_rst),
    .rx_rst                   (rx_rst),
    .checker_rst              (checker_rst),
    .clear_errors             (clear_errors),
    .rx_src_sel               (rx_src_sel),
    .skew                     (skew),
    .in_frame                 (in_frame),
    .frame_count              (frame_count),
    .payload_byte_count       (payload_byte_count),
    .prbs_locked              (prbs_locked),
    .frame_bad                (frame_bad),
    .agent_error_count        (agent_error_count),
    .full_rx_error_detected   (full_rx_error_detected),
    .partial_rx_error_detected(partial_rx_error_detected),
    .rx_block_lock            (rx_block_lock),
    .rx_bad_block             (rx_bad_block),
    .rx_error_count           (rx_error_count),
    .rx_sequence_error        (rx_sequence_error),
    .rx_high_ber              (rx_high_ber),
    .rx_status                (rx_status),
    .tx_bad_block             (tx_bad_block),
    .pma_slip_count           (pma_slip_count),
    .pma_skew_eff             (pma_skew_eff),
    .blk_valid_hdr_count      (blk_valid_hdr_count),
    .blk_invalid_hdr_count    (blk_invalid_hdr_count),
    .blk_lock_acquisitions    (blk_lock_acquisitions),
    .blk_lock_losses          (blk_lock_losses),
    .blk_lock_criteria_errors (blk_lock_criteria_errors),
    .blk_bitslip_pulses       (blk_bitslip_pulses),
    .blk_bitslip_timing_errors(blk_bitslip_timing_errors),
    .blk_bitslip_while_locked (blk_bitslip_while_locked),
    .blk_min_low_gap          (blk_min_low_gap),
    .blk_all_ok               (blk_all_ok),
    .xgmii_rxd                (xgmii_rxd),
    .xgmii_rxc                (xgmii_rxc)
  );

  // ---- monitores sticky de eventos del PCS ----------------------------------
  logic pcs_bad_seen;
  logic pcs_seq_seen;
  logic lock_lost_seen;

  always_ff @(posedge clk) begin
    if (stick_clr) begin
      pcs_bad_seen  <= 1'b0;
      pcs_seq_seen  <= 1'b0;
      lock_lost_seen<= 1'b0;
    end else begin
      if (rx_bad_block)      pcs_bad_seen  <= 1'b1;
      if (rx_sequence_error) pcs_seq_seen  <= 1'b1;
      if (!rx_block_lock)    lock_lost_seen<= 1'b1;
    end
  end

  // ---- helpers --------------------------------------------------------------
  int errors = 0;

  task automatic wait_cycles(input int n);
    repeat (n) begin
      @(posedge clk);
      #1ps;
    end
  endtask

  task automatic fail(input string msg);
    $display("[ERROR] [%m] %s", msg);
    errors++;
  endtask

  task automatic wait_lock(input int timeout);
    int n = 0;
    while (rx_block_lock !== 1'b1 && n < timeout) begin
      @(posedge clk);
      n++;
    end
    if (rx_block_lock !== 1'b1) fail("timeout esperando block lock");
  endtask

  task automatic start_env();
    tx_rst       = 1'b1;
    rx_rst       = 1'b1;
    checker_rst  = 1'b1;
    clear_errors = 1'b0;
    rx_src_sel   = 1'b0;
    skew         = 7'd0;

    env.gen.init();
    wait_cycles(2);
    tx_rst = 1'b0;      // gen/canal primero
    wait_cycles(30);
    rx_rst = 1'b0;      // RX con ventana primada
    wait_cycles(4);
    checker_rst = 1'b0;
    wait_cycles(2);
    wait_lock(8000);
  endtask

  task automatic begin_case();
    // reset del RX + contador de slip para garantizar la fase correcta
    rx_rst = 1'b1;
    wait_cycles(2);
    rx_rst = 1'b0;
    wait_cycles(4);
    wait_lock(20000);
    wait_cycles(2);

    checker_rst = 1'b1;
    wait_cycles(2);
    checker_rst = 1'b0;
    wait_cycles(2);
    clear_errors = 1'b1;
    wait_cycles(1);
    clear_errors = 1'b0;

    // limpiar stickies recien cuando el lock ya esta estable
    stick_clr = 1'b1;
    wait_cycles(1);
    stick_clr = 1'b0;
    wait_cycles(1);
  endtask

  task automatic inject_raw(input logic [65:0] blk);
    env.gen.push_raw(blk);
    env.gen.wait_done();
    wait_cycles(30);
  endtask

  task automatic check_case(input string name,
                            input bit exp_bad,
                            input bit exp_seq,
                            input bit exp_full,
                            input bit exp_partial,
                            input bit exp_lock_lost,
                            input bit exp_agent_err);
    $display("[NEG] %s: bad=%0b seq=%0b full_E=%0b partial_E=%0b lock_lost=%0b agent_err=%0d",
             name, pcs_bad_seen, pcs_seq_seen,
             full_rx_error_detected, partial_rx_error_detected,
             lock_lost_seen, agent_error_count);

    if (pcs_bad_seen          != exp_bad)       fail({name, ": rx_bad_block inesperado"});
    if (pcs_seq_seen          != exp_seq)       fail({name, ": rx_sequence_error inesperado"});
    if (full_rx_error_detected!= exp_full)      fail({name, ": full /E/ inesperado"});
    if (partial_rx_error_detected != exp_partial)fail({name, ": partial /E/ inesperado"});
    if (lock_lost_seen        != exp_lock_lost) fail({name, ": perdida de lock inesperada"});
    if (exp_agent_err && agent_error_count == 0) fail({name, ": el monitor XGMII no conto error"});
  endtask

  // ---- main -----------------------------------------------------------------
  int fc0;
  int n;

  initial begin
    $display("[NEG] tb_step2_negative: SCRAMBLER_DISABLE=1, fuente=pcs_block_gen");

    start_env();
    wait_cycles(10);

    // 1) block type reservado 0x00 -> EBLOCK_T (todo /E/)
    begin_case();
    inject_raw({2'b01, 64'h0000_0000_0000_0000});
    check_case("reserved_bt_00", 1'b1, 1'b0, 1'b1, 1'b0, 1'b0, 1'b1);

    // 2) codigo de control ilegal 0x7F en C0 -> /E/ parcial
    begin_case();
    inject_raw({2'b01, {49'h0, 7'h7F, 8'h1E}});
    check_case("illegal_c_code", 1'b1, 1'b0, 1'b0, 1'b1, 1'b0, 1'b1);

    // 3) sync headers invalidos 00 y 11 -> /E/ full + perdida de lock
    begin_case();
    env.gen.push_bad_hdr(2'b00, 40);
    env.gen.push_bad_hdr(2'b11, 40);
    env.gen.wait_done();
    wait_cycles(800);   // dar tiempo a procesar los invalidos con el hold
    check_case("invalid_sync_headers", 1'b1, 1'b0, 1'b1, 1'b0, 1'b1, 1'b1);

    // 4) /T/ sin /S/ -> rx_sequence_error
    begin_case();
    inject_raw({2'b01, {56'h0, 8'h87}});
    check_case("terminate_without_start", 1'b0, 1'b1, 1'b0, 1'b0, 1'b0, 1'b1);

    // 5) TC15: un solo sync header invalido. El bloque se marca con /E/
    //    (full), pero 1 invalido no alcanza para perder block lock.
    begin_case();
    env.gen.push_bad_hdr(2'b00, 1);
    env.gen.wait_done();
    wait_cycles(50);
    check_case("single_invalid_sync", 1'b1, 1'b0, 1'b1, 1'b0, 1'b0, 1'b1);

    // 6) TC18: ordered set con O code invalido (0x1). El decodificador pone
    //    /E/ en la lane del ordered set, mantiene el lock y sigue.
    begin_case();
    begin
      xgmii_w_t w;
      pcs_blk_t eb;
      logic [65:0] blk;

      w       = '0;
      w.c     = 8'hF1;             // /Q/ en lane 0, idles en 4..7, datos 1..3
      w.d[7:0]   = X_SEQ;
      w.d[15:8]  = 8'hA5;
      w.d[23:16] = 8'h5A;
      w.d[31:24] = 8'h3C;
      for (int ln = 4; ln < 8; ln++)
        w.d[8*ln +: 8] = X_IDLE;
      eb  = encode_word(w, 1'b0);
      blk = {SYNC_CTRL, eb.payload};
      blk[35:32] = 4'h1;           // O code 0x1: no definido
      env.gen.push_raw(blk);
    end
    env.gen.wait_done();
    wait_cycles(50);
    check_case("invalid_o_code", 1'b1, 1'b0, 1'b0, 1'b1, 1'b0, 1'b1);

    // 7) TC12: /S/ dentro de una trama. El segundo start (con la trama
    //    todavia abierta) debe reportarse como rx_sequence_error.
    begin_case();
    begin
      xgmii_w_t w;
      pcs_blk_t eb;
      logic [65:0] blk;

      w      = '0;
      w.c    = 8'h01;              // start en lane 0 + 7 datos
      w.d[7:0] = X_START;
      for (int ln = 1; ln < 8; ln++)
        w.d[8*ln +: 8] = 8'hA5;
      eb  = encode_word(w, 1'b0);
      blk = {SYNC_CTRL, eb.payload};

      env.gen.push_raw(blk);       // primer /S/
      env.gen.push_raw(blk);       // segundo /S/ antes de /T/
    end
    env.gen.wait_done();
    wait_cycles(50);
    check_case("start_inside_frame", 1'b0, 1'b1, 1'b0, 1'b0, 1'b0, 1'b1);

    // 8) recovery: reset del RX, esperar lock y enviar una trama legal
    begin_case();

    fc0 = frame_count;
    env.gen.push_prbs_frame(100, 0, 1'b1);
    env.gen.wait_done();
    n = 0;
    while ((frame_count == fc0 || in_frame) && n < 6000) begin
      @(posedge clk);
      n++;
    end

    $display("[NEG] recovery: frames=%0d bad=%0b err=%0d prbs=%0b",
             frame_count - fc0, frame_bad, agent_error_count, prbs_locked);
    if (frame_count != fc0 + 1)     fail("recovery: no llego la trama");
    if (payload_byte_count != 100)  fail("recovery: payload incompleto");
    if (frame_bad !== 1'b0)         fail("recovery: frame_bad=1");
    if (agent_error_count != 0)     fail("recovery: quedaron errores XGMII");
    if (prbs_locked !== 1'b1)       fail("recovery: PRBS no lockeo");

    $display("[NEG] errores=%0d", errors);
    $display("[NEG] RESULTADO: %s", (errors == 0) ? "PASS" : "FAIL");
    $finish;
  end

endmodule

`default_nettype wire
