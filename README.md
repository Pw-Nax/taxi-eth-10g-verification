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
│   └── results/                # generado: logs + summary.txt (gitignored)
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

### PCS RX (Clause 49)

| Verificación | Dónde |
|---|---|
| Block lock: 64 headers válidos / 16 inválidos | Checker 3 |
| Bitslip: 1 bit por pulso, timing alto/bajo | Checker 3 |
| Skew 0..65 bits y readquisición de lock | Canal + test de skew |
| Descrambler, decoder y `/E/` | Checker 2 |
| Negativos: header `00/11`, BT reservado, control ilegal, `/T/` sin `/S/` | tests PCS RX |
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
./sim/run.sh step2_rx
./sim/run.sh step2_rx +FULL_SWEEP            # 66 offsets
./sim/run.sh step2_rx +FULL_SWEEP +LOOPBACK
./sim/run.sh step2_negative
./sim/run.sh all
```

Tests:

| Test | Qué cubre |
|---|---|
| `tb_step0_smoke` | compilación/elaboración + autotest de `pcs_ref_pkg` |
| `tb_step1a_agent` | agente XGMII TX → monitor RX + legalidad (sin DUT) |
| `tb_step1b_pcs_tx` | XGMII → PCS TX → Checker 1 |
| `tb_step2_rx` | skew 0..65 + block lock + pérdida/readquisición (Checker 3) |
| `tb_step2_negative` | BT reservado, control ilegal, headers inválidos, `/T/` sin `/S/` |

Logs y resumen en `sim/results/`; artefactos xsim en `sim/build/` (ambos
gitignored). El guard `sim/check_rtl_unchanged.sh` verifica que el submódulo
Taxi siga en el commit pinneado y sin cambios locales.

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
