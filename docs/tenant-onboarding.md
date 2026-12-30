# Onboarding an application (tenant)

One application = one tenant = **one file**: `gitops/tenants/<tenant>/tenant.yaml`.

> **Have a container image and no Kubernetes knowledge?** Use the onboarding portal form
> **Run a container (web app or API)** (`https://app-onboarding.example.internal/host-container`). It asks 8 plain
> questions and opens this PR for you (see [The portal form](#0-the-portal-form-run-a-container)). The rest of this
> page is for platform engineers and teams who write their own manifests.

## 0. The portal form (“Run a container”)

The onboarding portal (`crms-app-catalogue`, WP-16, setting `CONTAINER_MODE=live`) generates **both** files and opens
the PR as the platform GitHub App:

| File | What the portal writes |
|---|---|
| `gitops/tenants/<name>/tenant.yaml` | `domain: apps`, `os: linux`, external egress on, database egress off, shared nodes, no AWS permissions; quota from the size (S/M/L); `owners.email` = the person who asked; `app.repoURL` = this repo, `path: gitops/apps/<name>` |
| `gitops/apps/<name>/app.yaml` | ServiceAccount (no token, no IAM role), Deployment (2 replicas, requests/limits, probes on the health path, non-root, read-only root + `/tmp`, on-demand nodes), Service, PodDisruptionBudget, TargetGroupConfiguration, HTTPRoute, one ExternalSecret per secret name (Secrets Manager `crms-eks-poc/<name>/<secret>`, key/value pairs → environment variables) |

- Branch `container/<name>`, PR title `[Container] <name>`, label `container-request`. Image changes later: PR
  `[Container update] <name>` (label `container-update`) that changes only the `image:` line.
- Images: corporate ECR (`000000000000`), `public.ecr.aws`, `mcr.microsoft.com`, `ghcr.io` (public); a fixed tag, never `latest`.
- Review = the platform team (CODEOWNERS). The portal never merges. Generator + rules:
  `crms-app-catalogue/onboarding-web/api/src/shared/containerTenant.js`.
- With secrets: after merging, the `tenant-apply` workflow creates the app's AWS role automatically (below); until it
  has finished the app waits for its secrets and the portal shows “Platform setup”.

**“Build it from my GitHub repo”** (WP-16b, the default choice in the form) — the image is built by the team's own repo
in `your-org` (Dockerfile) and pushed to corporate ECR `tenants/<name>`. Two phases, because there is nothing to pull
until the first push:

<!-- RECONSTRUCTED: the next line (original line 32) was half hidden in the photo. -->
1. The request PR adds `images.pushFrom` (below) to `tenant.yaml`, sets `app.enabled: false` and puts a placeholder
   image `000000000000.dkr.ecr.us-east-1.amazonaws.com/tenants/<name>:waiting-for-first-image` in `app.yaml`.
   Merging creates the namespace only. The tenant Terraform (after merge; automatic with WP-17's `tenant-apply`
   workflow) creates the ECR repo `tenants/<name>` and the push role `crms-eks-poc-tenant-<name>-ecr-push`.
   The portal shows *Platform setup* until the `tenant-apply` run on the merge commit succeeds.
2. The portal shows a copy-paste workflow `.github/workflows/crms-image.yml` for the team repo (the portal never
   writes there). The owner pushes, then presses **My image is pushed** with the tag (short commit id). The portal
   opens a `[Container update] <name>` PR that changes the `image:` line **and** sets `app.enabled: true`.

The repo id is looked up with the requester's own GitHub account (“Connect GitHub”). The branch, Dockerfile path and
build folder are kept in the request PR (hidden metadata), not in `tenant.yaml`. A corporate ECR image under
`tenants/<x>` is only accepted for the tenant `<x>` itself.

## 1. Create the tenant file (PR to this repo)

```yaml
tenant: billing-api          # == directory name, DNS label, 3-30 chars
domain: apps                 # apps (default) = example.internal, user-facing
                             # platform       = platform.example.internal, platform/operator UIs (owners.team crms-platform only)
hostLabel: ""                # host = <hostLabel or tenant>.<zone>; argocd/grafana/prometheus/alertmanager/www are reserved
os: linux                    # linux | windows

owners:
  team: billing
  email: billing-team@example.internal
  costCenter: "CC-1234"

resources:
  quota:
    requests.cpu: "4"
    requests.memory: 8Gi
    limits.memory: 16Gi
    pods: "50"
    # All tenants' quotas together must fit the cluster budget (scripts/quota-budget.py, run by validate.sh;
    # importable as scripts/quota_budget.py: quota_budget.check(tenants, budget), vendored by the Hosting controller):
    # otherwise KubeCPUQuotaOvercommit / KubeMemoryQuotaOvercommit fire. Size from use; a paused app gets 0.

network:
  allowIngressFromTenants: [orders-api]   # who may call me (east-west, Linux)
  allowEgressToTenants: []                # whom I may call
  allowExternalEgress: true
  allowDatabaseEgress: false              # true = may open TCP 5432 to the shared Aurora (still needs its own DB user)

isolation:
  dedicatedNodes: false     # true = own Karpenter NodePool (+ own SG for Windows)
  sharedNodePods: []        # dedicatedNodes only: own platform pods (app.kubernetes.io/name) kept on the shared nodes

access:
  viewerRoleArns:           # read-only kubectl in this namespace
    - arn:aws:iam::000000000000:role/aws-reserved/sso.amazonaws.com/AWSReservedSSO_EXAMPLE_PermissionSet_0000000000000001

aws:
  managedPolicyArns: []     # extra permissions for the app's IAM role
  writableSecretPrefixes: [] # e.g. ["user-github/"]: the app may create/update/delete its own secrets under <cluster>/<tenant>/user-github/*

images:                     # optional (WP-16b): an image repo in corporate ECR that a GitHub repo may push to
                            # Exactly ONE of pushFrom (the team's own workflow pushes) or `builtBy: platform`
                            # (WP-24b/25b: sample-eks-store builds the image; ECR tenants/<tenant> only, no team push role).
  pushFrom:
    repo: your-org/billing-api           # must be in your-org
    githubSub: "repo:your-org@138891857/billing-api@123456789"
                              # immutable GitHub OIDC sub prefix (org id + repo id), filled in by the portal;
                              # must match ^repo:your-org@138891857/[A-Za-z0-9._-]+@[0-9]+$ — never the name-only form
                              # RECONSTRUCTED: original lines 95-99 (the rest of this comment) were not photographed.

source: container-request   # optional (WP-25b): platform (default) | container-request. Container requests (and every
                            # tenant with `images`) get the namespace label crms.io/source=container-request → Kyverno
                            # container guard: every image must be 000000000000.dkr.ecr.us-east-1.amazonaws.com/
                            # tenants/<tenant>@sha256:<digest> (own repo, digest only; Deny) and signed by sample-eks-store
                            # (cosign + KMS key sample-eks-store-approve; Audit until one green app, then Deny).
                            # sample-eks-store Gate 12 writes exactly that digest into gitops/apps/<tenant>/app.yaml and
                            # sets app.enabled: true through a PR `[Deploy] <tenant> <sha>` (platform team merges).

app:
  enabled: true              # false = no Argo CD Application (e.g. before the first image is pushed)
  repoURL: https://github.com/<org>/billing-api.git   # Helm / Kustomize / YAML
  path: deploy/overlays/poc
  pathByEnvironment:         # optional: another path per cluster environment (unlisted = path), e.g. the test cluster
    test: deploy/overlays/test
  targetRevision: main
```

On merge:
1. **CI applies the tenant stack automatically** (`.github/workflows/tenant-apply.yml`, `terraform/tenants`, a few
   minutes). It creates the IAM role `crms-eks-poc-tenant-billing-api`, the Pod Identity association (Linux), viewer
   access entries and, with `images.pushFrom`, the ECR repo `tenants/billing-api` + push role. Only **creates and
   updates** are applied; a **delete or replacement** (e.g. a removed tenant, a changed `os`) waits for a platform
   engineer (see [Automatic apply](#automatic-apply-runbook)). Until the run is green the app runs, but its
   `ExternalSecret`s and AWS calls fail (no role yet). Apps without secrets or AWS access need nothing from this step.
   `aws.managedPolicyArns` may only use the allow-list in `terraform/tenants/envs/poc.guardrails.tfvars.json`
   (today `AmazonS3ReadOnlyAccess`); anything else is a manual change by the platform team. The platform stack
   (`terraform/platform`: cluster, Argo CD, Windows dedicated-node security groups) stays manual.
2. **Argo CD** (tenant ApplicationSet) creates the namespace, quota, network policies, ServiceAccount `workload`, SecretStore, AppProject, and an Application that deploys the app from `app.repoURL`.

## 2. What the application team ships (in their own repo)

| Need | How |
|---|---|
| AWS permissions | `serviceAccountName: workload`, **only** on pods that call AWS APIs. It carries the tenant IAM role, which can read **all** of the tenant's Secrets Manager secrets. Give every other pod its own ServiceAccount (no IAM role, `automountServiceAccountToken: false`). Secrets still arrive through `ExternalSecret`, because the SecretStore assumes the role from the ESO controller, not from your pod. Example: `sample-data-store/deploy/eks/gen-workloads.py`. |
| Secrets | `ExternalSecret` → `secretStoreRef: {kind: SecretStore, name: aws-secrets-manager}`; secrets live in Secrets Manager under `crms-eks-poc/<tenant>/...` |
| Expose HTTP | `HTTPRoute` → `parentRefs: [{name: shared, namespace: platform-gateway, sectionName: https}]`, `hostnames: [example.internal]` + `PathPrefix /<tenant>` (one-stop shop; app must serve under `/<tenant>`) or `[<tenant>.example.internal]` (host based; the host must be a SAN on the platform certificate. If the SAN differs from the tenant name, set `hostLabel: <san-label>` in `tenant.yaml` — platform-set namespace label `crms.io/host`, unique across tenants) |
| Health check path | `TargetGroupConfiguration` for the Service (`healthCheckPath`) |
| Metrics | `ServiceMonitor` / `PodMonitor` / `PrometheusRule` in your namespace |
| Dashboards | ConfigMap with label `grafana_dashboard: "1"` |
| Logs | stdout/stderr → CloudWatch Logs automatically |
| Resilience | probes, requests/limits, ≥2 replicas, PDB, HPA (Kyverno reports what's missing) |
| No spot | `nodeSelector: {karpenter.sh/capacity-type: on-demand}` |
| **Windows** | base image must match the host: `ltsc2022` + `nodeSelector: {node.kubernetes.io/windows-build: "10.0.20348"}`. OS selector and toleration are injected automatically. |

Example: the file the portal generates, `crms-app-catalogue/onboarding-web/server/fixtures/container/hello-container.app.yaml` (the sample tenants were removed in the 3 Dec clean start).

## 2a. corporate sign-in for container apps (`access.signIn`, WP-27)

Container apps on the shared host `https://sample-signin.example.internal/<app>` can sit behind **corporate sign-in** run by
the platform. The app needs **no sign-in code**: it receives the signed-in person in request headers.

| `tenant.yaml` | Meaning |
|---|---|
| `access.signIn: shell` | Everyone with a corporate sign-in may open the app (v1; per-team access comes later). The portal form writes this for every container app. Linux, `domain: apps` only; not combined with `network.allowIngressFromTenants`. |
| `access.signIn: none` (default) | The tenant publishes its own `HTTPRoute` (platform tenants, apps with their own sign-in). |

**How it works** (chart values `signInLayer.enabled` in `gitops/charts/platform-gateway` **and** `gitops/charts/tenant`,
both `true` since WP-27; sign-in works once the redirect URI is on the Entra app = U19; `scripts/validate.sh` checks they are equal):

```
browser (VPN) -> internal ALB, host sample-signin.example.internal (one route, path /, owned by namespace sample-signin-signin)
  -> oauth2-proxy (Entra app AZ-AS-SPN-PT-N-app-catalogue; owns /oauth2/*; one callback /oauth2/callback)
  -> router (nginx, same pod) /<app>/<rest> -> http://web.<app>.svc.cluster.local:80/<rest>
```

* **One redirect URI** for all apps: `https://sample-signin.example.internal/oauth2/callback`.
* The client secret is only in namespace `sample-signin-signin` (ExternalSecret from `<cluster>/platform/entra-app`), never in a tenant namespace. The cookie key is generated in the cluster (ESO `Password` generator).
* While on, a tenant with `access.signIn: shell` gets **no** ALB ingress: its pods accept traffic only from the sign-in pods (and Prometheus), so the headers cannot be forged. The route guard refuses **every** route of such a tenant, and refuses **any** tenant route on `sample-signin` (nothing can skip sign-in). The app's `app.yaml` must then have no `HTTPRoute`/`TargetGroupConfiguration` (the portal leaves them out).
* Health checks: the ALB checks the sign-in pods (`/oauth2/ping`, no sign-in); your pods are checked by their own readiness/liveness probes. Kubernetes keeps unready pods out of the Service.
* The app must be the `Service` **`web` on port 80** in the tenant namespace (the portal generates it). `/oauth2` is reserved (no tenant called `oauth2`).

**What your app receives** (from the platform; any copy sent by the browser is removed first):

| Header | Value |
|---|---|
| `X-Forwarded-Email` | e-mail of the signed-in person, e.g. `jane.doe@example.internal` |
| `X-Forwarded-User` | Entra user id (stable) |
| `X-Forwarded-Preferred-Username` | the person's corporate sign-in name (UPN) |
| `X-Forwarded-Prefix` | `/<app>` (the path prefix that was removed, for building links) |

The app never receives access tokens or the sign-in cookie, and the sign-in gives it **no data access** (ask for data
connectivity separately). Reading the person:

```python
# Python (Flask / FastAPI / Streamlit's st.context.headers)
email = request.headers.get("X-Forwarded-Email")            # Flask
email = request.headers.get("x-forwarded-email")            # FastAPI (Request)
```
```js
// Node (Express)
const email = req.get("X-Forwarded-Email");
```

<!-- NOT PHOTOGRAPHED: original lines 193-199. The text continues in the middle of a sentence. -->
… cannot be opened. **Check after U19:** open a test app on VPN → Entra → app sees `X-Forwarded-Email`; a second app →
no new sign-in; `curl -H 'X-Forwarded-Email: x@y' https://sample-signin.example.internal/<app>/` → 302 to Entra.
**Turning it off:** set both chart values `false` (apps then need their own `HTTPRoute` + `TargetGroupConfiguration`
again: the portal writes them when `CONTAINER_SIGNIN=off`). Local proofs: `scripts/tests/sample-signin-signin/{local-proof,guard-proof}.sh`.

## 2b. Hosting spaces (`hosting: true`, Platform, stream S8)

The Platform **Hosting controller** (tenant `hosting`, `sample-users` `apps/hosting-controller`) writes
`tenant.yaml` + `app.yaml` for a *hosting space* (05 §5.1) and opens the PR as the platform GitHub App. Three
tenant-chart keys exist only for those files (defaults = off; no other tenant changes):

```yaml
hosting: true                 # namespace label crms.io/hosting-space=true + RoleBinding for the controller
source: container-request     # required with hosting (Kyverno container guard)
sso:
  mode: shared                # shared | app | none   (required with hosting)
  allowedGroups: ["…"]        # Entra groups that may open it (app mode: required)
  appRoles: ["…"]             # app mode: roles on the space's own registration (the controller creates them in Entra)
customHost: explorer.example.internal          # optional; <= 63 chars; never inside example.internal / platform.example.internal
```

<!-- RECONSTRUCTED: in the table below, the end of the `sso.mode: shared` / `app` row (after "only port 4180 (the"), the row
     after it and the start of the `customHost` row (up to "certificate imported into ACM") were not photographed. -->
| Key | What the platform does |
|---|---|
| `hosting: true` | Namespace label `crms.io/hosting-space=true` (+ `crms.io/sso-mode`); RoleBinding `platform-hosting-controller` (subject `hosting/workload`, ClusterRole `platform-hosting-space`: read pods/events/logs/Deployments, patch `deployments/scale`, restart) in **this namespace only**; Kyverno `crms-hosting-space-guard` (below). The chart refuses `hosting: true` with: `os: windows`, `domain: platform`, no `source: container-request`/`images`, `access.signIn: shell`, any `aws.managedPolicyArns`/`aws.writableSecretPrefixes`, `workloads.canManagePods`, the controller's own tenant. |
| `sso.mode: shared` / `app` | ConfigMap `sso-proxy` (the whole oauth2-proxy config: Entra issuer, redirect URI `https://<host>/oauth2/callback`, `allowed_groups`, identity headers, never tokens), ExternalSecret `sso-proxy-oauth2` from Secrets Manager `<cluster>/<tenant>/oauth2` (`client-id` + `client-secret` in app mode; `client-secret` of the shared registration in shared mode), cookie key generated in the cluster (`sso-proxy-cookie`). NetworkPolicy: the ALB may reach **only port 4180** (the sidecar), so the identity headers cannot be forged. |
| `sso.mode: none` | No sign-in objects; the app is reachable without corporate sign-in. |
| `customHost` | Namespace label `crms.io/custom-host` (the route guard allows this one extra hostname) and the redirect URI on that host. Also needed: a corporate DNS CNAME and a certificate imported into ACM and added to the shared listener ([operations: Hosting spaces](operations.md#hosting-spaces-platform-s8)). |

**Who writes the sign-in secret** (`<cluster>/<tenant>/oauth2`, never in Git): app mode = the Hosting controller
(`client-id`, `client-secret`; `PutSecretValue` only). Shared mode = a platform engineer copies the shared
registration's `client-secret` there once per space (see *Decisions* in the S8 PR: this puts the shared secret in
the space's namespace, unlike sample-signin). Until it exists the sidecar does not start and the space stays unready.

**What the space's `app.yaml` must contain** (contract with the generator; Kyverno refuses any other shape in a
`shared`/`app` namespace). The sidecar is a native sidecar (init container, `restartPolicy: Always`) so it owns
port 4180 before the app starts; the Service targets it; the ALB health check is `/oauth2/ping`:

```yaml
      initContainers:
        - name: sso-proxy
          image: quay.io/oauth2-proxy/oauth2-proxy:v7.15.5@sha256:8498b0d0ef0a7b29686414000a08aee467f02d0299c9ed1e006a8f33fc017916
          restartPolicy: Always
          args: ["--config=/etc/sso-proxy/oauth2-proxy.cfg", "--upstream=http://127.0.0.1:<app port>/"]
          env:
            - { name: OAUTH2_PROXY_CLIENT_ID, valueFrom: { secretKeyRef: { name: sso-proxy-oauth2, key: client-id } } }
            - { name: OAUTH2_PROXY_CLIENT_SECRET, valueFrom: { secretKeyRef: { name: sso-proxy-oauth2, key: client-secret } } }
            - { name: OAUTH2_PROXY_COOKIE_SECRET, valueFrom: { secretKeyRef: { name: sso-proxy-cookie, key: cookie-secret } } }
          ports: [{ name: sso, containerPort: 4180 }]
          volumeMounts: [{ name: sso-proxy, mountPath: /etc/sso-proxy, readOnly: true }]
          resources: { requests: { cpu: 25m, memory: 64Mi }, limits: { memory: 128Mi } }
          startupProbe: { httpGet: { path: /oauth2/ready, port: sso }, periodSeconds: 2, failureThreshold: 30 }
          readinessProbe: { httpGet: { path: /oauth2/ready, port: sso } }
          livenessProbe: { httpGet: { path: /oauth2/ping, port: sso } }
          securityContext: { runAsUser: 65532, allowPrivilegeEscalation: false, readOnlyRootFilesystem: true, capabilities: { drop: ["ALL"] } }
      volumes:
        - { name: sso-proxy, configMap: { name: sso-proxy } }
# Service web: targetPort: sso     TargetGroupConfiguration web: healthCheckPath: /oauth2/ping
```

**Route with `customHost`**: the HTTPRoute lists **both** hostnames, default first: `[<space>.example.internal, <customHost>]`.
external-dns publishes only the default one (the custom host is in no zone of ours), which is what the corporate DNS CNAME
points at; the ALB then routes the custom host by its Host header. The route guard allows the pair for this namespace only.

The app receives `X-Forwarded-Email`, `-User`, `-Preferred-Username`, `-Groups` (incoming copies removed first),
never a token. Quota: the sidecar adds 25m / 64 Mi (limit 128 Mi) per pod, which fits every size (S = 1 CPU / 2 Gi).

## 3. What tenants cannot do (by design)

* Create `LoadBalancer`/`NodePort` Services, Gateways, Ingresses, ListenerSets (VAP)
* Claim another tenant's hostname or path, or create catch-all routes (VAP)
* Publish their own route when `access.signIn: shell` (sign-in on), or any route on `sample-signin` while the sign-in is on (VAP)
* Publish outside their zone: `apps` tenants only on `example.internal`, `platform` tenants only on `<host>.platform.example.internal` (VAP, namespace label `crms.io/domain`)
* Reach PostgreSQL on the shared Aurora without `network.allowDatabaseEgress` (NetworkPolicy carve-out)
* Modify quota, LimitRange, NetworkPolicies, Roles/RoleBindings or SecretStores (Argo CD AppProject). Request changes through `tenant.yaml`.
* Deploy outside their namespace or create cluster-scoped objects (AppProject)
* Use `nodeName`, wildcard tolerations, or other tenants'/system taints (VAP)

## 4. Decommissioning

1. Set `app.enabled: false` and merge. Argo CD prunes the app.
2. Remove `gitops/tenants/<tenant>/` and merge. The namespace is **kept** (`Delete=false`). The automatic apply
   **stops** (deletes are never automatic) and opens a `tenant-apply-needs-review` issue; a platform engineer removes
   the IAM role / Pod Identity / ECR repo by hand (runbook below).
3. Argo CD keeps the Application too: the ApplicationSet controller runs with `policy: create-update`, so it never
   deletes Applications. Remove it and its AppProject by hand (orphan, so nothing in the namespace is deleted yet):
   `kubectl -n argocd delete application tenant-<tenant> --cascade=orphan` and `kubectl -n argocd delete appproject <tenant>`.
4. A platform engineer deletes the namespace after confirming data and backups: `kubectl delete ns <tenant>`.

## Automatic apply (runbook)

`tenant-apply.yml` runs on every merge to `main` that touches `gitops/tenants/**` or `terraform/tenants/**`:
`terraform plan` → `scripts/tenant-plan-guard.py` → `terraform apply` of that exact plan, as the role
`crms-infra-tenant-apply` (GitHub OIDC, `main` only; may create/update tenant resources only, no deletes).
Pull requests get the same checks without AWS (`scripts/validate.sh`, incl. `terraform test` of the guard rails).
The job summary lists the tenants touched. The onboarding portal treats a green run for the merge commit as
“Platform setup done”.

| Situation | What to do |
|---|---|
| **Rerun** (flaky AWS error, lock timeout) | Actions → `tenant-apply` → *Run workflow* on `main` (or *Re-run jobs*). It plans again from the real state, so a half-finished apply is completed. |
| **Guard stopped** (issue `tenant-apply-needs-review`; delete, replace, import, or IAM outside the tenant shapes) | Read the plan summary in the issue. If it is intended (e.g. a decommissioned tenant): locally `cd terraform/tenants && export AWS_PROFILE=default && terraform init -backend-config=envs/poc.backend.hcl && terraform plan -var-file=envs/poc.tfvars -var-file=envs/poc.guardrails.tfvars.json -out=tfplan`, check it is exactly what the issue lists, `terraform apply tfplan`, close the issue. Deleting a role that trusts an OIDC provider (Windows/IRSA tenants, `-ecr-push` roles) can fail with `DeleteConflict`: corporate automation attaches `platform_admin_restriction_private_role` to such roles; detach it from that role only, then apply again. If it is not intended: revert the merge (PR), then rerun. |
| **Plan failed** (a `tenant.yaml` breaks a guard rail, e.g. a managed policy that is not allow-listed) | Fix or revert the `tenant.yaml` by PR; the merge reruns the workflow. New managed policies: PR to `envs/poc.guardrails.tfvars.json` **and** a manual apply of `terraform/ci/tenant-apply` (else the CI role gets AccessDenied). |
| **Rollback** | Revert the merge commit by PR. Undoing a *create* is a delete, so the guard stops and a platform engineer applies it by hand (row above). Undoing an *update* is applied automatically. |
<!-- NOT PHOTOGRAPHED: anything after original line 302. -->
