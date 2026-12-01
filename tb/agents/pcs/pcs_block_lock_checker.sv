// --------------------- pcs_block_lock_checker.sv (Checker 3) ---------------------
// Monitor pasivo del block lock (IEEE 802.3 Cl.49, Fig. 49-14).
// Verifica propiedades en los flancos de rx_block_lock:
//   - adquisicion: los ultimos 64 headers PROCESADOS son validos;
//   - perdida: >=16 invalidos en los ultimos 64 procesados;
//   - timing del bitslip (alto/bajo) y que no se pida con lock activo.
//
// "Procesado" = serdes_rx_hdr_valid && !bitslip && !hold_bajo.
// ---------------------
`timescale 1ns / 1ps
`default_nettype none

module pcs_block_lock_checker #(
  // Ciclos que el bitslip queda en alto. El frame_sync de Taxi usa HIGH_CYCLES+1
  // (ver pcs_rx_env). Debe coincidir con el RTL.
  parameter int HIGH_CYCLES = 1,
  // Ciclos minimos entre dos pulsos de bitslip consecutivos.
  parameter int LOW_CYCLES  = 7
) (
  input  wire logic        clk,                 // reloj del PCS RX
  input  wire logic        rst,                 // reset asincrono, activo en alto (rx_rst)
  input  wire logic        clear_errors,        // limpia los contadores vh_cnt e ih_cnt

  input  wire logic [1:0]  serdes_rx_hdr,       // sync header recibido: 2'b10 data, 2'b01 control
  input  wire logic        serdes_rx_hdr_valid, // indica que serdes_rx_hdr es un header nuevo
  input  wire logic        serdes_rx_bitslip,   // pulso que desplaza el stream 1 bit (lo emite el DUT)
  input  wire logic        serdes_rx_reset_req, // pedido de reinicio de la busqueda de bloque
  input  wire logic        rx_block_lock,       // estado de lock que reporta el DUT

  output logic [31:0]      valid_hdr_count,       // headers validos procesados
  output logic [31:0]      invalid_hdr_count,     // headers invalidos procesados
  output logic [31:0]      lock_acquisitions,     // flancos de subida de rx_block_lock
  output logic [31:0]      lock_losses,           // flancos de bajada de rx_block_lock
  output logic [31:0]      lock_criteria_errors,  // veces que el lock/perdida no cumplio el criterio
  output logic [31:0]      bitslip_pulses,        // pulsos de bitslip observados
  output logic [31:0]      bitslip_timing_errors, // pulsos con alto o separacion fuera de rango
  output logic [31:0]      bitslip_while_locked,  // bitslips emitidos con rx_block_lock=1
  output logic [31:0]      reset_req_pulses,      // flancos de subida de serdes_rx_reset_req
  output logic [6:0]       min_low_gap,           // menor separacion (ciclos) entre bitslips; 7'h7F si no hubo
  output logic             all_ok                 // 1 si no hubo ningun error de criterio, timing ni slip con lock
);

  logic        hdr_ok;          // 1 si el header actual es 2'b10 o 2'b01
  logic        prev_lock;       // rx_block_lock del ciclo anterior (para detectar flancos)
  logic        prev_bitslip;    // serdes_rx_bitslip del ciclo anterior (para detectar flancos)
  logic        prev_reset_req;  // serdes_rx_reset_req del ciclo anterior (para detectar flancos)

  logic [63:0] valid_hist;      // historial de los ultimos 64 headers procesados; bit 0 = el mas reciente, 1 = header valido
  int unsigned hist_cnt;        // cuantos headers procesados hay en valid_hist, saturado en 64
  logic [3:0]  ignore_cnt;      // cuenta regresiva de ciclos a ignorar tras un bitslip

  int unsigned high_cnt;        // ciclos que el bitslip estuvo en alto
  int unsigned low_cnt;         // ciclos desde que bajo el bitslip hasta el siguiente pulso
  bit          seen_pulse;      // 1 tras el primer pulso de bitslip (ya hay separacion que medir)
  int unsigned min_low;         // menor separacion medida entre bitslips; 7'h7F = sin medir

  int unsigned vh_cnt;          // contador de headers validos (se limpia con clear_errors)
  int unsigned ih_cnt;          // contador de headers invalidos (se limpia con clear_errors)
  int unsigned acq_cnt;         // total de adquisiciones de lock
  int unsigned loss_cnt;        // total de perdidas de lock
  int unsigned crit_err;        // total de violaciones del criterio de lock
  int unsigned pulse_cnt;       // total de pulsos de bitslip
  int unsigned timing_err;      // total de errores de timing de bitslip
  int unsigned slip_locked;     // total de bitslips con lock activo
  int unsigned reset_cnt;       // total de pedidos de reset de busqueda

  // Un header es valido si es data (10) o control (01). 00 y 11 son invalidos en Cl.49.
  assign hdr_ok = (serdes_rx_hdr == 2'b10) || (serdes_rx_hdr == 2'b01);

  // --------------------- que cuenta como header procesado ---------------------
  // Durante bitslip el stream esta corriendo: los headers no son confiables.
  // ignore cubre el pulso de bitslip y los LOW_CYCLES posteriores.
  wire ignore    = serdes_rx_bitslip || (ignore_cnt != 0);  // 1 mientras el stream esta en transicion
  wire processed = serdes_rx_hdr_valid && !ignore;          // 1 si este header entra al historial

  // Historial siguiente: si el header se procesa, entra por el bit 0 y se desplaza el resto.
  wire [63:0] hist_eff = processed ? {valid_hist[62:0], hdr_ok} : valid_hist;
  // Cantidad de headers en el historial despues de este ciclo (satura en 64).
  wire [6:0]  cnt_eff  = (processed && hist_cnt < 64) ? (hist_cnt + 1) : hist_cnt;

  // Cuenta los bits en 1 de un vector de 64 bits.
  function automatic int unsigned count_ones(input logic [63:0] v);
    int unsigned c;   // acumulador
    c = 0;
    for (int i = 0; i < 64; i++) c += v[i];
    return c;
  endfunction

  // Mascara con los cnt_eff bits menos significativos en 1: solo cuentan los headers realmente cargados.
  wire [63:0] mask = (cnt_eff >= 64) ? '1 : ((64'd1 << cnt_eff) - 64'd1);
  // Cantidad de headers INVALIDOS entre los ultimos procesados (los que tienen su bit en 0 dentro de la mascara).
  wire [31:0] inv_last = count_ones(~hist_eff & mask);

  // Cuenta regresiva de ignore: al detectar bitslip se carga LOW_CYCLES y baja hasta cero.
  always_ff @(posedge clk or posedge rst) begin
    if (rst) ignore_cnt <= '0;
    else if (serdes_rx_bitslip) ignore_cnt <= 4'(LOW_CYCLES);
    else if (ignore_cnt != 0)   ignore_cnt <= ignore_cnt - 1'b1;
  end

  // Historial de headers, contadores de validos/invalidos y deteccion de flancos de lock.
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
        // Se registra el header en el historial y se cuenta como valido o invalido.
        valid_hist <= hist_eff;
        hist_cnt   <= cnt_eff;
        if (hdr_ok) vh_cnt <= vh_cnt + 1'b1;
        else        ih_cnt <= ih_cnt + 1'b1;
      end

      // clear_errors vuelve a cero los contadores de headers. Va despues de "processed",
      // por lo que, si ambos ocurren en el mismo ciclo, gana clear_errors.
      if (clear_errors) begin
        vh_cnt <= 0;
        ih_cnt <= 0;
      end

      if (rx_block_lock && !prev_lock) begin
        // --------------------- adquisicion de lock ---------------------
        // El estandar exige 64 headers validos consecutivos. Si el historial
        // esta lleno y tiene algun 0, el lock se adquirio antes de tiempo.
        acq_cnt <= acq_cnt + 1'b1;
        if (cnt_eff >= 64 && hist_eff != '1) begin
          crit_err <= crit_err + 1'b1;
          $display("[BLK_LOCK_CHK] t=%0t lock con headers invalidos en los ultimos 64 procesados", $time);
        end
      end

      if (!rx_block_lock && prev_lock) begin
        // --------------------- perdida de lock ---------------------
        // Se pierde con 16 o mas invalidos en los ultimos 64. Si perdio con
        // menos, el RTL se adelanto.
        loss_cnt <= loss_cnt + 1'b1;
        if (inv_last < 16) begin
          crit_err <= crit_err + 1'b1;
          $display("[BLK_LOCK_CHK] t=%0t perdida con solo %0d invalidos en los ultimos 64", $time, inv_last);
        end
      end

      prev_lock <= rx_block_lock;   // memoria del lock para detectar el flanco en el siguiente ciclo
    end
  end

  // Medicion de bitslip (alto, separacion entre pulsos), reset_req y verificacion de slip con lock.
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
      // Flanco de subida de reset_req.
      if (serdes_rx_reset_req && !prev_reset_req)
        reset_cnt <= reset_cnt + 1'b1;

      if (serdes_rx_bitslip && !prev_bitslip) begin
        // Inicio de un pulso de bitslip. low_cnt+1 es la separacion desde el pulso anterior.
        pulse_cnt <= pulse_cnt + 1'b1;
        // Separacion menor que LOW_CYCLES: timing incorrecto.
        if (seen_pulse && ((low_cnt + 1) < LOW_CYCLES)) begin
          timing_err <= timing_err + 1'b1;
          $display("[BLK_LOCK_CHK] t=%0t bitslip con separacion baja %0d (min %0d)",
                   $time, low_cnt + 1, LOW_CYCLES);
        end
        // Guarda la menor separacion observada.
        if (seen_pulse && ((low_cnt + 1) < min_low)) min_low <= low_cnt + 1;
        high_cnt <= 1;   // el pulso ya lleva un ciclo en alto
        low_cnt  <= 0;   // reinicia la medicion de la separacion
        if (rx_block_lock) begin
          // Bitslip mientras el lock esta activo: no debe ocurrir.
          slip_locked <= slip_locked + 1'b1;
          $display("[BLK_LOCK_CHK] t=%0t bitslip con rx_block_lock=1", $time);
        end
      end else if (serdes_rx_bitslip) begin
        high_cnt <= high_cnt + 1;   // sigue el pulso en alto, se cuentan los ciclos
      end else if (prev_bitslip) begin
        // El pulso acaba de bajar: el alto debe durar exactamente HIGH_CYCLES.
        if (high_cnt != HIGH_CYCLES) begin
          timing_err <= timing_err + 1'b1;
          $display("[BLK_LOCK_CHK] t=%0t bitslip alto %0d ciclos (esperado %0d)",
                   $time, high_cnt, HIGH_CYCLES);
        end
        seen_pulse <= 1'b1;   // desde aqui ya se pueden medir separaciones
        low_cnt    <= 0;
      end else if (seen_pulse) begin
        low_cnt <= low_cnt + 1;   // cuenta los ciclos en bajo entre pulsos
      end

      prev_bitslip   <= serdes_rx_bitslip;   // memoria para detectar flancos
      prev_reset_req <= serdes_rx_reset_req;
    end
  end

  // Salidas: los contadores internos se exponen con nombres de metrica.
  assign valid_hdr_count       = vh_cnt;
  assign invalid_hdr_count     = ih_cnt;
  assign lock_acquisitions     = acq_cnt;
  assign lock_losses           = loss_cnt;
  assign lock_criteria_errors  = crit_err;
  assign bitslip_pulses        = pulse_cnt;
  assign bitslip_timing_errors = timing_err;
  assign bitslip_while_locked  = slip_locked;
  assign reset_req_pulses      = reset_cnt;
  assign min_low_gap           = (min_low == 7'h7F) ? 7'h7F : min_low[6:0];   // 7'h7F = nunca se midio

  // Pasa si no hubo violaciones de criterio, de timing ni bitslips con lock activo.
  assign all_ok = (crit_err == 0) && (timing_err == 0) && (slip_locked == 0);

endmodule

`default_nettype wire