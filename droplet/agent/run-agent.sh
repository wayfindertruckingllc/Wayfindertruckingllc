#!/usr/bin/env bash
# ─────────────────────────────────────────────────────────────────────────────
# Wayfinder droplet bridge — autonomous Claude Code agent.
#
# Runs Claude Code ON A DROPLET, in the insights project tree, with situational
# awareness of the fleet (both droplets, discovered via the DO API) injected
# into its system prompt. It develops on AGENT_BRANCH, commits, and pushes.
#
# Usage (as the `wayfinder` user):
#     ~/bridge/run-agent.sh "Add a churn-rate panel to the insights dashboard"
#     ~/bridge/run-agent.sh                       # interactive session
#     ~/bridge/run-agent.sh --on insights-private "Backfill the metrics table"
#         ^ SSHes to the named droplet and runs its agent there
# ─────────────────────────────────────────────────────────────────────────────
set -euo pipefail

CONFIG_DIR="${HOME}/.config/wayfinder"
BRIDGE_HOME="${HOME}/bridge"
INVENTORY="${CONFIG_DIR}/inventory.json"

log() { printf '\033[1;36m[agent]\033[0m %s\n' "$*"; }
die() { printf '\033[1;31m[agent] ERROR:\033[0m %s\n' "$*" >&2; exit 1; }

[[ -f "${CONFIG_DIR}/.env" ]] || die "Missing ${CONFIG_DIR}/.env — run bootstrap.sh first."
# shellcheck disable=SC1091
set -a; source "${CONFIG_DIR}/.env"; set +a

# ── Remote dispatch: run the agent on a sibling droplet ──────────────────────
if [[ "${1:-}" == "--on" ]]; then
    [[ $# -ge 2 ]] || die "Usage: run-agent.sh --on <droplet> \"task\""
    TARGET="$2"; shift 2
    REMOTE_TASK="$*"
    log "Dispatching agent to '${TARGET}'…"
    exec "${BRIDGE_HOME}/connect.sh" "${TARGET}" "~/bridge/run-agent.sh ${REMOTE_TASK@Q}"
fi

: "${ANTHROPIC_API_KEY:?Set ANTHROPIC_API_KEY in ${CONFIG_DIR}/.env}"
export ANTHROPIC_API_KEY
AGENT_BRANCH="${AGENT_BRANCH:-claude/droplet-bridge-xp27k1}"
AGENT_PERMISSION_MODE="${AGENT_PERMISSION_MODE:-acceptEdits}"
PROJECT_DIR="${PROJECT_DIR:-/var/www/wayfinder}"

command -v claude >/dev/null 2>&1 || die "Claude Code CLI not found — run bootstrap.sh first."
[[ -d "${PROJECT_DIR}/.git" ]] || die "${PROJECT_DIR} is not a git checkout. Set INSIGHTS_REPO_URL and re-run bootstrap.sh, or clone it manually."

cd "${PROJECT_DIR}"

# Always develop on the agent branch, based on its latest state.
log "Preparing branch '${AGENT_BRANCH}' in ${PROJECT_DIR}…"
git fetch origin || true
git checkout -B "${AGENT_BRANCH}" "origin/${AGENT_BRANCH}" 2>/dev/null || git checkout -B "${AGENT_BRANCH}"

# ── Build the situational-awareness system prompt (brief + live inventory) ───
CONTEXT="$(cat "${BRIDGE_HOME}/AGENT_NOTES.md" 2>/dev/null || true)"
if [[ -f "${INVENTORY}" ]]; then
    CONTEXT+=$'\n\n## Live fleet inventory (this run)\n\n'
    CONTEXT+="$(python3 -c '
import json,sys
for d in json.load(open(sys.argv[1])):
    print(f"- {d[\"name\"]} [{d[\"role\"]}] public={d[\"public_ip\"] or \"-\"} private={d[\"private_ip\"] or \"-\"} tags={\",\".join(d[\"tags\"]) or \"-\"}")
' "${INVENTORY}" 2>/dev/null || echo '- (inventory unreadable)')"
fi

TASK="${*:-}"

if [[ -z "${TASK}" ]]; then
    log "Starting interactive session (permission mode: ${AGENT_PERMISSION_MODE})."
    exec claude --permission-mode "${AGENT_PERMISSION_MODE}" --append-system-prompt "${CONTEXT}"
fi

log "Running task headlessly (permission mode: ${AGENT_PERMISSION_MODE}):"
log "  ${TASK}"
LOG_DIR="${HOME}/agent-logs"; mkdir -p "${LOG_DIR}"
RUN_LOG="${LOG_DIR}/run-$(date -u +%Y%m%dT%H%M%SZ).log"

claude --permission-mode "${AGENT_PERMISSION_MODE}" \
       --append-system-prompt "${CONTEXT}" \
       -p "${TASK}" 2>&1 | tee "${RUN_LOG}"

# Commit + push whatever changed.
if [[ -n "$(git status --porcelain)" ]]; then
    log "Committing the agent's changes…"
    git add -A
    git commit -m "agent: ${TASK}" -m "Autonomous change on the droplet bridge. Log: ${RUN_LOG##*/}"
    for attempt in 1 2 3 4; do
        git push -u origin "${AGENT_BRANCH}" && { log "Pushed to origin/${AGENT_BRANCH}."; break; }
        wait=$((2 ** attempt)); log "Push failed; retrying in ${wait}s…"; sleep "${wait}"
    done
else
    log "Agent made no file changes."
fi
log "Done. Review the branch before merging to your deploy branch."
