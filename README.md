# Taxi Eth10G Verification

Entorno de verificación del PHY Ethernet 10G de **Taxi**, cubriendo:

- **XGMII** — IEEE 802.3 Clause 46 (64 bits de datos + 8 de control).
- **10GBASE-R PCS** — IEEE 802.3 Clause 49 (64b/66b, scrambler, block lock,
  descrambler, decoder).

DUT: `taxi_eth_phy_10g` (RTL de Taxi como **submódulo**, pinneado a
`cc70b270b910d369ab1ad7b3855e76399fd461f1`).

> Migrado desde el flujo `step2step` y adaptado a la interfaz Taxi
> (`data/hdr` + `valid`). Corre con Vivado xsim.

---

## 1. Estructura

```text
taxi-eth-10g-verification/
├── submodule/                  # submódulo Taxi (RTL en submodule/src/eth/rtl, pin cc70b27)
├── tb/
│   ├── common/                 # paquetes y utilidades compartidas
│   │                           #   eth_phy_10g_tb_pkg, lfsr_prbs_pkg,
│   │                           #   pcs_ref_pkg
│   ├── agents/
│   │   ├── xgmii/              # agente TX, monitor RX, checker de legalidad
│   │   └── pcs/                # Checker 1 (TX), Checker 3 (block lock),
│   │                           #   lfsr_prbs_check
│   ├── channel/                # modelo del PMA/SerDes (skew + bitslip)
│   ├── env/                    # entorno PCS/RX híbrido
│   ├── generators/             # Generador 2 (bloques 66b + impairments)
│   └── tests/
│       ├── xgmii/              # tests Clause 46
│       └── pcs/                # tests Clause 49
├── docs/                       # normas (PDF), notas, plan de pruebas
├── diagrams/                   # diagramas .drawio
├── sim/                        # flujo de simulación (xsim)
│   ├── run.sh                  # CLI: list/all/<test>/--wave/--gui
│   ├── run_sim.tcl             # xvlog -> xelab -> xsim + PASS/FAIL
│   ├── check_rtl_unchanged.sh  # guard del pin del submódulo Taxi
│   ├── filelist_rtl.f          # RTL Taxi
│   ├── filelist_tb.f           # infraestructura del TB
│   ├── build/                  # generado (gitignored)
│   ├── results/                # generado: logs + summary.txt (gitignored)
│   └── mutants/                # mutation testing (runner + mutaciones)
├── README.md
└── .gitignore
```

Regla de orden:

- **`agents/`** = componentes que manejan un protocolo (XGMII o PCS).
- **`generators/`** = estímulo de bloques 66b (Generador 2).
- **`channel/`** = transporte físico (PMA): skew, bitslip, latencia.
- **`env/`** = unión DUT + agentes + canal.
- **`tests/`** = casos concretos, uno por top.

---

## 2. Alcance

### XGMII (Clause 46)

| Verificación | Dónde |
|---|---|
| Generación de tramas `/S/` … `/T/`, idles, PRBS | `tb/agents/xgmii` |
| Legalidad: `/S/` solo en lane 0/4, `/T/` seguido de idles | `tb/agents/xgmii` |
| Reconstrucción y chequeo de tramas/bytes/PRBS | `tb/agents/xgmii` |

### PCS TX (Clause 49)

| Verificación | Dónde |
|---|---|
| Encoder 64b/66b (Fig. 49-7) y block types | Checker 1 |
| Scrambler G(x) = 1 + x³⁹ + x⁵⁸ | Checker 1 + recurrencia cruda |
| Cobertura de block types, longitudes y delimitadores | tests PCS TX |
| Estimulo ilegal: EBLOCK_T, `/E/` inline, `tx_bad_block` | Checker 1 con `expect_errors=1` |
| Reset a mitad de trama y recuperación | `tb_link +CASE=TC01` |

### PCS RX (Clause 49)

| Verificación | Dónde |
|---|---|
| Block lock: 64 headers válidos / 16 inválidos | Checker 3 |
| Bitslip: 1 bit por pulso, timing alto/bajo | Checker 3 |
| Skew 0..65 bits y readquisición de lock | Canal + test de skew |
| Descrambler, decoder y `/E/` | Checker 2 |
| Negativos: header `00/11`, BT reservado, control ilegal, O code ilegal, `/T/` sin `/S/`, doble `/S/` | tests PCS RX |
| Loopback híbrido: fuente `block_gen` o DUT TX | env PCS/RX |

---

## 3. Convenciones

- **XGMII**: lane 0 = `xgmii_txd[7:0]` / `xgmii_txc[0]`.
- **PCS**: bloque de 66 bits `{hdr[1:0], data[63:0]}`; el bit 0 es el primero
  transmitido.
- **Sync header**: `2'b10` = data, `2'b01` = control (LSB-first).
- **Block lock**: 64 headers válidos consecutivos para lock; 16 inválidos en
  la ventana de 64 para perderlo.
- **Bitslip**: el PCS detecta y pide (`serdes_rx_bitslip`); el **PMA** aplica
  el desplazamiento. Si el PMA real no implementa bitslip, hace falta un
  aligner interno.
- El RTL de Taxi es **solo lectura**; se actualiza moviendo el submódulo.

---

## 4. Submódulo Taxi

```bash
git submodule update --init --recursive
git -C submodule checkout cc70b270b910d369ab1ad7b3855e76399fd461f1
```

Actualizar a otro commit:

```bash
git -C submodule fetch
git -C submodule checkout <commit>
git add submodule
git commit -m "Bump Taxi a <commit>"
```

---

## 5. Cómo correr

Flujo **Vivado xsim** (xvlog → xelab → xsim), orquestado desde `sim/`:

```bash
./sim/run.sh list
./sim/run.sh step0_smoke
./sim/run.sh step1a
./sim/run.sh step1b
./sim/run.sh step1b +CASE=async_reset
./sim/run.sh step1b +CASE=illegal_start
./sim/run.sh step1b +CASE=ordered_set
./sim/run.sh step1b +CASE=error_char
./sim/run.sh step1b +CASE=reserved_control
./sim/run.sh step2_rx
./sim/run.sh step2_rx +FULL_SWEEP            # 66 offsets
./sim/run.sh step2_rx +FULL_SWEEP +LOOPBACK
./sim/run.sh step2_negative
./sim/run.sh full                            # banco único, todos los casos
./sim/run.sh full +CASE=rx_loopback          # un caso aislado
./sim/run.sh link                            # los 20 casos del test plan PCS
./sim/run.sh link +LIST                      # catalogo TC00..TC20
./sim/run.sh link +CASE=TC05                 # un caso por numero
./sim/run.sh link +CASE=rx_reserved_block    # un caso por nombre
./sim/run.sh link +FULL_SWEEP                # TC20: 66 offsets de skew
./sim/run.sh all
./sim/run.sh mutants
./sim/run.sh mutants -- --list
./sim/run.sh mutants -- --only M01,M02
```

Casos del banco único (`full`): `agent`, `tx`, `rx_gen2`, `rx_loopback`,
`long_frame`.

Los 20 casos del `Test Plan - Ethernet - PCS.csv` viven en
`tb/tests/pcs/testcases/*.svh` y se ejecutan desde `link` con `+CASE=`:

| TC | Nombre | TC | Nombre |
|---|---|---|---|
| TC0 | `tx_sanity` | TC11 | `tx_lpi_behavior` |
| TC1 | `tx_async_reset` | TC12 | `rx_start_inside_packet` |
| TC2 | `tx_data_block` (alias TC0) | TC13 | `tx_scrambler` (alias TC0) |
| TC3 | `tx_start_lane0` (alias TC0) | TC15 | `rx_invalid_sync` |
| TC4 | `tx_start_lane4` | TC16 | `rx_reserved_block` |
| TC5 | `tx_start_illegal_lane` | TC17 | `rx_invalid_control` |
| TC6 | `tx_terminate_sweep` | TC18 | `rx_invalid_ordered_set` |
| TC7 | `tx_ordered_set_lane0` | TC19 | `rx_wrong_header` (alias TC16) |
| TC8 | `tx_ordered_set_illegal` | TC20 | `rx_skew` |
| TC9 | `tx_error_char` | | |
| TC10 | `tx_reserved_control` | | |

*(El plan salta de TC13 a TC15: no existe TC14.)*

Tests:

| Test | Qué cubre |
|---|---|
| `tb_step0_smoke` | compilación/elaboración + autotest de `pcs_ref_pkg` |
| `tb_step1a_agent` | agente XGMII TX → monitor RX + legalidad (sin DUT) |
| `tb_step1b_pcs_tx` | XGMII → PCS TX → Checker 1; casos legales y negativos (`async_reset`, `illegal_start`, `ordered_set`, `error_char`, `reserved_control`) |
| `tb_step2_rx` | skew 0..65 + block lock + pérdida/readquisición (Checker 3) + trama larga de 300 bytes |
| `tb_step2_negative` | BT reservado, control ilegal, headers inválidos, un solo header inválido, O code ilegal, `/T/` sin `/S/`, doble `/S/` |
| `tb_eth10g_full` | banco único por casos: agente, TX, RX Gen2, loopback y trama larga |
| `tb_link` | top único del test plan: 20 casos `TC0..TC20` con `+CASE=`, dos DUTs separados (`tb_link` Gen1/Gen2 → DUT_TX/DUT_RX → Checkers 1/2/3); los casos viven en `tb/tests/pcs/testcases/*.svh` |

Logs y resumen en `sim/results/`; artefactos xsim en `sim/build/` (ambos
gitignored). El guard `sim/check_rtl_unchanged.sh` verifica que el submódulo
Taxi siga en el commit pinneado y sin cambios locales.

El mapeo detallado contra `docs/Test Plan - Ethernet - PCS.csv` está en
`docs/COBERTURA_TEST_PLAN.md`, con los casos cubiertos, los redundantes y las
desviaciones (por ejemplo `/LI/` y el doble `/S/`).

### Mutation testing

`./sim/run.sh mutants` aplica mutaciones textuales sobre copias del RTL en
`sim/build/` (nunca sobre `submodule/`) y corre los tests asociados. Si un test
falla, el mutante muere; si todos pasan, sobrevive y queda como hueco de
verificación. El resumen se escribe en `sim/results/mutants_summary.txt`.
Detalle de las mutaciones en `sim/mutants/README.md`.

Resultado actual: **14/14 (100%)**. La trama larga de 300 bytes en
`tb_step2_rx` cubre la pérdida de block lock por 16 headers inválidos y mata
a **M06** (`SYNC_DATA` mal definido en `frame_sync`). Los mutantes M13 y M14
cubren el camino de error del TX (EBLOCK_T y `tx_bad_block`).

---

## 6. Referencias

- IEEE 802.3-2022, Clause 46 (XGMII) y Clause 49 (10GBASE-R PCS) — PDFs en `docs/`.
- Taxi upstream: <https://github.com/fpganinja/taxi>.
- Diagramas de arquitectura en `diagrams/`.

---

## 7. Licencia

El RTL de Taxi (submódulo `submodule/`) está bajo **CERN-OHL-S-2.0** (ver
`submodule/LICENSE`). El testbench y la documentación de este repositorio se
distribuyen con la licencia que defina el autor del repositorio.
