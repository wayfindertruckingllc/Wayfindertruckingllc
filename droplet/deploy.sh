#!/usr/bin/env bash
# ─────────────────────────────────────────────────────────────────────────────
# Wayfinder droplet bridge — deploy / update the live site.
#
# Pulls the latest DEPLOY_BRANCH into the web root and reloads nginx. Because
# the site is static and served straight from the git working tree, "deploy"
# is just a fast-forward + reload. Run as the `wayfinder` user:
#
#     ~/bridge/deploy.sh
# ─────────────────────────────────────────────────────────────────────────────
set -euo pipefail

APP_DIR="/var/www/wayfinder"
CONFIG_DIR="${HOME}/.config/wayfinder"

log() { printf '\033[1;33m[deploy]\033[0m %s\n' "$*"; }
die() { printf '\033[1;31m[deploy] ERROR:\033[0m %s\n' "$*" >&2; exit 1; }

[[ -f "${CONFIG_DIR}/.env" ]] || die "Missing ${CONFIG_DIR}/.env — run bootstrap.sh first."
# shellcheck disable=SC1091
set -a; source "${CONFIG_DIR}/.env"; set +a
DEPLOY_BRANCH="${DEPLOY_BRANCH:-main}"

[[ -d "${APP_DIR}/.git" ]] || die "${APP_DIR} is not a git checkout — run bootstrap.sh first."

log "Fetching origin/${DEPLOY_BRANCH}…"
git -C "${APP_DIR}" fetch origin "${DEPLOY_BRANCH}"

BEFORE="$(git -C "${APP_DIR}" rev-parse HEAD)"
git -C "${APP_DIR}" checkout "${DEPLOY_BRANCH}"
git -C "${APP_DIR}" reset --hard "origin/${DEPLOY_BRANCH}"
AFTER="$(git -C "${APP_DIR}" rev-parse HEAD)"

if [[ "${BEFORE}" == "${AFTER}" ]]; then
    log "Already up to date at ${AFTER:0:8}."
else
    log "Updated ${BEFORE:0:8} → ${AFTER:0:8}."
fi

# Reload nginx so cache headers etc. re-evaluate. Needs sudo; allow it to be a
# no-op if this user can't sudo (the static files are already live regardless).
if sudo -n nginx -t >/dev/null 2>&1; then
    sudo -n systemctl reload nginx && log "nginx reloaded."
else
    log "Skipped nginx reload (no passwordless sudo) — static files are already live."
fi

log "Live at http://${DOMAIN:-your-droplet}"
