# Guía de defensa — PCS 10GBASE-R de Taxi

Esta guía explica el entorno de verificación del PCS de `taxi_eth_phy_10g`:
qué hay en cada archivo, cómo fluye un dato, qué línea de código hace qué y
qué conviene tener memorizado para defender el trabajo.

El RTL de Taxi **no se modifica**: vive en `submodule/` y está pinneado a
`cc70b270b910d369ab1ad7b3855e76399fd461f1`. Todo lo que está en `tb/`, `sim/`
y `docs/` es nuestro.

---

## 1. Árbol del proyecto

```text
taxi-eth-10g-verification/
├── docs/
│   ├── GUIA_PCS.md                  <- esta guía
│   ├── COBERTURA_TEST_PLAN.md       <- plan CSV vs tests implementados
│   ├── apunte.md                    <- notas de estudio
│   ├── 802.3-Clause46-XGMII.pdf     <- estándar XGMII
│   ├── 802.3-Clause49-10GBaseR-PCS.pdf
│   └── Test Plan - Ethernet - PCS.csv
│
├── S1_Handoff_Agente/
│   ├── CONTEXTO.md                  <- estado, hallazgos y pendientes
│   └── artefactos/                  <- logs y árboles de corridas viejas
│
├── sim/
│   ├── run.sh                       <- wrapper: list / all / un test / mutants
│   ├── run_sim.tcl                  <- xvlog + xelab + xsim + parseo PASS/FAIL
│   ├── check_rtl_unchanged.sh       <- guard del pin de Taxi
│   ├── filelist_rtl.f               <- archivos RTL de Taxi
│   ├── filelist_tb.f                <- infraestructura del TB (no el top)
│   ├── mutants/
│   │   ├── run_mutants.py           <- mutation testing
│   │   └── README.md
│   ├── results/                     <- logs, summary.txt, mutants_summary.txt
│   └── build/                       <- artefactos xsim (gitignored)
│
├── tb/
│   ├── common/                      <- paquetes y modelos de referencia
│   │   ├── eth_phy_10g_tb_pkg.sv    <- constantes Cl.46/49 y tipos
│   │   ├── lfsr_prbs_pkg.sv         <- PRBS31 en software
│   │   └── pcs_ref_pkg.sv           <- encoder 64b/66b + scrambler de referencia
│   │
│   ├── agents/
│   │   ├── xgmii/
│   │   │   ├── xgmii_tx_agent.sv    <- Gen 1: genera XGMII
│   │   │   ├── xgmii_tx_driver.svh  <- saca palabras de la FIFO
│   │   │   ├── xgmii_tx_stimulus.svh<- arma tramas / PRBS / idles
│   │   │   ├── xgmii_rx_agent.sv    <- Checker 2: monitor XGMII
│   │   │   └── xgmii_legality_checker.sv <- legalidad Clause 46
│   │   └── pcs/
│   │       ├── pcs_tx_checker.sv    <- Checker 1: encoder + scrambler TX
│   │       ├── pcs_block_lock_checker.sv <- Checker 3: lock/bitslip
│   │       └── lfsr_prbs_check.sv   <- checker de PRBS31
│   │
│   ├── generators/
│   │   └── pcs_block_gen.sv         <- Gen 2: bloques 66b independientes
│   │
│   ├── channel/
│   │   └── pcs_pma_channel.sv       <- PMA: skew 0..65 + bitslip
│   │
│   ├── env/
│   │   └── pcs_rx_env.sv            <- entorno RX híbrido
│   │
│   └── tests/
│       ├── xgmii/
│       │   └── tb_step1a_agent.sv   <- Gen 1 contra monitor + legalidad
│       └── pcs/
│           ├── tb_step0_smoke.sv    <- compila/elabora + autotest
│           ├── tb_step1b_pcs_tx.sv  <- TX contra Checker 1
│           ├── tb_step2_rx.sv       <- RX con skew/bitslip/lock
│           ├── tb_step2_negative.sv <- casos negativos del RX
│           ├── tb_eth10g_full.sv    <- banco único por casos
│           ├── tb_link.sv           <- top único de los 20 casos PCS
│           └── testcases/
│               ├── tc_common.svh    <- helpers compartidos
│               ├── tc00..tc13       <- casos TX (TC2/TC3/TC13 alias)
│               ├── tc15..tc19       <- casos RX (TC19 alias)
│               └── tc20_rx_skew.svh <- barrido de skew
│
└── submodule/                       <- Taxi (no se toca)
    └── src/
        ├── eth/rtl/
        │   ├── taxi_xgmii_baser_enc.sv       <- encoder 64b/66b
        │   ├── taxi_xgmii_baser_dec.sv       <- decoder 64b/66b
        │   ├── taxi_eth_phy_10g_tx.sv        <- TX completo
        │   ├── taxi_eth_phy_10g_tx_if.sv     <- scrambler + salida SerDes
        │   ├── taxi_eth_phy_10g_rx.sv        <- RX completo
        │   ├── taxi_eth_phy_10g_rx_if.sv     <- descrambler + status
        │   ├── taxi_eth_phy_10g_rx_frame_sync.sv <- block lock + bitslip
        │   ├── taxi_eth_phy_10g_rx_ber_mon.sv
        │   ├── taxi_eth_phy_10g_rx_watchdog.sv
        │   └── taxi_eth_phy_10g.sv           <- TX + RX
        └── lfsr/rtl/
            ├── taxi_lfsr.sv
            ├── taxi_lfsr_scramble.sv
            └── taxi_lfsr_descramble.sv
```

---

## 2. Flujo de datos

### TX

```text
Gen 1 (XGMII)
   │  xgmii_txd[63:0], xgmii_txc[7:0]
   ▼
taxi_xgmii_baser_enc      64b/66b: agrega sync header y block type
   │  encoded_tx_data, encoded_tx_hdr
   ▼
taxi_eth_phy_10g_tx_if    scrambler G(x) = 1 + x^39 + x^58
   │  serdes_tx_data, serdes_tx_hdr
   ▼
Checker 1                 compara contra el modelo de referencia
```

### RX

```text
Gen 2 (bloques 66b)  ó  DUT TX (loopback)
   │  blk_data, blk_hdr
   ▼
pcs_pma_channel          skew 0..65 + bitslip
   │  serdes_rx_data, serdes_rx_hdr
   ▼
taxi_eth_phy_10g_rx_if   descrambler
   │  encoded_rx_data
   ▼
taxi_xgmii_baser_dec     quita sync header, reconstruye XGMII
   │  xgmii_rxd, xgmii_rxc
   ▼
Checker 2 (xgmii_rx_agent)
```

En paralelo, `pcs_block_lock_checker` (Checker 3) mira los headers 66b y
`rx_block_lock`; no mira el XGMII.

---

## 3. Convenciones que hay que memorizar

| Concepto | Valor | Por qué |
|---|---|---|
| Ancho XGMII | 64 bits de datos + 8 de control | 8 lanes de 8 bits |
| Lane 0 | bits `[7:0]` | convención del estándar y del TB |
| Sync header data | `2'b10` | se transmite LSB primero |
| Sync header control | `2'b01` | idem |
| Headers inválidos | `2'b00`, `2'b11` | no son 64b/66b válidos |
| Payload de bloque | 64 bits | el sync header va aparte |
| Block type | `payload[7:0]` | Fig. 49-7 |
| Scrambler | `G(x) = 1 + x^39 + x^58` | Cl. 49.2.6 |
| Estado scrambler | 58 bits | polinomio de grado 58 |
| Taps | `st[38]` y `st[57]` | x^39 y x^58 |
| Lock | 64 headers válidos | Cl. 49 |
| Pérdida de lock | 16 inválidos en 64 | Cl. 49 |
| Skew del PMA | 0..65 bits | 66 posibles offsets |

Regla de oro: **el sync header no se scramblea**. El scrambler procesa los 64
bits de payload, bit 0 primero.

---

## 4. Parte por parte

### Parte 1 — `tb/common/eth_phy_10g_tb_pkg.sv`

Es el diccionario del testbench. No tiene lógica secuencial; solo define
constantes, tipos y funciones de consulta.

```systemverilog
// --------------------- anchos ---------------------
localparam int XGMII_DATA_W = 64;
localparam int XGMII_CTRL_W = 8;
localparam int BLOCK_W      = 66;  // 64 de payload + 2 de sync

// --------------------- sync headers ---------------------
localparam logic [1:0] SYNC_DATA = 2'b10;
localparam logic [1:0] SYNC_CTRL = 2'b01;
localparam logic [1:0] SYNC_INV_00 = 2'b00;
localparam logic [1:0] SYNC_INV_11 = 2'b11;
```

`xgmii_word_t` agrupa `data` y `ctrl` para pasarlos juntos por la FIFO.

Los `BT_*` son los block types de la Fig. 49-7:

| Block type | Significado |
|---|---|
| `0x1E` | bloque de control / idle |
| `0x78` | `/S/` en lane 0 |
| `0x33` | `/S/` en lane 4 |
| `0x87..0xFF` | `/T/` en lane 0..7 |
| `0x4B`, `0x2D`, `0x55`, `0x66` | ordered sets |

Las funciones `is_valid_sync`, `is_valid_c_code`, `is_valid_o_code` y
`get_block_type_name` se usan para checks y para logs legibles.

### Parte 2 — `tb/common/lfsr_prbs_pkg.sv`

Modelo de PRBS31 en software. Se usa para generar payload verificable.

```systemverilog
// --------------------- un byte de PRBS31 ---------------------
for (int i = 0; i < 8; i++) begin
  fb          = state[30] ^ state[27];  // x^31 + x^28 + 1
  out_byte[i] = invert ? ~fb : fb;      // el estándar invierte
  state       = {state[29:0], fb};      // shift LSB-first
end
```

- `prbs31_step_8b` genera 8 bits y devuelve el estado nuevo.
- `prbs31_seed_byte` hace lo inverso: reconstruye el estado a partir de bytes
  recibidos.

El seed por defecto es `31'h7FFFFFFF`. Cada trama reinicia el seed para que
cada una se pueda verificar de forma independiente.

### Parte 3 — `tb/common/pcs_ref_pkg.sv`

Es el **modelo de referencia independiente del RTL**. Está escrito desde el
estándar, no copiado de Taxi. Por eso sirve como juez.

#### `encode_word`

Traduce una palabra XGMII de 64 bits a un bloque 64b/66b esperado.

```systemverilog
if (in_frame) begin
  // --------------------- dentro de trama ---------------------
  if (w.c == 8'h00) begin
    // 8 lanes de datos puros
    r = '{legal: 1, is_data: 1, payload: w.d, in_frame_next: 1};
  end

  for (int k = 0; k < 8; k++) begin
    // busca /T/ en la lane k
    if (w.c == (8'hFF << k) && w.d[8*k +: 8] == X_TERM) begin
      pl[7:0] = BT_T[k];  // block type de terminate
      ...
      r = '{legal: 1, is_data: 0, payload: pl, in_frame_next: 0};
    end
  end
end
```

Fuera de trama reconoce:

- `C0..C7` (todo control) → `BT_CTRL`;
- `S0 D1..D7` → `BT_S0`;
- `C0..C3 + S4/O4 + D5..D7` → `BT_C4_S4` o `BT_C4_O4`;
- `O0 D1..D3 + S4/O4 + D5..D7` → `BT_O0_S4` o `BT_O0_O4`;
- `O0 D1..D3 + C4..C7` → `BT_O0_C4`.

Si nada coincide, `legal = 0`.

#### Scrambler y descrambler

```systemverilog
function automatic logic [63:0] scramble(input logic [63:0] din,
                                         ref   logic [57:0] st);
  for (int i = 0; i < 64; i++) begin
    s[i] = din[i] ^ st[38] ^ st[57];  // taps x^39 y x^58
    st   = {st[56:0], s[i]};          // realimenta el bit scrambleado
  end
  return s;
endfunction
```

El descrambler es igual, pero realimenta con el bit **recibido**:

```systemverilog
d[i] = rx[i] ^ st[38] ^ st[57];
st   = {st[56:0], rx[i]};
```

`scrambler_selftest()` verifica la respuesta al impulso: con `din[0]=1` y
estado 0, deben aparecer unos en las posiciones `0, 39, 58` del primer bloque
y `14, 52, 53` del segundo. También comprueba que el descrambler recupera el
impulso. Es el autotest que corre `tb_step0_smoke`.

### Parte 4 — Gen 1: `xgmii_tx_agent.sv` + `.svh`

Gen 1 genera XGMII. Tiene una cola dinámica de palabras:

```systemverilog
xgmii_word_t tx_queue[$];
```

El driver, en cada flanco:

```systemverilog
if (tx_queue.size() > 0) begin
  automatic xgmii_word_t word = tx_queue.pop_front();
  xgmii_txd <= word.data;
  xgmii_txc <= word.ctrl;
end else begin
  xgmii_txd <= IDLE_WORD.data;  // si no hay nada, idle
  xgmii_txc <= IDLE_WORD.ctrl;
end
xgmii_tx_valid <= 1'b1;          // el agente nunca se apaga
```

`push_frame` arma `/S/ + payload + /T/`:

```systemverilog
word = set_byte(IDLE_WORD, start_lane, CTRL_START, 1'b1);
lane = start_lane + 1;
foreach (payload[i]) begin
  if (lane == 8) begin
    tx_queue.push_back(word);
    word = IDLE_WORD;
    lane = 0;
  end
  word = set_byte(word, lane, payload[i], 1'b0);
  lane++;
end
if (terminate) word = set_byte(word, lane, CTRL_TERMINATE, 1'b1);
tx_queue.push_back(word);
```

`push_prbs_frame` reinicia `prbs_tx_lfsr` en cada trama y genera `num_bytes`
bytes PRBS. Eso permite que Checker 2 valide cada trama desde cero.

### Parte 5 — Checker 2 y legalidad XGMII

#### `xgmii_rx_agent.sv` (Checker 2)

Es una FSM de 4 estados:

```systemverilog
typedef enum logic [1:0] {
  OUTSIDE_FRAME,    // esperando /S/
  EXPECT_DATA,      // vio /S/, exige al menos un dato
  IN_FRAME,         // dentro de la trama
  AFTER_TERMINATE   // vio /T/, exige idles
} lane_state_t;
```

Reglas principales:

```systemverilog
// --------------------- /S/ ---------------------
if (symbols[lane].is_start) begin
  // solo lane 0, o lane 4 con 4 idles antes
  if (lane == 0 || (lane == 4 && xgmii_rxc[3:0] == 4'hf &&
                    xgmii_rxd[31:0] == {4{CTRL_IDLE}})) begin
    frame_count++;
    lane_state = EXPECT_DATA;
  end else begin
    lane_error = 1;  // /S/ en lane ilegal
  end
end
```

```systemverilog
// --------------------- dentro de trama ---------------------
if (symbols[lane].is_data) begin
  payload_byte_count++;
  payload_byte_mask[lane] = 1;  // habilita PRBS en esa lane
end else if (symbols[lane].is_terminate) begin
  if (lane_state == EXPECT_DATA) lane_error = 1;  // /T/ sin datos
  lane_state = AFTER_TERMINATE;
end
```

El monitor también instancia `lfsr_prbs_check`, que compara cada byte de
payload contra el PRBS31 esperado. `frame_bad` se limpia con un `/S/` aceptado
y se pone con cualquier error de secuencia o de PRBS.

#### `xgmii_legality_checker.sv`

No verifica el DUT: verifica que **nuestro estímulo** sea legal según Cl. 46:

- dato fuera de trama → error;
- idle dentro de trama → error;
- `/S/` dentro de trama o en lane distinta de 0/4 → error;
- `/T/` fuera de trama o sin payload → error;
- ordered set dentro de trama o en lane ilegal → error;
- código de control desconocido → error.

Se habilita solo en los casos donde Gen 1 está activo.

### Parte 6 — Checker 1: `pcs_tx_checker.sv`

Es el checker más importante del TX. No depende de Gen 1 ni de la PRBS:
compara lo que entra al DUT contra lo que sale.

```systemverilog
xgmii_w_t in_q[$];          // palabras XGMII que entraron
logic [57:0] dscr_state;    // descrambler de referencia
```

En cada bloque de salida:

```systemverilog
// 1) descramblear lo que salio del DUT
pl = descramble(raw, dscr_state);

// 2) el primer bloque solo primea el descrambler
if (idx == 0) return;

// 3) alinear: descartar idles iniciales hasta que coincida
if (!aligned) begin
  while (in_q.size() > 0 && is_idle_word(in_q[0])) void'(in_q.pop_front());
  w  = in_q[0];
  eb = encode_word(w, 1'b0);
  if (is_data == eb.is_data && pl == eb.payload) begin
    void'(in_q.pop_front());
    aligned = 1'b1;
    blocks_checked++;
  end
  return;
end

// 4) comparacion 1:1
w  = in_q.pop_front();
eb = encode_word(w, ref_in_frame);
if (is_data != eb.is_data) mismatch_errors++;
else if (pl !== eb.payload) mismatch_errors++;
else blocks_checked++;
```

La alineación resuelve sola la latencia del DUT: se descartan bloques hasta
que uno coincide con la primera palabra no-idle. Por eso no hace falta conocer
la latencia exacta.

También verifica la recurrencia del scrambler en bloques de datos con payload
cero:

```systemverilog
exp = h[38] ^ h[57];  // S[n] = S[n-39] ^ S[n-58]
```

Eso detecta un scrambler que “parece andar” pero tiene el polinomio mal.

#### Modo de errores (`expect_errors`)

Para los casos negativos de TX, el checker tiene una entrada `expect_errors`.
Cuando vale 1, una palabra XGMII ilegal ya no se descarta: se compara contra
`pcs_ref_pkg::encode_error()`, que modela las dos reacciones del RTL:

```systemverilog
if (!eb.legal) begin
  if (expect_errors) begin
    ee = encode_error(w, bad_exp);
    if (pl !== ee.payload) error_mismatch++;
    else                   error_blocks_checked++;
  end else begin
    stim_illegal++;     // fase legal: la palabra ilegal es error del TB
  end
end
```

Las dos reacciones son:

1. **Palabra todo-control (`c = 8'hFF`)**: el RTL conserva `BT_CTRL` y
   reemplaza por `/E/` solo las lanes con código inválido. `tx_bad_block = 1`.
2. **Sin formato válido**: el RTL emite `EBLOCK_T` (todas las C codes en
   `/E/`, `BT = 0x1E`). `tx_bad_block = 1`.

El test verifica además que `tx_bad_block` se active y que una trama legal
posterior vuelva a compararse sin errores (recuperación).

### Parte 7 — Gen 2: `pcs_block_gen.sv`

Gen 2 no pasa por el DUT TX. Genera bloques 66b directamente con el modelo de
referencia:

```systemverilog
if (blk_q.size() > 0) begin
  b = blk_q.pop_front();
  blk_hdr  <= b.hdr;
  blk_data <= (b.raw || SCRAMBLER_DISABLE) ? b.data : scramble(b.data, st);
end else begin
  blk_hdr  <= SYNC_CTRL;
  blk_data <= SCRAMBLER_DISABLE ? IDLE_BLOCK_PAYLOAD
                                : scramble(IDLE_BLOCK_PAYLOAD, st);
end
```

- `push_raw` inyecta un bloque tal cual, sin scrambler: se usa en negativos.
- `push_bad_hdr` inyecta headers `00`/`11`.
- `push_prbs_frame` arma una trama XGMII con `encode_word` y la convierte en
  bloques.

El estado del scrambler arranca en `{58{1'b1}}`, igual que el RTL de Taxi.

### Parte 8 — PMA: `pcs_pma_channel.sv`

Modela el SerDes. Guarda dos palabras de 66 bits y arma una ventana de 132:

```systemverilog
window = {prev_word, curr_word};  // 132 bits
```

El offset efectivo es:

```systemverilog
skew_calc  = int'(skew) + BLOCK_W - int'(slip_q);
skew_eff_q = 7'(skew_calc % BLOCK_W);
```

Y se recorta el bloque:

```systemverilog
rx_block = window[(2*BLOCK_W-1) - skew_eff_q -: BLOCK_W];
```

Interpretación:

- `skew` es el offset que impone el canal (0..65 bits).
- `slip_q` cuenta cuántos bitslip pidió el RX.
- cuando `slip_q == skew`, `skew_eff = 0` y el bloque queda alineado.

Cada flanco de `serdes_rx_bitslip` incrementa `slip_q`; `serdes_rx_reset_req`
lo vuelve a 0.

### Parte 9 — Checker 3: `pcs_block_lock_checker.sv`

Verifica las propiedades del block lock sin mirar el XGMII. Mantiene una
historia de 64 headers **procesados**:

```systemverilog
wire ignore    = serdes_rx_bitslip || (ignore_cnt != 0);
wire processed = serdes_rx_hdr_valid && !ignore;
wire [63:0] hist_eff = processed ? {valid_hist[62:0], hdr_ok} : valid_hist;
```

`ignore` descarta los ciclos de bitslip y los `LOW_CYCLES` posteriores, porque
durante el desplazamiento los headers no son confiables.

Chequeos:

```systemverilog
// --------------------- adquisicion ---------------------
if (rx_block_lock && !prev_lock) begin
  if (cnt_eff >= 64 && hist_eff != '1)
    crit_err++;  // lock con algun header invalido en los ultimos 64
end

// --------------------- perdida ---------------------
if (!rx_block_lock && prev_lock) begin
  if (inv_last < 16)
    crit_err++;  // perdio lock con menos de 16 invalidos
end
```

También verifica:

- `bitslip` alto exactamente `HIGH_CYCLES`;
- separación mínima entre pulsos `LOW_CYCLES`;
- que no se pida bitslip con `rx_block_lock = 1`;
- que `reset_req` no se dispare de más.

### Parte 10 — Tests

| Test | Qué demuestra |
|---|---|
| `tb_step0_smoke` | compila, elabora, corre el autotest del modelo |
| `tb_step1a_agent` | Gen 1 genera XGMII legal y verificable |
| `tb_step1b_pcs_tx` | el encoder + scrambler del DUT coinciden con el modelo; casos negativos con EBLOCK_T y recuperación |
| `tb_step2_rx` | el RX adquiere lock con skew 0..65 y decodifica |
| `tb_step2_negative` | el RX detecta bloques y secuencias ilegales, y mantiene lock ante un error aislado |
| `tb_eth10g_full` | banco único con casos `agent`, `tx`, `rx_gen2`, `rx_loopback`, `long_frame` |
| `tb_link` | TX y RX como instancias separadas, verificados a la vez |

#### `tb_step1b_pcs_tx`

Casos legales: `smoke`, `start_lane0`, `start_lane4`, `term_lanes`,
`lengths`, `back_to_back`, `zeros`, `random`.

Casos negativos (set mínimo del plan):

| Caso | Estímulo | Check |
|---|---|---|
| `async_reset` | reset a mitad de payload | trama nueva correcta |
| `illegal_start` | `/S/` en lanes 1,2,3,5,6,7 | EBLOCK_T o `/E/` inline + `tx_bad_block` |
| `ordered_set` | `/Q/` legal en 0/4 y ilegal en el resto | BT 0x4B/0x55/0x2D + rechazo |
| `error_char` | `/E/` en datos y entre idles | EBLOCK_T vs propagación |
| `reserved_control` | control `0x55` todo-control y mezclado | `/E/` inline vs EBLOCK_T |

#### `tb_step2_rx`

Flujo:

```text
start_env()
  tx_rst=0  -> gen/canal arrancan
  rx_rst=0  -> RX arranca con la ventana del PMA ya primada
  wait_lock()
  check_frame(100)
  si skew==0: check_long_frame(300)
```

`check_long_frame` es el que mata M06:

```systemverilog
loss0 = blk_lock_losses;
check_frame(nbytes);
if ((blk_lock_losses - loss0) != 0) errors++;
if (rx_block_lock !== 1'b1) errors++;
```

Con `SYNC_DATA` mal definido, una trama de 300 bytes acumula más de 16
headers inválidos y `frame_sync` pierde lock.

#### `tb_step2_negative`

Usa `SCRAMBLER_DISABLE=1` para inyectar bloques en claro. Casos:

1. block type reservado `0x00` → `rx_bad_block` + `/E/` full;
2. código de control ilegal `0x7F` → `rx_bad_block` + `/E/` parcial;
3. headers `00`/`11` (40 de cada uno) → `rx_bad_block` + pérdida de lock + `/E/` full;
4. `/T/` sin `/S/` → `rx_sequence_error`;
5. un solo header `00` → `/E/` full pero **lock se mantiene**;
6. ordered set con O code `0x1` → `/E/` parcial, lock se mantiene;
7. dos `/S/` seguidos → `rx_sequence_error`;
8. recovery: después de los errores, una trama legal vuelve a pasar.

Los casos 3 y 5 cubren los dos extremos del criterio de lock: 16 o más
inválidos lo tumban; un inválido aislado no.

#### `tb_eth10g_full`

Un solo top con casos seleccionables:

```bash
./sim/run.sh full                  # todos los casos
./sim/run.sh full +CASE=tx
./sim/run.sh full +CASE=rx_loopback
```

Casos: `agent`, `tx`, `rx_gen2`, `rx_loopback`, `long_frame`.

#### `tb_link`

Top unico del test plan. Dos instancias separadas:

```text
Gen1 -> DUT_TX -> Checker 1
                 |
                 +-> mux (DUT_TX | Gen2) -> PMA -> DUT_RX -> Checker 2/3
```

No hay loopback interno: el mux elige si el PMA recibe la salida del DUT_TX
(TC20) o los bloques de Gen2 (negativos RX). Checker 1 y Checker 2/3 miran el
mismo enlace al mismo tiempo.

Los 20 casos del CSV viven en `tb/tests/pcs/testcases/*.svh`. Cada uno es una
tarea `tcNN_<nombre>()`; `tb_link` las incluye y las despacha con `+CASE=`.

```bash
./sim/run.sh link +LIST                     # catalogo de los 20
./sim/run.sh link                           # los 20
./sim/run.sh link +CASE=TC05
./sim/run.sh link +CASE=rx_reserved_block
./sim/run.sh link +FULL_SWEEP               # TC20: skew 0..65
```

Numeracion: TC0..TC13 y TC15..TC20 (el plan no tiene TC14; la fila 14 del CSV
se llama TC15). TC2, TC3, TC13 y TC19 son alias de TC0/TC16. TC11 documenta que
Taxi acepta `/LI/` en vez de rechazarlo.

Los negativos RX no usan `SCRAMBLER_DISABLE=1`: Gen2 inyecta el bloque con
`raw=0`, lo scramblea, y el RX normal lo descramblea al valor patologico. Asi
los 20 casos comparten las mismas dos instancias del DUT.

### Parte 11 — Runner y mutation testing

`sim/run.sh`:

- descubre tests como `tb/tests/**/tb_*.sv`;
- `resolve_test` mapea alias (`step1a`, `step1b`, `full`, `link`, `testplan`);
- llama a `sim/run_sim.tcl` con root, test, top, archivo top, wave/gui y
  plusargs;
- corre `check_rtl_unchanged.sh` al inicio y al final;
- escribe `sim/results/summary.txt` y devuelve exit code distinto de 0 si algo
  falla.

`run_sim.tcl` hace:

```text
xvlog (RTL + TB + top)
  -> xelab
  -> xsim con +plusargs
  -> busca "RESULTADO: PASS" y ausencia de ERROR:/FATAL
```

`sim/mutants/run_mutants.py`:

1. corre un baseline con el RTL original;
2. copia el archivo afectado a `sim/build/mutants/Mxx/`;
3. aplica un reemplazo textual;
4. corre los tests asociados;
5. si el test falla, el mutante muere; si pasa, sobrevive.

Nunca toca `submodule/`: usa un filelist alternativo que apunta a la copia.

---

## 5. Qué aprender de memoria para defender

1. **64b/66b**: 2 bits de sync + 64 de payload. Data `10`, control `01`,
   inválidos `00`/`11`.
2. **XGMII**: 64 bits de datos + 8 de control; lane 0 = `[7:0]`.
3. **Block type**: está en `payload[7:0]`; `/T/` en lane k tiene su código
   (`0x87`, `0x99`, ..., `0xFF`).
4. **Scrambler**: `G(x) = 1 + x^39 + x^58`, estado de 58 bits, taps `st[38]` y
   `st[57]`, el sync header no se scramblea.
5. **Block lock**: se adquiere con 64 headers válidos; se pierde con 16
   inválidos dentro de los últimos 64.
6. **Bitslip**: el PMA desplaza 1 bit por pulso; `HIGH_CYCLES=1`,
   `LOW_CYCLES=7`; no se pide con lock activo.
7. **Skew**: 0..65 bits; `skew_eff = (skew + 66 - slip) % 66`.
8. **Checker 1**: encoder + scrambler del TX contra el modelo. Con
   `expect_errors=1` también compara EBLOCK_T y `/E/` inline.
9. **Checker 2**: FSM XGMII + PRBS del RX.
10. **Checker 3**: propiedades de lock y bitslip.
11. **Gen 1**: XGMII; **Gen 2**: bloques 66b directos.
12. **Mutation testing**: 14/14 muertos; M06 lo mata la trama de 300 bytes.
13. **Guard**: el RTL de Taxi nunca se modifica; se verifica con
    `check_rtl_unchanged.sh`.
14. **Palabra ilegal**: si no hay formato → EBLOCK_T; si es todo-control →
    `/E/` inline en la lane inválida. En los dos casos `tx_bad_block=1`.
15. **Desviaciones del plan**: Taxi no rechaza `/LI/`; un segundo `/S/` se
    detecta en RX como `rx_sequence_error`.

---

## 6. Preguntas típicas de defensa

**¿Por qué `SYNC_DATA = 2'b10` y no `2'b01`?**
Porque el estándar transmite LSB primero. El valor numérico que ve el RTL para
un bloque de datos es `2'b10`; para control, `2'b01`. En el cable, el orden es
`01` para datos y `10` para control. Está verificado contra la Fig. 49-7 y
contra el RTL.

**¿Cómo se verifica una palabra XGMII ilegal?**
Con `expect_errors=1`, Checker 1 compara contra `encode_error()`. El RTL tiene
dos reacciones: EBLOCK_T cuando no hay formato, y `/E/` inline cuando la
palabra es todo-control y solo una lane es inválida. En ambos casos se exige
`tx_bad_block=1` y recuperación con la trama siguiente.

**¿Por qué no hay un test que rechace `/LI/`?**
Porque Taxi mapea `/LI/` a `CTRL_LPI` y lo devuelve como `XGMII_LPI`; no lo
trata como error. El plan asumía lo contrario. Se documentó como desviación en
`docs/COBERTURA_TEST_PLAN.md` en vez de agregar un test que falle contra el RTL
pinneado.

**¿Dónde se detecta un segundo `/S/` dentro de una trama?**
En el RX. El PCS TX es sin estado y codifica el segundo `/S/` como un bloque
start normal; el decoder del RX ve el start con `frame_reg=1` y activa
`rx_sequence_error`. El caso está en `tb_step2_negative` (`start_inside_frame`).

**¿Por qué el primer bloque no se compara en Checker 1?**
Porque el descrambler es autosincronizante: sus primeros 58 bits dependen del
estado inicial. El primer bloque solo “primea” el estado; desde el segundo la
comparación es válida.

**¿Cómo se resuelve la latencia del DUT en Checker 1?**
No se necesita conocerla: se descartan bloques hasta que uno coincide con la
primera palabra no-idle. Eso alinea entrada y salida.

**¿Por qué se resetea primero TX y después RX?**
Porque el canal PMA necesita dos palabras de 66 bits para formar su ventana.
Si el RX arranca antes, ve una ventana incompleta. Primero se llena la ventana
y después se libera el RX.

**¿Por qué una trama de 300 bytes para M06?**
M06 cambia `SYNC_DATA` a `2'b11`. Cada bloque de datos se vuelve “inválido”.
Con 16 o más headers inválidos, `frame_sync` pierde lock. Una trama de 100
bytes no llega a 16 bloques; una de 300 sí.

**¿Por qué los negativos usan `SCRAMBLER_DISABLE=1`?**
Porque para inyectar un bloque 66b “en claro” hay que evitar que el generador
lo scramblee. Es un parámetro de elaboración, por eso los negativos tienen su
propio test y no un `+CASE` del banco único.

**¿Qué diferencia hay entre Checker 2 y Checker 3?**
Checker 2 mira el XGMII reconstruido: tramas, bytes, `/S/`, `/T/`, `/E/` y
PRBS. Checker 3 mira el stream 66b y las señales de control: headers válidos,
lock, bitslip y `reset_req`.

**¿Qué aporta `tb_link` si ya están `step1b` y `step2_rx`?**
`step1b` verifica el TX solo; `step2_rx` verifica el RX con un generador o con
loopback interno. `tb_link` conecta un DUT TX y un DUT RX **separados** y
verifica ambos lados del mismo enlace al mismo tiempo. Detecta errores
complementarios que un loopback podría ocultar.

**¿Qué es un mutante y por qué es bueno que falle?**
Un mutante es una copia del RTL con un bug deliberado. Si el test falla contra
el mutante, el test detectó el bug: el mutante “muere”. Si el test pasa, el
mutante “sobrevive” y hay un hueco de verificación.

**¿Se modificó el RTL de Taxi?**
No. Todo el RTL vive en `submodule/`, pinneado a
`cc70b270b910d369ab1ad7b3855e76399fd461f1`, y el guard lo verifica antes y
después de cada corrida.

---

## 7. Mapa mutante → test

| Mutante | Dónde | Lo mata |
|---|---|---|
| M01 | scrambler TX (tap) | `step1b_pcs_tx` |
| M02 | scrambler TX puenteado | `step1b_pcs_tx` |
| M03 | header de datos como control | `step1b_pcs_tx` |
| M04 | header de control como datos | `step1b_pcs_tx` |
| M05 | `/S/` en lane 4 como control | `step1b_pcs_tx` |
| M06 | `SYNC_DATA = 2'b11` | `step2_rx` (trama de 300 B) |
| M07 | bitslip deshabilitado | `step2_rx` |
| M08 | nunca se pierde lock | `step2_negative` |
| M09 | descrambler puenteado | `step2_rx` |
| M10 | bitslip no llega al PMA | `step2_rx` |
| M11 | header de datos como control (RX) | `step2_rx` |
| M12 | BT reservado como idle | `step2_negative` |
| M13 | EBLOCK_T sin `/E/` | `step1b_pcs_tx` |
| M14 | `tx_bad_block` no se activa | `step1b_pcs_tx` |

Resultado actual: **14/14 muertos (100 %)**.

---

## 8. Comandos

```bash
./sim/run.sh list
./sim/run.sh all
./sim/run.sh step0_smoke
./sim/run.sh step1a
./sim/run.sh step1b
./sim/run.sh step2_rx
./sim/run.sh step2_rx +FULL_SWEEP
./sim/run.sh step2_rx +LOOPBACK
./sim/run.sh step2_negative
./sim/run.sh full
./sim/run.sh full +CASE=tx
./sim/run.sh link
./sim/run.sh link +LIST
./sim/run.sh link +CASE=TC16
./sim/run.sh link +FULL_SWEEP
./sim/run.sh mutants
./sim/run.sh mutants -- --only M06
```

Logs y resumen en `sim/results/`.
