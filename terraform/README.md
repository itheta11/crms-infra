# terraform

| Folder | State |
|---|---|
| `bootstrap/` | copied (`backend.hcl` written to fit) |
| `apps/sample-app-platform`, `apps/sample-eks-store`, `apps/sample-data-store` | copied, except `envs/*` and sample-data-store's `variables.tf` |
| `apps/sample-users`, `apps/sample-catalog-manager` | copied; the second half of sample-catalog-manager's `main.tf` follows sample-users |
| `ci/tenant-apply/` | `main.tf` copied up to line 69, the rest written to fit |
| `tenants/` | `roles.tf`, `variables.tf`, `versions.tf`, `outputs.tf` copied; `main.tf`, `access.tf`, `hosting.tf`, `images.tf`, `envs/*` written to fit |
| `platform/` | copied: the EKS cluster, Karpenter, DNS, IAM, monitoring, Argo CD bootstrap (some header comments and line ends written to fit) |
| `data/catalogue-audit/` | copied, except `envs/poc.tfvars`: the shared Aurora database |

Order for a new account: `bootstrap`, `platform`, `data/catalogue-audit`, the apps, `ci/tenant-apply`, `tenants`.

Before the first apply in a NEW account:

* `data/catalogue-audit/imports.tf` adopts resources that exist only in the original account. Delete that file, or the plan fails.
* `platform/envs/poc.tfvars` holds placeholder ids (account, VPC, subnets, certificates, admin role, egress IP). Replace all of them.
* The GitHub organisation and repo ids, and the DNS ranges in `platform/dns.tf`, are placeholders too: search for `PLACEHOLDER`.
  The complete list is in section 5 of `RECONSTRUCTION.md`.
* The log group for the metric filters in `platform/observability.tf` exists only once the cluster writes logs: set
  `enable_log_metric_filters = false` for the first apply.
* The secrets named in `platform/envs/poc.tfvars` (Git deploy keys) must exist in Secrets Manager first.
* `platform` and `data/catalogue-audit` have no `.terraform.lock.hcl` (not photographed): commit the ones `terraform init` writes.
