// --------------------- pcs_ref_pkg.sv ---------------------
// Modelo de referencia INDEPENDIENTE del RTL (escrito desde el estandar):
//   - IEEE 802.3 Cl.49 Fig. 49-7  : formatos de bloque 64b/66b
//   - IEEE 802.3 Cl.49.2.6        : scrambler G(x) = 1 + x^39 + x^58
//
// Convenciones (IMPORTANTE, verificar contra el RTL):
//   * XGMII: lane 0 = bits [7:0], ctrl[0] = lane 0.
//   * Payload de 64 bits: bit 0 = primer bit transmitido, block type en [7:0].
//   * Scrambler procesa bit 0 primero. Los 2 bits de sync header NO se scramblean.
// ---------------------
`timescale 1ns / 1ps

package pcs_ref_pkg;

  // ---- Caracteres de control XGMII (Cl.46) ----------------------------------
  localparam logic [7:0] X_IDLE  = 8'h07;
  localparam logic [7:0] X_LPI   = 8'h06;
  localparam logic [7:0] X_START = 8'hFB;
  localparam logic [7:0] X_TERM  = 8'hFD;
  localparam logic [7:0] X_ERROR = 8'hFE;
  localparam logic [7:0] X_SEQ   = 8'h9C;  // ordered set "sequence"  -> O code 0x0
  localparam logic [7:0] X_SIG   = 8'h5C;  // ordered set "signal"    -> O code 0xF

  // ---- Block types (Fig. 49-7) ----------------------------------------------
  localparam logic [7:0] BT_CTRL  = 8'h1E;  // C0 C1 C2 C3 C4 C5 C6 C7
  localparam logic [7:0] BT_C4_O4 = 8'h2D;  // C0 C1 C2 C3 O4 D5 D6 D7
  localparam logic [7:0] BT_C4_S4 = 8'h33;  // C0 C1 C2 C3 S4 D5 D6 D7
  localparam logic [7:0] BT_O0_S4 = 8'h66;  // O0 D1 D2 D3 S4 D5 D6 D7
  localparam logic [7:0] BT_O0_O4 = 8'h55;  // O0 D1 D2 D3 O4 D5 D6 D7
  localparam logic [7:0] BT_S0    = 8'h78;  // S0 D1 D2 D3 D4 D5 D6 D7
  localparam logic [7:0] BT_O0_C4 = 8'h4B;  // O0 D1 D2 D3 C4 C5 C6 C7
  // Terminate en lane k (k = 0..7)
  localparam logic [7:0] BT_T [8] = '{8'h87, 8'h99, 8'hAA, 8'hB4,
                                      8'hCC, 8'hD2, 8'hE1, 8'hFF};

  localparam logic [63:0] IDLE_BLOCK_PAYLOAD = {56'h0, BT_CTRL};

  // ---- Tipos ----------------------------------------------------------------
  typedef struct packed {
    logic [63:0] d;   // datos XGMII (8 lanes)
    logic [7:0]  c;   // control XGMII (1 = lane de control)
  } xgmii_w_t;

  typedef struct {
    bit          legal;          // la palabra XGMII es codificable segun Fig. 49-7
    bit          is_data;        // 1 = bloque de datos (sync "data"), 0 = control
    logic [63:0] payload;        // payload esperado (SIN scramblear)
    bit          in_frame_next;  // estado "dentro de trama" tras esta palabra
  } pcs_blk_t;

  // ---- Utilidades -----------------------------------------------------------
  function automatic bit is_idle_word(input xgmii_w_t w);
    return (w.c == 8'hFF) && (w.d == {8{X_IDLE}});
  endfunction

  // Caracter de control XGMII -> codigo de control de 7 bits
  function automatic bit to_c7(input logic [7:0] x, output logic [6:0] c7);
    c7 = 7'h00;
    case (x)
      X_IDLE:  begin c7 = 7'h00; return 1'b1; end
      X_LPI:   begin c7 = 7'h06; return 1'b1; end
      X_ERROR: begin c7 = 7'h1E; return 1'b1; end
      default: return 1'b0;
    endcase
  endfunction

  // Ordered set XGMII -> codigo O de 4 bits
  function automatic bit to_o4(input logic [7:0] x, output logic [3:0] o4);
    o4 = 4'h0;
    case (x)
      X_SEQ:   begin o4 = 4'h0; return 1'b1; end
      X_SIG:   begin o4 = 4'hF; return 1'b1; end
      default: return 1'b0;
    endcase
  endfunction

  // Empaqueta los codigos de control de las lanes first..last (7 bits c/u)
  // a partir del bit "pos" del payload. Devuelve 0 si alguna lane no es
  // un caracter de control codificable.
  function automatic bit pack_ctrl(input  xgmii_w_t    w,
                                   input  int          first,
                                   input  int          last,
                                   input  int          pos,
                                   inout  logic [63:0] pl);
    logic [6:0] c7;
    int         p;
    p = pos;
    for (int ln = first; ln <= last; ln++) begin
      if (!w.c[ln])                   return 1'b0;
      if (!to_c7(w.d[8*ln +: 8], c7)) return 1'b0;
      pl[p +: 7] = c7;
      p += 7;
    end
    return 1'b1;
  endfunction

  // ---- Encoder de referencia (una palabra XGMII -> un bloque) ---------------
  // in_frame = 1 si la palabra anterior dejo una trama abierta (S sin T).
  // legal = 0 => el estandar pide EBLOCK_T (todo /E/); esta fase no lo compara.
  function automatic pcs_blk_t encode_word(input xgmii_w_t w, input bit in_frame);
    pcs_blk_t    r;
    logic [63:0] pl;
    logic [3:0]  o0, o4;
    logic [7:0]  tmask, d0, d4;

    r  = '{legal: 1'b0, is_data: 1'b0, payload: '0, in_frame_next: 1'b0};
    pl = '0;
    d0 = w.d[7:0];
    d4 = w.d[39:32];

    // ------------------------- dentro de una trama ---------------------------
    if (in_frame) begin
      // 8 lanes de datos puros -> bloque DATA (sync 10), payload = w.d
      if (w.c == 8'h00) begin
        r = '{legal: 1'b1, is_data: 1'b1, payload: w.d, in_frame_next: 1'b1};
        return r;
      end
      // Busca /T/: las lanes k..7 son control y la lane k es TERMINATE.
      // El block type depende de la lane donde cae /T/ (BT_T[k]).
      for (int k = 0; k < 8; k++) begin
        tmask = 8'hFF << k;                       // lanes k..7 de control
        if (w.c == tmask && w.d[8*k +: 8] == X_TERM) begin
          pl[7:0] = BT_T[k];
          for (int i = 0; i < k; i++) pl[8+8*i +: 8] = w.d[8*i +: 8];
          // codigos de control de las lanes k+1..7 desde el bit 15+7k
          if (pack_ctrl(w, k+1, 7, 15+7*k, pl))
            r = '{legal: 1'b1, is_data: 1'b0, payload: pl, in_frame_next: 1'b0};
          return r;
        end
      end
      return r;
    end

    // ------------------------- fuera de trama --------------------------------
    // C0..C7 (idles / errores) -> BT_CTRL + 7 bits de codigo por lane
    if (w.c == 8'hFF) begin
      pl[7:0] = BT_CTRL;
      if (pack_ctrl(w, 0, 7, 8, pl))
        r = '{legal: 1'b1, is_data: 1'b0, payload: pl, in_frame_next: 1'b0};
      return r;
    end

    // S0 D1..D7 -> BT_S0 (inicio de trama en lane 0)
    if (w.c == 8'h01 && d0 == X_START) begin
      r = '{legal: 1'b1, is_data: 1'b0,
            payload: {w.d[63:8], BT_S0}, in_frame_next: 1'b1};
      return r;
    end

    // C0..C3 + (S4 | O4) + D5..D7 -> BT_C4_S4 o BT_C4_O4
    if (w.c == 8'h1F) begin
      if (d4 == X_START) begin
        pl[7:0] = BT_C4_S4;
        if (pack_ctrl(w, 0, 3, 8, pl)) begin
          pl[63:40] = w.d[63:40];
          r = '{legal: 1'b1, is_data: 1'b0, payload: pl, in_frame_next: 1'b1};
        end
      end else if (to_o4(d4, o4)) begin
        pl[7:0] = BT_C4_O4;
        if (pack_ctrl(w, 0, 3, 8, pl)) begin
          pl[39:36] = o4;
          pl[63:40] = w.d[63:40];
          r = '{legal: 1'b1, is_data: 1'b0, payload: pl, in_frame_next: 1'b0};
        end
      end
      return r;
    end

    // O0 D1..D3 + (S4 | O4) + D5..D7 -> BT_O0_S4 o BT_O0_O4
    if (w.c == 8'h11 && to_o4(d0, o0)) begin
      pl[31:8]  = w.d[31:8];
      pl[35:32] = o0;
      pl[63:40] = w.d[63:40];
      if (d4 == X_START) begin
        pl[7:0] = BT_O0_S4;
        r = '{legal: 1'b1, is_data: 1'b0, payload: pl, in_frame_next: 1'b1};
      end else if (to_o4(d4, o4)) begin
        pl[7:0]   = BT_O0_O4;
        pl[39:36] = o4;
        r = '{legal: 1'b1, is_data: 1'b0, payload: pl, in_frame_next: 1'b0};
      end
      return r;
    end

    // O0 D1..D3 + C4..C7 -> BT_O0_C4
    if (w.c == 8'hF1 && to_o4(d0, o0)) begin
      pl[7:0]   = BT_O0_C4;
      pl[31:8]  = w.d[31:8];
      pl[35:32] = o0;
      if (pack_ctrl(w, 4, 7, 36, pl))
        r = '{legal: 1'b1, is_data: 1'b0, payload: pl, in_frame_next: 1'b0};
      return r;
    end

    return r;  // ilegal: ninguna combinacion de la Fig. 49-7
  endfunction

  // ---- Encoder de referencia para palabras XGMII ILEGALES -------------------
  // El PCS TX de Taxi tiene dos reacciones distintas, y el modelo debe
  // predecir las dos para poder compararlas:
  //
  //   1) palabra todo-control (c = 8'hFF):
  //      conserva BT_CTRL y reemplaza por /E/ SOLO las lanes cuyo codigo de
  //      control no esta definido (o que son datos con ctrl=1).
  //      tx_bad_block = 1.
  //
  //   2) cualquier otra palabra sin formato valido:
  //      EBLOCK_T = BT_CTRL + las 8 C codes en /E/.
  //      tx_bad_block = 1.
  //
  // bad = 1 si el DUT debe activar tx_bad_block con esta palabra.
  // Las palabras legales NO pasan por aca: se codifican con encode_word().
  // ---------------------
  function automatic pcs_blk_t encode_error(input xgmii_w_t w, output bit bad);
    pcs_blk_t   r;
    logic [6:0] c7;
    int         ln;

    r   = '{legal: 1'b0, is_data: 1'b0, payload: '0, in_frame_next: 1'b0};
    bad = 1'b0;
    r.payload[7:0] = BT_CTRL;

    if (w.c == 8'hFF) begin
      // --------------------- todo control: /E/ por lane invalida ------------
      for (ln = 0; ln < 8; ln++) begin
        if (to_c7(w.d[8*ln +: 8], c7))
          r.payload[8+7*ln +: 7] = c7;
        else begin
          r.payload[8+7*ln +: 7] = 7'h1E;
          bad = 1'b1;
        end
      end
    end else begin
      // --------------------- sin formato: EBLOCK_T -------------------------
      for (ln = 0; ln < 8; ln++)
        r.payload[8+7*ln +: 7] = 7'h1E;
      bad = 1'b1;
    end

    return r;
  endfunction

  // ---- Scrambler / descrambler autosincronizado: 1 + x^39 + x^58 -----------
  // st[0] = bit mas reciente. Taps en st[38] (x^-39) y st[57] (x^-58).
  // Scrambler:   realimenta con el bit SCRAMBLEADO.
  // Descrambler: realimenta con el bit RECIBIDO.
  //
  // El lazo se actualiza dentro del for: por eso st[38]/st[57] van cambiando
  // a medida que se procesan los 64 bits. Eso reproduce el polinomio bit a bit.
  function automatic logic [63:0] scramble(input logic [63:0] din,
                                           ref   logic [57:0] st);
    logic [63:0] s;
    for (int i = 0; i < 64; i++) begin
      s[i] = din[i] ^ st[38] ^ st[57];  // tap x^39 y x^58
      st   = {st[56:0], s[i]};          // el bit nuevo entra en st[0]
    end
    return s;
  endfunction

  function automatic logic [63:0] descramble(input logic [63:0] rx,
                                             ref   logic [57:0] st);
    logic [63:0] d;
    for (int i = 0; i < 64; i++) begin
      d[i] = rx[i] ^ st[38] ^ st[57];
      st   = {st[56:0], rx[i]};         // realimenta el bit recibido, no el dato
    end
    return d;
  endfunction

  // ---- Autotest del modelo (independiente del RTL) --------------------------
  // Respuesta al impulso del scrambler con din[0] = 1 y estado inicial 0.
  // De G(x) = 1 + x^39 + x^58 se obtienen unos en las posiciones
  //   0, 39, 58, 78, 116, 117, 136, ...
  // En los primeros dos bloques de 64 bits: 0, 39, 58 | 14, 52, 53.
  // Ademas comprueba que el descrambler recupera el impulso.
  //
  // Nota de convencion: en {a, b} de SystemVerilog el ultimo elemento es el
  // LSB, por lo que en st = {st[56:0], s[i]} el bit nuevo entra en st[0]:
  // st[38] es el bit de hace 39 pasos y st[57] el de hace 58 pasos.
  function automatic bit scrambler_selftest(output string msg);
    logic [57:0] st_tx, st_rx;
    logic [63:0] din, b0, b1, d0, d1;
    bit          exp;

    st_tx = '0;
    din   = '0;
    din[0] = 1'b1;

    b0 = scramble(din, st_tx);   // bits 0..63
    din = '0;
    b1 = scramble(din, st_tx);   // bits 64..127

    for (int i = 0; i < 64; i++) begin
      exp = (i == 0) || (i == 39) || (i == 58);
      if (b0[i] !== exp) begin
        msg = $sformatf("scrambler bloque0 bit %0d: esperado %0b, obtenido %0b", i, exp, b0[i]);
        return 1'b0;
      end
      exp = (i == 14) || (i == 52) || (i == 53);
      if (b1[i] !== exp) begin
        msg = $sformatf("scrambler bloque1 offset %0d: esperado %0b, obtenido %0b", i, exp, b1[i]);
        return 1'b0;
      end
    end

    st_rx = '0;
    d0 = descramble(b0, st_rx);
    d1 = descramble(b1, st_rx);
    if (d0 !== 64'h0000_0000_0000_0001) begin
      msg = $sformatf("descrambler bloque0: esperado 0x...0001, obtenido %016h", d0);
      return 1'b0;
    end
    if (d1 !== 64'h0000_0000_0000_0000) begin
      msg = $sformatf("descrambler bloque1: esperado 0, obtenido %016h", d1);
      return 1'b0;
    end

    msg = "impulso 0,39,58,78,116,117 OK; descrambler OK";
    return 1'b1;
  endfunction

endpackage
