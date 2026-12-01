// --------------------- pcs_tx_checker.sv  --  Checker 1 ---------------------
// Checker 1: PCS TX (10GBASE-R)
//
// Idea: NO depende del agente ni de la PRBS. Monitorea lo que REALMENTE entra
// al DUT (XGMII) y lo que sale (serdes hdr + data), y compara:
//
//   XGMII word --encode_word()--> bloque esperado  (cola de entrada)
//   serdes_tx_data --descramble()--> bloque recibido
//   comparar: sync header + payload de 64 bits
//
// Checks:
//   1. sync header valido (solo "data" o "ctrl", nunca 00 / 11)
//   2. sync header coincide con el tipo de bloque esperado
//   3. payload descrambleado == payload esperado (valida encoder + scrambler)
//   4. sin X/Z en la salida
//   5. bloques sin palabra de entrada correspondiente / palabras sin bloque
//   6. recurrencia del scrambler en bloques de datos con payload 0:
//        s[n] = s[n-39] ^ s[n-58]
//   7. cobertura por tipo de bloque comparado
//
// Notas de diseno:
//   * El descrambler es autosincronizante: el primer bloque tras reset solo
//     "primea" el estado (sus primeros 58 bits dependen del estado inicial
//     del DUT) y no se compara.
//   * La alineacion entrada<->salida (latencia del DUT) se resuelve sola: se
//     descartan bloques hasta que uno coincide con la primera palabra NO idle.
//   * Esta fase asume estimulo LEGAL por defecto. Con expect_errors=1 tambien
//     compara palabras ILEGALES contra el bloque de error que debe emitir el
//     DUT (EBLOCK_T o /E/ inline). Sin expect_errors, las palabras ilegales se
//     cuentan en stim_illegal y no se comparan.
// ---------------------
`timescale 1ns / 1ps

module pcs_tx_checker
  import pcs_ref_pkg::*;
#(
  // Convencion de sync header en el puerto serdes_tx_hdr[1:0]:
  //   bit 0 se transmite primero => "data" = 2'b10, "ctrl" = 2'b01 (numerico).
  // Verificado contra el RTL y la Fig. 49-7 (ver DEBUG_FIRST_N).
  parameter logic [1:0] SYNC_DATA     = 2'b10,
  parameter logic [1:0] SYNC_CTRL     = 2'b01,
  parameter int         MAX_PRE_ALIGN = 64,  // bloques que se toleran antes de alinear
  parameter int         END_PENDING_MAX = 4, // palabras sin emitir toleradas al final
  parameter int         DEBUG_FIRST_N = 0    // imprime los primeros N bloques
) (
  input wire logic        clk,
  input wire logic        rst,
  input wire logic        enable,       // 0 = checker deshabilitado (no compara)
  input wire logic        expect_errors,// 1 = compara palabras ILEGALES (EBLOCK_T)

  // ---- Entrada al DUT (XGMII, 64 bits) --------------------------------------
  input wire logic [63:0] xgmii_txd,
  input wire logic [7:0]  xgmii_txc,
  input wire logic        xgmii_tx_valid,   // tie a 1'b1 si el DUT no lo tiene

  // ---- Salida del DUT (SerDes) ----------------------------------------------
  input wire logic [63:0] serdes_tx_data,
  input wire logic [1:0]  serdes_tx_hdr,
  input wire logic        serdes_tx_valid,  // data_valid && hdr_valid; 1'b1 si no existe

  // ---- Resultados -----------------------------------------------------------
  output logic [31:0]     blocks_seen       = '0,
  output logic [31:0]     blocks_checked    = '0,
  output logic [31:0]     hdr_errors        = '0,
  output logic [31:0]     mismatch_errors   = '0,
  output logic [31:0]     unmatched_blocks  = '0,
  output logic [31:0]     stim_illegal      = '0,
  output logic [31:0]     zero_rec_errors   = '0,
  output logic [31:0]     zero_rec_blocks   = '0,
  output logic [31:0]     error_blocks_checked = '0,
  output logic [31:0]     error_mismatch       = '0,
  output logic            aligned           = 1'b0,
  output logic            all_ok
);

  // ---------------------------------------------------------------------------
  xgmii_w_t    in_q[$];          // palabras que entraron al DUT (en orden)
  logic [57:0] dscr_state;       // estado del descrambler de referencia
  bit          ref_in_frame;     // estado "dentro de trama" del modelo
  int unsigned n_blk;            // bloques validos desde el ultimo reset
  int unsigned pre_align;        // bloques descartados antes de alinear

  // Historia del scrambler (bits crudos, continuos, SIN sync header)
  logic [57:0] scr_hist_q;

  // Cobertura por tipo de bloque comparado (indice = block type)
  int unsigned bt_count[256];
  int unsigned data_blocks;

  assign all_ok = aligned
               && (blocks_checked  > 0)
               && (hdr_errors      == 0)
               && (mismatch_errors == 0)
               && (unmatched_blocks == 0)
               && (stim_illegal    == 0)
               && (zero_rec_errors == 0)
               && (error_mismatch  == 0);

  // ---------------------------------------------------------------------------
  // Cuenta cobertura del bloque que se acaba de comparar.
  task automatic count_cov(input pcs_blk_t eb);
    if (eb.is_data) begin
      data_blocks++;
    end else begin
      bt_count[eb.payload[7:0]]++;
    end
  endtask

  // ---------------------------------------------------------------------------
  // Recurrencia del scrambler con entrada cero: s[n] = s[n-39] ^ s[n-58].
  // h0 = historia (bits crudos) ANTES de este bloque; raw = bloque actual.
  task automatic check_zero_rec(input logic [63:0] raw, input logic [57:0] h0);
    logic [57:0] h;
    bit          exp;
    int unsigned e;
    h = h0;
    e = 0;
    for (int i = 0; i < 64; i++) begin
      exp = h[38] ^ h[57];
      if (raw[i] !== exp) e++;
      h = {h[56:0], raw[i]};
    end
    zero_rec_blocks++;
    zero_rec_errors += e;
    if (e != 0)
      $error("[PCS_TX_CHK] recurrencia scrambler: %0d bit(s) no cumplen S[n]=S[n-39]^S[n-58] en el bloque actual",
             e);
  endtask

  // ---------------------------------------------------------------------------
  task automatic process_block(input logic [1:0] hdr, input logic [63:0] raw);
    logic [63:0] pl;
    logic [57:0] h0;
    xgmii_w_t    w;
    pcs_blk_t    eb;
    pcs_blk_t    ee;      // bloque esperado para una palabra ilegal
    bit          bad_exp; // tx_bad_block esperado (no se compara aca)
    bit          is_data;
    bit          zero_data;
    int unsigned idx;

    idx = n_blk;
    n_blk++;
    blocks_seen++;

    // Historia del scrambler ANTES de este bloque (para el check de recurrencia)
    h0 = scr_hist_q;

    // El descrambler avanza SIEMPRE con cada bloque valido (aunque el header sea malo)
    pl = descramble(raw, dscr_state);

    // La historia del scrambler tambien avanza siempre (los 64 bits de payload)
    for (int i = 0; i < 64; i++) scr_hist_q = {scr_hist_q[56:0], raw[i]};

    if (DEBUG_FIRST_N > 0 && int'(idx) < DEBUG_FIRST_N)
      $display("[PCS_TX_CHK] t=%0t blk%0d hdr=%b raw=%h descr=%h",
               $time, idx, hdr, raw, pl);

    // 4. X/Z en la salida
    if ((^{hdr, raw}) === 1'bx) begin
      hdr_errors++;
      $error("[PCS_TX_CHK] blk%0d: X/Z en la salida hdr=%b data=%h", idx, hdr, raw);
      return;
    end

    // 1. header valido
    if (hdr != SYNC_DATA && hdr != SYNC_CTRL) begin
      hdr_errors++;
      $error("[PCS_TX_CHK] blk%0d: sync header invalido (%b)", idx, hdr);
      return;
    end
    is_data = (hdr == SYNC_DATA);

    // El primer bloque solo primea el descrambler
    if (idx == 0) return;

    // ------------------------ fase de alineacion -----------------------------
    // El DUT tiene latencia. No hace falta conocerla: se descartan las palabras
    // idle iniciales y se espera hasta que el bloque recibido coincida con la
    // primera palabra NO idle. Ese es el punto de alineacion.
    if (!aligned) begin
      // Las palabras idle iniciales no sirven para alinear: se descartan
      while (in_q.size() > 0 && is_idle_word(in_q[0])) void'(in_q.pop_front());

      if (in_q.size() == 0) begin
        pre_align++;                 // todavia no se envio nada no-idle
        return;
      end

      w  = in_q[0];
      eb = encode_word(w, 1'b0);
      if (!eb.legal) begin
        if (expect_errors) begin
          // El primer bloque no-idle es un error: tambien sirve para alinear.
          ee = encode_error(w, bad_exp);
          if (is_data == ee.is_data && pl == ee.payload) begin
            void'(in_q.pop_front());
            ref_in_frame = 1'b0;
            aligned      = 1'b1;
            error_blocks_checked++;
          end else begin
            error_mismatch++;
            $error("[PCS_TX_CHK] blk%0d: primer bloque de error distinto | xgmii d=%h c=%b | esperado=%h recibido(descr)=%h",
                   idx, w.d, w.c, ee.payload, pl);
            void'(in_q.pop_front());
          end
        end else begin
          stim_illegal++;
          $error("[PCS_TX_CHK] primera palabra no-idle es ILEGAL: d=%h c=%b", w.d, w.c);
          void'(in_q.pop_front());
        end
        return;
      end

      if (is_data == eb.is_data && pl == eb.payload) begin
        // Coincidio: a partir de aca entrada y salida avanzan 1:1.
        void'(in_q.pop_front());
        ref_in_frame = eb.in_frame_next;
        aligned      = 1'b1;
        blocks_checked++;
        count_cov(eb);
        zero_data = eb.is_data && (eb.payload == '0);
        if (zero_data) check_zero_rec(raw, h0);
      end else begin
        pre_align++;
        if (int'(pre_align) > MAX_PRE_ALIGN) begin
          mismatch_errors++;
          $error("[PCS_TX_CHK] sin alinear tras %0d bloques. Esperado(1ra no-idle): hdr_data=%0b pl=%h | Recibido: hdr_data=%0b pl=%h",
                 pre_align, eb.is_data, eb.payload, is_data, pl);
          pre_align = 0;  // evita inundar el log
        end
      end
      return;
    end

    // ------------------------ comparacion 1:1 --------------------------------
    if (in_q.size() == 0) begin
      unmatched_blocks++;
      $error("[PCS_TX_CHK] blk%0d: bloque de salida sin palabra de entrada (hdr=%b pl=%h)",
             idx, hdr, pl);
      return;
    end

    w  = in_q.pop_front();
    eb = encode_word(w, ref_in_frame);

    if (!eb.legal) begin
      if (expect_errors) begin
        // --------------------- palabra ilegal: se compara el error ----------
        // El DUT debe emitir EBLOCK_T o un bloque de control con /E/ inline,
        // segun el contexto. encode_error() modela las dos reacciones.
        ee = encode_error(w, bad_exp);
        if (is_data != ee.is_data) begin
          error_mismatch++;
          $error("[PCS_TX_CHK] blk%0d: header de error esperado=CTRL recibido=%s | xgmii d=%h c=%b",
                 idx, is_data ? "DATA" : "CTRL", w.d, w.c);
        end else if (pl !== ee.payload) begin
          error_mismatch++;
          $error("[PCS_TX_CHK] blk%0d: payload de error distinto | xgmii d=%h c=%b | esperado=%h recibido(descr)=%h | bad=%0b",
                 idx, w.d, w.c, ee.payload, pl, bad_exp);
        end else begin
          error_blocks_checked++;
        end
      end else begin
        // Fase legal: una palabra ilegal es un error del estimulo, no del DUT.
        stim_illegal++;
        $warning("[PCS_TX_CHK] blk%0d: palabra XGMII ilegal d=%h c=%b (no se compara)",
                 idx, w.d, w.c);
      end
      ref_in_frame = 1'b0;
      return;
    end
    ref_in_frame = eb.in_frame_next;

    // 2. tipo de header
    if (is_data != eb.is_data) begin
      mismatch_errors++;
      $error("[PCS_TX_CHK] blk%0d: sync header esperado=%s recibido=%s | xgmii d=%h c=%b",
             idx, eb.is_data ? "DATA" : "CTRL", is_data ? "DATA" : "CTRL", w.d, w.c);
    end
    // 3. payload
    else if (pl !== eb.payload) begin
      mismatch_errors++;
      $error("[PCS_TX_CHK] blk%0d: payload distinto | xgmii d=%h c=%b | esperado=%h recibido(descr)=%h",
             idx, w.d, w.c, eb.payload, pl);
    end
    else begin
      blocks_checked++;
      count_cov(eb);
      zero_data = eb.is_data && (eb.payload == '0);
      if (zero_data) check_zero_rec(raw, h0);
    end
  endtask

  // ---------------------------------------------------------------------------
  always @(posedge clk) begin
    if (rst) begin
      in_q.delete();
      dscr_state    = '0;
      scr_hist_q    = '0;
      ref_in_frame  = 1'b0;
      aligned       = 1'b0;
      n_blk         = 0;
      pre_align     = 0;
    end else begin
      // Primero se registra la entrada, luego se procesa la salida
      // (cubre DUT con latencia 0).
      if (enable) begin
        if (xgmii_tx_valid)
          in_q.push_back('{d: xgmii_txd, c: xgmii_txc});
        if (serdes_tx_valid)
          process_block(serdes_tx_hdr, serdes_tx_data);
      end
    end
  end

  // ---------------------------------------------------------------------------
  final begin
    if (in_q.size() > END_PENDING_MAX)
      $error("[PCS_TX_CHK] %0d palabras XGMII entraron al DUT y nunca salieron como bloque",
             in_q.size());
    $display("[PCS_TX_CHK] ===== RESUMEN =====");
    $display("[PCS_TX_CHK] alineado=%0b vistos=%0d comparados=%0d", aligned, blocks_seen, blocks_checked);
    $display("[PCS_TX_CHK] hdr_err=%0d mismatch=%0d sin_par=%0d ilegales=%0d pendientes=%0d",
             hdr_errors, mismatch_errors, unmatched_blocks, stim_illegal, in_q.size());
    $display("[PCS_TX_CHK] errores: bloques=%0d mismatch=%0d expect_errors=%0b",
             error_blocks_checked, error_mismatch, expect_errors);
    $display("[PCS_TX_CHK] zeros: bloques=%0d errores_rec=%0d", zero_rec_blocks, zero_rec_errors);
    $display("[PCS_TX_CHK] cobertura: data=%0d", data_blocks);
    $display("[PCS_TX_CHK] BT 1E=%0d 2D=%0d 33=%0d 66=%0d 55=%0d 78=%0d 4B=%0d",
             bt_count[8'h1E], bt_count[8'h2D], bt_count[8'h33], bt_count[8'h66],
             bt_count[8'h55], bt_count[8'h78], bt_count[8'h4B]);
    $display("[PCS_TX_CHK] BT 87=%0d 99=%0d AA=%0d B4=%0d CC=%0d D2=%0d E1=%0d FF=%0d",
             bt_count[8'h87], bt_count[8'h99], bt_count[8'hAA], bt_count[8'hB4],
             bt_count[8'hCC], bt_count[8'hD2], bt_count[8'hE1], bt_count[8'hFF]);
    $display("[PCS_TX_CHK] RESULTADO: %s",
             (!enable) ? "PASS (deshabilitado)" :
             ((aligned && (blocks_checked > 0 || error_blocks_checked > 0) &&
               hdr_errors == 0 && mismatch_errors == 0 && unmatched_blocks == 0 &&
               stim_illegal == 0 && zero_rec_errors == 0 && error_mismatch == 0 &&
               in_q.size() <= END_PENDING_MAX) ? "PASS" : "FAIL"));
  end

endmodule
