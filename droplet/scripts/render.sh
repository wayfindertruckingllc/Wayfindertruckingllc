#!/usr/bin/env bash
# ─────────────────────────────────────────────────────────────────────────────
# Wayfinder droplet bridge — render deployable artifacts into build/.
#
# Produces exactly what bootstrap.sh would install, so you can eyeball it before
# it touches a server:
#
#   build/wayfinder.conf   nginx server block with __DOMAIN__ substituted
#   build/manifest.txt     every bridge file with size + sha256, plus the
#                          config source and DOMAIN used for this render
#
# Validates the rendered nginx config structurally, and with `nginx -t` too when
# nginx is installed. No network, no droplet.
# ─────────────────────────────────────────────────────────────────────────────
set -euo pipefail

BRIDGE_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
cd "${BRIDGE_DIR}"
BUILD_DIR="${BRIDGE_DIR}/build"

log()  { printf '\033[1;33m[render]\033[0m %s\n' "$*"; }
ok()   { printf '  \033[0;32m✓\033[0m %s\n' "$*"; }
die()  { printf '\033[1;31m[render] ERROR:\033[0m %s\n' "$*" >&2; exit 1; }

# ── Configuration source ──────────────────────────────────────────────────────
if [[ -f .env ]]; then ENV_SRC=".env"; else ENV_SRC=".env.example"; fi
[[ -f "${ENV_SRC}" ]] || die "no .env or .env.example to read DOMAIN from"
# shellcheck disable=SC1090
set -a; source "${ENV_SRC}"; set +a
: "${DOMAIN:?DOMAIN missing in ${ENV_SRC}}"

mkdir -p "${BUILD_DIR}"

# ── Render nginx config ───────────────────────────────────────────────────────
log "Rendering nginx config for '${DOMAIN}' (from ${ENV_SRC})…"
sed "s/__DOMAIN__/${DOMAIN}/g" nginx/wayfinder.conf > "${BUILD_DIR}/wayfinder.conf"
ok "build/wayfinder.conf"

# No placeholder must survive substitution.
if grep -q '__DOMAIN__' "${BUILD_DIR}/wayfinder.conf"; then
    die "unsubstituted __DOMAIN__ placeholder remains in rendered config"
fi

# Structural sanity (works without nginx installed): balanced braces + essentials.
python3 - "${BUILD_DIR}/wayfinder.conf" "${DOMAIN}" <<'PY'
import sys
conf = open(sys.argv[1]).read(); domain = sys.argv[2]
errs = []
if conf.count("{") != conf.count("}"): errs.append("unbalanced { } braces")
for needle in ("server", "listen", "root", f"server_name {domain}"):
    if needle not in conf: errs.append(f"missing '{needle}'")
if errs:
    sys.exit("nginx config structural check failed: " + "; ".join(errs))
PY
ok "structural check passed"

# Best-effort real validation when nginx exists.
if command -v nginx >/dev/null 2>&1; then
    TMP="$(mktemp -d)"; trap 'rm -rf "${TMP}"' EXIT
    cat > "${TMP}/nginx.conf" <<EOF
events {}
http {
    include ${BUILD_DIR}/wayfinder.conf;
}
EOF
    if nginx -t -c "${TMP}/nginx.conf" >/dev/null 2>&1; then
        ok "nginx -t passed"
    else
        log "  ! nginx -t reported issues (may need root/paths); rendered file is still written"
    fi
else
    log "  · nginx not installed — skipped 'nginx -t' (structural check covered it)"
fi

# ── Manifest ──────────────────────────────────────────────────────────────────
log "Writing build manifest…"
{
    echo "# Wayfinder droplet bridge — build manifest"
    echo "# config source : ${ENV_SRC}"
    echo "# domain        : ${DOMAIN}"
    echo "# repo          : ${REPO_URL:-?}  (branch ${DEPLOY_BRANCH:-?})"
    echo "#"
    echo "# size       sha256                                                            path"
    while IFS= read -r f; do
        size=$(wc -c < "${f}" | tr -d ' ')
        sum=$(sha256sum "${f}" | awk '{print $1}')
        printf '%-10s %s  %s\n' "${size}" "${sum}" "${f#./}"
    done < <(find . -type f \( -name '*.sh' -o -name '*.py' -o -name '*.json' \
                    -o -name '*.conf' -o -name '*.md' -o -name 'Makefile' \
                    -o -name '.env.example' \) -not -path './build/*' | sort)
} > "${BUILD_DIR}/manifest.txt"
ok "build/manifest.txt ($(wc -l < "${BUILD_DIR}/manifest.txt" | tr -d ' ') lines)"

log "Render OK → ${BUILD_DIR}"
