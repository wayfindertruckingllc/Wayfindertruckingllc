#!/usr/bin/env python3
"""Discover the Wayfinder droplets via the DigitalOcean API.

Reads a DigitalOcean API token from $DIGITALOCEAN_TOKEN (or the first CLI arg),
enumerates every droplet on the account, classifies each as public- or
private-facing from its network attachments, and writes an inventory the rest
of the bridge (connect.sh, run-agent.sh) reads.

Pure standard library — no pip installs required. Usage:

    DIGITALOCEAN_TOKEN=dop_v1_... ./discover.py [--out inventory.json] [--tag insights]
"""
from __future__ import annotations

import argparse
import json
import os
import sys
import urllib.error
import urllib.request

API = "https://api.digitalocean.com/v2/droplets?per_page=200"


def fetch_all(token: str) -> list[dict]:
    """Page through /v2/droplets and return the raw droplet dicts."""
    droplets: list[dict] = []
    url: str | None = API
    while url:
        req = urllib.request.Request(url, headers={"Authorization": f"Bearer {token}"})
        try:
            with urllib.request.urlopen(req, timeout=30) as resp:
                payload = json.load(resp)
        except urllib.error.HTTPError as exc:
            body = exc.read().decode("utf-8", "replace")
            sys.exit(f"DigitalOcean API error {exc.code}: {body}")
        except urllib.error.URLError as exc:
            sys.exit(f"Could not reach the DigitalOcean API: {exc.reason}")
        droplets.extend(payload.get("droplets", []))
        url = (payload.get("links", {}).get("pages", {}) or {}).get("next")
    return droplets


def ip_of(droplet: dict, kind: str) -> str | None:
    for net in droplet.get("networks", {}).get("v4", []):
        if net.get("type") == kind:
            return net.get("ip_address")
    return None


def summarize(droplet: dict) -> dict:
    public_ip = ip_of(droplet, "public")
    private_ip = ip_of(droplet, "private")
    return {
        "id": droplet.get("id"),
        "name": droplet.get("name"),
        "role": "public" if public_ip else "private",
        "public_ip": public_ip,
        "private_ip": private_ip,
        "region": (droplet.get("region") or {}).get("slug"),
        "vpc_uuid": droplet.get("vpc_uuid"),
        "tags": droplet.get("tags", []),
        "status": droplet.get("status"),
    }


def main() -> None:
    ap = argparse.ArgumentParser(description="Discover Wayfinder droplets via the DO API.")
    ap.add_argument("token", nargs="?", help="DO API token (else $DIGITALOCEAN_TOKEN)")
    ap.add_argument("--out", default="inventory.json", help="where to write the inventory")
    ap.add_argument("--tag", help="only include droplets carrying this tag")
    args = ap.parse_args()

    token = args.token or os.environ.get("DIGITALOCEAN_TOKEN", "")
    if not token:
        sys.exit("No token. Set $DIGITALOCEAN_TOKEN or pass it as the first argument.")

    inv = [summarize(d) for d in fetch_all(token)]
    if args.tag:
        inv = [d for d in inv if args.tag in d["tags"]]
    inv.sort(key=lambda d: (d["role"], d["name"] or ""))

    with open(args.out, "w", encoding="utf-8") as fh:
        json.dump(inv, fh, indent=2)
        fh.write("\n")

    # Human-readable summary to stderr so stdout stays clean for piping.
    print(f"Discovered {len(inv)} droplet(s) -> {args.out}", file=sys.stderr)
    for d in inv:
        print(
            f"  [{d['role']:>7}] {d['name']:<24} "
            f"public={d['public_ip'] or '-':<15} private={d['private_ip'] or '-':<15} "
            f"region={d['region'] or '-'} tags={','.join(d['tags']) or '-'}",
            file=sys.stderr,
        )


if __name__ == "__main__":
    main()
