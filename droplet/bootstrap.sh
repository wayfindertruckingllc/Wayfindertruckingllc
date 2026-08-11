#!/usr/bin/env bash
# ─────────────────────────────────────────────────────────────────────────────
# Wayfinder droplet bridge — one-time provisioning.
#
# Turns a fresh Ubuntu droplet (22.04 / 24.04) into a node in the Wayfinder
# fleet: it serves the marketing site over nginx AND hosts an autonomous Claude
# Code agent that develops the Python "insights" project, discovers its sibling
# droplets via the DigitalOcean API, and can reach them over SSH.
#
# Run ONCE, as root, on EACH droplet (public and private):
#
#     git clone <REPO_URL> /tmp/wf && cd /tmp/wf/droplet
#     cp .env.example .env && nano .env      # fill in real values
#     sudo bash bootstrap.sh
#
# Validate first, without root or side effects:
#
#     bash bootstrap.sh --check
#
# Idempotent — safe to re-run to pick up changes.
# ─────────────────────────────────────────────────────────────────────────────
set -euo pipefail

APP_USER="wayfinder"
APP_DIR="/var/www/wayfinder"
HOME_DIR="/home/${APP_USER}"
CONFIG_DIR="${HOME_DIR}/.config/wayfinder"
BRIDGE_HOME="${HOME_DIR}/bridge"
BRIDGE_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"

log() { printf '\033[1;33m[bridge]\033[0m %s\n' "$*"; }
die() { printf '\033[1;31m[bridge] ERROR:\033[0m %s\n' "$*" >&2; exit 1; }
asuser() { sudo -u "${APP_USER}" -H "$@"; }

# --check / --dry-run: validate prerequisites + config and exit, changing
# nothing. Runs without root; used by the build harness (`make selftest`).
CHECK=0
[[ "${1:-}" == "--check" || "${1:-}" == "--dry-run" ]] && CHECK=1

[[ ${CHECK} -eq 1 || $EUID -eq 0 ]] || die "Run as root (use sudo), or pass --check to validate."

# Config source: .env for real runs; --check falls back to .env.example so a
# fresh clone validates without secrets.
ENV_FILE="${BRIDGE_DIR}/.env"
if [[ ! -f "${ENV_FILE}" ]]; then
    if [[ ${CHECK} -eq 1 && -f "${BRIDGE_DIR}/.env.example" ]]; then
        log "--check: no .env — validating against .env.example."
        ENV_FILE="${BRIDGE_DIR}/.env.example"
    else
        die "Copy .env.example to .env and fill it in first."
    fi
fi

# shellcheck disable=SC1090,SC1091
set -a; source "${ENV_FILE}"; set +a
: "${REPO_URL:?REPO_URL missing in .env}"
: "${DOMAIN:?DOMAIN missing in .env}"
DEPLOY_BRANCH="${DEPLOY_BRANCH:-main}"
STACK="${STACK:-python}"
PROJECT_DIR="${PROJECT_DIR:-${HOME_DIR}/insights}"

# ── Dry-run validation: prove the bootstrap is coherent, then exit ────────────
if [[ ${CHECK} -eq 1 ]]; then
    fail=0
    ck()  { printf '  \033[0;32m✓\033[0m %s\n' "$*"; }
    ckx() { printf '  \033[0;31m✗\033[0m %s\n' "$*"; fail=1; }
    log "Dry-run validation (no changes will be made)…"

    for f in deploy.sh do/discover.py do/connect.sh agent/run-agent.sh \
             agent/settings.json agent/AGENT_NOTES.md nginx/wayfinder.conf; do
        [[ -f "${BRIDGE_DIR}/${f}" ]] && ck "found ${f}" || ckx "missing ${f}"
    done

    for key in REPO_URL DEPLOY_BRANCH DOMAIN; do
        [[ -n "${!key:-}" ]] && ck "${key}=${!key}" || ckx "${key} is empty"
    done

    case " python node docker " in
        *" ${STACK%% *} "*) ck "STACK='${STACK}' recognized" ;;
        *) ckx "STACK='${STACK}' has no known runtime (expected python/node/docker)" ;;
    esac

    tmp="$(mktemp)"
    sed "s/__DOMAIN__/${DOMAIN}/g" "${BRIDGE_DIR}/nginx/wayfinder.conf" > "${tmp}"
    if grep -q '__DOMAIN__' "${tmp}"; then ckx "nginx template did not fully render"; else ck "nginx template renders for ${DOMAIN}"; fi
    rm -f "${tmp}"

    [[ -n "${DIGITALOCEAN_TOKEN:-}" ]] && ck "DIGITALOCEAN_TOKEN set (fleet discovery on)" \
        || printf '  \033[0;33m!\033[0m DIGITALOCEAN_TOKEN empty — discovery will be skipped\n'
    [[ -n "${ANTHROPIC_API_KEY:-}" ]] && ck "ANTHROPIC_API_KEY set (agent can run)" \
        || printf '  \033[0;33m!\033[0m ANTHROPIC_API_KEY empty — run-agent.sh will refuse until set\n'

    [[ ${fail} -eq 0 ]] || die "Dry-run validation FAILED."
    log "Dry-run OK — would provision user '${APP_USER}', nginx for '${DOMAIN}', site → ${APP_DIR}."
    exit 0
fi

# ── 1. System packages ───────────────────────────────────────────────────────
log "Installing base packages…"
export DEBIAN_FRONTEND=noninteractive
apt-get update -y
apt-get install -y ca-certificates curl git nginx rsync ufw jq openssh-client

# ── 2. Application user (non-root, owns the code + runs the agent) ────────────
if ! id "${APP_USER}" >/dev/null 2>&1; then
    log "Creating unprivileged user '${APP_USER}'…"
    adduser --disabled-password --gecos "Wayfinder" "${APP_USER}"
fi

# ── 3. Language runtimes (per STACK) ─────────────────────────────────────────
if [[ " ${STACK} " == *" python "* ]]; then
    log "Installing Python stack…"
    apt-get install -y python3 python3-venv python3-pip pipx build-essential
    # uv: fast, reproducible Python envs. Installed for the app user.
    if ! asuser bash -lc 'command -v uv >/dev/null 2>&1'; then
        asuser bash -lc 'curl -LsSf https://astral.sh/uv/install.sh | sh' || \
            log "uv install skipped (network?) — pip/venv still available."
    fi
fi
if [[ " ${STACK} " == *" node "* ]] || ! command -v node >/dev/null 2>&1; then
    # Node is required for the Claude Code CLI regardless of project stack.
    log "Installing Node.js 20…"
    curl -fsSL https://deb.nodesource.com/setup_20.x | bash -
    apt-get install -y nodejs
fi
if [[ " ${STACK} " == *" docker "* ]] && ! command -v docker >/dev/null 2>&1; then
    log "Installing Docker engine…"
    curl -fsSL https://get.docker.com | sh
    usermod -aG docker "${APP_USER}" || true
fi
log "Node $(node --version 2>/dev/null || echo '?'), Python $(python3 --version 2>/dev/null || echo 'n/a')"

# ── 4. Claude Code CLI ───────────────────────────────────────────────────────
if ! command -v claude >/dev/null 2>&1; then
    log "Installing Claude Code CLI…"
    npm install -g @anthropic-ai/claude-code
fi
log "Claude Code $(claude --version 2>/dev/null || echo 'installed')"

# ── 5. Config / secrets (0600, owned by the app user, never web-served) ───────
log "Installing config to ${CONFIG_DIR}…"
install -d -m 700 -o "${APP_USER}" -g "${APP_USER}" "${CONFIG_DIR}"
install -m 600 -o "${APP_USER}" -g "${APP_USER}" "${BRIDGE_DIR}/.env" "${CONFIG_DIR}/.env"

# ── 6. Bridge scripts + agent settings ───────────────────────────────────────
log "Installing bridge scripts to ${BRIDGE_HOME}…"
install -d -o "${APP_USER}" -g "${APP_USER}" "${BRIDGE_HOME}" "${BRIDGE_HOME}/do" "${BRIDGE_HOME}/agent"
install -m 750 -o "${APP_USER}" -g "${APP_USER}" "${BRIDGE_DIR}/deploy.sh"           "${BRIDGE_HOME}/deploy.sh"
install -m 750 -o "${APP_USER}" -g "${APP_USER}" "${BRIDGE_DIR}/agent/run-agent.sh"  "${BRIDGE_HOME}/run-agent.sh"
install -m 750 -o "${APP_USER}" -g "${APP_USER}" "${BRIDGE_DIR}/do/connect.sh"       "${BRIDGE_HOME}/connect.sh"
install -m 750 -o "${APP_USER}" -g "${APP_USER}" "${BRIDGE_DIR}/do/discover.py"      "${BRIDGE_HOME}/discover.py"
install -m 640 -o "${APP_USER}" -g "${APP_USER}" "${BRIDGE_DIR}/agent/AGENT_NOTES.md" "${BRIDGE_HOME}/AGENT_NOTES.md"

# Claude Code user settings — pre-approve safe dev commands so the agent flows.
install -d -m 700 -o "${APP_USER}" -g "${APP_USER}" "${HOME_DIR}/.claude"
install -m 600 -o "${APP_USER}" -g "${APP_USER}" "${BRIDGE_DIR}/agent/settings.json" "${HOME_DIR}/.claude/settings.json"

# ── 7. Dedicated SSH key for cross-droplet reach ─────────────────────────────
KEY="${HOME_DIR}/.ssh/wayfinder_bridge"
install -d -m 700 -o "${APP_USER}" -g "${APP_USER}" "${HOME_DIR}/.ssh"
if [[ ! -f "${KEY}" ]]; then
    log "Generating dedicated bridge SSH key…"
    asuser ssh-keygen -t ed25519 -N "" -C "wayfinder-bridge@$(hostname)" -f "${KEY}"
fi
# If this is the private droplet and the public droplet's key was provided,
# authorize it so the public droplet's agent can reach here.
if [[ -n "${PEER_AGENT_PUBKEY:-}" ]]; then
    AUTH="${HOME_DIR}/.ssh/authorized_keys"
    touch "${AUTH}"; chown "${APP_USER}:${APP_USER}" "${AUTH}"; chmod 600 "${AUTH}"
    grep -qxF "${PEER_AGENT_PUBKEY}" "${AUTH}" || echo "${PEER_AGENT_PUBKEY}" >> "${AUTH}"
    log "Authorized peer droplet's bridge key."
fi

# ── 8. Discover the fleet via the DigitalOcean API ───────────────────────────
if [[ -n "${DIGITALOCEAN_TOKEN:-}" ]]; then
    log "Discovering droplets via the DigitalOcean API…"
    TAG_ARG=(); [[ -n "${DROPLET_TAG:-}" ]] && TAG_ARG=(--tag "${DROPLET_TAG}")
    asuser env DIGITALOCEAN_TOKEN="${DIGITALOCEAN_TOKEN}" \
        python3 "${BRIDGE_HOME}/discover.py" --out "${CONFIG_DIR}/inventory.json" "${TAG_ARG[@]}" \
        || log "Discovery failed (check the token) — you can re-run ~/bridge/discover.py later."
else
    log "No DIGITALOCEAN_TOKEN set — skipping fleet discovery."
fi

# ── 9. Marketing site: clone into the web root + nginx + firewall ────────────
if [[ ! -d "${APP_DIR}/.git" ]]; then
    log "Cloning ${REPO_URL} → ${APP_DIR}…"
    install -d -o "${APP_USER}" -g "${APP_USER}" "${APP_DIR}"
    asuser git clone "${REPO_URL}" "${APP_DIR}"
fi
asuser git config --global --add safe.directory "${APP_DIR}" || true
asuser git -C "${APP_DIR}" fetch origin "${DEPLOY_BRANCH}"
asuser git -C "${APP_DIR}" checkout "${DEPLOY_BRANCH}"
asuser git -C "${APP_DIR}" reset --hard "origin/${DEPLOY_BRANCH}"

log "Configuring nginx for ${DOMAIN}…"
sed "s/__DOMAIN__/${DOMAIN}/g" "${BRIDGE_DIR}/nginx/wayfinder.conf" > /etc/nginx/sites-available/wayfinder
ln -sf /etc/nginx/sites-available/wayfinder /etc/nginx/sites-enabled/wayfinder
rm -f /etc/nginx/sites-enabled/default
nginx -t && systemctl reload nginx
systemctl enable nginx >/dev/null 2>&1 || true

log "Configuring firewall (SSH + HTTP/HTTPS)…"
ufw allow OpenSSH >/dev/null 2>&1 || true
ufw allow 'Nginx Full' >/dev/null 2>&1 || true
ufw --force enable >/dev/null 2>&1 || true

# ── 10. Insights project checkout (optional) ─────────────────────────────────
if [[ -n "${INSIGHTS_REPO_URL:-}" ]]; then
    if [[ ! -d "${PROJECT_DIR}/.git" ]]; then
        log "Cloning insights project → ${PROJECT_DIR}…"
        install -d -o "${APP_USER}" -g "${APP_USER}" "${PROJECT_DIR}"
        asuser git clone "${INSIGHTS_REPO_URL}" "${PROJECT_DIR}"
    else
        asuser git -C "${PROJECT_DIR}" fetch origin || true
    fi
fi

# ── Done ─────────────────────────────────────────────────────────────────────
log "──────────────────────────────────────────────────────────────"
log "Bridge is up on this droplet. Site live at http://${DOMAIN}"
log ""
log "This droplet's bridge public key (add to the PEER droplet's .env as"
log "PEER_AGENT_PUBKEY so its agent can reach this one):"
printf '\033[0;36m  %s\033[0m\n' "$(cat "${KEY}.pub")"
log ""
log "Next (as ${APP_USER}):  sudo -iu ${APP_USER}"
log "  ~/bridge/discover.py          # refresh the fleet inventory"
log "  ~/bridge/connect.sh <name>    # SSH to a sibling droplet"
log "  ~/bridge/run-agent.sh \"task\"  # let the agent build"
log "  ~/bridge/deploy.sh            # update the live site"
log "──────────────────────────────────────────────────────────────"
