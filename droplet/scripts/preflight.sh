#!/usr/bin/env bash
# ─────────────────────────────────────────────────────────────────────────────
# Wayfinder droplet bridge — preflight checks.
#
# Verifies the tools the build/harness needs are present and that configuration
# is coherent, WITHOUT provisioning anything. Two postures:
#
#   preflight.sh            lenient — falls back to .env.example if .env is
#                           absent; runtime-only secrets may be blank. This is
#                           what `make build` uses so a fresh clone validates.
#   preflight.sh --strict   require a real .env with every value bootstrap.sh
#                           needs filled in. Run this before `make bootstrap`.
# ─────────────────────────────────────────────────────────────────────────────
set -euo pipefail

BRIDGE_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
cd "${BRIDGE_DIR}"

STRICT=0
[[ "${1:-}" == "--strict" ]] && STRICT=1

log()  { printf '\033[1;33m[preflight]\033[0m %s\n' "$*"; }
ok()   { printf '  \033[0;32m✓\033[0m %s\n' "$*"; }
warn() { printf '  \033[0;33m!\033[0m %s\n' "$*"; }
bad()  { printf '  \033[0;31m✗\033[0m %s\n' "$*"; FAIL=1; }
FAIL=0

# ── Required tools (build + on-droplet runtime both need these) ───────────────
log "Checking required tools…"
for tool in bash python3 git sed awk; do
    if command -v "${tool}" >/dev/null 2>&1; then
        ok "${tool} ($(command -v "${tool}"))"
    else
        bad "${tool} is required but not installed"
    fi
done

# ── Optional tools (enhance the build; harness degrades gracefully) ───────────
log "Checking optional tools…"
for tool in make shellcheck nginx jq curl node claude; do
    if command -v "${tool}" >/dev/null 2>&1; then
        ok "${tool}"
    else
        warn "${tool} not found (optional here; bootstrap.sh installs runtime deps on the droplet)"
    fi
done

# ── Configuration source: prefer .env, fall back to .env.example ──────────────
log "Checking configuration…"
ENV_SRC=""
if [[ -f .env ]]; then
    ENV_SRC=".env"
    ok "using .env"
elif [[ -f .env.example ]]; then
    ENV_SRC=".env.example"
    if [[ ${STRICT} -eq 1 ]]; then
        bad ".env not found — copy .env.example to .env and fill it in (strict mode)"
    else
        warn ".env not found — validating against .env.example (no real secrets)"
    fi
else
    bad "no .env or .env.example present"
fi

if [[ -n "${ENV_SRC}" ]]; then
    # shellcheck disable=SC1090
    set -a; source "${ENV_SRC}"; set +a

    # Needed for provisioning + site rendering regardless of posture.
    for key in REPO_URL DEPLOY_BRANCH DOMAIN; do
        if [[ -n "${!key:-}" ]]; then
            ok "${key} set"
        else
            bad "${key} is required in ${ENV_SRC} but empty"
        fi
    done

    # Runtime-only secrets: required for a real bootstrap, optional for a build.
    for key in DIGITALOCEAN_TOKEN ANTHROPIC_API_KEY; do
        if [[ -n "${!key:-}" ]]; then
            ok "${key} set"
        elif [[ ${STRICT} -eq 1 ]]; then
            bad "${key} must be set for a real bootstrap (strict mode)"
        else
            warn "${key} empty (fine for offline build; fill before bootstrap)"
        fi
    done
fi

# ── Referenced files that bootstrap.sh installs must exist ────────────────────
log "Checking bridge files…"
for f in bootstrap.sh deploy.sh do/discover.py do/connect.sh \
         agent/run-agent.sh agent/settings.json agent/AGENT_NOTES.md \
         nginx/wayfinder.conf; do
    [[ -f "${f}" ]] && ok "${f}" || bad "missing ${f}"
done

if [[ ${FAIL} -ne 0 ]]; then
    log "Preflight FAILED."
    exit 1
fi
log "Preflight OK (${ENV_SRC})."
