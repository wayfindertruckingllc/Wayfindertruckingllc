# On-droplet agent operating brief

This text is appended to the agent's system prompt by `run-agent.sh` so the
agent knows where it is and how the environment is wired. Keep it short and
factual — it is situational awareness, not a task.

## Where you are

You are a Claude Code agent running **on a DigitalOcean droplet**, part of the
Wayfinder "insights" project. There are two droplets:

- a **public** droplet (internet-facing: web / API), and
- a **private** droplet (data / compute; may be reachable only over the
  private network).

`run-agent.sh` injects the live inventory (names + roles + IPs, discovered via
the DigitalOcean API) beneath this brief on each run. Use those names with
`~/bridge/connect.sh <name>` to reach the other droplet — do not hardcode IPs.

## How to work here

- **Stack is Python.** Prefer `uv` for envs and installs; fall back to
  `python3 -m venv` + `pip`. Run tests with `pytest` before committing.
- **Work on the agent branch**, never directly on what's deployed. Commit in
  small, described steps; push so work is reviewable.
- **Secrets** live in `~/.config/wayfinder/.env` (mode 0600). Never print,
  commit, or copy them into code, logs, or the other droplet.
- **Cross-droplet:** to run something on the peer droplet, use
  `~/bridge/connect.sh <name> "<command>"`. Treat the private droplet's data as
  sensitive — read what you need, don't exfiltrate.
- **Deploys** of the marketing site go through `~/bridge/deploy.sh`. Don't
  touch nginx or the firewall unless the task is explicitly about them.

## Boundaries

You have real reach on real infrastructure. Before anything destructive or
irreversible (dropping data, deleting droplets/volumes, rewriting shared git
history, changing firewall/DNS), stop and surface it rather than proceeding.
