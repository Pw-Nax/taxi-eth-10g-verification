# Mutation testing del PCS de Taxi

Runner local para comprobar si los tests detectan cambios deliberados en el RTL
de Taxi. **No modifica `submodule/`**: copia el archivo afectado a
`sim/build/mutants/` y compila esa copia mediante un filelist alternativo.

## Uso

```bash
./sim/run.sh mutants
./sim/run.sh mutants -- --list
./sim/run.sh mutants -- --only M01,M02
./sim/run.sh mutants -- --timeout 900
```

También se puede invocar directo:

```bash
python3 sim/mutants/run_mutants.py
```

## Qué hace

1. Corre un **baseline** con el RTL original; si falla, aborta.
2. Aplica cada mutación (un reemplazo textual que debe aparecer una sola vez).
3. Corre los tests asociados al mutante.
   - Si algún test falla, el mutante está **muerto** (el test lo detectó).
   - Si todos pasan, el mutante **sobrevive** (hueco de verificación).
4. Escribe `sim/results/mutants_summary.txt` y los logs
   `sim/results/mut_<id>_<test>.*`.

Código de salida: `0` si mueren todos, `1` si sobrevive alguno, `2` si falla el
baseline o hay un error de configuración.

## Resultado actual

**14/14 mutantes muertos (100%).** M06 (`SYNC_DATA` mal definido en
`frame_sync`) muere por la trama larga de 300 bytes de `tb_step2_rx`, que
acumula más de 16 headers inválidos y verifica que el block lock no se pierda.
El caso `long_frame` de `tb_eth10g_full` también lo detecta.

## Mutaciones actuales

| ID | Módulo | Qué rompe |
|---|---|---|
| M01 | `taxi_eth_phy_10g_tx_if` | Tap usado del polinomio del scrambler TX (bit 39 → 38) |
| M02 | `taxi_eth_phy_10g_tx_if` | Scrambler TX puenteado |
| M03 | `taxi_xgmii_baser_enc` | Header de datos forzado a control |
| M04 | `taxi_xgmii_baser_enc` | Header de control forzado a datos |
| M05 | `taxi_xgmii_baser_enc` | Block type START-4 cambiado por CTRL |
| M06 | `taxi_eth_phy_10g_rx_frame_sync` | `SYNC_DATA` mal definido |
| M07 | `taxi_eth_phy_10g_rx_frame_sync` | Bitslip deshabilitado |
| M08 | `taxi_eth_phy_10g_rx_frame_sync` | Nunca se pierde block lock |
| M09 | `taxi_eth_phy_10g_rx_if` | Descrambler RX puenteado |
| M10 | `taxi_eth_phy_10g_rx_if` | Bitslip no llega al PMA |
| M11 | `taxi_xgmii_baser_dec` | Header de datos leído como control |
| M12 | `taxi_xgmii_baser_dec` | BT reservado decodificado como IDLE |
| M13 | `taxi_xgmii_baser_enc` | EBLOCK_T con idles en vez de `/E/` |
| M14 | `taxi_xgmii_baser_enc` | `tx_bad_block` no se activa sin formato |

## Para agregar una mutación

Agregar un diccionario a `MUTATIONS` en `run_mutants.py` con `id`, `file`,
`desc`, `old`, `new` y `tests`. El runner verifica que `old` aparezca
exactamente una vez en el archivo.
