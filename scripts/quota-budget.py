#!/usr/bin/env python3
"""Cluster quota budget (B3, 28 Nov 2026): the command line. Stdlib only (+ `yq` to read helm renders).

The logic lives in scripts/quota_budget.py (importable: `quota_budget.check(tenants, budget)`); this file only reads
the ResourceQuotas out of helm-rendered tenants and prints the result. Why the budget is what it is: quota_budget.py.

Usage: scripts/quota-budget.py <tenant-*.yaml rendered by helm>...   (scripts/validate.sh runs it)
Over budget -> exit 1. Fix: give paused tenants a 0 quota, size quotas from use, or raise the budget together
with the base node count (and say why in the PR).
"""
from __future__ import annotations

import json
import os
import subprocess
import sys

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))

import quota_budget  # noqa: E402  (scripts/ is not a package)
from quota_budget import check, quantity, totals  # noqa: E402,F401  (kept importable from here)

# The Platform Hosting controller reads these two lines from this file at the cluster's ref (platform_hosting/quota.py
# parse_budget). They must equal quota_budget.CPU_BUDGET / MEMORY_BUDGET_GIB (scripts/tests/test_quota_budget.py).
CPU_BUDGET = 23.0  # cores  (1.5 x 15.5 = 23.3)
MEMORY_BUDGET_GIB = 64.0  # GiB (1.5 x 43 = 64.5)


def from_rendered(paths: list[str]) -> dict[str, dict]:
    out = {}
    for p in paths:
        js = subprocess.run(["yq", "-o=json", "-I=0", 'select(.kind == "ResourceQuota") | [.metadata.namespace, .spec.hard]', p],
                            check=True, capture_output=True, text=True).stdout.strip()
        for line in filter(None, js.splitlines()):
            row = json.loads(line)
            if row:  # yq prints [] for the documents select() skipped
                out[row[0]] = row[1]
    return out


def main(argv: list[str]) -> int:
    quotas = from_rendered(argv)
    budget = quota_budget.Budget(CPU_BUDGET, MEMORY_BUDGET_GIB)
    cpu, mem = totals(quotas)
    errors = check(quotas, budget)
    for e in errors:
        print(f"quota budget: {e}")
    if not errors:
        print(f"quota budget: OK ({cpu:g}/{budget.cpu:g} CPU, {mem:g}/{budget.memory_gib:g} GiB, {len(quotas)} tenants)")
    return 1 if errors else 0


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
