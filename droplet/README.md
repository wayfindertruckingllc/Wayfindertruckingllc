# Droplet Bridge

A **bridge to a DigitalOcean droplet**: tooling that turns a fresh Ubuntu
droplet into a self-hosted [Claude Code](https://claude.com/claude-code)
development host that also serves the live Wayfinder Trucking site.

Once activated, the droplet can:

1. **Serve the site** — nginx serves `index.html` straight from the git
   working tree, so a deploy is a `git pull` + reload.
2. **Develop itself** — a Claude Code agent runs *on the droplet*, in the
   project, and can build the next phase of the site and tools, commit to a
   review branch, and push it back to GitHub.

> **Why it's built here and not "logged into" directly:** this repo is the
> durable half of the bridge. The session that created it runs in a sandbox
> with no route to your droplet — no IP, no SSH key. You run the two commands
> below on the droplet once; after that the droplet is the autonomous host.

---

## What's in this directory

| File | Purpose |
|------|---------|
| `bootstrap.sh` | One-time provisioning: installs Node, git, nginx, the Claude Code CLI, creates a non-root `wayfinder` user, clones the repo, wires up nginx + firewall. |
| `deploy.sh` | Pull the latest deploy branch into the web root and reload nginx. |
| `agent/run-agent.sh` | Run the autonomous Claude Code agent on the droplet to build features, then commit + push to the agent branch. |
| `nginx/wayfinder.conf` | nginx server block for the static site. |
| `.env.example` | Configuration template — copy to `.env` and fill in. |

---

## Activate the bridge (once, on the droplet)

Create an Ubuntu 22.04/24.04 droplet, SSH in as root, then:

```bash
# 1. Get the bridge onto the droplet
git clone https://github.com/wayfindertruckingllc/wayfindertruckingllc.git /tmp/wf
cd /tmp/wf/droplet

# 2. Configure it (fill in domain + your Anthropic API key)
cp .env.example .env
nano .env

# 3. Provision everything
sudo bash bootstrap.sh
```

When it finishes, the site is live on `http://<your-domain-or-ip>`.

For HTTPS:

```bash
apt-get install -y certbot python3-certbot-nginx
certbot --nginx -d your-domain.com -d www.your-domain.com
```

---

## Day-to-day use (as the `wayfinder` user)

```bash
sudo -iu wayfinder

# Update the live site to the latest committed code
~/bridge/deploy.sh

# Let the agent build something, then push it for review
~/bridge/run-agent.sh "Add a 'Request a Quote' form with the brand gold styling"

# Or open an interactive agent session
~/bridge/run-agent.sh
```

The agent always works on `AGENT_BRANCH` (default
`claude/droplet-bridge-xp27k1`), never directly on the branch that's live. To
promote reviewed work:

```bash
cd /var/www/wayfinder
git checkout main
git merge claude/droplet-bridge-xp27k1
git push origin main
~/bridge/deploy.sh
```

---

## Security notes — read before granting autonomy

Giving an agent the ability to write code on a server is real power. This
bridge is built to keep that power scoped and reversible:

- **Non-root by default.** The site and the agent run as the unprivileged
  `wayfinder` user, not root.
- **Secrets stay off the web.** Your API key lives in
  `/home/wayfinder/.config/wayfinder/.env` at mode `0600`, outside the web
  root, and `.env` is git-ignored so it can't be committed.
- **Dedicated, revocable key.** Use an Anthropic API key created just for this
  droplet. If anything looks wrong, revoke it at console.anthropic.com and the
  agent is instantly grounded.
- **Review before live.** The agent pushes to a branch; nothing it writes goes
  live until you merge and run `deploy.sh`.
- **Start cautious.** Set `AGENT_PERMISSION_MODE=plan` in `.env` for the first
  run to watch what the agent proposes before letting it edit
  (`acceptEdits`) or run tools freely (`dontAsk`).
- **Firewall on.** `bootstrap.sh` enables `ufw` allowing only SSH and
  HTTP/HTTPS.

### Push access for the agent

For the agent to push its work, the droplet's git remote needs write access.
Either:

- **Deploy key (recommended):** generate a key on the droplet as the
  `wayfinder` user (`ssh-keygen -t ed25519`), add the public key as a
  repo **deploy key with write access** on GitHub, and set `REPO_URL` to the
  SSH form (`git@github.com:owner/repo.git`); or
- **Fine-grained PAT:** create a token limited to this repo with Contents:
  write, and use an HTTPS `REPO_URL` that includes it.

Prefer the deploy key — it's scoped to this one repository and easy to revoke.
