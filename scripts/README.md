# scripts

| Script | What it does |
|---|---|
| `validate.sh` | all static checks (CI and local); needs terraform, helm, kubeconform, yq (mikefarah), jq, curl |
| `render-cluster.py` | renders what Argo CD generates for one cluster, offline |
| `gen-dashboards.py` | writes `gitops/platform/monitoring/dashboard-*.yaml` (`--check` compares) |
| `quota-budget.py`, `quota_budget.py` | tenant quotas against the cluster budget |
| `tenant-plan-guard.py` | decides whether CI may apply a `terraform/tenants` plan |
| `generate-csr.sh` | private key + certificate request for the shared load balancer |

`tests/` was NOT PHOTOGRAPHED. `validate.sh` fails until its fixtures, the missing tenants and `status-page.yaml` exist: see
[RECONSTRUCTION.md](../RECONSTRUCTION.md), section 4.
