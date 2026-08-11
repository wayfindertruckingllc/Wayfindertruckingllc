#!/usr/bin/env bash
# ─────────────────────────────────────────────────────────────────────────────
# Wayfinder droplet bridge — lint / static checks.
#
# Parses every shell script, byte-compiles the Python, and validates the JSON.
# Uses shellcheck when it's installed (an enhancement); otherwise falls back to
# `bash -n` so the build still runs anywhere. No droplet, no network.
# ─────────────────────────────────────────────────────────────────────────────
set -euo pipefail

BRIDGE_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
cd "${BRIDGE_DIR}"

log()  { printf '\033[1;33m[lint]\033[0m %s\n' "$*"; }
ok()   { printf '  \033[0;32m✓\033[0m %s\n' "$*"; }
bad()  { printf '  \033[0;31m✗\033[0m %s\n' "$*"; FAIL=1; }
FAIL=0

# Collect every tracked shell script (skip the build/ output dir).
mapfile -t SH_FILES < <(find . -type f -name '*.sh' -not -path './build/*' | sort)
mapfile -t PY_FILES < <(find . -type f -name '*.py' -not -path './build/*' | sort)

# ── Shell ─────────────────────────────────────────────────────────────────────
if command -v shellcheck >/dev/null 2>&1; then
    log "shellcheck ($(shellcheck --version | awk '/version:/{print $2}'))…"
    for f in "${SH_FILES[@]}"; do
        # -x follows `source`d files; external .env is intentionally not followed.
        if shellcheck -x -e SC1090,SC1091 "${f}"; then ok "${f}"; else bad "${f}"; fi
    done
else
    log "shellcheck not installed — using 'bash -n' (parse check)…"
    for f in "${SH_FILES[@]}"; do
        if bash -n "${f}"; then ok "${f}"; else bad "${f}"; fi
    done
fi

# ── Python ────────────────────────────────────────────────────────────────────
log "python byte-compile…"
for f in "${PY_FILES[@]}"; do
    if python3 -m py_compile "${f}" 2>/dev/null; then ok "${f}"; else bad "${f}"; fi
done

# ── JSON ──────────────────────────────────────────────────────────────────────
log "json validate…"
for f in agent/settings.json; do
    if python3 -m json.tool "${f}" >/dev/null 2>&1; then ok "${f}"; else bad "${f}"; fi
done

if [[ ${FAIL} -ne 0 ]]; then
    log "Lint FAILED."
    exit 1
fi
log "Lint OK (${#SH_FILES[@]} shell, ${#PY_FILES[@]} python, 1 json)."
