#!/usr/bin/env bash
# =============================================================================
# check_rtl_unchanged.sh — guard del RTL (submodulo Taxi)
#
# Verifica que:
#   1. el submódulo `submodule/` esté inicializado,
#   2. su HEAD coincida con el pin registrado en el repo padre,
#   3. el worktree del submódulo no tenga cambios locales.
#
# Uso: sim/check_rtl_unchanged.sh [quiet]
# Sale 0 si está OK, !=0 si el RTL cambió.
# =============================================================================
set -u

QUIET=0
[ "${1:-}" = "quiet" ] && QUIET=1

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
cd "$ROOT" || exit 2

if [ ! -e submodule/.git ]; then
    echo "ERROR: el submódulo submodule/ no está inicializado."
    echo "       Corré: git submodule update --init --recursive"
    exit 1
fi

EXPECTED="$(git ls-tree HEAD submodule | awk '{print $3}')"
ACTUAL="$(git -C submodule rev-parse HEAD 2>/dev/null || true)"

if [ -z "$EXPECTED" ] || [ "$ACTUAL" != "$EXPECTED" ]; then
    echo "ERROR: el RTL de Taxi cambió respecto del pin del repo."
    echo "       esperado: ${EXPECTED:-<sin pin>}"
    echo "       actual:   ${ACTUAL:-<sin submodule>}"
    exit 1
fi

if [ -n "$(git -C submodule status --porcelain 2>/dev/null)" ]; then
    echo "ERROR: el worktree de submodule/ tiene cambios locales:"
    git -C submodule status --short | sed 's/^/       /'
    exit 1
fi

[ "$QUIET" -eq 0 ] && echo "[rtl-guard] Taxi @ $ACTUAL OK"

exit 0
