# Droplet Bridge

Tooling that turns DigitalOcean droplets into a **Wayfinder fleet**: each
droplet serves the marketing site *and* hosts a Claude Code agent that develops
the Python **insights** project, is aware of its sibling droplets (discovered
from the DigitalOcean API), and can reach them over SSH.

The bridge is built for two droplets — a **public** one (internet-facing) and a
**private** one (data/compute) — but discovery is dynamic, so it works for
whatever the API reports.

> **What "getting the agent on the droplets" actually means.** The agent isn't
> a chat session reaching through the wire — it's a Claude Code instance that
> runs *on each droplet*, launched by `run-agent.sh`, with its own context. The
> job of this repo is to make that on-droplet agent excellent: right runtime,
> fleet awareness, cross-droplet reach, pre-approved dev commands, and guardrails.

---

## What's in this directory

| Path | Purpose |
|------|---------|
| `Makefile` | One-command entrypoint. `make build` validates the whole bridge offline; `make bootstrap` provisions a real droplet. Run `make help` for all targets. |
| `scripts/` | The build harness: `preflight.sh` (tools + `.env`), `lint.sh` (shell/py/json), `render.sh` (nginx config + manifest), `selftest.sh` (offline functional tests). |
| `tests/` | Offline tests — `test_discover.py` exercises discovery against a mocked DigitalOcean API (pure stdlib). |
| `bootstrap.sh` | One-time provisioning per droplet: Python + Node + Claude Code CLI, non-root `wayfinder` user, nginx + firewall, dedicated SSH key, fleet discovery. Pass `--check` to validate without root or side effects. |
| `do/discover.py` | Enumerate droplets via the DO API token → `inventory.json` (classifies public/private, records public+private IPs). Pure stdlib. |
| `do/connect.sh` | SSH to a droplet by name using the discovered inventory + bridge key. |
| `agent/run-agent.sh` | Run the agent locally, or `--on <droplet>` to run it on a sibling. Injects fleet awareness into the system prompt. |
| `agent/settings.json` | Claude Code settings: pre-approved safe Python/git commands so the agent runs uninterrupted. |
| `agent/AGENT_NOTES.md` | Operating brief appended to the agent's system prompt. |
| `deploy.sh` | Update the live marketing site (`git pull` + nginx reload). |
| `nginx/wayfinder.conf` | nginx server block for the static site. |
| `.env.example` | Configuration template — copy to `.env` and fill in. |

---

## Build & validate (no droplet needed)

The bridge has no compile step, so "building" it means proving the whole thing
is coherent and will work on a real droplet — **without** needing one. One
command does it, entirely offline (no DO token, no SSH, no root):

```bash
cd droplet
make build
```

`make build` runs four stages and stops on the first failure:

1. **check** — required tools present; `.env` (or `.env.example`) has the keys
   bootstrap needs.
2. **lint** — every shell script parses (`shellcheck` when installed, else
   `bash -n`), the Python byte-compiles, the JSON is valid.
3. **render** — writes `build/wayfinder.conf` (nginx block with your domain
   substituted) and `build/manifest.txt` (every file + `sha256`) so you can
   eyeball exactly what will be installed.
4. **selftest** — runs `discover.py` against a **mocked** DigitalOcean API,
   resolves droplet IPs through `connect.sh --dry-run` (including VPC mode), and
   dry-runs `bootstrap.sh --check`.

A green `make build` means it's safe to fill in a real `.env` and provision:

```bash
make help          # list every target
make check-strict  # like check, but require a real filled-in .env
make bootstrap     # runs check-strict, then `sudo bash bootstrap.sh` (real)
make clean         # remove build/
```

Individual pieces are runnable on their own too, e.g. `bash bootstrap.sh
--check` or `bash do/connect.sh --dry-run <name>`.

---

## Activate the bridge (once per droplet)

On **each** droplet (public first, then private), SSH in as root:

```bash
git clone https://github.com/wayfindertruckingllc/wayfindertruckingllc.git /tmp/wf
cd /tmp/wf/droplet
cp .env.example .env && nano .env      # fill in tokens, key, domain
sudo bash bootstrap.sh
```

Fill in `.env` with:

- `DIGITALOCEAN_TOKEN` — so the bridge can discover the fleet.
- `ANTHROPIC_API_KEY` — a dedicated, revocable key for the on-droplet agent.
- `INSIGHTS_REPO_URL` — the Python insights project's git remote (optional; if
  set, it's cloned to `PROJECT_DIR`).
- `DOMAIN` — or the droplet IP if you have no domain yet.

### Wiring the two droplets together

`bootstrap.sh` prints the droplet's **bridge public key** when it finishes.
Run it on the **public** droplet first, copy the printed key, and paste it into
the **private** droplet's `.env` as `PEER_AGENT_PUBKEY` before bootstrapping the
private one. That authorizes the public droplet's agent to reach the private
droplet. If the droplets share a VPC, set `PREFER_PRIVATE=1` so connections use
private IPs.

---

## Day-to-day (as the `wayfinder` user)

```bash
sudo -iu wayfinder

~/bridge/discover.py                       # refresh the fleet inventory
~/bridge/connect.sh insights-private       # SSH to a sibling by name
~/bridge/connect.sh insights-private "df -h"

# Let the agent build on THIS droplet
~/bridge/run-agent.sh "Add a churn-rate panel to the insights dashboard"

# ...or dispatch it to run on the sibling droplet
~/bridge/run-agent.sh --on insights-private "Backfill the metrics table"

~/bridge/deploy.sh                         # update the live marketing site
```

The agent works on `AGENT_BRANCH`, commits, and pushes — nothing goes live
until you review and merge.

For HTTPS on the public droplet:

```bash
apt-get install -y certbot python3-certbot-nginx
certbot --nginx -d your-domain.com -d www.your-domain.com
```

---

## Security notes — read before granting autonomy

This bridge hands an agent real reach over real infrastructure. It is built to
keep that scoped and reversible:

- **Non-root.** The site and agent run as the unprivileged `wayfinder` user.
- **Secrets off the web, off git.** Tokens and keys live in
  `/home/wayfinder/.config/wayfinder/.env` (`0600`), outside the web root;
  `.env` is git-ignored.
- **Scoped, revocable credentials.** Use a DO API token and an Anthropic key
  created just for this fleet. Revoke either instantly if something looks off —
  the DO token only powers *discovery*, and revoking the Anthropic key grounds
  the agent.
- **Least-privilege SSH.** Cross-droplet access uses a dedicated ed25519 key
  authorized only where you paste it — not your personal key.
- **Review before live.** The agent pushes to a branch; you merge + `deploy.sh`.
- **Guardrails.** `settings.json` denies force-pushes and `rm -rf /`;
  `AGENT_NOTES.md` tells the agent to stop and surface destructive actions
  (dropping data, deleting droplets/volumes, DNS/firewall changes) rather than
  do them. Start with `AGENT_PERMISSION_MODE=plan` and broaden once trusted.

### Push access for the agent

For the agent to push its work, the droplet's git remote needs write access:
add a **deploy key with write access** (scoped to the one repo, recommended) or
a fine-grained PAT in the HTTPS `REPO_URL`/`INSIGHTS_REPO_URL`.
