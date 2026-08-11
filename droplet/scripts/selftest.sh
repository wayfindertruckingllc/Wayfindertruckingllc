#!/usr/bin/env bash
# ─────────────────────────────────────────────────────────────────────────────
# Wayfinder droplet bridge — offline self-test.
#
# Exercises the bridge's real logic without a droplet, a DO token, or SSH:
#   1. discover.py   — unit tests against a mocked DigitalOcean API
#   2. connect.sh    — inventory → IP resolution via --dry-run (public + VPC)
#   3. bootstrap.sh  — --check dry-run validates prerequisites + config
# ─────────────────────────────────────────────────────────────────────────────
set -euo pipefail

BRIDGE_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
cd "${BRIDGE_DIR}"

log()  { printf '\033[1;33m[selftest]\033[0m %s\n' "$*"; }
ok()   { printf '  \033[0;32m✓\033[0m %s\n' "$*"; }
die()  { printf '\033[1;31m[selftest] ERROR:\033[0m %s\n' "$*" >&2; exit 1; }

# ── 1. discover.py unit tests ─────────────────────────────────────────────────
log "discover.py — mocked DigitalOcean API…"
if python3 -m unittest -q tests.test_discover 2>&1 | tail -3 | grep -q '^OK'; then
    ok "discovery tests passed"
else
    python3 -m unittest tests.test_discover || true
    die "discovery tests failed"
fi

# ── 2. connect.sh resolution (isolated fake HOME, no SSH) ─────────────────────
log "connect.sh — inventory resolution (--dry-run)…"
FAKE_HOME="$(mktemp -d)"; trap 'rm -rf "${FAKE_HOME}"' EXIT
install -d "${FAKE_HOME}/.config/wayfinder" "${FAKE_HOME}/.ssh"
touch "${FAKE_HOME}/.ssh/wayfinder_bridge"
cat > "${FAKE_HOME}/.config/wayfinder/inventory.json" <<'JSON'
[
  {"name":"web","role":"public","public_ip":"203.0.113.10","private_ip":"10.0.0.10"},
  {"name":"data","role":"private","public_ip":null,"private_ip":"10.0.0.20"}
]
JSON

# Public IP by default.
out="$(HOME="${FAKE_HOME}" bash do/connect.sh --dry-run web "uptime")"
grep -q 'root@203.0.113.10' <<<"${out}" || die "expected public IP for 'web', got: ${out}"
grep -q 'uptime' <<<"${out}" || die "command not forwarded: ${out}"
ok "resolves public IP + forwards command"

# Private-only droplet resolves to its private IP.
out="$(HOME="${FAKE_HOME}" bash do/connect.sh --dry-run data)"
grep -q 'root@10.0.0.20' <<<"${out}" || die "expected private IP for 'data', got: ${out}"
ok "resolves private-only droplet"

# PREFER_PRIVATE picks the private IP even when a public one exists.
printf 'PREFER_PRIVATE="1"\n' > "${FAKE_HOME}/.config/wayfinder/.env"
out="$(HOME="${FAKE_HOME}" bash do/connect.sh --dry-run web)"
grep -q 'root@10.0.0.10' <<<"${out}" || die "PREFER_PRIVATE ignored, got: ${out}"
ok "honors PREFER_PRIVATE (VPC mode)"

# Unknown droplet is an error.
if HOME="${FAKE_HOME}" bash do/connect.sh --dry-run ghost >/dev/null 2>&1; then
    die "expected failure resolving unknown droplet 'ghost'"
fi
ok "rejects unknown droplet"

# ── 3. bootstrap.sh dry-run ───────────────────────────────────────────────────
log "bootstrap.sh — --check dry-run…"
if bash bootstrap.sh --check >/dev/null 2>&1; then
    ok "bootstrap --check passed"
else
    bash bootstrap.sh --check || true
    die "bootstrap --check failed"
fi

log "Selftest OK."
