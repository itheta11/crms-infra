# Regions and cluster stamps

The platform is **one Terraform/GitOps stamp**. Every cluster (today only `crms-eks-poc`; more can be added later) is built
from the same code. Only its own input files differ:

| File | What it says | Read by |
|---|---|---|
| `clusters.yaml` (repo root) | the list of clusters: id, region, account, status, roles, zones, Argo URL, data residency, and `stamp:` (where its files are) | the Hosting controller, Admin › clusters, Ops › capacity, the Hosting wizard, `scripts/tests/test_clusters.py`, `scripts/render-cluster.py` |
| `terraform/platform/envs/<tfvars>` + `<backend>` | **AWS**: `cluster_name` (= the id), `region`, `account_id`, `availability_zones`, VPC/subnets, DNS zones, certificates, admin roles | `terraform/platform` |
| `terraform/bootstrap/`, `terraform/tenants/envs/<id>.*` | state bucket of the account+region; the cluster's tenant stack | `terraform/bootstrap`, `terraform/tenants` |
| `gitops/clusters/<id>/values.yaml` | **GitOps**: which tenants run here, who owns the apex, which ECR the container guard allows ([README](../gitops/clusters/README.md)) | `terraform/platform` publishes it on the Argo CD cluster secret; `gitops/bootstrap` reads it |

`crms-eks-poc` keeps its historic file names (`envs/poc.*`); `clusters.yaml` `stamp:` points to them.

## How the stamp is parametrised

| Parameter | Where | What derives from it |
|---|---|---|
| `cluster_id` | `cluster_name` in the tfvars (= `clusters.yaml` id, validated `^[a-z][a-z0-9-]{1,40}$`) | every AWS name (`<cluster>-karpenter`, `<cluster>-tenant-*`, `<cluster>-platform-secrets`, …), the Secrets Manager prefix `<cluster>/…`, the log group, `gitops/clusters/<cluster>/` |
| `region` | `region` | provider, ARNs (Secrets Manager, ECR, KMS), the Argo CD annotation `aws_region` → LB controller, external-dns, ESO SecretStores, YACE, sign-in |
| `account` | `account_id` | ARNs; the AWS provider's `allowed_account_ids`: **a cluster's tfvars cannot be planned or applied with another account's credentials** |
| `zones` (AZs) | `availability_zones` | checked against the subnets: every ALB and node subnet is in one of them, and every node AZ also has an ALB subnet (else `Target.NotInUse` → 503) |
| `zones` (DNS) | `parent_domain` (= `clusters.yaml` zone), `platform_domain` (= `platform_zone`), private zones | apps `<name>.<zone>`, platform UIs `argocd.`/`grafana.`/`status.<platform_zone>`, external-dns filters |

GitOps follows the **GitOps Bridge** pattern that was already in place: Terraform writes everything AWS-specific as
annotations on the Argo CD cluster secret, and the ApplicationSets in `gitops/bootstrap` template from them. The stamp
adds the cluster's own settings (`gitops/clusters/<id>/values.yaml` `annotations`). The ApplicationSets read each one
with a **default, and the default is what `crms-eks-poc` runs today**. So the platform cluster has `annotations: {}`
and generates byte-identical Applications:

| Setting | Default (= crms-eks-poc) |
|---|---|
| `tenants_dir` | `gitops/tenants` |
| `apex_owner` | `sample-users` (the hub owns the apex zone) |
| `path_host_label` | `sample-signin` |
| `container_guard_registry` | the chart's (`<account>.dkr.ecr.us-east-1…`) |

## What is per region and what is global

| Per cluster / region (built or requested per stamp) | Global (shared by all clusters) |
|---|---|
| AWS account (landing zone) and VPC: routable subnets (control plane, ALB, resolver) + non-routable /20 node subnets with private NAT | Entra ID: one tenant, one Entra app (`AZ-AS-SPN-PT-N-app-catalogue`). Each cluster adds **redirect URIs** (`argocd.`, `grafana.`, `sample-signin.`) |
| **TGW attachment** and routes to the corporate network (network team): kubectl, ALB, egress | GitHub: the org, the GitHub App, this repo (one `main` for all clusters), deploy keys (the private key is copied into each account's Secrets Manager) |
| **DNS forwarders**: private Route53 zones + inbound resolver endpoint with fixed IPs; InfoBlox forward zones for `<id-zone>` → those IPs (ServiceNow) | Apiiro and SonarQube (scan the repos, not the clusters) |
| ACM certificates (regional service): `<zone>`, `*.<zone>`, `sample-signin.<zone>`, `<platform_zone>` SANs | The hub (`sample-users`, `sample-agents`, onboarding, store) on crms-eks-poc; Admin and Ops show every cluster from `clusters.yaml` |
| **Secrets Manager** in the cluster's account+region: `<cluster>/argocd/*` (deploy keys), `<cluster>/platform/*` (Entra secret copy, Alertmanager), `<cluster>/<tenant>/*` | The container-app **signing key** `alias/sample-eks-store-approve` (us-east-1, 000000000000): other accounts get `kms:GetPublicKey` in its key policy (`image_signing_key_*` in the tfvars) |
| **CloudWatch**: Container Insights `/aws/containerinsights/<cluster>/*`, control-plane logs, `CRMS/*` log metrics (one publisher per account), YACE reads the cluster's region | Teams (alert delivery) |
| ECR `tenants/<name>` in the cluster's account+region: sample-eks-store must push **and sign** there | `clusters.yaml` itself |
| EKS, Karpenter, node roles, Argo CD, Prometheus/Grafana/Alertmanager, Kyverno, ESO, external-dns (all from `gitops/bootstrap`) | |
| Terraform state bucket `crms-eks-tfstate-<account>-<region>` (`terraform/bootstrap`) | |
| **Databricks** workspace endpoints and **Azure AI Foundry** deployments (`clusters.yaml` `databricks_workspaces`, `foundry_region`; a regional `sample-gateway` tenant) | |
| sample-catalog tester (`tester_url`), so connectivity tests run from the region | |

### Data residency (statement for the DSI)

On a regional cluster the **workload and its data at rest stay in the region**: pods and EBS volumes (EKS),
secrets (Secrets Manager), logs and metrics (CloudWatch, Prometheus), images (ECR) and DNS are all in the cluster's
account and region. **Global** are the control plane around it: the Git manifests (GitHub), sign-in (Entra ID), the
code scans (Apiiro, SonarQube), and the hub UI on crms-eks-poc. The hub shows *metadata* about a space (name, owner,
status, health), not its data. Model calls leave the region only if `foundry_region` is outside it. That is a decision
per cluster, recorded in `clusters.yaml`.

### Known gaps of a non-POC cluster

* Fixed POC URLs in the status page, alert texts and Grafana links (`gitops/platform/kube-prometheus-stack`,
  `gitops/platform/monitoring`): they render on every cluster unchanged. Parametrise them with the alerts work (S8 item 5).
* The Hosting controller writes new spaces to `gitops/tenants/<name>/`. For a regional cluster it must write to
  that cluster's `tenants_dir` (from `clusters.yaml` + `gitops/clusters/<id>/values.yaml`). That is a controller
  change in sample-users.
* `tenant-apply.yml` applies `terraform/tenants` for POC only; other clusters' tenant stacks are applied by hand.
* `validate.sh` checks the tenant-specific rules (host labels, sign-in, quota budget) on `gitops/tenants`. A
  cluster's own tenants are rendered and schema-checked through `render-cluster.py`, but not yet budget-checked: a
  per-cluster budget would be `quota_budget.check(tenants, Budget(...))`.

## Checks

```bash
scripts/validate.sh        # everything below, offline
python3 -m unittest discover -s scripts/tests -p 'test_clusters.py'             # clusters.yaml == tfvars == backends == values
```

### Prove a change is zero for crms-eks-poc

Plan main and the branch against the real state (read-only, `-lock=false` writes nothing), then compare:

```bash
aws sso login --profile default; export AWS_PROFILE=default
cd terraform/platform && terraform init -reconfigure -backend-config=envs/poc.backend.hcl
terraform plan -lock=false -var-file=envs/poc.tfvars -out=/tmp/branch.tfplan        # same on a main checkout → /tmp/main.tfplan
for p in main branch; do terraform show -json /tmp/$p.tfplan | jq -S '{rc: [.resource_changes[] | {address, actions: .change.actions,
  before: .change.before, after: .change.after, previous_address}], oc: .output_changes,
  ann: .planned_values.outputs.gitops_metadata.value}' > /tmp/$p.json; done
diff /tmp/main.json /tmp/branch.json && echo "no change for crms-eks-poc"
# GitOps: the real annotations → the Applications Argo CD generates, main vs branch
terraform show -json /tmp/branch.tfplan | jq .planned_values.outputs.gitops_metadata.value > /tmp/poc-ann.json
python3 scripts/render-cluster.py --annotations /tmp/poc-ann.json --root <main checkout> --out /tmp/r-main --charts
python3 scripts/render-cluster.py --annotations /tmp/poc-ann.json --out /tmp/r-branch --charts && diff -r /tmp/r-main /tmp/r-branch
```

Compare against the plan of `main`, not against "No changes". `main` itself can carry drift that has not been
applied yet (module or AMI updates); the branch must not add to it. A `moved` block shows up as `previous_address`
in the JSON (a move, not destroy/create).
