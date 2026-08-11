#!/usr/bin/env bash
# ─────────────────────────────────────────────────────────────────────────────
# Wayfinder droplet bridge — connect to a droplet by name.
#
# Reads inventory.json (produced by discover.py), looks up the named droplet,
# and opens an SSH connection to it using the bridge's dedicated key. Prefers
# the private IP when PREFER_PRIVATE=1 (i.e. you're already inside the VPC),
# otherwise the public IP.
#
#     ~/bridge/connect.sh insights-private            # interactive shell
#     ~/bridge/connect.sh insights-private "uptime"   # run one command
# ─────────────────────────────────────────────────────────────────────────────
set -euo pipefail

CONFIG_DIR="${HOME}/.config/wayfinder"
INVENTORY="${CONFIG_DIR}/inventory.json"
KEY="${HOME}/.ssh/wayfinder_bridge"

die() { printf '\033[1;31m[connect] ERROR:\033[0m %s\n' "$*" >&2; exit 1; }

[[ $# -ge 1 ]] || die "Usage: connect.sh <droplet-name> [command...]"
TARGET="$1"; shift || true

[[ -f "${INVENTORY}" ]] || die "No inventory at ${INVENTORY} — run discover.py first."
[[ -f "${KEY}" ]] || die "No bridge SSH key at ${KEY} — run bootstrap.sh first."

# shellcheck disable=SC1091
[[ -f "${CONFIG_DIR}/.env" ]] && { set -a; source "${CONFIG_DIR}/.env"; set +a; }
SSH_USER="${SSH_USER:-root}"
PREFER_PRIVATE="${PREFER_PRIVATE:-0}"

# Resolve the target's IP from the inventory using stdlib Python (always present).
IP="$(python3 - "$INVENTORY" "$TARGET" "$PREFER_PRIVATE" <<'PY'
import json, sys
inv_path, name, prefer_private = sys.argv[1], sys.argv[2], sys.argv[3] == "1"
inv = json.load(open(inv_path))
match = next((d for d in inv if d["name"] == name), None)
if not match:
    sys.exit(f"no droplet named {name!r} in inventory")
ip = (match["private_ip"] if prefer_private else None) or match["public_ip"] or match["private_ip"]
if not ip:
    sys.exit(f"droplet {name!r} has no reachable IP")
print(ip)
PY
)" || die "$IP"

SSH_OPTS=(-i "${KEY}" -o StrictHostKeyChecking=accept-new -o ConnectTimeout=10)

if [[ $# -eq 0 ]]; then
    exec ssh "${SSH_OPTS[@]}" "${SSH_USER}@${IP}"
else
    exec ssh "${SSH_OPTS[@]}" "${SSH_USER}@${IP}" "$@"
fi
