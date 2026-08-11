#!/usr/bin/env python3
"""Offline tests for do/discover.py — no network, no DigitalOcean account.

Patches urllib so fetch_all() reads a canned, paginated API response, then
checks the classification, IP extraction, tag filtering, and sorting that the
rest of the bridge relies on. Pure stdlib; run with:

    python3 -m unittest -v            (from droplet/tests/)
    python3 tests/test_discover.py    (from droplet/)
"""
from __future__ import annotations

import importlib.util
import io
import json
import os
import tempfile
import unittest
from unittest import mock

# Load do/discover.py as a module regardless of the cwd the test runs from.
_HERE = os.path.dirname(os.path.abspath(__file__))
_DISCOVER = os.path.join(_HERE, "..", "do", "discover.py")
_spec = importlib.util.spec_from_file_location("discover", _DISCOVER)
discover = importlib.util.module_from_spec(_spec)
_spec.loader.exec_module(discover)


def _droplet(name, public=None, private=None, tags=None, region="nyc3"):
    nets = []
    if public:
        nets.append({"type": "public", "ip_address": public})
    if private:
        nets.append({"type": "private", "ip_address": private})
    return {
        "id": abs(hash(name)) % 100000,
        "name": name,
        "networks": {"v4": nets},
        "region": {"slug": region},
        "vpc_uuid": "vpc-1",
        "tags": tags or [],
        "status": "active",
    }


PAGE_1 = {
    "droplets": [
        _droplet("insights-public", public="203.0.113.10", private="10.0.0.10",
                 tags=["insights"]),
    ],
    "links": {"pages": {"next": "https://api.digitalocean.com/v2/droplets?page=2"}},
}
PAGE_2 = {
    "droplets": [
        _droplet("insights-private", private="10.0.0.20", tags=["insights"]),
        _droplet("unrelated", public="198.51.100.5", tags=["other"]),
    ],
    "links": {"pages": {}},
}


class _FakeResp(io.BytesIO):
    """Context-manager BytesIO so json.load(urlopen(...)) works."""
    def __enter__(self): return self
    def __exit__(self, *a): self.close(); return False


def _fake_urlopen(pages):
    it = iter(pages)
    def _open(req, timeout=None):  # noqa: ARG001
        return _FakeResp(json.dumps(next(it)).encode())
    return _open


class DiscoverTests(unittest.TestCase):
    def test_ip_of(self):
        d = _droplet("x", public="1.2.3.4", private="10.0.0.1")
        self.assertEqual(discover.ip_of(d, "public"), "1.2.3.4")
        self.assertEqual(discover.ip_of(d, "private"), "10.0.0.1")
        self.assertIsNone(discover.ip_of(_droplet("y", private="10.0.0.2"), "public"))

    def test_summarize_roles(self):
        pub = discover.summarize(_droplet("p", public="1.2.3.4", private="10.0.0.1"))
        prv = discover.summarize(_droplet("q", private="10.0.0.2"))
        self.assertEqual(pub["role"], "public")
        self.assertEqual(pub["public_ip"], "1.2.3.4")
        self.assertEqual(prv["role"], "private")
        self.assertIsNone(prv["public_ip"])

    def test_fetch_all_paginates(self):
        with mock.patch("urllib.request.urlopen", _fake_urlopen([PAGE_1, PAGE_2])):
            got = discover.fetch_all("tok")
        self.assertEqual([d["name"] for d in got],
                         ["insights-public", "insights-private", "unrelated"])

    def test_main_writes_filtered_sorted_inventory(self):
        out = os.path.join(tempfile.mkdtemp(), "inventory.json")
        argv = ["discover.py", "tok", "--out", out, "--tag", "insights"]
        with mock.patch("urllib.request.urlopen", _fake_urlopen([PAGE_1, PAGE_2])), \
                mock.patch("sys.argv", argv):
            discover.main()
        inv = json.load(open(out))
        names = [d["name"] for d in inv]
        # 'unrelated' filtered out by tag; sorted by (role, name): private first.
        self.assertEqual(names, ["insights-private", "insights-public"])
        self.assertTrue(all("insights" in d["tags"] for d in inv))


if __name__ == "__main__":
    unittest.main(verbosity=2)
