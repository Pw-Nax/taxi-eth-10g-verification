// --------------------- tc_common.svh ---------------------
// Helpers compartidos por los 20 casos del test plan.
//
// Este archivo se incluye DENTRO de tb_link, despues de los DUTs y de los
// checkers, para que las tareas puedan usar las mismas señales del banco.
// No se compila solo: es un fragmento de modulo.
// ---------------------

// Block types que interesan para cobertura (los mismos que tb_step1b).
localparam int NUM_BT = 15;
localparam logic [7:0] BT_LIST[NUM_BT] = '{
  8'h1E, 8'h2D, 8'h33, 8'h66, 8'h55, 8'h78, 8'h4B,
  8'h87, 8'h99, 8'hAA, 8'hB4, 8'hCC, 8'hD2, 8'hE1, 8'hFF
};

// Snapshot de los contadores acumulativos de Checker 1. El rst del checker
// limpia la alineacion, pero no los contadores; por eso cada caso se mide por
// diferencia contra la foto tomada al inicio.
int unsigned tx_snap_checked, tx_snap_mismatch, tx_snap_hdr;
int unsigned tx_snap_illegal, tx_snap_unmatched, tx_snap_zrec;
int unsigned tx_snap_zblk, tx_snap_bad, tx_snap_errchk, tx_snap_errmis;
int unsigned tx_bt_snap[NUM_BT];

function automatic int tx_bt_index(input logic [7:0] bt);
  for (int i = 0; i < NUM_BT; i++)
    if (BT_LIST[i] == bt) return i;
  return -1;
endfunction

// Cuantos bloques de ese BT comparo Checker 1 desde el inicio del caso.
function automatic int unsigned tx_bt_delta(input logic [7:0] bt);
  int i;
  i = tx_bt_index(bt);
  if (i < 0) return 0;
  return chk1.bt_count[bt] - tx_bt_snap[i];
endfunction

task automatic tx_snapshot();
  tx_snap_checked   = c1_blocks_checked;
  tx_snap_mismatch  = c1_mismatch_errors;
  tx_snap_hdr       = c1_hdr_errors;
  tx_snap_illegal   = c1_stim_illegal;
  tx_snap_unmatched = c1_unmatched_blocks;
  tx_snap_zrec      = c1_zero_rec_errors;
  tx_snap_zblk      = c1_zero_rec_blocks;
  tx_snap_bad       = tx_bad_blocks;
  tx_snap_errchk    = c1_error_blocks_checked;
  tx_snap_errmis    = c1_error_mismatch;
  for (int i = 0; i < NUM_BT; i++)
    tx_bt_snap[i] = chk1.bt_count[BT_LIST[i]];
endtask

// Prepara un caso de TX: habilita Checker 1, toma el snapshot y manda idles
// para que el checker se alinee. El reset del banco se hace antes, en
// reset_bench().
task automatic begin_tx_case(input string name);
  $display("[TESTPLAN] ---- %s ----", name);
  c1_enable     = 1'b1;
  expect_errors = 1'b0;
  legal_en      = 1'b0;             // cada caso lo habilita si su estimulo es legal
  gen1.tx_word_trace = $test$plusargs("XGMII_TX_TRACE");
  tx_snapshot();
  gen1.push_idles(8);
endtask

// Cierra un caso de TX legal: drena, compara por delta y exige cero errores.
task automatic end_tx_case(input string name);
  int unsigned dc, dm, dh, di, du, dz, dzblk, db;

  gen1.wait_done();
  gen1.push_idles(32);
  gen1.wait_done();
  repeat (10) @(posedge clk);

  dc    = c1_blocks_checked   - tx_snap_checked;
  dm    = c1_mismatch_errors  - tx_snap_mismatch;
  dh    = c1_hdr_errors       - tx_snap_hdr;
  di    = c1_stim_illegal     - tx_snap_illegal;
  du    = c1_unmatched_blocks - tx_snap_unmatched;
  dz    = c1_zero_rec_errors  - tx_snap_zrec;
  dzblk = c1_zero_rec_blocks  - tx_snap_zblk;
  db    = tx_bad_blocks       - tx_snap_bad;

  $display("[TESTPLAN] %s: checked(+%0d) mismatch(+%0d) hdr(+%0d) illegal(+%0d) sin_par(+%0d) zrec(+%0d/%0d) badblk(+%0d)",
           name, dc, dm, dh, di, du, dz, dzblk, db);

  if (c1_aligned !== 1'b1) fail({name, ": Checker 1 no quedo alineado"});
  if (dc == 0)             fail({name, ": no se comparo ningun bloque"});
  if (dm != 0)             fail({name, ": mismatch_errors != 0"});
  if (dh != 0)             fail({name, ": hdr_errors != 0"});
  if (di != 0)             fail({name, ": stim_illegal != 0"});
  if (du != 0)             fail({name, ": unmatched_blocks != 0"});
  if (dz != 0)             fail({name, ": recurrencia del scrambler != 0"});
  if (db != 0)             fail({name, ": tx_bad_block con estimulo legal"});
  if (legal_en && leg_errors != 0)
    fail($sformatf("%s: legalidad XGMII = %0d", name, leg_errors));
  c1_enable = 1'b0;
endtask

// Cierra un caso de TX con palabras XGMII ilegales. Ademas de no tener
// mismatch, exige que se haya comparado al menos un bloque de error y que
// tx_bad_block se haya activado.
task automatic end_tx_error_case(input string name);
  int unsigned dc, dm, dh, di, du, dz, db, dzblk, de, dem;

  gen1.wait_done();
  gen1.push_idles(32);
  gen1.wait_done();
  repeat (10) @(posedge clk);

  dc    = c1_blocks_checked       - tx_snap_checked;
  dm    = c1_mismatch_errors      - tx_snap_mismatch;
  dh    = c1_hdr_errors           - tx_snap_hdr;
  di    = c1_stim_illegal         - tx_snap_illegal;
  du    = c1_unmatched_blocks     - tx_snap_unmatched;
  dz    = c1_zero_rec_errors      - tx_snap_zrec;
  dzblk = c1_zero_rec_blocks      - tx_snap_zblk;
  db    = tx_bad_blocks           - tx_snap_bad;
  de    = c1_error_blocks_checked - tx_snap_errchk;
  dem   = c1_error_mismatch       - tx_snap_errmis;

  $display("[TESTPLAN] %s: checked(+%0d) errchk(+%0d/%0d) mismatch(+%0d) hdr(+%0d) illegal(+%0d) sin_par(+%0d) badblk(+%0d)",
           name, dc, de, dem, dm, dh, di, du, db);

  if (c1_aligned !== 1'b1) fail({name, ": Checker 1 no quedo alineado"});
  if (dc == 0)             fail({name, ": no se comparo ningun bloque legal"});
  if (de == 0)             fail({name, ": no se comparo ningun bloque de error"});
  if (dem != 0)            fail({name, ": error_mismatch != 0"});
  if (dm != 0)             fail({name, ": mismatch_errors != 0"});
  if (dh != 0)             fail({name, ": hdr_errors != 0"});
  if (di != 0)             fail({name, ": stim_illegal != 0"});
  if (du != 0)             fail({name, ": unmatched_blocks != 0"});
  if (dz != 0)             fail({name, ": recurrencia del scrambler != 0"});
  if (db == 0)             fail({name, ": tx_bad_block no se activo"});
  c1_enable = 1'b0;
endtask

// Prepara un caso de RX: espera lock, resetea Checker 2/3 y limpia los
// stickies. El reset del banco y la seleccion de fuente se hacen antes.
task automatic begin_rx_case(input string name);
  $display("[TESTPLAN] ---- %s ----", name);
  c1_enable = 1'b0;
  legal_en  = 1'b0;
  wait_lock(20000);
  reset_rx_checkers();
  rx_clear_stickies();
  wait_cycles(2);
endtask

// Compara los sintomas observados en el RX contra lo esperado.
//   exp_bad/exp_seq : rx_bad_block / rx_sequence_error
//   exp_full/exp_partial : /E/ completo o parcial en XGMII
//   exp_lock_lost   : el lock se cayo en algun momento
//   exp_agent_err   : el monitor XGMII conto al menos un error
task automatic check_rx_case(input string name,
                             input bit exp_bad,
                             input bit exp_seq,
                             input bit exp_full,
                             input bit exp_partial,
                             input bit exp_lock_lost,
                             input bit exp_agent_err);
  $display("[TESTPLAN] %s: bad=%0b seq=%0b full_E=%0b partial_E=%0b lock_lost=%0b agent_err=%0d",
           name, pcs_bad_seen, pcs_seq_seen,
           c2_full_error, c2_partial_error, lock_lost_seen, c2_agent_error_count);

  if (pcs_bad_seen     != exp_bad)     fail({name, ": rx_bad_block inesperado"});
  if (pcs_seq_seen     != exp_seq)     fail({name, ": rx_sequence_error inesperado"});
  if (c2_full_error    != exp_full)    fail({name, ": full /E/ inesperado"});
  if (c2_partial_error != exp_partial) fail({name, ": partial /E/ inesperado"});
  if (lock_lost_seen   != exp_lock_lost) fail({name, ": perdida de lock inesperada"});
  if (exp_agent_err && c2_agent_error_count == 0)
    fail({name, ": el monitor XGMII no conto ningun error"});
endtask

// Inyecta un bloque 66b ya decodificado. Gen2 lo scramblea (raw=0), asi el RX
// normal lo descramblea y ve exactamente el payload pedido. Se usa para
// provocar BT reservado, C code invalido u O code invalido sin necesidad de
// SCRAMBLER_DISABLE.
task automatic rx_push_decoded(input logic [1:0] hdr, input logic [63:0] payload);
  gen2.push_block(hdr, payload, 1'b0);
  gen2.wait_done();
  wait_cycles(50);
endtask

// Inyecta n bloques con un sync header invalido. El payload es irrelevante:
// el RX descarta el bloque y actualiza el descrambler con los bits recibidos.
task automatic rx_push_bad_hdr(input logic [1:0] hdr, input int n);
  gen2.push_bad_hdr(hdr, n);
  gen2.wait_done();
  wait_cycles(50);
endtask

// Codifica una palabra XGMII con el modelo de referencia y la inyecta como
// bloque (scrambleada por Gen2). Sirve para armar casos que necesitan una
// secuencia concreta de bloques (/S/ dentro de trama, O code invalido, etc.).
task automatic rx_push_encoded(input xgmii_w_t w, input bit in_frame);
  pcs_blk_t eb;
  eb = encode_word(w, in_frame);
  if (!eb.legal) begin
    fail("rx_push_encoded: palabra XGMII no codificable");
    return;
  end
  gen2.push_block(eb.is_data ? SYNC_DATA : SYNC_CTRL, eb.payload, 1'b0);
  gen2.wait_done();
  wait_cycles(50);
endtask
