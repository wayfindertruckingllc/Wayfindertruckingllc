#!/usr/bin/env bash
# ─────────────────────────────────────────────────────────────────────────────
# Wayfinder droplet bridge — autonomous Claude Code agent.
#
# This is the "bridge" itself: it runs Claude Code ON THE DROPLET, in the
# project working tree, so an agent can build the next phase of the site and
# tools, commit its work to AGENT_BRANCH, and push it back to GitHub.
#
# Usage (as the `wayfinder` user):
#     ~/bridge/run-agent.sh "Add a Get a Quote form to the site"
#     ~/bridge/run-agent.sh                # interactive session, no prompt
#
# The agent works on AGENT_BRANCH (never directly on the deploy branch), so its
# output is reviewable before it goes live. Promote reviewed work with:
#     git checkout main && git merge <AGENT_BRANCH> && ~/bridge/deploy.sh
# ─────────────────────────────────────────────────────────────────────────────
set -euo pipefail

APP_DIR="/var/www/wayfinder"
CONFIG_DIR="${HOME}/.config/wayfinder"

log() { printf '\033[1;36m[agent]\033[0m %s\n' "$*"; }
die() { printf '\033[1;31m[agent] ERROR:\033[0m %s\n' "$*" >&2; exit 1; }

[[ -f "${CONFIG_DIR}/.env" ]] || die "Missing ${CONFIG_DIR}/.env — run bootstrap.sh first."
# shellcheck disable=SC1091
set -a; source "${CONFIG_DIR}/.env"; set +a

: "${ANTHROPIC_API_KEY:?Set ANTHROPIC_API_KEY in ${CONFIG_DIR}/.env}"
export ANTHROPIC_API_KEY
AGENT_BRANCH="${AGENT_BRANCH:-claude/droplet-bridge-xp27k1}"
AGENT_PERMISSION_MODE="${AGENT_PERMISSION_MODE:-acceptEdits}"

command -v claude >/dev/null 2>&1 || die "Claude Code CLI not found — run bootstrap.sh first."
[[ -d "${APP_DIR}/.git" ]] || die "${APP_DIR} is not a git checkout — run bootstrap.sh first."

cd "${APP_DIR}"

# Always develop on the agent branch, based on the latest deploy branch.
log "Preparing branch '${AGENT_BRANCH}'…"
git fetch origin
git checkout -B "${AGENT_BRANCH}" "origin/${AGENT_BRANCH}" 2>/dev/null \
    || git checkout -B "${AGENT_BRANCH}"

TASK="${*:-}"

if [[ -z "${TASK}" ]]; then
    log "Starting interactive Claude Code session (permission mode: ${AGENT_PERMISSION_MODE})."
    log "Type your task at the prompt. Ctrl-C to exit."
    exec claude --permission-mode "${AGENT_PERMISSION_MODE}"
fi

log "Running task headlessly (permission mode: ${AGENT_PERMISSION_MODE}):"
log "  ${TASK}"

# Headless / print mode: the agent works the task to completion, editing files
# in this working tree. Output streams to the terminal and a dated log.
LOG_DIR="${HOME}/agent-logs"
mkdir -p "${LOG_DIR}"
RUN_LOG="${LOG_DIR}/run-$(date -u +%Y%m%dT%H%M%SZ).log"

claude --permission-mode "${AGENT_PERMISSION_MODE}" -p "${TASK}" 2>&1 | tee "${RUN_LOG}"

# Commit and push whatever the agent changed, if anything.
if [[ -n "$(git status --porcelain)" ]]; then
    log "Committing the agent's changes…"
    git add -A
    git commit -m "agent: ${TASK}" \
        -m "Autonomous change produced on the droplet bridge. Log: ${RUN_LOG##*/}"
    for attempt in 1 2 3 4; do
        if git push -u origin "${AGENT_BRANCH}"; then
            log "Pushed to origin/${AGENT_BRANCH}."
            break
        fi
        wait=$((2 ** attempt))
        log "Push failed; retrying in ${wait}s…"
        sleep "${wait}"
    done
else
    log "Agent made no file changes."
fi

log "Done. Review the branch, then merge to your deploy branch and run deploy.sh."
