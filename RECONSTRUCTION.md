# What is copied and what is not

This repository was typed over from 261 photos (`crms` 61, `crms-2` 64, `crms-3` 64, `crms-4` 72). It was read by eye, once. Compare anything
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
* `.terraform.lock.hcl` of `bootstrap`, `ci/tenant-apply` and the three apps (hashes checked against HashiCorp's files)

## 2. Partly copied (line numbers = the original file)

| File | Written to fit, not seen |
|---|---|
| `gitops/bootstrap/cloudwatch-exporter.yaml` | 89-98 |
| `gitops/charts/karpenter-nodepools/values.yaml` | 1-32 |
| `gitops/charts/karpenter-nodepools/templates/linux.yaml`, `windows.yaml` | the NodePool part; the middle |
| `gitops/charts/platform-config/values.yaml` | 37 to the end, with a placeholder image digest |
| `gitops/charts/platform-config/templates/container-guard.yaml` | the signature policy spec |
| `gitops/charts/platform-config/templates/hosting-space-guard.yaml` | the ends of some messages |
| `gitops/charts/platform-config/templates/kyverno-policies.yaml` | 1-66 |
| `gitops/charts/platform-config/templates/tenant-guards.yaml` | 1-83 |
| `gitops/charts/platform-gateway/values.yaml` | 1-31, 66 to the end; both image digests were cut off, so images are pinned by tag only |
| `gitops/charts/platform-gateway/templates/httproute-guard.yaml` | 1-62, the ends of some messages |
| `gitops/charts/platform-gateway/templates/sample-signin-signin.yaml` | 68-111, 223 to the end |
| `gitops/charts/platform-gateway/templates/_sample-signin-router.tpl` | the end of one message (line 81) |
| `gitops/charts/tenant/values.yaml` | 1-34 (most), 69 to the end, with a placeholder image digest |
| `gitops/charts/tenant/templates/_helpers.tpl` | 37 to the end |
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

## 3. Name seen in the explorer or docs, content written to fit

* every `Chart.yaml`
* `gitops/charts/platform-config/templates/storage-priority.yaml`
* `gitops/charts/platform-gateway/templates/gateway.yaml`
* the whole chart `gitops/charts/platform-secrets`
* `gitops/clusters/crms-eks-poc/values.yaml`
* `gitops/platform/{external-dns,external-secrets,karpenter,kyverno,kube-prometheus-stack}/values.yaml`
  (the alert rules in the last one are written so that the photographed tests pass)
* `gitops/tenants/crms-frontend/tenant.yaml` (mirrors crms-backend), `gitops/tenants/hosting/tenant.yaml`
* `terraform/tenants/{main,access,hosting,images}.tf` and its `.terraform.lock.hcl`
* `terraform/ci/tenant-apply/{variables,outputs,versions}.tf`, `terraform/apps/sample-data-store/variables.tf`
* `terraform/bootstrap/backend.hcl` and every `envs/*` file except the two of `platform` and the database backend file, including `poc.guardrails.tfvars.json` (JSON, so no marker inside)

## 4. Missing: placeholder or name only

* `.terraform.lock.hcl` and `tests/` of `terraform/platform`; `.terraform.lock.hcl` of `terraform/data/catalogue-audit`
* `terraform/apps/{sample-catalog-manager,sample-users}`, `terraform/tenants/tests`
* all scripts (`scripts/`, left out on request), so the GitHub workflows fail until `validate.sh` and `tenant-plan-guard.py` exist
* nine tenants (names in `gitops/tenants/README.md`), `gitops/platform/monitoring/`, `gitops/apps/`
* `docs/tenant-onboarding.md` (linked from the docs), `.vscode/`
* `.github/instructions/`, `.github/ISSUE_TEMPLATE/`
* `README.md`, `.gitignore`, `CODE_OF_CONDUCT.md`, `CODEOWNERS`, `CONTRIBUTION.md`, `LICENSE`, `PULL_REQUEST_TEMPLATE.md`,
  `sonar-project.properties`

## 5. Replace before use

* `ssoProxyImage` (platform-config) and `ssoProxy.image` (tenant chart): all-zero digest, will not pull
* pin the two images in `gitops/charts/platform-gateway/values.yaml` by digest
* the original environment's identifiers: Entra tenant and client ids, Route53 zone ids, resolver id, certificate id, IP ranges,
  domain names, the admin e-mail in `gitops/platform/argocd/values.yaml` and the Grafana values
* the GitHub organisation, its numeric id and the repo ids in the Terraform variables (they decide who may assume the AWS roles)
* `<repo-id>` in `terraform/ci/tenant-apply/envs/poc.tfvars`, the AWS account id, the state and feed bucket names
* owners and cost centre in `gitops/tenants/*/tenant.yaml`
* every id in `terraform/platform/envs/poc.tfvars` and `terraform/data/catalogue-audit/envs/poc.tfvars`
* first apply in a new account: see the list in `terraform/README.md` (`imports.tf` must go, log filters off)

## 6. Checks done

* All plain YAML parses; every chart renders with `helm template` (Helm 3.18) with sample values, the tenant chart also for
  Windows, dedicated nodes, sign-in shell and the three hosting sign-in modes.
* `promtool test rules` (3.5) passes for both test files.
* `terraform validate` (1.17.1, AWS provider 6.73.0) passes for all eight stacks (EKS module 21.31.0, pod identity module 2.12.0);
  mocked plans of `platform` (Linux and Windows), `tenants` and `ci/tenant-apply` work,
  and `tenants` refuses an administrator policy. The three `tenant.yaml` files render with the tenant chart. `actionlint` passes.
* Not done: no plan against AWS, no cluster, no Argo CD, no admission policy tests, no check of values against the upstream charts, nothing deployed.
