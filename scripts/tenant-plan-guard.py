#!/usr/bin/env python3
"""Plan guard for the automatic tenant apply (WP-17, .github/workflows/tenant-apply.yml).

Reads `terraform show -json <planfile>` of terraform/tenants and decides whether CI may apply it:

  * ALLOWED: create / update / no-op of the tenant resource types below.
  * BLOCKED (a platform engineer must look): delete, replace, forget, import, any other resource
    type, and - defence in depth on top of the CI role's IAM policy - IAM content outside the
    tenant shapes (role names, trust principals, inline-policy actions, managed policies not on
    the allow-list, EKS access other than namespace-scoped view).

Exit code 0 = apply, 1 = blocked, 2 = bad input. Writes a markdown summary (resource addresses,
actions, reasons; never attribute values such as secrets) to --summary (default: stdout).

  terraform show -json tfplan > plan.json
  scripts/tenant-plan-guard.py plan.json --guardrails terraform/tenants/envs/poc.guardrails.tfvars.json \
    --cluster crms-eks-poc --account 000000000000 --summary summary.md
"""
from __future__ import annotations

import argparse
import fnmatch
import json
import re
import sys
from dataclasses import dataclass, field

ALLOWED_TYPES = {
    "aws_iam_role",
    "aws_iam_role_policy",
    "aws_iam_role_policy_attachment",
    "aws_eks_pod_identity_association",
    "aws_eks_access_entry",
    "aws_eks_access_policy_association",
    "aws_ecr_repository",
    "aws_ecr_lifecycle_policy",
}
ALLOWED_ACTIONS = {("create",), ("update",), ("no-op",)}

# Everything the tenant shapes put into inline policies (roles.tf secrets, images.tf ecr-push).
INLINE_POLICY_ACTIONS = {
    "secretsmanager:GetSecretValue", "secretsmanager:DescribeSecret", "secretsmanager:ListSecrets",
    "secretsmanager:CreateSecret", "secretsmanager:PutSecretValue", "secretsmanager:DeleteSecret",
    "secretsmanager:TagResource",
    "ecr:GetAuthorizationToken", "ecr:BatchCheckLayerAvailability", "ecr:BatchGetImage",
    "ecr:CompleteLayerUpload", "ecr:DescribeImages", "ecr:InitiateLayerUpload", "ecr:PutImage",
    "ecr:UploadLayerPart",
}
EKS_VIEW_POLICY = "arn:aws:eks::aws:cluster-access-policy/AmazonEKSViewPolicy"


@dataclass
class Result:
    changes: list[tuple[str, str]] = field(default_factory=list)  # (address, action)
    blocked: list[tuple[str, str]] = field(default_factory=list)  # (address, reason)
    tenants: set[str] = field(default_factory=set)

    @property
    def ok(self) -> bool:
        return not self.blocked


def _action_word(actions: list[str], importing: bool) -> str:
    if importing:
        return "import" + ("+update" if "update" in actions else "")
    if actions == ["delete", "create"] or actions == ["create", "delete"]:
        return "replace"
    return "+".join(actions)


def _statements(doc) -> list[dict]:
    if isinstance(doc, str):
        doc = json.loads(doc)
    st = doc.get("Statement", [])
    return st if isinstance(st, list) else [st]


def _as_list(v) -> list:
    if v is None:
        return []
    return v if isinstance(v, list) else [v]


class Guard:
    def __init__(self, cluster: str, account: str, allowlist: list[str], exceptions: dict[str, list[str]]):
        self.cluster, self.account = cluster, account
        self.role_prefix = f"{cluster}-tenant-"
        self.allowlist, self.exceptions = set(allowlist), exceptions
        self.principal_patterns = {
            "Service": ["pods.eks.amazonaws.com"],
            "Federated": [
                f"arn:aws:iam::{account}:oidc-provider/oidc.eks.*.amazonaws.com/id/*",
                f"arn:aws:iam::{account}:oidc-provider/token.actions.githubusercontent.com",
            ],
            "AWS": [f"arn:aws:iam::{account}:role/{cluster}-external-secrets-*"],
        }

    # -- helpers ----------------------------------------------------------------------------------
    def _tenant_of_role(self, role: str | None) -> str | None:
        if not role or not role.startswith(self.role_prefix):
            return None
        name = role[len(self.role_prefix):]
        return name[: -len("-ecr-push")] if name.endswith("-ecr-push") else name

    def _check_trust(self, doc) -> list[str]:
        errs = []
        for s in _statements(doc):
            if s.get("Effect") != "Allow":
                continue
            principal = s.get("Principal")
            if not isinstance(principal, dict):
                errs.append(f"trust principal {principal!r} not allowed")
                continue
            for ptype, values in principal.items():
                for v in _as_list(values):
                    pats = self.principal_patterns.get(ptype, [])
                    if "*" == v or not any(fnmatch.fnmatchcase(v, p) for p in pats):
                        errs.append(f"trust principal {ptype}:{v} not allowed")
        return errs

    def _check_inline(self, doc) -> list[str]:
        errs = []
        for s in _statements(doc):
            if s.get("Effect") != "Allow":
                continue
            if "NotAction" in s or "NotResource" in s:
                errs.append("inline policy uses NotAction/NotResource")
            for a in _as_list(s.get("Action")):
                if a not in INLINE_POLICY_ACTIONS:
                    errs.append(f"inline policy action {a} not allowed")
        return errs

    # -- per resource -----------------------------------------------------------------------------
    def _content(self, rtype: str, after: dict, unknown: dict) -> list[str]:
        """Checks on the planned values. Unknown (computed) values that matter = blocked."""
        errs: list[str] = []
        if rtype == "aws_iam_role":
            if not str(after.get("name", "")).startswith(self.role_prefix):
                errs.append(f"role name must start with {self.role_prefix}")
            if unknown.get("assume_role_policy"):
                errs.append("trust policy unknown at plan time")
            elif after.get("assume_role_policy"):
                errs += self._check_trust(after["assume_role_policy"])
            if after.get("permissions_boundary"):
                errs.append("permissions boundary change")
        elif rtype == "aws_iam_role_policy":
            if not self._tenant_of_role(after.get("role")) and not unknown.get("role"):
                errs.append(f"inline policy on a non-tenant role {after.get('role')}")
            if unknown.get("policy"):
                errs.append("inline policy unknown at plan time")
            elif after.get("policy"):
                errs += self._check_inline(after["policy"])
        elif rtype == "aws_iam_role_policy_attachment":
            tenant = self._tenant_of_role(after.get("role"))
            arn = after.get("policy_arn")
            allowed = self.allowlist | set(self.exceptions.get(tenant or "", []))
            if tenant is None or arn not in allowed:
                errs.append(f"managed policy {arn} is not allow-listed for {after.get('role')}")
        elif rtype == "aws_eks_access_policy_association":
            scope = (after.get("access_scope") or [{}])[0]
            if after.get("policy_arn") != EKS_VIEW_POLICY or scope.get("type") != "namespace":
                errs.append("EKS access other than namespace-scoped AmazonEKSViewPolicy")
        elif rtype == "aws_eks_access_entry":
            if after.get("kubernetes_groups"):
                errs.append("access entry with kubernetes_groups")
            if after.get("type", "STANDARD") != "STANDARD":
                errs.append("access entry type must be STANDARD")
        elif rtype == "aws_eks_pod_identity_association":
            if after.get("service_account") != "workload":
                errs.append("pod identity only for the ServiceAccount 'workload'")
            if not unknown.get("role_arn") and not self._tenant_of_role(str(after.get("role_arn", "")).rsplit("/", 1)[-1]):
                errs.append("pod identity role is not a tenant role")
        elif rtype == "aws_ecr_repository":
            if not str(after.get("name", "")).startswith("tenants/"):
                errs.append("ECR repository must be tenants/<name>")
        return errs

    def _tenant_from(self, rc: dict, after: dict) -> list[str]:
        key = rc.get("index")
        if rc["type"] == "aws_eks_access_policy_association":
            return list(((after.get("access_scope") or [{}])[0]).get("namespaces") or [])
        if rc["type"] == "aws_eks_access_entry":
            return []
        if isinstance(key, str):
            return [key.split("|", 1)[0]]
        return []

    def check(self, plan: dict) -> Result:
        res = Result()
        for rc in plan.get("resource_changes", []) or []:
            if rc.get("mode") != "managed":
                continue
            ch = rc.get("change", {})
            actions = ch.get("actions", [])
            importing = ch.get("importing") is not None
            addr = rc["address"]
            if actions == ["no-op"] and not importing:
                continue
            word = _action_word(actions, importing)
            res.changes.append((addr, word))
            after = ch.get("after") or {}
            unknown = ch.get("after_unknown") or {}
            res.tenants.update(self._tenant_from(rc, after))

            if rc.get("module_address"):
                res.blocked.append((addr, "resource inside a module"))
            elif rc["type"] not in ALLOWED_TYPES:
                res.blocked.append((addr, f"type {rc['type']} is not a tenant resource"))
            elif importing:
                res.blocked.append((addr, "import (one-time migration is run by a platform engineer)"))
            elif tuple(actions) not in ALLOWED_ACTIONS:
                res.blocked.append((addr, f"{word} needs a platform engineer"))
            else:
                for e in self._content(rc["type"], after, unknown):
                    res.blocked.append((addr, e))
        return res


def render(res: Result) -> str:
    lines = ["## Tenant apply - plan guard", ""]
    lines.append(f"**Result:** {'apply' if res.ok else 'BLOCKED - needs a platform engineer'}")
    lines.append(f"**Tenants touched:** {', '.join(sorted(res.tenants)) or '(none)'}")
    lines.append("")
    if not res.changes:
        lines.append("No changes.")
    else:
        lines += ["| Resource | Action |", "|---|---|"]
        lines += [f"| `{a}` | {w} |" for a, w in res.changes]
    if res.blocked:
        lines += ["", "### Why it stopped", ""]
        lines += [f"- `{a}`: {why}" for a, why in res.blocked]
    return "\n".join(lines) + "\n"


def main(argv: list[str] | None = None) -> int:
    ap = argparse.ArgumentParser(description=__doc__.split("\n\n")[0])
    ap.add_argument("plan_json")
    ap.add_argument("--guardrails", required=True, help="envs/<env>.guardrails.tfvars.json")
    ap.add_argument("--cluster", required=True)
    ap.add_argument("--account", required=True)
    ap.add_argument("--summary", help="write the markdown summary here (default stdout)")
    ap.add_argument("--tenants-out", help="write touched tenant names here, one per line")
    a = ap.parse_args(argv)
    try:
        with open(a.plan_json) as f:
            plan = json.load(f)
        with open(a.guardrails) as f:
            g = json.load(f)
        if not re.fullmatch(r"[0-9]{12}", a.account):
            raise ValueError("--account must be a 12-digit account id")
    except (OSError, ValueError) as e:
        print(f"tenant-plan-guard: {e}", file=sys.stderr)
        return 2
    guard = Guard(a.cluster, a.account, g.get("tenant_managed_policy_allowlist", []),
                  g.get("tenant_managed_policy_exceptions", {}))
    res = guard.check(plan)
    out = render(res)
    if a.summary:
        with open(a.summary, "w") as f:
            f.write(out)
    else:
        sys.stdout.write(out)
    if a.tenants_out:
        with open(a.tenants_out, "w") as f:
            f.write("".join(t + "\n" for t in sorted(res.tenants)))
    return 0 if res.ok else 1


if __name__ == "__main__":
    sys.exit(main())
