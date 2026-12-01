// =============================================================================
// tb_step2_rx.sv — Paso 2: barrido de skew sobre el PCS RX
//
// Fuente: pcs_block_gen (independiente) o DUT TX (loopback, +LOOPBACK).
// Canal:  pcs_pma_channel (skew 0..65 + bitslip + reset_req).
// Check:  xgmii_rx_agent (Checker 2) + status del DUT.
//
// Plusargs:
//   +FULL_SWEEP   barre los 66 offsets (0..65); si no, 13 representativos
//   +LOOPBACK     fuente = DUT TX en vez de pcs_block_gen
//
// Ademas de la trama de 100 bytes por skew, en skew=0 se envia una trama
// larga de 300 bytes para cubrir la perdida de block lock por headers
// invalidos (16 consecutivos). Sin esta trama, un SYNC_DATA mal definido en
// frame_sync (mutante M06) pasaria desapercibido.
// =============================================================================
`timescale 1ns / 1ps
`default_nettype none

module tb_step2_rx;

  localparam int  CLK_HALF_NS     = 5;      // 100 MHz
  parameter  time WATCHDOG_TIMEOUT = 10ms;

  logic clk = 1'b0;
  logic tx_rst = 1'b1;
  logic rx_rst = 1'b1;
  logic checker_rst = 1'b1;
  logic clear_errors = 1'b0;
  logic rx_src_sel = 1'b0;
  logic [6:0] skew = 7'd0;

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

  logic [6:0]  pma_slip_count;
  logic [6:0]  pma_skew_eff;

  // Checker 3 (block lock)
  logic [31:0] blk_valid_hdr_count;
  logic [31:0] blk_invalid_hdr_count;
  logic [31:0] blk_lock_acquisitions;
  logic [31:0] blk_lock_losses;
  logic [31:0] blk_lock_criteria_errors;
  logic [31:0] blk_bitslip_pulses;
  logic [31:0] blk_bitslip_timing_errors;
  logic [31:0] blk_bitslip_while_locked;
  logic [6:0]  blk_min_low_gap;
  logic        blk_all_ok;

  logic [63:0] xgmii_rxd;
  logic [7:0]  xgmii_rxc;

  always #(CLK_HALF_NS) clk = ~clk;

  initial begin
    #(WATCHDOG_TIMEOUT);
    $fatal(1, "[TIMEOUT] [%m] limite global de simulacion");
  end

  pcs_rx_env #(
    .SCRAMBLER_DISABLE  (1'b0),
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

  // ---- helpers --------------------------------------------------------------
  int errors   = 0;
  bit loopback = 1'b0;
  int skews[];                 // offsets a barrer (module-level: xsim explicit)
  int lock_cyc = 0;
  int loss_before = 0;
  int acq_before  = 0;

  task automatic wait_cycles(input int n);
    repeat (n) begin
      @(posedge clk);
      #1ps;
    end
  endtask

  task automatic start_env();
    tx_rst       = 1'b1;
    rx_rst       = 1'b1;
    checker_rst  = 1'b1;
    clear_errors = 1'b0;
    rx_src_sel   = loopback;

    env.gen.init();
    wait_cycles(2);

    // Primero TX/gen: llena la ventana del canal con bloques reales.
    tx_rst = 1'b0;
    wait_cycles(30);

    // Después RX: arranca con la ventana ya primada.
    rx_rst = 1'b0;
    wait_cycles(4);
    checker_rst = 1'b0;
    wait_cycles(2);
  endtask

  task automatic wait_lock(input int timeout);
    int n = 0;
    while (rx_block_lock !== 1'b1 && n < timeout) begin
      @(posedge clk);
      n++;
    end
    lock_cyc = n;
    if (rx_block_lock !== 1'b1) begin
      $display("[ERROR] [%m] sin lock tras %0d ciclos (skew=%0d slip=%0d skew_eff=%0d)",
               n, skew, pma_slip_count, pma_skew_eff);
      errors++;
    end
  endtask

  task automatic wait_unlock(input int timeout);
    int n = 0;
    while (rx_block_lock !== 1'b0 && n < timeout) begin
      @(posedge clk);
      n++;
    end
    if (rx_block_lock !== 1'b0) begin
      $display("[ERROR] [%m] no se perdio lock tras %0d ciclos", n);
      errors++;
    end
  endtask

  task automatic check_frame(input int nbytes);
    int fc0;
    int pb0;
    int n;

    // Resetear el monitor XGMII después del lock (durante la adquisición ve basura)
    checker_rst = 1'b1;
    wait_cycles(2);
    checker_rst = 1'b0;
    wait_cycles(2);
    clear_errors = 1'b1;
    wait_cycles(1);
    clear_errors = 1'b0;

    fc0 = frame_count;
    pb0 = payload_byte_count;

    if (loopback) begin
      env.tx_agent.push_prbs_frame(nbytes, 0, 1'b1);
      env.tx_agent.wait_done();
    end else begin
      env.gen.push_prbs_frame(nbytes, 0, 1'b1);
      env.gen.wait_done();
    end

    n = 0;
    while ((frame_count == fc0 || in_frame) && n < 6000) begin
      @(posedge clk);
      n++;
    end

    if (frame_count != fc0 + 1) begin
      $display("[ERROR] [%m] skew=%0d: frame_count=%0d esperado=%0d (timeout=%0d)",
               skew, frame_count, fc0 + 1, n);
      errors++;
    end
    if (payload_byte_count - pb0 != nbytes) begin
      $display("[ERROR] [%m] skew=%0d: payload bytes=%0d esperado=%0d",
               skew, payload_byte_count - pb0, nbytes);
      errors++;
    end
    if (frame_bad !== 1'b0) begin
      $display("[ERROR] [%m] skew=%0d: frame_bad=1", skew);
      errors++;
    end
    if (agent_error_count != 0) begin
      $display("[ERROR] [%m] skew=%0d: agent_error_count=%0d", skew, agent_error_count);
      errors++;
    end
    if (prbs_locked !== 1'b1) begin
      $display("[ERROR] [%m] skew=%0d: PRBS no lockeo", skew);
      errors++;
    end
    if (in_frame !== 1'b0) begin
      $display("[ERROR] [%m] skew=%0d: quedo in_frame=1", skew);
      errors++;
    end
    if (tx_bad_block !== 1'b0) begin
      $display("[ERROR] [%m] skew=%0d: tx_bad_block=1", skew);
      errors++;
    end
    if (rx_bad_block !== 1'b0) begin
      $display("[ERROR] [%m] skew=%0d: rx_bad_block=1", skew);
      errors++;
    end
    if (rx_sequence_error !== 1'b0) begin
      $display("[ERROR] [%m] skew=%0d: rx_sequence_error=1", skew);
      errors++;
    end
  endtask

  // Trama larga: ademas de los checks de check_frame(), exige que el block
  // lock no se haya perdido. Una trama de 300 bytes tiene ~37 bloques de
  // datos; con SYNC_DATA mal definido se acumulan >=16 headers invalidos y
  // frame_sync pierde lock. Con el RTL correcto el lock debe seguir en 1.
  task automatic check_long_frame(input int nbytes);
    int loss0;

    loss0 = blk_lock_losses;
    check_frame(nbytes);

    if ((blk_lock_losses - loss0) != 0) begin
      $display("[ERROR] [%m] trama larga (%0d bytes): lock perdido %0d vez/veces",
               nbytes, blk_lock_losses - loss0);
      errors++;
    end
    if (rx_block_lock !== 1'b1) begin
      $display("[ERROR] [%m] trama larga (%0d bytes): rx_block_lock=%b al terminar",
               nbytes, rx_block_lock);
      errors++;
    end
    $display("[TB2] trama larga: bytes=%0d lock=%0b perdidas=%0d",
             nbytes, rx_block_lock, blk_lock_losses - loss0);
  endtask

  initial begin
    skews = '{0, 1, 2, 3, 7, 13, 16, 31, 32, 33, 63, 64, 65};

    if ($test$plusargs("FULL_SWEEP")) begin
      skews = new[66];
      foreach (skews[i]) skews[i] = i;
    end
    loopback = $test$plusargs("LOOPBACK");

    $display("[TB2] DUT=taxi_eth_phy_10g (RX)  offsets=%0d  fuente=%s",
             skews.size(), loopback ? "DUT TX (loopback)" : "pcs_block_gen");

    start_env();
    wait_cycles(10);

    foreach (skews[i]) begin
      skew = skews[i];
      $display("[TB2] ---- skew=%0d ----", skew);

      rx_rst = 1'b1;
      wait_cycles(2);
      rx_rst = 1'b0;

      wait_lock(8000);
      wait_cycles(2);

      if (rx_block_lock === 1'b1) begin
        $display("[TB2] skew=%0d: lock=1 ciclos=%0d slip=%0d skew_eff=%0d",
                 skew, lock_cyc, pma_slip_count, pma_skew_eff);

        if (lock_cyc < 64) begin
          $display("[ERROR] [%m] skew=%0d: lock en %0d ciclos (<64)", skew, lock_cyc);
          errors++;
        end
        if (pma_slip_count !== skew[6:0]) begin
          $display("[ERROR] [%m] skew=%0d: slip_count=%0d (esperado %0d)",
                   skew, pma_slip_count, skew);
          errors++;
        end
        if (blk_lock_criteria_errors != 0) begin
          $display("[ERROR] [%m] skew=%0d: criterio de lock violado (%0d)",
                   skew, blk_lock_criteria_errors);
          errors++;
        end
        if (blk_bitslip_timing_errors != 0) begin
          $display("[ERROR] [%m] skew=%0d: timing de bitslip (%0d, min_low=%0d)",
                   skew, blk_bitslip_timing_errors, blk_min_low_gap);
          errors++;
        end
        if (blk_bitslip_while_locked != 0) begin
          $display("[ERROR] [%m] skew=%0d: bitslip con lock activo (%0d)",
                   skew, blk_bitslip_while_locked);
          errors++;
        end
        if (blk_lock_acquisitions == 0) begin
          $display("[ERROR] [%m] skew=%0d: Checker 3 no vio la adquisicion", skew);
          errors++;
        end

        check_frame(100);

        // Cobertura de trama larga solo en el primer skew para no duplicar
        // runtime en el barrido.
        if (skew == 0)
          check_long_frame(300);
      end
    end

    // ---- pérdida y readquisición de lock (fuente independiente) ------------
    if (!loopback) begin
      $display("[TB2] ---- perdida/readquisicion de lock ----");
      skew = 7'd0;
      rx_rst = 1'b1;
      wait_cycles(2);
      rx_rst = 1'b0;
      wait_lock(8000);
      wait_cycles(2);

      loss_before = blk_lock_losses;
      acq_before  = blk_lock_acquisitions;

      env.gen.push_bad_hdr(2'b00, 80);
      env.gen.wait_done();

      wait_unlock(8000);
      wait_lock(20000);
      wait_cycles(2);

      if (blk_lock_losses <= loss_before) begin
        $display("[ERROR] [%m] el Checker 3 no vio la perdida de lock");
        errors++;
      end
      if (blk_lock_acquisitions <= acq_before) begin
        $display("[ERROR] [%m] el Checker 3 no vio la readquisicion de lock");
        errors++;
      end
      if (blk_lock_criteria_errors != 0) begin
        $display("[ERROR] [%m] criterio violado en perdida/readquisicion (%0d)",
                 blk_lock_criteria_errors);
        errors++;
      end
      if (blk_bitslip_timing_errors != 0) begin
        $display("[ERROR] [%m] timing de bitslip en perdida/readquisicion (%0d)",
                 blk_bitslip_timing_errors);
        errors++;
      end

      $display("[TB2] lock: acq=%0d loss=%0d bitslips=%0d min_low=%0d",
               blk_lock_acquisitions, blk_lock_losses,
               blk_bitslip_pulses, blk_min_low_gap);
      check_frame(100);
    end

    $display("[TB2] errores=%0d", errors);
    $display("[TB2] RESULTADO: %s", (errors == 0) ? "PASS" : "FAIL");
    $finish;
  end

endmodule

`default_nettype wire
