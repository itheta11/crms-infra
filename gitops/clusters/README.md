# gitops/clusters/<cluster>/

One folder per cluster stamp (`clusters.yaml` at the repo root, `docs/regions.md`).

`values.yaml` holds the cluster's **GitOps settings**: `annotations` are published by `terraform/platform` on the
Argo CD cluster secret (next to the base annotations: account, region, subnets, zones, roles), and the
ApplicationSets in `gitops/bootstrap` read them. **Absent key = the default = what `crms-eks-poc` runs**, so the
platform cluster has an empty `annotations: {}` and its Argo CD Applications render exactly as before the stamp.

| Annotation | Read by | Default (absent) | Meaning |
|---|---|---|---|
| `tenants_dir` | `gitops/bootstrap/tenants.yaml`, `terraform/platform` (Windows SGs) | `gitops/tenants` | folder of `<tenant>/tenant.yaml` this cluster runs (repo-relative) |
| `apex_owner` | `gitops/bootstrap/platform-gateway.yaml` | `sample-users` | tenant that owns `<parent_domain>` itself; `none` = path based `/<tenant>` |
| `path_host_label` | `gitops/bootstrap/platform-gateway.yaml` | `sample-signin` | shared host `<label>.<parent_domain>` for path-based container apps |
| `container_guard_registry` | `gitops/bootstrap/kyverno.yaml` (platform-config) | the chart's (`000000000000.dkr.ecr.us-east-1…`) | ECR registry the Kyverno container guard allows |

Rules (enforced by `terraform/platform` preconditions and `scripts/tests/test_clusters.py`): `cluster` = the folder
name; only the keys above; no empty value (the kubernetes provider drops empty annotations: write `none`).
A change here reaches the cluster with the next `terraform apply` of `terraform/platform` for that cluster (it is a
stamp setting, like the tfvars), not with the merge.

`tenants/` (optional): the cluster's own tenants when `tenants_dir` points here (a regional cluster runs only the
tenants that must be in that region; the platform cluster keeps `gitops/tenants`).
