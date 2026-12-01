# Cobertura del Test Plan Ethernet PCS

Este documento mapea `docs/Test Plan - Ethernet - PCS.csv` contra los casos que
corren hoy en el top unico `tb_link`. La columna `Status` del CSV **no** es
nuestro estado: es el seguimiento original del plan.

El RTL de Taxi no se modifica. Vive en `submodule/`, pinneado a
`cc70b270b910d369ab1ad7b3855e76399fd461f1`, y el guard
`sim/check_rtl_unchanged.sh` lo verifica antes y despues de cada corrida.

---

## 1. Estructura

Los 20 casos del plan viven en archivos `.svh` dentro de
`tb/tests/pcs/testcases/`. Cada archivo define una tarea `tcNN_<nombre>()` y
`tb_link.sv` los incluye dentro del modulo.

```text
tb/tests/pcs/
├── tb_link.sv                 <- top unico (2 DUTs + Gen1/Gen2 + PMA + checkers)
├── tb_step1b_pcs_tx.sv        <- regresion por partes (TX)
├── tb_step2_negative.sv       <- regresion por partes (negativos RX)
├── tb_step2_rx.sv             <- regresion por partes (RX + skew)
├── tb_eth10g_full.sv          <- regresion por partes (DUT completo)
├── tb_step0_smoke.sv
└── testcases/
    ├── tc_common.svh
    ├── tc00_tx_sanity.svh
    ├── tc01_tx_async_reset.svh
    ├── tc02_tx_data_block.svh
    ├── tc03_tx_start_lane0.svh
    ├── tc04_tx_start_lane4.svh
    ├── tc05_tx_start_illegal_lane.svh
    ├── tc06_tx_terminate_sweep.svh
    ├── tc07_tx_ordered_set_lane0.svh
    ├── tc08_tx_ordered_set_illegal.svh
    ├── tc09_tx_error_char.svh
    ├── tc10_tx_reserved_control.svh
    ├── tc11_tx_lpi_behavior.svh
    ├── tc12_rx_start_inside_packet.svh
    ├── tc13_tx_scrambler_poly.svh
    ├── tc15_rx_invalid_sync.svh
    ├── tc16_rx_reserved_block.svh
    ├── tc17_rx_invalid_control.svh
    ├── tc18_rx_invalid_ordered_set.svh
    ├── tc19_rx_wrong_header.svh
    └── tc20_rx_skew.svh
```

`tc_common.svh` concentra los helpers compartidos: snapshot de Checker 1,
`begin/end_tx_case`, `begin_rx_case`, `check_rx_case`, inyeccion de bloques
decodificados y de headers invalidos.

### Numeracion

Se usa el numero del **Test Name** del CSV (`TC0..TC13`, `TC15..TC20`). El plan
salta de TC13 a TC15, asi que no existe `tc14`. La fila con indice 14 del CSV
es TC15 (`rx_invalid_sync`).

---

## 2. Tabla completa

| TC | Test | Archivo | Que verifica |
|---|---|---|---|
| TC0 | `tx_sanity` | `tc00_tx_sanity.svh` | trama PRBS con `/S/` en lane 0, `/T/` en lane 0, BT 0x78/0x87, sin errores |
| TC1 | `tx_async_reset` | `tc01_tx_async_reset.svh` | reset a mitad de payload y recuperacion |
| TC2 | `tx_data_block` | `tc02_tx_data_block.svh` | **alias TC0**: Checker 1 valida los bloques de datos |
| TC3 | `tx_start_lane0` | `tc03_tx_start_lane0.svh` | **alias TC0**: el Start cae en lane 0 |
| TC4 | `tx_start_lane4` | `tc04_tx_start_lane4.svh` | BT 0x33 y payload correcto |
| TC5 | `tx_start_illegal_lane` | `tc05_tx_start_illegal_lane.svh` | `/S/` en lanes ilegales, EBLOCK_T/`/E/`, `tx_bad_block`, recuperacion |
| TC6 | `tx_terminate_sweep` | `tc06_tx_terminate_sweep.svh` | los 8 block types de Terminate (0x87..0xFF) |
| TC7 | `tx_ordered_set_lane0` | `tc07_tx_ordered_set_lane0.svh` | BT 0x4B/0x55/0x2D de `/Q/` legal |
| TC8 | `tx_ordered_set_illegal` | `tc08_tx_ordered_set_illegal.svh` | `/Q/` en lanes ilegales, EBLOCK_T/`/E/`, `tx_bad_block` |
| TC9 | `tx_error_char` | `tc09_tx_error_char.svh` | `/E/` dentro de trama (EBLOCK_T) y entre idles |
| TC10 | `tx_reserved_control` | `tc10_tx_reserved_control.svh` | control 0x55 todo-control y mezclado con datos |
| TC11 | `tx_lpi_rejection` | `tc11_tx_lpi_behavior.svh` | **comportamiento observado**: Taxi acepta `/LI/`, no lo rechaza |
| TC12 | `tx_start_in_packet` | `tc12_rx_start_inside_packet.svh` | dos `/S/` seguidos -> `rx_sequence_error` |
| TC13 | `tx_scrambler` | `tc13_tx_scrambler_poly.svh` | **alias TC0**: Checker 1 descramblea cada bloque con G(x)=1+x^39+x^58 |
| TC15 | `rx_invalid_sync` | `tc15_rx_invalid_sync.svh` | headers 00 y 11 aislados: `rx_bad_block`, `/E/` full, lock estable |
| TC16 | `rx_reserved_block` | `tc16_rx_reserved_block.svh` | BT 0x00: `rx_bad_block`, `/E/` full, lock estable |
| TC17 | `rx_invalid_control` | `tc17_rx_invalid_control.svh` | C0=0x7F: `/E/` parcial, `rx_bad_block`, lock estable |
| TC18 | `rx_invalid_ordered_set` | `tc18_rx_invalid_ordered_set.svh` | O code 0x1: `/E/` parcial, `rx_bad_block`, lock estable |
| TC19 | `rx_wrong_header` | `tc19_rx_wrong_header.svh` | **alias TC16**: header de control con BT 0x00 |
| TC20 | `rx_skew` | `tc20_rx_skew.svh` | barrido de skew 0..65 con loopback `DUT_TX -> PMA -> DUT_RX` |

**Resumen:** 15 casos con estimulo propio, 4 alias (TC2/TC3/TC13/TC19) y TC11
como comportamiento observado. Los 20 aparecen en el catalogo y se pueden
correr por separado.

---

## 3. Como corre el top unico

`tb_link` instancia dos DUTs separados:

```text
Gen1 ──XGMII──► DUT_TX ──serdes──┬──► Checker 1
                                  │
                                  ▼
                           mux de fuente
                    (DUT_TX loopback | Gen2)
                                  │
                                  ▼
                             PMA (skew/bitslip)
                                  │
                                  ▼
                             DUT_RX ──XGMII──► Checker 2
                                            └──► Checker 3
```

- `Gen1`: arma tramas XGMII para los casos TX y para TC20 (loopback).
- `Gen2`: arma bloques 66b independientes para los casos RX.
- `rx_src_sel`: elige la fuente del PMA (`0` = Gen2, `1` = DUT_TX).
- `expect_errors`: habilita en Checker 1 la comparacion de palabras XGMII
  ilegales contra `pcs_ref_pkg::encode_error()` (EBLOCK_T o `/E/` inline).
- `legal_en`: habilita `xgmii_legality_checker` para los casos legales.
  TC07 lo deja apagado porque el checker no modela los 3 bytes de datos que
  acompanan al O code de un ordered set.

Cada caso arranca con `reset_bench(...)`, que resetea el banco y fija la fuente
del PMA. Los casos TX dejan el RX en reset; los casos RX liberan el RX y
esperan block lock.

### Negativos RX sin `SCRAMBLER_DISABLE`

El `DUT_RX` del top se elabora con `SCRAMBLER_DISABLE=0`. Para provocar un BT
reservado, un C code invalido o un O code invalido, Gen2 inyecta el bloque con
`raw=0`: lo scramblea con su estado continuo y el RX normal lo descramblea al
payload pedido. Asi los negativos comparten la misma instancia del RX y no hace
falta una segunda elaboracion ni una segunda instancia.

---

## 4. Aliases y desviaciones

### 4.1 Aliases

| Alias | Canonico | Motivo |
|---|---|---|
| TC2 `tx_data_block` | TC0 | la trama de TC0 ya ejercita bloques de datos |
| TC3 `tx_start_lane0` | TC0 | TC0 arranca con `/S/` en lane 0 |
| TC13 `tx_scrambler` | TC0 | Checker 1 descramblea y compara cada bloque |
| TC19 `rx_wrong_header` | TC16 | el efecto observable es el mismo BT reservado 0x00 |

Los alias tienen su propio archivo y su propia entrada en el catalogo, pero
llaman a la tarea canonica. El barrido de payloads especiales de TC13 (ceros,
FF, AA/55) sigue cubierto por la regresion `step1b +CASE=zeros`.

### 4.2 TC11 — `/LI/` no se rechaza

El plan asume que `/LI/` debe clasificarse como error cuando EEE no esta
soportado. El encoder de Taxi mapea `XGMII_LPI` a `CTRL_LPI` y el decoder lo
devuelve como `XGMII_LPI`; no lo rechaza. TC11 verifica el comportamiento
observado (sin `tx_bad_block`) y lo deja documentado como desviacion.

### 4.3 TC12 — el segundo `/S/` se detecta en RX

El PCS TX de Taxi es **sin estado**: codifica palabra por palabra, asi que un
segundo `/S/` dentro de una trama se emite como un bloque start normal. El
error de secuencia lo detecta el RX (`rx_sequence_error`). Por eso el archivo
se llama `tc12_rx_start_inside_packet.svh` y se ejecuta sobre la fuente Gen2.

### 4.4 Notacion del sync header

El CSV dice en TC0 "headers `2'b01` (datos) y `2'b10` (control)". Esa es la
notacion **en orden de transmision**: el estandar transmite `01` para datos y
`10` para control. Taxi guarda el header como `[1:0]` y transmite el bit 0
primero, asi que el valor numerico es el inverso:

```text
SYNC_DATA = 2'b10   // en el cable: 0,1
SYNC_CTRL = 2'b01   // en el cable: 1,0
```

---

## 5. Comandos

```bash
./sim/run.sh link +LIST                     # catalogo de los 20 casos
./sim/run.sh link                           # los 20 casos
./sim/run.sh link +CASE=TC05                # un caso por numero
./sim/run.sh link +CASE=tx_start_illegal_lane
./sim/run.sh link +CASE=TC16
./sim/run.sh link +FULL_SWEEP               # TC20 barre 0..65

# Regresion por partes (se mantiene)
./sim/run.sh step1b
./sim/run.sh step2_negative
./sim/run.sh step2_rx
./sim/run.sh full
./sim/run.sh all
```

Logs en `sim/results/`; resumen en `sim/results/summary.txt`.

---

## 6. Estado de la suite

| Test | Resultado |
|---|---|
| `link` (20 casos) | PASS |
| `link +FULL_SWEEP` (66 skews) | PASS |
| `all` (7 tops de regresion) | PASS |
| mutantes | 14/14 KILLED (100 %) |

La columna `Status` del CSV no se usa: el estado real es el de esta tabla.
