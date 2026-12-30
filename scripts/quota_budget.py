"""Cluster quota budget (B3, 28 Nov 2026): the importable logic. Stdlib only.

RECONSTRUCTED: original lines 1-22 (this docstring) were not photographed.

The sum of all tenant ResourceQuotas (requests) must stay within what the cluster can give, otherwise
the quotas promise more than the machines have. The budget is 1.5 x the allocatable size of the base
nodes: tenants rarely use their full quota at the same time, and Karpenter adds machines when they do.

    CPU     1.5 x 15.5 cores = 23.3 -> 23
    memory  1.5 x 43 GiB     = 64.5 -> 64

Used by scripts/quota-budget.py (command line, run by scripts/validate.sh) and by the Platform Hosting
controller, which asks "does one more tenant fit?" before it opens a pull request.

    import quota_budget
    quota_budget.check({"my-app": {"requests.cpu": "1", "requests.memory": "2Gi"}})  # [] = fits

Change the budget only together with the base node count, and say why in the PR.
"""
from __future__ import annotations

import re
from collections.abc import Mapping
from dataclasses import dataclass
from typing import Any

__all__ = ["BUDGET", "CPU_BUDGET", "MEMORY_BUDGET_GIB", "Budget", "check", "quantity", "totals", "usage"]

CPU_BUDGET = 23.0  # cores  (1.5 x 15.5 = 23.3)
MEMORY_BUDGET_GIB = 64.0  # GiB (1.5 x 43 = 64.5)

_UNITS = {"": 1, "k": 1e3, "M": 1e6, "G": 1e9, "T": 1e12, "Ki": 2**10, "Mi": 2**20, "Gi": 2**30, "Ti": 2**40, "m": 1e-3}

Tenants = Mapping[str, Mapping[str, Any]]


@dataclass(frozen=True)
class Budget:
    """What one cluster's tenants may ask for together: CPU cores and memory GiB (requests)."""

    cpu: float
    memory_gib: float

    def __post_init__(self) -> None:
        if self.cpu < 0 or self.memory_gib < 0:
            raise ValueError(f"a budget cannot be negative: {self.cpu} CPU, {self.memory_gib} GiB")


BUDGET = Budget(CPU_BUDGET, MEMORY_BUDGET_GIB)  # the platform cluster (crms-eks-poc)


def quantity(v: Any) -> float:
    """Kubernetes quantity -> float (cpu in cores, memory in bytes)."""
    m = re.fullmatch(r"\s*([0-9.]+)\s*([a-zA-Z]*)\s*", str(v))
    if not m or m.group(2) not in _UNITS:
        raise ValueError(f"not a quantity: {v!r}")
    return float(m.group(1)) * _UNITS[m.group(2)]


def totals(tenants: Tenants) -> tuple[float, float]:
    """(cpu cores, memory GiB) asked by all quotas (the alert uses requests.*, or the plain name)."""
    cpu = mem = 0.0
    for hard in tenants.values():
        c = hard.get("requests.cpu", hard.get("cpu"))
        r = hard.get("requests.memory", hard.get("memory"))
        cpu += quantity(c) if c is not None else 0.0
        mem += quantity(r) / 2**30 if r is not None else 0.0
    return cpu, mem


def check(tenants: Tenants, budget: Budget = BUDGET) -> list[str]:
    """One message per exceeded dimension, naming the four largest tenants; [] when the quotas fit `budget`."""
    if not isinstance(budget, Budget):
        raise TypeError(f"budget must be a quota_budget.Budget, not {type(budget).__name__}")
    cpu, mem = totals(tenants)
    errors = []

    def top(key: str) -> str:
        return ", ".join(f"{t} {h.get(key)}" for t, h in sorted(
            tenants.items(), key=lambda kv: -quantity(kv[1].get(key, 0)))[:4])

    if cpu > budget.cpu:
        errors.append(f"tenant quotas ask {cpu:g} CPU, budget {budget.cpu:g} (largest: {top('requests.cpu')})")
    if mem > budget.memory_gib:
        errors.append(f"tenant quotas ask {mem:g} GiB, budget {budget.memory_gib:g} (largest: {top('requests.memory')})")
    return errors


def usage(tenants: Tenants, budget: Budget = BUDGET) -> dict[str, Any]:
    """Numbers for a capacity view (Ops › capacity, the Hosting wizard): asked vs budget, and the share used."""
    cpu, mem = totals(tenants)
    return {
        "tenants": len(tenants),
        "cpu": round(cpu, 3),
        "cpuBudget": budget.cpu,
        "cpuUsed": round(cpu / budget.cpu, 4) if budget.cpu else None,
        "memoryGiB": round(mem, 3),
        "memoryBudgetGiB": budget.memory_gib,
        "memoryUsed": round(mem / budget.memory_gib, 4) if budget.memory_gib else None,
        "fits": not check(tenants, budget),
    }
