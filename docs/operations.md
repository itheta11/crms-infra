# Operations runbook

> Ids, IP ranges and the Entra app name in this document are placeholders (`<...>`, `10.0.0.x`, `your-entra-app`). Replace them with yours.

## 0. Prerequisites / open items (BEFORE first apply)

| # | Item | Owner | Why |
|---|---|---|---|
| 1 | ~~TLS certificate `example.internal`~~ - **done**: imported into ACM `<certificate-id>` (default on the shared ALB), expires **2027-11-04** - renew via CMS ~30 days before (see *Certificate renewal*). `argocd`/`grafana.platform.example.internal` still use the legacy cert (name mismatch). | - | - |
| 2 | ~~InfoBlox forward zones~~ `example.internal` + `platform.example.internal` → `10.0.0.53`, `10.0.0.117` - **done**, resolves over GlobalProtect. | - | - |
| 3 | ~~Corp routing~~ - **done**: users reach the internal ALB over **GlobalProtect** (not Zscaler alone). EKS API is public, restricted to the corporate egress IPs in `endpoint_public_access_cidrs`. | - | - |
| 4 | ~~Track `main`~~ - **done in PR #3**: `gitops_revision` and all tenants' `targetRevision` = `main`; after merge `terraform apply` platform + apps/sample-data-store. | - | - |
| 5 | Windows nodes: SCP denies `ec2:RunInstances` for the Windows NodeClass (parked). | Cloud team | Windows tenants |

## 1. First deployment

```bash
# 0. tools: terraform >= 1.10, kubectl, helm, aws cli (profile default), on corp network/VPN
aws sso login --profile default

# 1. remote state bucket (its own state is stored in the bucket: bootstrap/terraform.tfstate;
#    for a brand-new account see the header of terraform/bootstrap/main.tf)
terraform -chdir=terraform/bootstrap init -backend-config=backend.hcl
terraform -chdir=terraform/bootstrap apply

# 2. platform
cd terraform/platform
terraform init -backend-config=envs/poc.backend.hcl
terraform plan  -var-file=envs/poc.tfvars -out=poc.plan
terraform apply poc.plan          # ~20-25 min (EKS + MNG + Argo CD)

# 3. access
$(terraform output -raw kubeconfig_command)
kubectl get applications -n argocd -w     # everything converges from Git

# Argo CD: sign in with your corporate account (see "SSO" below). Break-glass only:
# set configs.cm.admin.enabled: true in gitops/platform/argocd/values.yaml, then
kubectl -n argocd get secret argocd-initial-admin-secret -o jsonpath='{.data.password}' | base64 -d
```

Convergence order is handled by retries and `SkipDryRunOnMissingResource`: CRDs → controllers → gateway/policies → tenants.

## 2. Day-2

### Upgrades (quarterly)
* **EKS minor**: bump `kubernetes_version` (one minor at a time). Check the add-on compatibility and deprecated APIs first (`kubectl get --raw /metrics | grep apiserver_requested_deprecated_apis`, EKS Upgrade Insights). Apply. Karpenter drifts nodes to the matching AMI automatically, and the system MNG rolls on the same apply.
* **Add-ons** (EKS managed): `most_recent = true` on apply.
* **Helm-based platform components**: bump `targetRevision` in `gitops/bootstrap/*.yaml` through a PR. Renovate is recommended for automated PRs.
* Keep the Gateway API CRD version aligned with the AWS LBC release notes.

### Node patching
Nothing to do: new EKS-optimised AMIs (`bottlerocket@latest`, `windows2022@latest`) cause **drift** and nodes roll outside business hours (budget freeze Mon–Fri 07:00–19:00 UTC). `expireAfter: 720h` guarantees a maximum node age of 30 days. For the system MNG, run a scheduled pipeline (`terraform apply`, weekly).
Emergency CVE: temporarily remove the freeze budget in `gitops/charts/karpenter-nodepools/values.yaml`.

### Observability
* Logs: CloudWatch → `/aws/containerinsights/crms-eks-poc/application` (plus `host`, `dataplane`, `performance`). Control plane: `/aws/eks/crms-eks-poc/cluster`.
* HPA on an app metric: the tenant ships a PodMonitor; the series is added to `rules.custom` in `gitops/platform/prometheus-adapter/values.yaml` (PR). Check: `kubectl get --raw "/apis/custom.metrics.k8s.io/v1beta1/namespaces/<ns>/pods/*/<metric>"`.
* Metrics/dashboards: `https://grafana.platform.example.internal` (sign in with corporate; local admin secret `kube-prometheus-stack-grafana` in `monitoring` is break-glass only).
* Alerts: rules with `team=crms-platform` go to the Teams channel (receiver `teams-platform` in `gitops/platform/kube-prometheus-stack/values.yaml`). Delivery = Teams *Workflows* flow + Entra client-credentials token. Files come from the ExternalSecret `monitoring/alertmanager-teams` (Secrets Manager `crms-eks-poc/platform/entra-app` + `…/platform/alertmanager`). Test: port-forward `svc/kube-prometheus-stack-alertmanager 9093`, then `amtool --alertmanager.url=http://localhost:9093 alert add CrmsTeamsTest team=crms-platform severity=warning --annotation=summary="Test, please ignore."`.
* Dashboards (Grafana, tag `crms`, links bar on every page): home (active alerts), platform overview, tenants, load balancer, database (Aurora), model gateway, cloud workspaces (cost/idle), and the Platform's four (front door, assistant = orchestrator + model gateway, hosted spaces, capacity; `platform_*` functions in the generator). They are **generated**: edit `scripts/gen-dashboards.py`, run `python3 scripts/gen-dashboards.py`, commit both (`validate.sh` fails when they differ). Costs are AWS list-price estimates from Karpenter (`karpenter_nodepools_cost_total`) + gp3 $0.08/GiB-month.
* Platform alerts (08-operations-scale.md §8.3 of sample-users): group key `platform-ops` next to `crms-platform` in the kube-prometheus-stack values, `team=crms-platform` (so Teams), `severity` = the hub priority `P2`/`P3`/`P4` (not on the status page, outside the critical→warning inhibit). Tests: `rules-test-platform.yaml` (validate.sh). The `platform-ops.collector` rules read the ops collector's gauge `platform_ops_capacity` (tenant `hub-ops`) and are silent until it runs; `PlatformOpsCollectorStale` says when it stops. The Ops assistant picks its diagnosis by alert name: do not rename them without the hub's `modules/ops/agent/diagnosis.py`.
* Status page for users: `https://status.platform.example.internal` (no sign-in; corporate network only). Green / amber / red per user-facing app, from the recording rules `crms:service_signal` / `crms:service_status` (group `crms-platform.status` in the kube-prometheus-stack values). Page = nginx in `monitoring` (`gitops/platform/monitoring/status-page.yaml`); its only API `/api/status` is ONE fixed Prometheus query. DNS: external-dns creates the record from `platformRoutes.status`. **Add an app:** its namespace in the rules' regex + an entry in `services.json` (validate.sh checks they match). After changing the nginx config, bump `crms.io/config-version` in the Deployment.
* Long-term metrics: add `prometheus.prometheusSpec.remoteWrite` to Amazon Managed Prometheus (role via Pod Identity).

### SSO (Argo CD + Grafana)
* One Entra app: `your-entra-app` (client id: `clientID` in `gitops/platform/argocd/values.yaml`). Its secret is in Secrets Manager `crms-eks-poc/platform/entra-app`. ESO copies it to `argocd/argocd-oidc` and `monitoring/grafana-oidc` (chart `gitops/charts/platform-secrets`, SecretStore `platform`, IAM role `crms-eks-poc-platform-secrets`, read-only `crms-eks-poc/platform/*`).
* Redirect URIs (Web) on the app: `https://argocd.platform.example.internal/auth/callback`, `https://grafana.platform.example.internal/login/generic_oauth`, and (WP-27, U19) `https://sample-signin.example.internal/oauth2/callback` (corporate sign-in for container apps).
* Container-app sign-in (WP-27, `signInLayer.enabled`): ESO also copies the secret to `sample-signin-signin/sample-signin-signin-entra` (chart `gitops/charts/platform-gateway`). Cookie key `sample-signin-signin/sample-signin-signin-cookie` is generated in the cluster (delete it = everybody signs in again).
* Access: every signed-in user is read-only (Argo CD `role:readonly`, Grafana Viewer). Admins = e-mail allow-list (`policy.csv` in `gitops/platform/argocd/values.yaml`, `role_attribute_path` in the Grafana values). Grafana uses `[auth.generic_oauth]`, because `[auth.azuread]` can only map Entra app roles.
* Break-glass: Argo CD `admin.enabled: true`; Grafana `auth.disable_login_form: false` (Git change; both tools sync themselves).
* Secret rotation (expires 2027-10-01, alert `CrmsEntraSecretExpiresSoon`): update the Secrets Manager value. ESO refreshes within 1 h; then restart `argocd-server`, Grafana and (when on) `kubectl -n sample-signin-signin rollout restart deploy/sample-signin-signin`.

### Backup / DR
* Cluster state = Git (rebuildable). Stateful data: EBS volumes → AWS Backup (supports EKS) or Velero.
* Rebuild: `terraform apply` into a new cluster name, and Argo CD re-creates everything.

### Hosting spaces (Platform, S8)

Tenant `hosting` runs the Hosting controller (`sample-users` `deploy/eks/hosting-controller`, **not deployed
yet**: `app.enabled: false`). Spaces are tenants with `hosting: true`
([tenant-onboarding §2b](tenant-onboarding.md#2b-hosting-spaces-hosting-true-platform-stream-s8)).

| What | How |
|---|---|
| Controller AWS rights | `terraform/tenants/hosting.tf`: inline policy `hosting-controller` on `crms-eks-poc-tenant-hosting`, rebuilt by `tenant-apply` from the spaces that exist (write-only secrets on `crms-eks-poc/<space>/*`, `ecr:DescribeImages` on `tenants/<space>`). No space = no policy. |
| Controller Kubernetes rights | per space: RoleBinding `platform-hosting-controller` (tenant chart). Cluster-wide, once, before the controller goes live: `rbac.yaml` of the controller folder (ClusterRoles `platform-hosting-namespaces` <!-- UNREADABLE: joining text cut between two photos --> `platform-hosting-space`, the ValidatingAdmissionPolicy), not in this repo yet (see the S8 PR, `Decisions`). |
| Shared sign-in secret | `sso.mode: shared` spaces need `client-secret` of `your-entra-app` in `crms-eks-poc/<space>/oauth2` (same value as `crms-eks-poc/platform/entra-app`), plus the redirect URI `https://<host>/oauth2/callback` on that registration (15 §15.4: by hand until the hosting Graph SPN exists). Until then the sidecar does not start and the space stays unready. |
| Custom host (CNAME) | Example `explorer.example.internal` for space `explorer-space`; nothing in Git creates DNS or certificates. **1)** The `[Hosting]` PR sets `customHost: explorer.example.internal` (chart + `validate.sh` check it; Argo labels the namespace, the route guard then allows that host for it only). **2)** ServiceNow (Enterprise DDI Services, *DNS record request*): CNAME `explorer.example.internal` → `explorer-space.example.internal` (the default host, which external-dns keeps pointing at the ALB; **never** the ALB's AWS name, which changes when it is rebuilt). Names directly under `example.internal` need corporate DNS naming approval. **3)** Certificate: `scripts/generate-csr.sh`-style CSR for `explorer.example.internal` via CMS, convert + check as in *Certificate renewal* below, `aws acm import-certificate … --tags Key=Name,Value=explorer.example.internal` (one certificate per custom host; adding it as a SAN to the platform certificate would re-issue the main one each time). **4)** Append the ARN to `acm_certificate_arns` in `terraform/platform/envs/poc.tfvars` (platform stays FIRST = listener default; max 25 per listener), PR, `terraform plan` and check it changes only the gateway's certificate list (as of 21 Dec main also plans unrelated drift: node AMI, add-on IAM; apply that knowingly or wait), `terraform apply`. **5)** Sign-in: redirect URI `https://explorer.example.internal/oauth2/callback` on the space's Entra registration (app mode: the controller's; shared mode: `your-entra-app`). Same Entra tenant. **6)** Renewal: CMS certificates are not renewed by ACM; re-import into the same ARN before expiry. **Removing**: delete the CNAME, then the ARN from `acm_certificate_arns`. A forgotten CNAME is harmless: only the labelled namespace may route that host, else the ALB answers 404. corporate network only (internal ALB). |
| Admission | Kyverno `crms-hosting-space-guard`: own image by digest + the pinned oauth2-proxy sidecar (`hostingSpaceGuard.ssoProxyImage` in platform-config = `ssoProxy.image` in the tenant chart; bump both together, `scripts/validate.sh` checks). A refused pod shows the reason in `kubectl -n <space> get events` / the ReplicaSet. |

## 3. Troubleshooting cheatsheet

| Symptom | Look at |
|---|---|
| Pods Pending | `kubectl get nodeclaims`, `kubectl -n kube-system logs deploy/karpenter`, NodePool limits, quota (`kubectl describe quota -n <t>`) |
| Windows pod stuck ContainerCreating | Image/host OS mismatch (`ltsc2022` vs node build), image size/pull time, `kubectl describe pod` |
| Route not working | `kubectl get httproute -n <t> -o yaml` (status.parents), VAP denial message, `kubectl -n kube-system logs deploy/aws-load-balancer-controller`, target group health |
| DNS name missing | `kubectl -n external-dns logs deploy/external-dns`, InfoBlox forward zone (open item 2), `dig @10.0.0.53 <host>.example.internal` from the VPC |
| Cross-tenant call blocked | Expected. Check both tenants' `network.allow*` lists. Windows: node SG. |
| Secret not syncing | `kubectl get externalsecret -n <t>`, secret path must be `crms-eks-poc/<t>/...` |
| Argo app OutOfSync loop | Check for mutating webhooks changing fields (Kyverno mutations target Pods only) |

## Certificate for platform.example.internal (platform UIs)

`argocd`, `grafana`, `sample-curator`, `status` `.platform.example.internal` (the certificate still lists `app-factory`, App Factory removed 2026-11-30). Until it is on the ALB the
listener serves the default (platform) certificate for these hosts: the pages work, with a browser name-mismatch warning.
Plain `http://` does not help: port 80 only redirects to HTTPS, and the oauth2-proxy cookies are `Secure`.

1. `scripts/generate-csr.sh platform-ui` → `~/certs/platform.example.internal/platform.example.internal.{csr,key}`; request via CMS.
2. Same conversion/check as below, then import it ONCE as a new ACM certificate:
   `aws acm import-certificate --certificate fileb://platform.example.internal.cer --private-key fileb://platform.example.internal.key --certificate-chain fileb://chain.pem --tags Key=Name,Value=platform.example.internal`
3. Put the new ARN in `terraform/platform/envs/poc.tfvars` → `acm_certificate_arns` (replace the legacy
   `*.platform.example.internal` ARN; keep platform FIRST = listener default), `terraform apply`. Renewals re-import into the same ARN.

## Certificate renewal (example.internal)

Imported (not ACM-issued), so ACM does **not** renew it. Before **2027-11-04**:

1. `scripts/generate-csr.sh` (new key + CSR in `~/certs/example.internal/`), request via CMS with the same SANs (add new apps here).
2. Convert the bundle: `openssl pkcs7 -inform DER -outform PEM -in example.internal.p7b -print_certs > full-chain.pem`; the ACM chain is the CA certs only (drop the leaf).
3. Check: cert public key == key public key, `openssl verify -CAfile chain.pem example.internal.cer`.
4. Re-import **into the same ARN** (no Terraform/ALB change needed):
   `aws acm import-certificate --certificate-arn <arn> --certificate fileb://example.internal.cer --private-key fileb://example.internal.key --certificate-chain fileb://chain.pem`
5. Never commit `*.key` / certs (`.gitignore` covers them); the key is never put into Terraform state.
