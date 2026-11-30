#!/usr/bin/env bash
# =============================================================================
# run.sh — wrapper del flujo xsim de Taxi Eth10G Verification
#
#   ./sim/run.sh list                       # tests disponibles
#   ./sim/run.sh step0_smoke                # un test
#   ./sim/run.sh all                        # todos los tests
#   ./sim/run.sh step1b +NCYCLES=5000       # plusargs para el test
#   ./sim/run.sh --wave step1b              # guarda waveform (wdb)
#   ./sim/run.sh --gui step1b               # abre xsim -gui
#
# Verifica el pin del submódulo Taxi al inicio y al final.
# Exit != 0 si algún test falla.
# =============================================================================
set -uo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"

# --- Asegurar herramientas de Vivado -----------------------------------------
if ! command -v xvlog >/dev/null 2>&1; then
    for s in "$HOME"/Xilinx/Vivado/*/settings64.sh /opt/Xilinx/Vivado/*/settings64.sh; do
        if [ -f "$s" ]; then
            # shellcheck disable=SC1090
            source "$s" >/dev/null 2>&1 && break
        fi
    done
fi
if ! command -v xvlog >/dev/null 2>&1 || ! command -v xsim >/dev/null 2>&1; then
    echo "ERROR: no encuentro xvlog/xelab/xsim (Vivado Simulator) en PATH." >&2
    exit 2
fi

usage() {
    sed -n '2,/^[^#]/p' "${BASH_SOURCE[0]}" | grep '^#' | sed 's/^# \{0,1\}//'
}

find_tests() {
    find "$ROOT/tb/tests" -type f -name 'tb_*.sv' | sort
}

test_id() {
    basename "$1" .sv | sed 's/^tb_//'
}

# id -> "top|topfile (relativo a ROOT)"
resolve_test() {
    case "$1" in
        step1a) echo "tb_step1a_agent|tb/tests/xgmii/tb_step1a_agent.sv" ;;
        step1b) echo "tb_step1b_pcs_tx|tb/tests/pcs/tb_step1b_pcs_tx.sv" ;;
        *)
            local f
            f="$(find "$ROOT/tb/tests" -type f -name "tb_$1.sv" | head -1)"
            if [ -z "$f" ]; then
                return 1
            fi
            echo "tb_$1|${f#"$ROOT/"}"
            ;;
    esac
}

list_tests() {
    local f
    find_tests | while IFS= read -r f; do
        echo "$(test_id "$f")"
    done
}

all_tests() {
    list_tests
}

# --- Argumentos ---------------------------------------------------------------
WAVE=0
GUI=0
TESTS=()
PLUS=()

for arg in "$@"; do
    case "$arg" in
        -h|--help) usage; exit 0 ;;
        --wave)    WAVE=1 ;;
        --gui)     GUI=1; WAVE=1 ;;
        list)      TESTS+=("__list__") ;;
        all)       TESTS+=("__all__") ;;
        mutants)   TESTS+=("__mutants__") ;;
        +*)        PLUS+=("$arg") ;;
        -*)        echo "ERROR: opción desconocida: $arg" >&2; exit 2 ;;
        *)         TESTS+=("$arg") ;;
    esac
done

if [ ${#TESTS[@]} -eq 0 ]; then
    usage; exit 2
fi

if [ "${TESTS[0]}" = "__list__" ]; then
    echo "Tests disponibles:"
    list_tests | sed 's/^/  /'
    echo "  all"
    echo
    echo "Aliases: step1a -> tb_step1a_agent, step1b -> tb_step1b_pcs_tx"
    exit 0
fi

if [ "${TESTS[0]}" = "__mutants__" ]; then
    echo "ERROR: 'mutants' no fue migrado todavía al RTL Taxi." >&2
    exit 2
fi

if [ "${TESTS[0]}" = "__all__" ]; then
    mapfile -t TESTS < <(all_tests)
    if [ ${#TESTS[@]} -eq 0 ]; then
        echo "ERROR: no hay tests en tb/tests." >&2; exit 2
    fi
fi

mkdir -p "$ROOT/sim/build" "$ROOT/sim/results"
SUMMARY="$ROOT/sim/results/summary.txt"
: > "$SUMMARY"

# --- Guard del RTL (inicio) ---------------------------------------------------
echo "=== [run.sh] RTL guard (inicio) ==="
if ! "$ROOT/sim/check_rtl_unchanged.sh"; then
    echo "ERROR: RTL alterado. Abortando." >&2
    exit 3
fi

# --- Ejecutar ----------------------------------------------------------------
overall=0
PLUSSTR="${PLUS[*]:-}"

for t in "${TESTS[@]}"; do
    if ! spec="$(resolve_test "$t")"; then
        echo "[run.sh] $t: FAIL (no existe tb_$t.sv)"
        echo "$t|FAIL|no existe tb_$t.sv|0|-" >> "$SUMMARY"
        overall=1
        continue
    fi
    IFS='|' read -r top topfile <<< "$spec"

    tclsh "$ROOT/sim/run_sim.tcl" \
        "$ROOT" "$t" "$top" "$topfile" "$WAVE" "$GUI" "$PLUSSTR" ""
    rc=$?

    if [ -f "$ROOT/sim/results/$t.status" ]; then
        cat "$ROOT/sim/results/$t.status" >> "$SUMMARY"
    else
        echo "$t|FAIL|sin resultados|0|-" >> "$SUMMARY"
    fi
    [ $rc -ne 0 ] && overall=1

    unset top topfile spec
done

# --- Guard del RTL (fin) ------------------------------------------------------
echo "=== [run.sh] RTL guard (fin) ==="
if ! "$ROOT/sim/check_rtl_unchanged.sh"; then
    echo "ERROR: el RTL cambió durante la corrida. Abortando." >&2
    overall=3
fi

# --- Tabla resumen ------------------------------------------------------------
echo
echo "====================== RESUMEN ======================"
printf "%-18s %-6s %-8s %s\n" "TEST" "RES" "TIEMPO" "DETALLE"
while IFS='|' read -r name res why tsec log; do
    [ -z "${name:-}" ] && continue
    printf "%-18s %-6s %-8s %s\n" "$name" "$res" "${tsec}s" "${why:-ok}"
done < "$SUMMARY"
echo "====================================================="
echo "Detalle: $SUMMARY"

exit $overall
