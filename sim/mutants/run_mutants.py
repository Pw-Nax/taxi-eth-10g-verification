#!/usr/bin/env python3
# =============================================================================
# run_mutants.py — mutation testing del PCS de Taxi
#
# Idea general:
#   1. Corre un baseline con el RTL original (debe dar PASS).
#   2. Para cada mutante, copia el archivo RTL afectado a sim/build/mutants/,
#      aplica un cambio textual y genera un filelist que apunta a la copia.
#   3. Corre los tests asociados. Si alguno falla, el mutante esta "muerto".
#      Si todos pasan, el mutante "sobrevive" (hueco de verificacion).
#
# El RTL original en submodule/ NUNCA se modifica: solo se lee y se copia.
#
# Uso:
#   python3 sim/mutants/run_mutants.py
#   python3 sim/mutants/run_mutants.py --list
#   python3 sim/mutants/run_mutants.py --only M01,M02
#   python3 sim/mutants/run_mutants.py --timeout 900
#
# Salida:
#   sim/results/mutants_summary.txt   resumen por mutante
#   sim/results/mut_<id>_<test>.*     logs de cada corrida
#
# Codigo de salida: 0 si todos los mutantes mueren, 1 si sobrevive alguno,
#                   2 si falla el baseline o hay un error de configuracion.
# =============================================================================

import argparse
import subprocess
import sys
import time
from pathlib import Path

# ---------------------------------------------------------------------------
# Mutaciones
#
# Cada mutacion tiene:
#   id    : identificador corto
#   file  : archivo RTL relativo a la raiz del repo
#   desc  : que se cambia, en una linea
#   old   : texto exacto a reemplazar (debe aparecer una sola vez)
#   new   : texto nuevo
#   tests : tests que deberian detectar el cambio
# ---------------------------------------------------------------------------
MUTATIONS = [
    {
        "id": "M01",
        "file": "submodule/src/eth/rtl/taxi_eth_phy_10g_tx_if.sv",
        "desc": "Scrambler TX: tap usado del polinomio de 58 bits alterado (bit 39 -> 38)",
        "old": "    .LFSR_POLY(58'h8000000001),",
        "new": "    .LFSR_POLY(58'h4000000001),",
        "tests": ["step1b_pcs_tx"],
    },
    {
        "id": "M02",
        "file": "submodule/src/eth/rtl/taxi_eth_phy_10g_tx_if.sv",
        "desc": "Scrambler TX puenteado (se envia el dato sin scrambler)",
        "old": "        serdes_tx_data_reg <= SCRAMBLER_DISABLE ? encoded_tx_data : scrambled_data;",
        "new": "        serdes_tx_data_reg <= encoded_tx_data;",
        "tests": ["step1b_pcs_tx"],
    },
    {
        "id": "M03",
        "file": "submodule/src/eth/rtl/taxi_xgmii_baser_enc.sv",
        "desc": "Encoder: header de bloque de datos forzado a control",
        "old": (
            "        encoded_tx_data_next = xgmii_txd_int;\n"
            "        encoded_tx_data_valid_next = '1;\n"
            "        encoded_tx_hdr_next = SYNC_DATA;"
        ),
        "new": (
            "        encoded_tx_data_next = xgmii_txd_int;\n"
            "        encoded_tx_data_valid_next = '1;\n"
            "        encoded_tx_hdr_next = SYNC_CTRL;"
        ),
        "tests": ["step1b_pcs_tx"],
    },
    {
        "id": "M04",
        "file": "submodule/src/eth/rtl/taxi_xgmii_baser_enc.sv",
        "desc": "Encoder: header de bloque de control forzado a datos",
        "old": (
            "        encoded_tx_data_valid_next = '1;\n"
            "        encoded_tx_hdr_next = SYNC_CTRL;\n"
            "        encoded_tx_hdr_valid_next = 1'b1;\n"
            "    end\n"
            "\n"
            "    if (GBX_IF_EN && !xgmii_tx_valid_int) begin"
        ),
        "new": (
            "        encoded_tx_data_valid_next = '1;\n"
            "        encoded_tx_hdr_next = SYNC_DATA;\n"
            "        encoded_tx_hdr_valid_next = 1'b1;\n"
            "    end\n"
            "\n"
            "    if (GBX_IF_EN && !xgmii_tx_valid_int) begin"
        ),
        "tests": ["step1b_pcs_tx"],
    },
    {
        "id": "M05",
        "file": "submodule/src/eth/rtl/taxi_xgmii_baser_enc.sv",
        "desc": "Encoder: tipo START en lane 4 sustituido por CTRL",
        "old": "            encoded_tx_data_next = {xgmii_txd_int[63:40], 4'd0, encoded_ctrl[27:0], BLOCK_TYPE_START_4};",
        "new": "            encoded_tx_data_next = {xgmii_txd_int[63:40], 4'd0, encoded_ctrl[27:0], BLOCK_TYPE_CTRL};",
        "tests": ["step1b_pcs_tx"],
    },
    {
        "id": "M06",
        "file": "submodule/src/eth/rtl/taxi_eth_phy_10g_rx_frame_sync.sv",
        "desc": "Frame sync: SYNC_DATA mal definido (2'b11)",
        "old": (
            "    SYNC_DATA = 2'b10,\n"
            "    SYNC_CTRL = 2'b01;"
        ),
        "new": (
            "    SYNC_DATA = 2'b11,\n"
            "    SYNC_CTRL = 2'b01;"
        ),
        "tests": ["step2_rx"],
    },
    {
        "id": "M07",
        "file": "submodule/src/eth/rtl/taxi_eth_phy_10g_rx_frame_sync.sv",
        "desc": "Frame sync: bitslip deshabilitado (nunca se pide desplazamiento)",
        "old": (
            "            serdes_rx_bitslip_next = 1'b1;\n"
            "            bitslip_count_next = BITSLIP_COUNT_W'(BITSLIP_HIGH_CYCLES);"
        ),
        "new": (
            "            serdes_rx_bitslip_next = 1'b0;\n"
            "            bitslip_count_next = BITSLIP_COUNT_W'(BITSLIP_HIGH_CYCLES);"
        ),
        "tests": ["step2_rx"],
    },
    {
        "id": "M08",
        "file": "submodule/src/eth/rtl/taxi_eth_phy_10g_rx_frame_sync.sv",
        "desc": "Frame sync: nunca se pierde block lock por headers invalidos",
        "old": "        if (!rx_block_lock_reg || &sh_invalid_count_reg) begin",
        "new": "        if (!rx_block_lock_reg) begin",
        "tests": ["step2_negative"],
    },
    {
        "id": "M09",
        "file": "submodule/src/eth/rtl/taxi_eth_phy_10g_rx_if.sv",
        "desc": "Descrambler RX puenteado (se usa el dato crudo)",
        "old": "    encoded_rx_data_reg <= SCRAMBLER_DISABLE ? serdes_rx_data_int : descrambled_rx_data;",
        "new": "    encoded_rx_data_reg <= serdes_rx_data_int;",
        "tests": ["step2_rx"],
    },
    {
        "id": "M10",
        "file": "submodule/src/eth/rtl/taxi_eth_phy_10g_rx_if.sv",
        "desc": "RX IF: el pedido de bitslip no llega al PMA",
        "old": "assign serdes_rx_bitslip = serdes_rx_bitslip_int && !(PRBS31_EN && cfg_rx_prbs31_enable);",
        "new": "assign serdes_rx_bitslip = 1'b0;",
        "tests": ["step2_rx"],
    },
    {
        "id": "M11",
        "file": "submodule/src/eth/rtl/taxi_xgmii_baser_dec.sv",
        "desc": "Decoder: header de datos interpretado como control",
        "old": (
            "    end else if (encoded_rx_hdr_int == SYNC_DATA) begin\n"
            "        // data - nothing encoded"
        ),
        "new": (
            "    end else if (encoded_rx_hdr_int == SYNC_CTRL) begin\n"
            "        // data - nothing encoded"
        ),
        "tests": ["step2_rx"],
    },
    {
        "id": "M12",
        "file": "submodule/src/eth/rtl/taxi_xgmii_baser_dec.sv",
        "desc": "Decoder: BT reservado decodificado como IDLE en vez de /E/",
        "old": (
            "            BLOCK_TYPE_TERM_7: begin end\n"
            "            default: begin\n"
            "                // invalid block type\n"
            "                xgmii_rxd_next = {CTRL_W_INT{XGMII_ERROR}};"
        ),
        "new": (
            "            BLOCK_TYPE_TERM_7: begin end\n"
            "            default: begin\n"
            "                // invalid block type\n"
            "                xgmii_rxd_next = {CTRL_W_INT{XGMII_IDLE}};"
        ),
        "tests": ["step2_negative"],
    },
    {
        "id": "M13",
        "file": "submodule/src/eth/rtl/taxi_xgmii_baser_enc.sv",
        "desc": "Encoder: EBLOCK_T con idles en vez de /E/ en las ocho lanes",
        "old": (
            "            // no corresponding block format\n"
            "            encoded_tx_data_next = {{CTRL_W_INT{CTRL_ERROR}}, BLOCK_TYPE_CTRL};\n"
            "            tx_bad_block_next = 1'b1;"
        ),
        "new": (
            "            // no corresponding block format\n"
            "            encoded_tx_data_next = {{CTRL_W_INT{CTRL_IDLE}}, BLOCK_TYPE_CTRL};\n"
            "            tx_bad_block_next = 1'b1;"
        ),
        "tests": ["step1b_pcs_tx"],
    },
    {
        "id": "M14",
        "file": "submodule/src/eth/rtl/taxi_xgmii_baser_enc.sv",
        "desc": "Encoder: tx_bad_block no se activa con palabra sin formato",
        "old": (
            "            // no corresponding block format\n"
            "            encoded_tx_data_next = {{CTRL_W_INT{CTRL_ERROR}}, BLOCK_TYPE_CTRL};\n"
            "            tx_bad_block_next = 1'b1;"
        ),
        "new": (
            "            // no corresponding block format\n"
            "            encoded_tx_data_next = {{CTRL_W_INT{CTRL_ERROR}}, BLOCK_TYPE_CTRL};\n"
            "            tx_bad_block_next = 1'b0;"
        ),
        "tests": ["step1b_pcs_tx"],
    },
]


def die(msg):
    print(f"ERROR: {msg}", file=sys.stderr)
    sys.exit(2)


def read_filelist(path, root):
    """Lee un .f y devuelve rutas absolutas (ignora comentarios y vacias)."""
    out = []
    for line in Path(path).read_text().splitlines():
        line = line.strip()
        if not line or line.startswith("#"):
            continue
        p = Path(line)
        out.append(p if p.is_absolute() else (root / p))
    return out


def write_filelist(path, srcs):
    Path(path).write_text("\n".join(str(p) for p in srcs) + "\n")


def resolve_test(root, test):
    """Devuelve (nombre, top, archivo) para un test del TB."""
    if test == "step1b":
        test = "step1b_pcs_tx"
    matches = sorted((root / "tb/tests").glob(f"**/tb_{test}.sv"))
    if len(matches) != 1:
        die(f"no encuentro un unico tb/tests/**/tb_{test}.sv (encontrados: {len(matches)})")
    rel = matches[0].relative_to(root)
    return test, f"tb_{test}", str(rel)


def run_test(root, name, test, rtl_filelist, timeout):
    """Corre un test con run_sim.tcl y devuelve (paso, motivo, segundos, log)."""
    _, top, topfile = resolve_test(root, test)
    results = root / "sim/results"
    results.mkdir(parents=True, exist_ok=True)
    log = results / f"{name}.runner.log"

    cmd = [
        "timeout", str(timeout),
        "tclsh", str(root / "sim/run_sim.tcl"),
        str(root), name, top, topfile, "0", "0", "", str(rtl_filelist),
    ]

    t0 = time.time()
    with open(log, "w") as fh:
        try:
            proc = subprocess.run(cmd, stdout=fh, stderr=subprocess.STDOUT)
            rc = proc.returncode
        except subprocess.TimeoutExpired:
            rc = 124
    dt = time.time() - t0

    status = results / f"{name}.status"
    if not status.exists():
        return False, f"sin status (exit={rc})", dt, log

    fields = status.read_text().strip().split("|")
    res = fields[1] if len(fields) > 1 else "FAIL"
    why = fields[2] if len(fields) > 2 else ""

    if res == "PASS" and rc == 0:
        return True, "PASS", dt, log
    if rc == 124:
        return False, "timeout", dt, log
    return False, (why or f"FAIL (exit={rc})"), dt, log


def rtl_guard(root):
    proc = subprocess.run(
        [str(root / "sim/check_rtl_unchanged.sh")],
        capture_output=True, text=True,
    )
    if proc.stdout.strip():
        print(proc.stdout.strip())
    if proc.returncode != 0:
        if proc.stderr.strip():
            print(proc.stderr.strip(), file=sys.stderr)
        die("el RTL de Taxi cambio; abortando mutation testing")
    return True


def main():
    default_root = Path(__file__).resolve().parents[2]
    parser = argparse.ArgumentParser(description="Mutation testing del PCS de Taxi")
    parser.add_argument("--root", default=str(default_root), help="raiz del repo")
    parser.add_argument("--only", default="", help="IDs separados por coma, ej. M01,M02")
    parser.add_argument("--list", action="store_true", help="lista las mutaciones y sale")
    parser.add_argument("--timeout", type=int, default=900, help="timeout por test en segundos")
    args = parser.parse_args()

    root = Path(args.root).resolve()
    if not (root / "sim/run_sim.tcl").exists():
        die(f"no parece la raiz del repo: {root}")

    if args.list:
        for m in MUTATIONS:
            print(f"{m['id']}  {m['file']}  {m['desc']}")
        return 0

    only = {x.strip() for x in args.only.split(",") if x.strip()}
    selected = [m for m in MUTATIONS if not only or m["id"] in only]
    if only:
        missing = only - {m["id"] for m in selected}
        if missing:
            die(f"IDs desconocidos: {', '.join(sorted(missing))}")
    if not selected:
        die("no hay mutaciones seleccionadas")

    ids = [m["id"] for m in MUTATIONS]
    if len(ids) != len(set(ids)):
        die("hay IDs de mutacion duplicados")

    print("=== [mutants] guard del RTL (inicio) ===")
    rtl_guard(root)

    # Verificar que cada 'old' aparece exactamente una vez antes de correr nada.
    for m in selected:
        src = root / m["file"]
        if not src.exists():
            die(f"{m['id']}: no existe {m['file']}")
        n = src.read_text().count(m["old"])
        if n != 1:
            die(f"{m['id']}: el texto 'old' aparece {n} veces en {m['file']} (debe ser 1)")

    # Tests usados por los mutantes seleccionados, sin repetir.
    base_tests = []
    for m in selected:
        for t in m["tests"]:
            if t not in base_tests:
                base_tests.append(t)

    print("=== [mutants] baseline con RTL original ===")
    pristine = root / "sim/filelist_rtl.f"
    for t in base_tests:
        ok, why, dt, log = run_test(root, f"mut_baseline_{t}", t, pristine, args.timeout)
        print(f"  baseline {t:<18} {'PASS' if ok else 'FAIL':<4} ({dt:.1f}s) {why}")
        if not ok:
            print(f"  log: {log}", file=sys.stderr)
            die("el baseline no paso; revisar el entorno antes de mutar")

    print("=== [mutants] corriendo mutantes ===")
    results = []
    for m in selected:
        mut_dir = root / "sim/build/mutants" / m["id"]
        mut_dir.mkdir(parents=True, exist_ok=True)

        src = root / m["file"]
        mut_file = mut_dir / src.name
        mut_file.write_text(src.read_text().replace(m["old"], m["new"], 1))

        # Filelist con el archivo mutado en lugar del original.
        target = src.resolve()
        srcs = []
        replaced = False
        for p in read_filelist(pristine, root):
            if p.resolve() == target:
                srcs.append(mut_file)
                replaced = True
            else:
                srcs.append(p)
        if not replaced:
            die(f"{m['id']}: {m['file']} no esta en sim/filelist_rtl.f")
        rtl_filelist = mut_dir / "filelist_rtl.f"
        write_filelist(rtl_filelist, srcs)

        killed_by = None
        reason = ""
        secs = 0.0
        for t in m["tests"]:
            name = f"mut_{m['id']}_{t}"
            ok, why, dt, log = run_test(root, name, t, rtl_filelist, args.timeout)
            secs += dt
            if not ok:
                killed_by = t
                reason = why
                break

        status = "KILLED" if killed_by else "SURVIVED"
        results.append({
            "id": m["id"], "status": status, "killed_by": killed_by or "-",
            "secs": secs, "desc": m["desc"], "reason": reason,
        })
        extra = f" ({reason})" if reason else ""
        print(f"  {m['id']}  {status:<8} {killed_by or '-':<18} {secs:6.1f}s  {m['desc']}{extra}")

    killed = sum(1 for r in results if r["status"] == "KILLED")
    total = len(results)
    score = (100.0 * killed / total) if total else 0.0

    summary = root / "sim/results/mutants_summary.txt"
    lines = ["# id|status|killed_by|segundos|descripcion"]
    for r in results:
        lines.append(
            f"{r['id']}|{r['status']}|{r['killed_by']}|{r['secs']:.1f}|{r['desc']}"
        )
    lines.append(f"SCORE|{killed}/{total}|{score:.1f}%")
    summary.write_text("\n".join(lines) + "\n")

    print()
    print("====================== MUTANTES ======================")
    print(f"  muertos: {killed}/{total}  ({score:.1f}%)")
    print(f"  resumen: {summary}")
    print("======================================================")

    print("=== [mutants] guard del RTL (fin) ===")
    rtl_guard(root)

    return 0 if killed == total else 1


if __name__ == "__main__":
    sys.exit(main())
