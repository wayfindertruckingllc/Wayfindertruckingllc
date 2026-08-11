# ─────────────────────────────────────────────────────────────────────────────
# Wayfinder droplet bridge — build & validation entrypoint.
#
# The bridge has no compile step; "building" it means proving the whole thing
# is coherent and will work on a real droplet — WITHOUT needing one. One
# command does it:
#
#     make build
#
# That runs, entirely offline: preflight (tools + .env) → lint (shell/py/json)
# → render (nginx config + manifest into build/) → selftest (discovery, connect
# resolution, and a bootstrap dry-run). Green build == safe to `make bootstrap`
# on a real droplet.
#
# Run `make` (or `make help`) to see every target.
# ─────────────────────────────────────────────────────────────────────────────
SHELL := /usr/bin/env bash
.DEFAULT_GOAL := help

# Absolute path to this directory, so targets work under `make -C droplet …`.
BRIDGE_DIR := $(patsubst %/,%,$(dir $(abspath $(lastword $(MAKEFILE_LIST)))))

.PHONY: help build check check-strict lint render selftest clean bootstrap

help: ## Show this help
	@printf '\033[1;33mWayfinder droplet bridge\033[0m — make targets:\n\n'
	@awk 'BEGIN {FS = ":.*## "} /^[a-zA-Z_-]+:.*## / \
		{ printf "  \033[0;36m%-14s\033[0m %s\n", $$1, $$2 }' $(MAKEFILE_LIST)
	@printf '\n  Typical use:  \033[0;32mmake build\033[0m   (validate everything, offline)\n'

build: check lint render selftest ## Validate the whole bridge offline (no droplet needed)
	@printf '\n\033[1;32m[build] OK\033[0m — bridge validated. Next: fill .env, then `make bootstrap` on a droplet.\n'

check: ## Preflight: required tools + .env completeness (lenient)
	@cd "$(BRIDGE_DIR)" && bash scripts/preflight.sh

check-strict: ## Preflight, but require a real filled-in .env (run before bootstrap)
	@cd "$(BRIDGE_DIR)" && bash scripts/preflight.sh --strict

lint: ## Syntax/lint all shell, Python, and JSON
	@cd "$(BRIDGE_DIR)" && bash scripts/lint.sh

render: ## Render nginx config + build manifest into build/
	@cd "$(BRIDGE_DIR)" && bash scripts/render.sh

selftest: ## Offline functional tests (discovery, connect resolution, bootstrap --check)
	@cd "$(BRIDGE_DIR)" && bash scripts/selftest.sh

clean: ## Remove build artifacts
	@cd "$(BRIDGE_DIR)" && rm -rf build && printf '\033[1;33m[clean]\033[0m removed build/\n'

bootstrap: check-strict ## Provision THIS droplet for real (must be root; needs a filled .env)
	@cd "$(BRIDGE_DIR)" && sudo bash bootstrap.sh
