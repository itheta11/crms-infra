#!/usr/bin/env python3
"""Render what Argo CD generates on one cluster from gitops/bootstrap, offline (regional stamp, docs/regions.md).

The ApplicationSets in gitops/bootstrap read the Argo CD cluster secret (GitOps Bridge: terraform/platform publishes
account, region, subnets, zones, roles ... as annotations, plus the cluster's gitops/clusters/<id>/values.yaml). This
script does what the ApplicationSet controller does with them (Argo CD 3.5, goTemplate):

  * generators: clusters (label selector), git files (glob in --root), matrix (the 2nd child sees the 1st's params)
  * template: EVERY string field and map key is a Go template on its own (missingkey=error), sprig functions;
    executed by `helm template` (same text/template + sprig). One difference is emulated: Argo hands the cluster
    labels/annotations over as map[string]string, so `index` of a missing one is "" and map[string]any functions
    (hasKey, get, keys, dig, ...) fail there; this script refuses them on .metadata.*
  * templatePatch: rendered, then merged into the Application (maps deep, lists replaced)
and writes one JSON file per Application (sorted keys: diff-able). With --charts it also `helm template`s every
source that is a chart in THIS repo (tenant, platform-gateway, platform-config, ...) into manifests/<app>.yaml.
Remote charts (argo-cd, kube-prometheus-stack, ...) are not fetched: their Application (chart, version, values) is
the whole input, so an identical Application = an identical deployment.

Annotations, one of:
  --annotations FILE.json   the real ones: `terraform show -json <plan>` | jq .planned_values.outputs.gitops_metadata.value
                            (read-only plan), or `kubectl get secret in-cluster -n argocd -o json | jq .metadata.annotations`
  --cluster ID              offline: envs/<tfvars> named in clusters.yaml + gitops/clusters/<ID>/values.yaml, placeholders
                            for what only AWS knows (subnet CIDRs, role names, zone ids). What scripts/validate.sh runs.

  scripts/render-cluster.py --cluster crms-eks-poc --out /tmp/poc --charts
  scripts/render-cluster.py --annotations poc.json --root /tmp/main-checkout --out /tmp/before   # then diff -r

Stdlib + helm + yq. Exit 1 on any template error, missing annotation or chart failure.
"""
from __future__ import annotations

import argparse
import copy
import glob
import json
import os
# RECONSTRUCTED: original lines 37-46 were not photographed (the other imports and the 3 constants, from their use below)
import re
import shutil
import subprocess
import sys
import tempfile

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
IN_CLUSTER = "https://kubernetes.default.svc"
RESOURCES_FINALIZER = "resources-finalizer.argocd.argoproj.io"
# RECONSTRUCTED: end

# What only AWS knows, for --cluster (offline). Real values: terraform/platform output gitops_metadata.
PLACEHOLDERS = {
    "aws_vpc_id": "vpc-offline",
    "route53_zone_id": "ZOFFLINEAPPS",
    "platform_route53_zone_id": "ZOFFLINEPLATFORM",
    "acm_certificate_arns": "arn:aws:acm:{region}:{account}:certificate/offline",
    "corporate_cidrs": "10.0.0.0/8",
    "database_cidrs": "",
    "load_balancer_subnet_ids": "subnet-lb-a,subnet-lb-b",
    "load_balancer_subnet_cidrs": "10.0.0.0/25,10.0.0.128/25",
    "node_subnet_ids": "subnet-node-a,subnet-node-b",
    "node_subnet_cidrs": "10.1.0.0/20,10.1.16.0/20",
    "karpenter_node_role_linux": "{cluster}-karpenter-node-linux",
    "karpenter_interruption_queue": "{cluster}-karpenter",
    "platform_secrets_role_arn": "arn:aws:iam::{account}:role/{cluster}-platform-secrets",
    "tenant_role_arn_prefix": "arn:aws:iam::{account}:role/{cluster}-tenant-",
}


# sprig functions typed map[string]interface{}: Argo CD's cluster labels/annotations (map[string]string) make them fail.
MAP_ANY_FUNCS = re.compile(r"\b(hasKey|get|set|unset|keys|values|pick|omit|dig|merge|mergeOverwrite|deepCopy)\s+\(?\s*"
                           r"\$?\.metadata\.(labels|annotations)\b")


class RenderError(Exception):
    pass


# ── small helpers ─────────────────────────────────────────────────────────────────────────────────────────


def yq_json(path: str) -> list:
    """Every YAML document of `path` as JSON (yq; system python has no yaml)."""
    out = subprocess.run(["yq", "-o=json", "-I=0", ".", path], check=True, capture_output=True, text=True).stdout
    docs = []
    for line in out.splitlines():
        if line.strip():
            docs.append(json.loads(line))
    return [d for d in docs if d is not None]


def yaml_text_to_json(text: str):
    with tempfile.NamedTemporaryFile("w", suffix=".yaml", delete=False, encoding="utf-8") as f:
        f.write(text)
    try:
        docs = yq_json(f.name)
    finally:
        os.unlink(f.name)
    return docs[0] if docs else None


def deep_merge(base, patch):
    """Strategic merge for what templatePatch does here: maps merge, everything else is replaced."""
    if isinstance(base, dict) and isinstance(patch, dict):
        out = dict(base)
        for k, v in patch.items():
            out[k] = deep_merge(base.get(k), v) if k in base else copy.deepcopy(v)
        return out
    return copy.deepcopy(patch) if patch is not None else base


def tfvars(path: str) -> dict:
    """Flat `key = "value"` / bool / number / ["a", "b"] lines of a tfvars file (enough for the stamp keys)."""
    out: dict = {}
    with open(path, encoding="utf-8") as f:
        text = f.read()
    for m in re.finditer(r'^([a-z_][a-z0-9_]*)\s*=\s*(".*?"|true|false|[0-9.]+|\[[^\]]*\])', text, re.MULTILINE):
        k, v = m.group(1), m.group(2)
        if v.startswith('"'):
            out[k] = v[1:-1]
        elif v in ("true", "false"):
            out[k] = v == "true"
        elif v.startswith("["):
            out[k] = re.findall(r'"([^"]*)"', re.sub(r"#[^\n]*", "", v))
        else:
            out[k] = v
    return out


# ── cluster params ────────────────────────────────────────────────────────────────────────────────────────


def offline_annotations(root: str, cluster: str) -> tuple[dict, dict]:
    """(annotations, labels) of `cluster` from clusters.yaml -> its tfvars + gitops/clusters/<id>/values.yaml."""
    rows = {r["id"]: r for r in (yq_json(os.path.join(root, "clusters.yaml"))[0].get("clusters") or [])}
    if cluster not in rows:
        raise RenderError(f"{cluster} is not in clusters.yaml")
    stamp = rows[cluster].get("stamp") or {}
    if not stamp.get("tfvars"):
        raise RenderError(f"clusters.yaml {cluster} has no stamp.tfvars")
    tv = tfvars(os.path.join(root, stamp["tfvars"]))
    if tv.get("cluster_name") != cluster:
        raise RenderError(f"{stamp['tfvars']}: cluster_name {tv.get('cluster_name')} != {cluster}")
    fmt = {"cluster": cluster, "region": tv["region"], "account": tv["account_id"]}
    ann = {k: v.format(**fmt) for k, v in PLACEHOLDERS.items()}
    windows = bool(tv.get("enable_windows", True))
    ann.update({
        "aws_account_id": tv["account_id"],
        "aws_region": tv["region"],
        "aws_cluster_name": cluster,
        "environment": tv["environment"],
        "gitops_repo_url": tv["gitops_repo_url"],
        "gitops_revision": tv.get("gitops_revision", "main"),
        "parent_domain": tv["parent_domain"],
        "platform_domain": tv.get("platform_domain") or tv["parent_domain"],
        "database_cidrs": ",".join(tv.get("database_cidrs", [])),
        "karpenter_node_role_windows": f"{cluster}-karpenter-node-windows" if windows else "windows-disabled",
        "windows_enabled": "true" if windows else "false",
    })
    if ann["database_cidrs"] == "":
        del ann["database_cidrs"]  # the kubernetes provider drops empty annotations
    values_file = os.path.join(root, stamp.get("gitops") or f"gitops/clusters/{cluster}/values.yaml")
    values = yq_json(values_file)[0] if os.path.exists(values_file) else {}
    ann.update({k: str(v) for k, v in (values.get("annotations") or {}).items()})
    labels = {"argocd.argoproj.io/secret-type": "cluster", "crms.io/environment": tv["environment"],
              "crms.io/windows": "true" if windows else "false"}
    return ann, labels


def cluster_params(name: str, annotations: dict, labels: dict) -> dict:
    return {"name": name, "nameNormalized": re.sub(r"[^a-z0-9-.]", "-", name.lower()), "server": IN_CLUSTER,
            "project": "", "metadata": {"annotations": annotations, "labels": labels}}


# ── Go templates through helm ─────────────────────────────────────────────────────────────────────────────


class GoTemplates:
    """Executes many template strings against one params map with a single `helm template` run."""

    def __init__(self) -> None:
        self.tmp = tempfile.mkdtemp(prefix="render-cluster-")
        os.makedirs(os.path.join(self.tmp, "chart", "templates"))
        with open(os.path.join(self.tmp, "chart", "Chart.yaml"), "w", encoding="utf-8") as f:
            f.write("apiVersion: v2\nname: gotemplates\nversion: 0.0.0\n")

    def close(self) -> None:
        shutil.rmtree(self.tmp, ignore_errors=True)

    def render(self, strings: list[str], params: dict) -> list[str]:
        if not strings:
            return []
        missing = sorted({k for s in strings for k in re.findall(r"\.metadata\.annotations\.([A-Za-z0-9_]+)", s)}
                         - set(params.get("metadata", {}).get("annotations", {})))
        if missing:  # Argo runs with missingkey=error; helm template does not, so check the plain references here
            raise RenderError(f"map has no entry for key(s) {', '.join(missing)} (cluster annotations)")
        for s in strings:  # Argo passes labels/annotations as map[string]string; these sprig functions need map[string]any
            m = MAP_ANY_FUNCS.search(s)
            if m:
                raise RenderError(f"'{m.group(0)}…': in Argo CD .metadata.labels/annotations are map[string]string and "
                                  f"sprig {m.group(1)} fails on them; use index (missing key = \"\")")
        defines, lines = [], []
        for i, s in enumerate(strings):
            defines.append('{{- define "f%d" -}}%s{{- end -}}' % (i, s))
            # RECONSTRUCTED: original lines 201-205 were not photographed
            lines.append('  f%d: {{ include "f%d" .Values.p | toJson }}' % (i, i))
        with open(os.path.join(self.tmp, "chart", "templates", "out.yaml"), "w", encoding="utf-8") as f:
            f.write("\n".join(defines) + "\nout:\n" + "\n".join(lines) + "\n")
        # RECONSTRUCTED: end
        with open(os.path.join(self.tmp, "values.json"), "w", encoding="utf-8") as f:
            json.dump({"p": params}, f)
        r = subprocess.run(["helm", "template", "x", os.path.join(self.tmp, "chart"), "-f",
                            os.path.join(self.tmp, "values.json")], capture_output=True, text=True)
        if r.returncode != 0:
            raise RenderError(r.stderr.strip())
        doc = yaml_text_to_json(r.stdout)
        # Go prints a missing map[string]any entry as "<no value>"; Argo's map[string]string gives "" (index of a
        # missing annotation, e.g. database_cidrs on a cluster without databases).
        return [doc["out"][f"f{i}"].replace("<no value>", "") for i in range(len(strings))]


def collect_strings(obj, acc: list) -> None:
    if isinstance(obj, dict):
        for k, v in obj.items():
            if "{{" in k:
                acc.append(k)
            collect_strings(v, acc)
    elif isinstance(obj, list):
        for v in obj:
            collect_strings(v, acc)
    elif isinstance(obj, str) and "{{" in obj:
        acc.append(obj)


def substitute(obj, done: dict):
    if isinstance(obj, dict):
        return {done.get(k, k): substitute(v, done) for k, v in obj.items()}
    if isinstance(obj, list):
        return [substitute(v, done) for v in obj]
    if isinstance(obj, str):
        return done.get(obj, obj)
    return obj


def render_obj(gt: GoTemplates, obj, params: dict):
    strings: list[str] = []
    collect_strings(obj, strings)
    strings = list(dict.fromkeys(strings))
    return substitute(obj, dict(zip(strings, gt.render(strings, params))))


# ── generators ────────────────────────────────────────────────────────────────────────────────────────────


def selector_matches(selector: dict, labels: dict) -> bool:
    for k, v in (selector.get("matchLabels") or {}).items():
        if labels.get(k) != v:
            return False
    for e in selector.get("matchExpressions") or []:
        key, op, vals = e["key"], e["operator"], e.get("values") or []
        if op == "Exists" and key not in labels:
            return False
        if op == "DoesNotExist" and key in labels:
            return False
        if op == "In" and labels.get(key) not in vals:
            return False
        if op == "NotIn" and labels.get(key) in vals:
            return False
    return True


def generate(gt: GoTemplates, gen: dict, root: str, cluster: dict, outer: dict) -> list[dict]:
    if outer:  # matrix: this child is itself a template over the first child's params
        gen = render_obj(gt, gen, outer)
    if "clusters" in gen:
        sel = gen["clusters"].get("selector") or {}
        return [dict(cluster)] if selector_matches(sel, cluster["metadata"]["labels"]) else []
    if "git" in gen:
        g = gen["git"]
        if g.get("repoURL") != cluster["metadata"]["annotations"]["gitops_repo_url"]:
            raise RenderError(f"git generator on another repo ({g.get('repoURL')}): not renderable offline")
        out = []
        for f in g.get("files") or []:
            for p in sorted(glob.glob(os.path.join(root, f["path"]))):
                rel = os.path.relpath(p, root)
                content = yq_json(p)
                params = dict(content[0]) if content and isinstance(content[0], dict) else {}
                d = os.path.dirname(rel)
                params["path"] = {"path": d, "basename": os.path.basename(d), "filename": os.path.basename(rel),
                                  "basenameNormalized": re.sub(r"[^a-z0-9-.]", "-", os.path.basename(d).lower()),
                                  "filenameNormalized": re.sub(r"[^a-z0-9-.]", "-", os.path.basename(rel).lower()),
                                  "segments": d.split("/")}
                out.append(params)
        if g.get("directories"):
            raise RenderError("git directories generator: not supported here")
        return out
    if "matrix" in gen:
        a, b = gen["matrix"]["generators"]
        out = []
        for pa in generate(gt, a, root, cluster, outer):
            for pb in generate(gt, b, root, cluster, pa):
                out.append({**pa, **pb})
        return out
    raise RenderError(f"generator {sorted(gen)} not supported here")


def applications(gt: GoTemplates, appset: dict, root: str, cluster: dict) -> list[dict]:
    spec = appset["spec"]
    if not spec.get("goTemplate"):
        raise RenderError(f"{appset['metadata']['name']}: only goTemplate ApplicationSets are rendered")
    apps = []
    for gen in spec["generators"]:
        for params in generate(gt, gen, root, cluster, {}):
            app = render_obj(gt, copy.deepcopy(spec["template"]), params)
            if spec.get("templatePatch"):
                patch = yaml_text_to_json(gt.render([spec["templatePatch"]], params)[0])
                if patch:
                    project = app["spec"].get("project")
                    app = deep_merge(app, patch)
                    app["spec"]["project"] = project  # Argo CD never lets a patch change the project
            meta = app.setdefault("metadata", {})
            meta["namespace"] = appset["metadata"].get("namespace", "argocd")
            preserve = (spec.get("syncPolicy") or {}).get("preserveResourcesOnDeletion", False)
            if not preserve and not meta.get("finalizers"):
                meta["finalizers"] = [RESOURCES_FINALIZER]
            apps.append({"apiVersion": "argoproj.io/v1alpha1", "kind": "Application", **app})
    return apps


# ── local charts ──────────────────────────────────────────────────────────────────────────────────────────


def render_local_charts(app: dict, root: str, repo_url: str, out_dir: str) -> list[str]:
    """`helm template` of every source that is a chart folder of this repo; returns the files written."""
    spec = app["spec"]
    sources = spec.get("sources") or [spec["source"]]
    refs = {s["ref"]: root for s in sources if s.get("ref") and s.get("repoURL") == repo_url}
    written = []
    for i, s in enumerate(sources):
        if s.get("repoURL") != repo_url or not s.get("path") or s.get("ref"):
            continue
        chart = os.path.join(root, s["path"])
        if not os.path.exists(os.path.join(chart, "Chart.yaml")):
            continue  # plain manifests folder (gitops/platform/monitoring): Argo applies it as is
        h = s.get("helm") or {}
        cmd = ["helm", "template", h.get("releaseName") or app["metadata"]["name"], chart,
               "-n", spec["destination"].get("namespace") or "default"]
        for vf in h.get("valueFiles") or []:
            m = re.match(r"^\$([a-z]+)/(.*)$", vf)
            path = os.path.join(refs[m.group(1)], m.group(2)) if m else os.path.join(chart, vf)
            if not os.path.exists(path) and h.get("ignoreMissingValueFiles"):
                continue
            cmd += ["-f", path]
        tmp = None
        if h.get("valuesObject"):
            with tempfile.NamedTemporaryFile("w", suffix=".json", delete=False, encoding="utf-8") as f:
                json.dump(h["valuesObject"], f)
                tmp = f.name
            cmd += ["-f", tmp]
        for p in h.get("parameters") or []:
            cmd += ["--set-string" if p.get("forceString") else "--set", f"{p['name']}={p['value']}"]
        r = subprocess.run(cmd, capture_output=True, text=True)
        if tmp:
            os.unlink(tmp)
        if r.returncode != 0:
            raise RenderError(f"{app['metadata']['name']}: helm template {s['path']}: {r.stderr.strip()}")
        name = f"{app['metadata']['name']}{'' if len(sources) == 1 else f'-{i}'}.yaml"
        with open(os.path.join(out_dir, name), "w", encoding="utf-8") as f:
            f.write(r.stdout)
        written.append(name)
    return written


# ── main ──────────────────────────────────────────────────────────────────────────────────────────────────


def main(argv: list[str]) -> int:
    ap = argparse.ArgumentParser(description=__doc__.split("\n\n")[0])
    src = ap.add_mutually_exclusive_group(required=True)
    src.add_argument("--cluster", help="clusters.yaml id: annotations from its tfvars + gitops values (offline)")
    src.add_argument("--annotations", help="JSON file with the real cluster-secret annotations")
    ap.add_argument("--labels", help="JSON file with the cluster-secret labels (with --annotations)")
    ap.add_argument("--name", help="cluster secret name (default: annotation aws_cluster_name)")
    ap.add_argument("--root", default=ROOT, help="repo checkout to render (default: this one)")
    ap.add_argument("--out", required=True, help="output folder (applications/*.json, manifests/*.yaml)")
    ap.add_argument("--charts", action="store_true", help="also helm template the charts of this repo")
    args = ap.parse_args(argv)
    root = os.path.abspath(args.root)

    if args.cluster:
        ann, labels = offline_annotations(root, args.cluster)
    else:
        with open(args.annotations, encoding="utf-8") as f:
            ann = {k: str(v) for k, v in json.load(f).items()}
        labels = {"argocd.argoproj.io/secret-type": "cluster", "crms.io/environment": ann.get("environment", ""),
                  "crms.io/windows": ann.get("windows_enabled", "false")}
        if args.labels:
            with open(args.labels, encoding="utf-8") as f:
                labels = json.load(f)
    cluster = cluster_params(args.name or ann.get("aws_cluster_name", "in-cluster"), ann, labels)

    apps_dir, man_dir = os.path.join(args.out, "applications"), os.path.join(args.out, "manifests")
    os.makedirs(apps_dir, exist_ok=True)
    os.makedirs(man_dir, exist_ok=True)
    gt = GoTemplates()
    seen: dict[str, str] = {}
    try:
        for path in sorted(glob.glob(os.path.join(root, "gitops", "bootstrap", "*.yaml"))):
            for doc in yq_json(path):
                if doc.get("kind") != "ApplicationSet":
                    continue
                try:
                    apps = applications(gt, doc, root, cluster)
                except RenderError as e:
                    raise RenderError(f"{os.path.relpath(path, root)} {doc['metadata']['name']}: {e}") from None
                for app in apps:
                    name = app["metadata"]["name"]
                    if name in seen:
                        raise RenderError(f"Application {name} generated twice ({seen[name]}, {doc['metadata']['name']})")
                    seen[name] = doc["metadata"]["name"]
                    with open(os.path.join(apps_dir, f"{name}.json"), "w", encoding="utf-8") as f:
                        json.dump(app, f, indent=2, sort_keys=True)
                        f.write("\n")
                    if args.charts:
                        render_local_charts(app, root, ann["gitops_repo_url"], man_dir)
    except (RenderError, subprocess.CalledProcessError) as e:
        print(f"render-cluster: {e}", file=sys.stderr)
        return 1
    finally:
        gt.close()
    print(f"render-cluster: {cluster['name']}: {len(seen)} Applications"
          + (f", {len(os.listdir(man_dir))} local chart renders" if args.charts else "") + f" -> {args.out}")
    return 0


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
