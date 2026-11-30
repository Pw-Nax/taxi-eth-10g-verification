// =============================================================================
// tb_step1b_pcs_tx.sv — Paso 1B: AGENTE XGMII -> DUT PCS TX -> CHECKER 1
//
//   xgmii_tx_agent --XGMII--> [ taxi_eth_phy_10g_tx ] --serdes_tx_data/hdr--> pcs_tx_checker
//                        \______ (el checker tambien mira la entrada) ______/
//
// Casos (plusarg +CASE=<nombre>, default "all"):
//   smoke | start_lane0 | start_lane4 | term_lanes | lengths | back_to_back
//   | zeros | random
//
// Plusargs:
//   +CASE=<nombre>     ejecuta un caso (default: all)
//   +seed=<N>          semilla del caso random (default: 1)
//   +XGMII_TX_TRACE    traza palabra por palabra del agente
//
// Nota: los contadores del checker son ACUMULATIVOS (el rst solo limpia la
// alineacion, no los resultados). Por eso cada caso se verifica por DELTA con
// un snapshot tomado en begin_case().
// =============================================================================
`timescale 1ns / 1ps
`default_nettype none

module tb_step1b_pcs_tx;
  import eth_phy_10g_tb_pkg::*;

  // ---- reloj / reset ---------------------------------------------------------
  logic clk = 1'b0;
  logic rst = 1'b1;
  always #5 clk = ~clk;

  // ---- bus XGMII (agente -> DUT y checker) -----------------------------------
  logic [63:0] xgmii_txd;
  logic [7:0]  xgmii_txc;
  logic        xgmii_tx_valid;

  // ---- salida SerDes del DUT -------------------------------------------------
  logic [63:0] serdes_tx_data;
  logic        serdes_tx_data_valid;
  logic [1:0]  serdes_tx_hdr;
  logic        serdes_tx_hdr_valid;
  logic        tx_bad_block;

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

  // ---- DUT: PCS TX (puertos reales del RTL Taxi) -----------------------------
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
    .rst                    (rst),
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

  wire serdes_tx_valid = serdes_tx_data_valid & serdes_tx_hdr_valid;

  // ---- Checker 1 -------------------------------------------------------------
  logic [31:0] blocks_seen, blocks_checked, hdr_errors, mismatch_errors;
  logic [31:0] unmatched_blocks, stim_illegal, zero_rec_errors, zero_rec_blocks;
  logic        aligned, all_ok;

  pcs_tx_checker #(
    .SYNC_DATA     (2'b10),
    .SYNC_CTRL     (2'b01),
    .DEBUG_FIRST_N (8)
  ) chk1 (
    .clk             (clk),
    .rst             (rst),
    .xgmii_txd       (xgmii_txd),
    .xgmii_txc       (xgmii_txc),
    .xgmii_tx_valid  (xgmii_tx_valid),
    .serdes_tx_data  (serdes_tx_data),
    .serdes_tx_hdr   (serdes_tx_hdr),
    .serdes_tx_valid (serdes_tx_valid),
    .blocks_seen     (blocks_seen),
    .blocks_checked  (blocks_checked),
    .hdr_errors      (hdr_errors),
    .mismatch_errors (mismatch_errors),
    .unmatched_blocks(unmatched_blocks),
    .stim_illegal    (stim_illegal),
    .zero_rec_errors (zero_rec_errors),
    .zero_rec_blocks (zero_rec_blocks),
    .aligned         (aligned),
    .all_ok          (all_ok)
  );

  // ---- monitor de tx_bad_block (debe ser 0 con estimulo legal) ---------------
  int unsigned tx_bad_blocks = 0;
  always @(posedge clk) begin
    if (rst) tx_bad_blocks <= 0;
    else if (tx_bad_block) tx_bad_blocks <= tx_bad_blocks + 1;
  end

  // ---- contabilidad / helpers ------------------------------------------------
  int          errors = 0;
  int unsigned rng    = 1;
  string       case_name = "all";
  int unsigned seed      = 1;
  int          pa_ok     = 0;

  function automatic int unsigned rnd();
    rng = rng * 32'd1664525 + 32'd1013904223;
    return rng;
  endfunction

  // Tipos de bloque que interesan para cobertura
  localparam int NUM_BT = 15;
  localparam logic [7:0] BT_LIST[NUM_BT] = '{
    8'h1E, 8'h2D, 8'h33, 8'h66, 8'h55, 8'h78, 8'h4B,
    8'h87, 8'h99, 8'hAA, 8'hB4, 8'hCC, 8'hD2, 8'hE1, 8'hFF
  };

  int unsigned bt_snap[NUM_BT];
  int unsigned s_checked, s_mismatch, s_hdr, s_illegal, s_unmatched;
  int unsigned s_zrec, s_zblk, s_bad;

  function automatic int bt_index(input logic [7:0] bt);
    for (int i = 0; i < NUM_BT; i++)
      if (BT_LIST[i] == bt) return i;
    return -1;
  endfunction

  function automatic int unsigned bt_delta(input logic [7:0] bt);
    int i;
    i = bt_index(bt);
    if (i < 0) return 0;
    return chk1.bt_count[bt] - bt_snap[i];
  endfunction

  task automatic fail(input string msg);
    $display("[TB1B] ERROR: %s", msg);
    errors++;
  endtask

  // Reinicia agente + checker (el DUT ignora rst, su scrambler sigue corriendo).
  task automatic begin_case(input string name);
    $display("[TB1B] ===== caso %s =====", name);
    rst <= 1'b1;
    repeat (4) @(posedge clk);
    rst <= 1'b0;
    repeat (8) @(posedge clk);
    gen1.init();
    gen1.tx_word_trace = $test$plusargs("XGMII_TX_TRACE");

    // snapshot de contadores acumulativos
    s_checked   = blocks_checked;
    s_mismatch  = mismatch_errors;
    s_hdr       = hdr_errors;
    s_illegal   = stim_illegal;
    s_unmatched = unmatched_blocks;
    s_zrec      = zero_rec_errors;
    s_zblk      = zero_rec_blocks;
    s_bad       = tx_bad_blocks;
    for (int i = 0; i < NUM_BT; i++) bt_snap[i] = chk1.bt_count[BT_LIST[i]];

    gen1.push_idles(8);
  endtask

  // Drena, verifica el caso (por delta) y reporta.
  task automatic end_case(input string name);
    int unsigned dc, dm, dh, di, du, dz, db, dzblk;

    gen1.wait_done();
    gen1.push_idles(32);
    gen1.wait_done();
    repeat (10) @(posedge clk);

    dc    = blocks_checked  - s_checked;
    dm    = mismatch_errors - s_mismatch;
    dh    = hdr_errors      - s_hdr;
    di    = stim_illegal    - s_illegal;
    du    = unmatched_blocks - s_unmatched;
    dz    = zero_rec_errors - s_zrec;
    dzblk = zero_rec_blocks - s_zblk;
    db    = tx_bad_blocks   - s_bad;

    $display("[TB1B] %s: aligned=%0b checked(+%0d) mismatch(+%0d) hdr(+%0d) illegal(+%0d) sin_par(+%0d) zrec(+%0d/%0d) badblk(+%0d)",
             name, aligned, dc, dm, dh, di, du, dz, dzblk, db);

    if (aligned !== 1'b1)  fail({name, ": no quedo alineado"});
    if (dc == 0)           fail({name, ": no se comparo ningun bloque"});
    if (dm != 0)           fail({name, ": mismatch_errors != 0"});
    if (dh != 0)           fail({name, ": hdr_errors != 0"});
    if (di != 0)           fail({name, ": stim_illegal != 0 (estimulo no codificable)"});
    if (du != 0)           fail({name, ": unmatched_blocks != 0"});
    if (dz != 0)           fail({name, ": recurrencia del scrambler != 0"});
    if (db != 0)           fail({name, ": tx_bad_block se activo con estimulo legal"});
  endtask

  task automatic send_prbs(input int nbytes, input int start_lane);
    gen1.push_prbs_frame(nbytes, start_lane, 1'b1);
  endtask

  // ---- casos -----------------------------------------------------------------
  task automatic case_smoke();
    begin_case("smoke");
    send_prbs(64, 0);
    end_case("smoke");
  endtask

  task automatic case_start_lane0();
    begin_case("start_lane0");
    send_prbs(64, 0);
    end_case("start_lane0");
    if (bt_delta(8'h78) == 0) fail("start_lane0: no se comparo ningun bloque 0x78");
  endtask

  task automatic case_start_lane4();
    begin_case("start_lane4");
    send_prbs(64, 4);
    end_case("start_lane4");
    if (bt_delta(8'h33) == 0) fail("start_lane4: no se comparo ningun bloque 0x33");
  endtask

  task automatic case_term_lanes();
    begin_case("term_lanes");
    // start 0: len 7..14 -> /T/ en lanes 0..7 (0x87..0xFF)
    for (int n = 7; n <= 14; n++) begin
      send_prbs(n, 0);
      gen1.push_idles(2);
    end
    // start 4: len 3..10 -> /T/ en lanes 0..7
    for (int n = 3; n <= 10; n++) begin
      send_prbs(n, 4);
      gen1.push_idles(2);
    end
    end_case("term_lanes");
    for (int i = 0; i < 8; i++) begin
      logic [7:0] bt;
      bt = pcs_ref_pkg::BT_T[i];
      if (bt_delta(bt) == 0)
        fail($sformatf("term_lanes: no se comparo el bloque TERM lane %0d (0x%02h)", i, bt));
    end
  endtask

  task automatic case_lengths();
    begin_case("lengths");
    send_prbs(7,    0); gen1.push_idles(2);   // minima con start 0
    send_prbs(3,    4); gen1.push_idles(2);   // minima con start 4
    send_prbs(63,   0); gen1.push_idles(2);
    send_prbs(64,   0); gen1.push_idles(2);
    send_prbs(65,   4); gen1.push_idles(2);
    send_prbs(1517, 0); gen1.push_idles(2);
    send_prbs(1518, 0); gen1.push_idles(2);
    send_prbs(9001, 0); gen1.push_idles(2);
    send_prbs(9000, 4); gen1.push_idles(2);
    end_case("lengths");
  endtask

  task automatic case_back_to_back();
    begin_case("back_to_back");
    // gap minimo: sin idles entre tramas
    send_prbs(64, 0);
    send_prbs(63, 0);
    send_prbs(64, 4);
    send_prbs(7,  0);
    end_case("back_to_back");
  endtask

  task automatic case_zeros();
    logic [7:0] zeros[];
    begin_case("zeros");
    zeros = new[64];
    foreach (zeros[i]) zeros[i] = 8'h00;
    gen1.push_frame(zeros, 0, 1'b1);
    gen1.push_idles(4);
    zeros = new[65];
    foreach (zeros[i]) zeros[i] = 8'h00;
    gen1.push_frame(zeros, 0, 1'b1);
    end_case("zeros");
    if ((zero_rec_blocks - s_zblk) == 0)
      fail("zeros: el checker no verifico la recurrencia del scrambler (0 bloques de datos cero)");
  endtask

  task automatic case_random();
    logic [7:0] payload[];
    int len;
    int lane;
    int unsigned r;
    begin_case("random");
    for (int f = 0; f < 6; f++) begin
      lane = (rnd() & 1) ? 4 : 0;
      len  = (lane == 0) ? (7 + (rnd() % 200)) : (3 + (rnd() % 200));
      payload = new[len];
      foreach (payload[i]) begin
        r = rnd();
        payload[i] = r[7:0];
      end
      gen1.push_frame(payload, lane, 1'b1);
      gen1.push_idles(1 + (rnd() % 6));
    end
    end_case("random");
  endtask

  // ---- main ------------------------------------------------------------------
  initial begin
    pa_ok = $value$plusargs("CASE=%s", case_name);
    pa_ok = $value$plusargs("seed=%d", seed);
    rng = seed;

    $display("[TB1B] DUT=taxi_eth_phy_10g_tx  SCRAMBLER_DISABLE=0  PRBS31_ENABLE=0");
    $display("[TB1B] SYNC_DATA=2'b10  SYNC_CTRL=2'b01  caso=%s  seed=%0d", case_name, seed);

    if (case_name == "all" || case_name == "smoke")       case_smoke();
    if (case_name == "all" || case_name == "start_lane0") case_start_lane0();
    if (case_name == "all" || case_name == "start_lane4") case_start_lane4();
    if (case_name == "all" || case_name == "term_lanes")  case_term_lanes();
    if (case_name == "all" || case_name == "lengths")     case_lengths();
    if (case_name == "all" || case_name == "back_to_back")case_back_to_back();
    if (case_name == "all" || case_name == "zeros")       case_zeros();
    if (case_name == "all" || case_name == "random")      case_random();

    $display("[TB1B] errores=%0d", errors);
    $display("[TB1B] RESULTADO: %s", (errors == 0) ? "PASS" : "FAIL");
    $finish;
  end

  // ---- watchdog --------------------------------------------------------------
  initial begin
    repeat (500000) @(posedge clk);
    $display("[TB1B] ERROR: timeout de simulacion");
    $display("[TB1B] RESULTADO: FAIL");
    $finish;
  end

endmodule

`default_nettype wire
