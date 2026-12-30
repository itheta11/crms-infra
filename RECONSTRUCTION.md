# What is copied and what is not

This repository was typed over from 348 photos (`crms` 61, `crms-2` 64, `crms-3` 64, `crms-4` 72, `crms-5` 87). It was read by eye, once. Compare anything
security-relevant with the original before you use it.

In the files, `RECONSTRUCTED:` marks text that was not in a photo and was written to fit the rest, and
`NOT PHOTOGRAPHED` / `UNREADABLE` marks something that is missing.

## 1. Copied from the photos, no known gaps

* `docs/architecture.md`, `docs/regions.md`; `docs/operations.md` (one unreadable spot, marked)
* all of `gitops/bootstrap/`, except `cloudwatch-exporter.yaml` (section 2)
* `gitops/clusters/README.md`
* `gitops/charts/karpenter-nodepools/templates/_helpers.tpl`
* `gitops/charts/platform-gateway/templates/platform-routes.yaml`
* `gitops/charts/tenant/templates/workload-manager-rbac.yaml`
* `gitops/platform/aws-load-balancer-controller/values.yaml` (lines 1-35; anything after was not visible)
* `gitops/platform/prometheus-adapter/values.yaml`, `clusters.yaml`
* `.github/workflows/ci.yml`, `sonar-scan.yml`
* `terraform/bootstrap/main.tf`
* `terraform/apps/sample-app-platform/{outputs,versions}.tf`, `terraform/apps/sample-eks-store/{outputs,versions}.tf`,
  `terraform/apps/sample-data-store/{main,versions}.tf`, `terraform/tenants/{outputs,versions}.tf`
* `terraform/platform/{eks,karpenter,providers,versions}.tf`, `terraform/platform/envs/{poc.tfvars,poc.backend.hcl}`
* `terraform/data/catalogue-audit/{outputs,variables,versions}.tf`, `envs/poc.backend.hcl`
* `scripts/quota-budget.py`, `scripts/tenant-plan-guard.py`
* `terraform/apps/sample-catalog-manager/{outputs,versions}.tf`, `terraform/apps/sample-users/{outputs,versions}.tf`, `envs/*` of both
* `.terraform.lock.hcl` of `bootstrap`, `ci/tenant-apply` and the five apps (hashes checked against HashiCorp's files)

## 2. Partly copied (line numbers = the original file)

| File | Written to fit, not seen |
|---|---|
| `gitops/bootstrap/cloudwatch-exporter.yaml` | 89-98 |
| `gitops/charts/karpenter-nodepools/values.yaml` | 1-32 |
| `gitops/charts/karpenter-nodepools/templates/linux.yaml`, `windows.yaml` | the NodePool part; the middle |
| `gitops/charts/platform-config/values.yaml` | 37 to the end (the image digest is from `docs/tenant-onboarding.md`) |
| `gitops/charts/platform-config/templates/container-guard.yaml` | the signature policy spec |
| `gitops/charts/platform-config/templates/hosting-space-guard.yaml` | the ends of some messages |
| `gitops/charts/platform-config/templates/kyverno-policies.yaml` | 1-66 |
| `gitops/charts/platform-config/templates/tenant-guards.yaml` | 1-83 |
| `gitops/charts/platform-gateway/values.yaml` | 1-31, 66 to the end; the nginx digest was cut off, so that image is pinned by tag only |
| `gitops/charts/platform-gateway/templates/httproute-guard.yaml` | 1-62, the ends of some messages |
| `gitops/charts/platform-gateway/templates/sample-signin-signin.yaml` | 68-111, 223 to the end |
| `gitops/charts/platform-gateway/templates/_sample-signin-router.tpl` | the end of one message (line 81) |
| `gitops/charts/tenant/values.yaml` | 1-34 (most), 69 to the end (keys and image digest as in `docs/tenant-onboarding.md`) |
| `gitops/charts/tenant/templates/_helpers.tpl` | 37 to the end (the refused combinations are the ones `scripts/validate.sh` tests) |
| `gitops/charts/tenant/templates/argocd.yaml` | 63 to the end |
| `gitops/charts/tenant/templates/dedicated-nodes.yaml` | 37-64, 98 to the end |
| `gitops/charts/tenant/templates/hosting-space.yaml` | 71-98, one line end |
| `gitops/charts/tenant/templates/namespace.yaml` | 68-88 (LimitRange) |
| `gitops/charts/tenant/templates/network-policies.yaml` | 1-66, 101-163, 195 to the end |
| `gitops/platform/argocd/values.yaml` | 1-35, 69 to the end |
| `gitops/platform/kube-prometheus-stack/rules-test-platform.yaml` | 86-90, 181-182, some line ends |
| `gitops/platform/kube-prometheus-stack/rules-test.yaml` | the ends of long lines, 195 to the end |
| `gitops/tenants/crms-backend/tenant.yaml` | 1-19 (name, owners, quota) |
| `.github/workflows/tenant-apply.yml` | 1-10 (comment), the end of the `terraform plan` line |
| `terraform/ci/tenant-apply/main.tf` | 2-12 (comment), **69 to the end: most of the CI role's permissions** |
| `terraform/tenants/roles.tf` | the ends of long lines (listed in the file header) |
| `terraform/tenants/variables.tf` | the ends of long lines (listed in the file) |
| `terraform/apps/sample-app-platform/{main,variables}.tf` | the end of one line each |
| `terraform/apps/sample-eks-store/{main,variables}.tf` | the header comment, the ends of three lines |
| `terraform/apps/sample-data-store/app-ci-sonar.tf` | the ends of two descriptions |
| `terraform/platform/argocd.tf`, `dns.tf`, `security-groups.tf`, `tenants-moved.tf` | the header comments; in `argocd.tf` also the ends of three error messages |
| `terraform/platform/observability.tf` | 1-15 (comment), 118 to the end, the ends of three log patterns: **the `UpstreamServerErrors` pattern is partly a guess** |
| `terraform/platform/locals.tf`, `outputs.tf`, `platform-secrets.tf` | the ends of one or two long lines |
| `terraform/platform/pod-identity.tf` | 73-75 (comment), the ends of the hosted zone ARN and the signing key ARN |
| `terraform/platform/variables.tf` | the ends of long descriptions (no type, default or condition) |
| `terraform/data/catalogue-audit/main.tf` | 38-40 (tags), 111 (backup retention) |
| `terraform/data/catalogue-audit/imports.tf` | anything after line 36 |
| `docs/tenant-onboarding.md` | 95-99, **193-199 (left out, marked)**, 225 and parts of 32, 224, 226; anything after 302 |
| `scripts/gen-dashboards.py` | 66-71, 540-572 (six stats and four charts of the capacity dashboard), the ends of long lines (each marked `# R:`) |
| `scripts/generate-csr.sh` | 1-9 (comment) |
| `scripts/quota_budget.py` | 1-22 (docstring) |
| `scripts/render-cluster.py` | 37-46 (imports, constants), 201-205 |
| `scripts/validate.sh` | the ends of lines longer than about 125 characters: mostly messages, but also the commands behind `$svc`, `$rul`, `$prb` |
| `terraform/apps/sample-catalog-manager/{main,variables}.tf` | `main.tf` 37 to the end (same as `sample-users`), the end of one description |
| `terraform/apps/sample-users/{main,variables}.tf` | `main.tf` 1-12 (comment), the end of one description |

## 3. Name seen in the explorer or docs, content written to fit

* every `Chart.yaml`
* `gitops/charts/platform-config/templates/storage-priority.yaml`
* `gitops/charts/platform-gateway/templates/gateway.yaml`
* the whole chart `gitops/charts/platform-secrets`
* `gitops/clusters/crms-eks-poc/values.yaml`
* `gitops/platform/{external-dns,external-secrets,karpenter,kyverno,kube-prometheus-stack}/values.yaml`
  (the alert rules in the last one are written so that the photographed tests pass)
* `gitops/platform/monitoring/dashboard-*.yaml` (ten files): the output of `scripts/gen-dashboards.py`; `dashboard-home.yaml` is hand-written in the original and missing
* `gitops/tenants/crms-frontend/tenant.yaml` (mirrors crms-backend), `gitops/tenants/hosting/tenant.yaml`
* `terraform/tenants/{main,access,hosting,images}.tf` and its `.terraform.lock.hcl`
* `terraform/ci/tenant-apply/{variables,outputs,versions}.tf`, `terraform/apps/sample-data-store/variables.tf`
* `terraform/bootstrap/backend.hcl` and every `envs/*` file except the two of `platform` and the database backend file, including `poc.guardrails.tfvars.json` (JSON, so no marker inside)

## 4. Missing: placeholder or name only

* `.terraform.lock.hcl` and `tests/` of `terraform/platform`; `.terraform.lock.hcl` of `terraform/data/catalogue-audit`
* `terraform/tenants/tests`
* `scripts/tests/` (unit tests, fixtures, Kyverno cases). `scripts/validate.sh`, and so the CI workflow, **fails until these exist**, together with
  the tenants `sample-store`, `onboarding`, `workspaces` and `gitops/platform/monitoring/status-page.yaml`
* nine tenants (names in `gitops/tenants/README.md`), `status-page.yaml` and `dashboard-home.yaml` in `gitops/platform/monitoring/`, `gitops/apps/`
* `.vscode/`
* `.github/instructions/`, `.github/ISSUE_TEMPLATE/`
* `README.md`, `.gitignore`, `LICENSE` (placeholders); `CODE_OF_CONDUCT.md`, `CODEOWNERS`, `CONTRIBUTION.md`, `PULL_REQUEST_TEMPLATE.md`,
  `sonar-project.properties` (not in this repository)

## 5. Replace before use

The original environment's identifiers were replaced by placeholders, so nothing below works until you fill it in.
Search for `PLACEHOLDER` to find the places in the code.

| What | Placeholder | Where |
|---|---|---|
| Entra tenant id | `00000000-0000-0000-0000-00000000000a` | `gitops/platform/argocd`, `gitops/platform/kube-prometheus-stack`, `gitops/charts/tenant`, `gitops/charts/platform-gateway` (each `values.yaml`; use the same value in all four) |
| Entra client id | `00000000-0000-0000-0000-00000000000b` | the same four files |
| Admin e-mail | `platform-admin@example.internal`, `Platform-Admin@...` | `gitops/platform/argocd/values.yaml`, `gitops/platform/kube-prometheus-stack/values.yaml` |
| GitHub organisation, its numeric id | `your-org`, `000000000` | `terraform/tenants/variables.tf`, `terraform/apps/*`, `terraform/ci/tenant-apply/envs/poc.tfvars` and others (they decide who may assume the AWS roles) |
| GitHub repo ids | `000000001` to `000000005` | `terraform/apps/*/variables.tf` |
| Corporate DNS ranges | `10.0.0.0/8`, `192.0.2.0/24` | `terraform/platform/dns.tf` (the original had ten ranges) |
| Security group and rule ids | `sg-00000000000000001`, `sgr-0000000000000000x` | `terraform/data/catalogue-audit/imports.tf` |
| Certificate subject | `C=XX`, `Your State`, `Your City`, `Your Organisation` | `scripts/generate-csr.sh` |
| Domains | `example.internal`, `platform.example.internal` | everywhere |
| Zone, resolver and certificate ids, IPs, Entra app name | `<...>`, `10.0.0.x`, `10.1.0.0/18`, `your-entra-app` | `docs/` only (descriptive text) |

Also:

* the oauth2-proxy digest (`docs/tenant-onboarding.md`, three `values.yaml` files) was read from a photo and not checked against quay.io
* pin `routerImage` in `gitops/charts/platform-gateway/values.yaml` by digest
* `<repo-id>` in `terraform/ci/tenant-apply/envs/poc.tfvars`, the AWS account id, the state and feed bucket names
* owners and cost centre in `gitops/tenants/*/tenant.yaml`
* every id in `terraform/platform/envs/poc.tfvars` and `terraform/data/catalogue-audit/envs/poc.tfvars`
* first apply in a new account: see the list in `terraform/README.md` (`imports.tf` must go, log filters off)

## 6. Checks done

* All plain YAML parses; every chart renders with `helm template` (Helm 3.18) with sample values, the tenant chart also for
  Windows, dedicated nodes, sign-in shell and the three hosting sign-in modes.
* `promtool test rules` (3.5) passes for both test files.
* `terraform validate` (1.17.1, AWS provider 6.73.0) passes for all ten stacks (EKS module 21.31.0, pod identity module 2.12.0);
  mocked plans of `platform` (Linux and Windows), `tenants` and `ci/tenant-apply` work,
  and `tenants` refuses an administrator policy. The three `tenant.yaml` files render with the tenant chart. `actionlint` passes.
* `scripts/`: `gen-dashboards.py --check` passes and `promtool` accepts all 143 queries; `render-cluster.py --cluster crms-eks-poc` renders;
  `tenant-plan-guard.py` passes a mocked `terraform/tenants` plan and stops a delete; `generate-csr.sh` makes both requests.
* `scripts/validate.sh` does not pass on this repository (section 4). In a temporary copy with stand-in tenants and fixtures everything after
  the Terraform part passes up to the missing status page (kubeconform: 466 valid, 0 invalid); the Kyverno and amtool checks were skipped.
* Not done: no plan against AWS, no cluster, no Argo CD, no admission policy tests, no check of values against the upstream charts, nothing deployed.
