#!/usr/bin/env bash
# ─────────────────────────────────────────────────────────────────────────────
# Wayfinder droplet bridge — one-time provisioning.
#
# Turns a fresh Ubuntu droplet (22.04 / 24.04) into an autonomous Claude Code
# development host that serves the live Wayfinder site over nginx.
#
# Run ONCE, as root, on the droplet:
#
#     git clone <REPO_URL> /tmp/wayfinder-bootstrap
#     cd /tmp/wayfinder-bootstrap/droplet
#     cp .env.example .env && nano .env      # fill in real values
#     sudo bash bootstrap.sh
#
# It is idempotent — safe to re-run to pick up changes.
# ─────────────────────────────────────────────────────────────────────────────
set -euo pipefail

APP_USER="wayfinder"
APP_DIR="/var/www/wayfinder"
CONFIG_DIR="/home/${APP_USER}/.config/wayfinder"
BRIDGE_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"

log()  { printf '\033[1;33m[bridge]\033[0m %s\n' "$*"; }
die()  { printf '\033[1;31m[bridge] ERROR:\033[0m %s\n' "$*" >&2; exit 1; }

[[ $EUID -eq 0 ]] || die "Run as root (use sudo)."
[[ -f "${BRIDGE_DIR}/.env" ]] || die "Copy .env.example to .env and fill it in first."

# shellcheck disable=SC1091
set -a; source "${BRIDGE_DIR}/.env"; set +a
: "${REPO_URL:?REPO_URL missing in .env}"
: "${DOMAIN:?DOMAIN missing in .env}"
DEPLOY_BRANCH="${DEPLOY_BRANCH:-main}"

# ── 1. System packages ───────────────────────────────────────────────────────
log "Installing base packages…"
export DEBIAN_FRONTEND=noninteractive
apt-get update -y
apt-get install -y ca-certificates curl git nginx rsync ufw

# ── 2. Node.js (for the Claude Code CLI) ─────────────────────────────────────
if ! command -v node >/dev/null 2>&1; then
    log "Installing Node.js 20 (NodeSource)…"
    curl -fsSL https://deb.nodesource.com/setup_20.x | bash -
    apt-get install -y nodejs
fi
log "Node $(node --version), npm $(npm --version)"

# ── 3. Claude Code CLI ───────────────────────────────────────────────────────
if ! command -v claude >/dev/null 2>&1; then
    log "Installing Claude Code CLI…"
    npm install -g @anthropic-ai/claude-code
fi
log "Claude Code $(claude --version 2>/dev/null || echo 'installed')"

# ── 4. Application user (non-root, owns the code + runs the agent) ────────────
if ! id "${APP_USER}" >/dev/null 2>&1; then
    log "Creating unprivileged user '${APP_USER}'…"
    adduser --disabled-password --gecos "Wayfinder site" "${APP_USER}"
fi

# ── 5. Config / secrets (0600, owned by the app user, never web-served) ───────
log "Installing config to ${CONFIG_DIR}…"
install -d -m 700 -o "${APP_USER}" -g "${APP_USER}" "${CONFIG_DIR}"
install -m 600 -o "${APP_USER}" -g "${APP_USER}" "${BRIDGE_DIR}/.env" "${CONFIG_DIR}/.env"

# ── 6. Clone / update the repository into the web root ───────────────────────
if [[ ! -d "${APP_DIR}/.git" ]]; then
    log "Cloning ${REPO_URL} → ${APP_DIR}…"
    install -d -o "${APP_USER}" -g "${APP_USER}" "${APP_DIR}"
    sudo -u "${APP_USER}" git clone "${REPO_URL}" "${APP_DIR}"
fi
sudo -u "${APP_USER}" git -C "${APP_DIR}" config --global --add safe.directory "${APP_DIR}" || true
sudo -u "${APP_USER}" git -C "${APP_DIR}" fetch origin "${DEPLOY_BRANCH}"
sudo -u "${APP_USER}" git -C "${APP_DIR}" checkout "${DEPLOY_BRANCH}"
sudo -u "${APP_USER}" git -C "${APP_DIR}" reset --hard "origin/${DEPLOY_BRANCH}"

# ── 7. nginx site ────────────────────────────────────────────────────────────
log "Configuring nginx for ${DOMAIN}…"
sed "s/__DOMAIN__/${DOMAIN}/g" "${BRIDGE_DIR}/nginx/wayfinder.conf" \
    > /etc/nginx/sites-available/wayfinder
ln -sf /etc/nginx/sites-available/wayfinder /etc/nginx/sites-enabled/wayfinder
rm -f /etc/nginx/sites-enabled/default
nginx -t
systemctl reload nginx
systemctl enable nginx >/dev/null 2>&1 || true

# ── 8. Firewall ──────────────────────────────────────────────────────────────
log "Configuring firewall (SSH + HTTP/HTTPS)…"
ufw allow OpenSSH >/dev/null 2>&1 || true
ufw allow 'Nginx Full' >/dev/null 2>&1 || true
ufw --force enable >/dev/null 2>&1 || true

# ── 9. Install the deploy + agent helpers where the app user can run them ─────
log "Installing bridge scripts to /home/${APP_USER}/bridge…"
install -d -o "${APP_USER}" -g "${APP_USER}" "/home/${APP_USER}/bridge"
install -m 750 -o "${APP_USER}" -g "${APP_USER}" "${BRIDGE_DIR}/deploy.sh" "/home/${APP_USER}/bridge/deploy.sh"
install -m 750 -o "${APP_USER}" -g "${APP_USER}" "${BRIDGE_DIR}/agent/run-agent.sh" "/home/${APP_USER}/bridge/run-agent.sh"

log "──────────────────────────────────────────────────────────────"
log "Bridge is up. The site is live on http://${DOMAIN}"
log ""
log "Next steps (as the ${APP_USER} user):"
log "  sudo -iu ${APP_USER}"
log "  ~/bridge/deploy.sh                 # pull latest + reload"
log "  ~/bridge/run-agent.sh \"your task\"  # let the agent build"
log ""
log "For HTTPS, run:  apt-get install -y certbot python3-certbot-nginx &&"
log "                 certbot --nginx -d ${DOMAIN} -d www.${DOMAIN}"
log "──────────────────────────────────────────────────────────────"
