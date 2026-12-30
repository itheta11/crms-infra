# CRMS multi-tenant EKS platform - architecture

> Ids, IP ranges and the Entra app name in this document are placeholders (`<...>`, `10.0.0.x`, `your-entra-app`). Replace them with yours.

| | |
|---|---|
| Account / profile | `000000000000` / `default` (private AWS account, `us-east-1`) |
| Cluster | `crms-eks-poc`, EKS **1.37** (standard support until 2027-12) |
| Domains | **Apps:** `example.internal` (zone `<apps-zone-id>`) - one-stop shop, `<app>.example.internal`; `example.internal` itself is reserved for one tenant (`apexOwner`, currently `sample-users`). **Platform UIs:** `platform.example.internal` (zone `<platform-zone-id>`). Both Route53 **private** zones, reachable from corpnet (GlobalProtect) via InfoBlox forward zones → inbound resolver `10.0.0.53`, `10.0.0.117`. |
| Workloads | Linux **and** Windows, many unrelated applications ("tenants") |

## 1. Goals → design answers

| Goal | Design answer |
|---|---|
| Host many unrelated apps | **Namespace-as-a-Service**: 1 tenant = 1 namespace + 1 IAM role + 1 Argo CD project, created from **one** `tenant.yaml` |
| Network segregation | Default-deny **NetworkPolicies** (Linux), **node security groups** (Windows), shared ALB with **admission-enforced** host/path ownership, private-only API |
| Controlled cross-app interaction | Explicit, two-sided allow lists in `tenant.yaml` (east-west) or call through the gateway (north-south) |
| One parent domain | One shared internal ALB (Gateway API): `<tenant>.<domain>` (host) or `<domain>/<tenant>` (path) |
| Observability | CloudWatch Container Insights + Fluent Bit (Linux+Windows logs), Prometheus/Alertmanager/Grafana (Linux+Windows metrics), control plane logs |
| Auto recovery | Karpenter node repair + interruption handling + drift, MNG auto-repair, probes/PDB/HPA, Argo CD self-heal |
| Patching | Immutable nodes: Karpenter AMI **drift** + `expireAfter` (replaces kured), system MNG on latest Bottlerocket |
| DevOps best practice | Terraform (AWS) + **GitOps** (Argo CD) for everything in-cluster, pinned versions, policy-as-code |

## 2. Landing-zone constraints (discovered, not assumed)

```
platform-VPC  vpc-00000000000000001   (no IGW - private only)
├── 10.0.0.0/25 + 10.0.0.128/25  ROUTABLE  4 x /26 (1a,1b)  ~230 free IPs  -> reachable from corp network via TGW
└── 10.1.0.0/18   NON-ROUTABLE  6 subnets        ~16k free IPs  -> egress via private NAT -> TGW
```

Consequences:
* **Control-plane ENIs + internal ALB → routable subnets** (corp users and kubectl must reach them; they use few IPs).
* **Nodes + pods → non-routable subnets** (VPC CNI prefix delegation; thousands of IPs). `us-east-1e` excluded (legacy AZ).
* **Private API endpoint** (+ TEMPORARY public endpoint restricted to one CIDR, `endpoint_public_access*` in tfvars, until the VPN routes to the VPC).
* **Internal ALB only.** No internet-facing anything.
* The IAM guardrail (`AwsSSOInlinePolicy`) only allows OIDC providers for GitHub and `oidc.eks.*`. IRSA is fine.

## 3. Logical architecture

```mermaid
flowchart TB
  subgraph Corp["corporate corporate network"]
    U[Users / API clients]
    DEV[Engineers - kubectl / Argo CD UI]
  end
  U -- "https://example.internal/app1\nhttps://app2.example.internal" --> ALB
  DEV -- 443 --> CP

  subgraph VPC["platform-VPC (TGW attached, no IGW)"]
    subgraph R["Routable 10.0.0.0/25 + 10.0.0.128/25"]
      ALB["Shared INTERNAL ALB\n(Gateway API 'shared', ACM TLS 1.3)"]
      CP["EKS API ENIs (private endpoint)"]
    end
    subgraph NR["Non-routable 10.1.0.0/18"]
      subgraph SYS["System MNG - Bottlerocket (tainted CriticalAddonsOnly)"]
        K[Karpenter] --- A[Argo CD] --- D[CoreDNS]
        L[AWS LB Controller] --- X[external-dns] --- E[External Secrets] --- KY[Kyverno]
      end
      subgraph LIN["Karpenter Linux pool - Bottlerocket (spot+on-demand)"]
        T1["ns app1 (default-deny NetPol)"]
        T2["ns app2"]
        MON["monitoring: Prometheus / Grafana"]
      end
      subgraph WIN["Karpenter Windows pool - Windows 2022 (taint os=windows)"]
        T3["ns app3 (node SG = firewall)"]
      end
    end
  end
  ALB -- "pod IPs (target-type ip)" --> T1 & T2 & T3
  X -- records --> R53[(Route53 private zone)]
  E -- per-tenant role --> SM[(Secrets Manager\n<cluster>/<tenant>/*)]
  A -- pulls --> GIT[(Git: this repo + tenant repos)]
  LIN & WIN -- logs/metrics --> CW[(CloudWatch Logs / Container Insights)]
```

## 4. Component choices (and what was rejected)

| Area | Choice | Why / rejected alternatives |
|---|---|---|
| Cluster IaC | Terraform + `terraform-aws-modules/eks` v21 | Well-maintained modules; state in S3 with native locking |
| In-cluster delivery | **Argo CD 3.5**, GitOps Bridge (cluster-secret annotations), ApplicationSets | Terraform only bootstraps Argo CD. *EKS managed Argo CD capability* was considered, but it needs IAM Identity Center and reachability to corporate Git. Revisit later. |
| Ingress | **Gateway API + AWS Load Balancer Controller 3.6 (ALB)** | **ingress-nginx is retired upstream** (last release 2026-03). ALB = AWS-managed data plane, ACM, WAF-ready, targets Windows pods natively. Envoy Gateway / Istio were rejected: they add an in-cluster proxy tier to run and patch, and Istio ambient has no Windows support. |
| Node autoscaling | **Karpenter 1.15** (+ small managed node group for system pods) | Linux **and** Windows NodePools, consolidation, spot, drift, interruption queue, node repair |
| Node OS | Bottlerocket (Linux), Windows Server 2022 EKS-optimised | Immutable, minimal, auto-updated through drift |
| Patching / reboots | **Karpenter drift + `expireAfter` (no kured)** | kured reboots *mutable* nodes in place when `/var/run/reboot-required` exists. Bottlerocket never creates that file, and Windows is not supported by kured. Replacing nodes with the latest AMI gives the same result, is immutable, and covers both OSes. |
| AWS identity | **EKS Pod Identity** (Linux), **IRSA** (Windows tenants) | Pod Identity is *not supported on Windows* (AWS docs) |
| Policy | Native **ValidatingAdmissionPolicy** for hard guards; **Kyverno 1.19 CEL policies** for mutation and best practices | Hard guards don't depend on a webhook. Kyverno `ClusterPolicy` is deprecated in 1.19, so the new `policies.kyverno.io/v1` API is used. |
| Secrets | External Secrets Operator 2.14 + AWS Secrets Manager (VPC endpoint already exists) | Per-tenant IAM role; ESO controller has no secret access of its own |
| DNS | external-dns 0.23 → private zone, TXT ownership | Only touches records it created |
| Metrics | kube-prometheus-stack (Prometheus, Alertmanager, Grafana, windows-exporter) | Tenants self-serve ServiceMonitors/rules/dashboards. Optional remote-write to AMP. |
| Logs | EKS add-on `amazon-cloudwatch-observability` | Fluent Bit + CloudWatch agent for **Linux and Windows** |
| Health signals | EKS add-on `eks-node-monitoring-agent` | Feeds Karpenter `NodeRepair` and MNG auto-repair |

## 5. Tenancy & network segregation (defence in depth)

| Layer | Linux tenants | Windows tenants |
|---|---|---|
| Identity | Pod Identity → `crms-eks-poc-tenant-<t>` (trust bound to namespace tag) | IRSA → same role (trust bound to `system:serviceaccount:<t>:workload`) |
| Secrets | Only `crms-eks-poc/<t>/*` in Secrets Manager | same |
| Pod network | `default-deny-all` + allow DNS, same-namespace, ALB subnets, monitoring, external egress **except all pod/node subnets** | NetworkPolicy **not enforced on Windows by VPC CNI** → **node security group**: app ports only from the ALB, kubelet/exporter only from Linux nodes. Linux tenants' default-deny egress also blocks them from reaching Windows pods. |
| Hard isolation (opt-in) | `isolation.dedicatedNodes: true` → own NodePool (taint) | same **+ own security group** → no shared kernel or network with other tenants |
| Ingress ownership | VAP `crms-tenant-route-guard`: only `<t>.<domain>` or `<domain>/<t>/…` (`<domain>` itself only for the `apexOwner` tenant), no catch-all, https listener only; a hosting space with `customHost` also its one custom host (namespace label `crms.io/custom-host`, never inside the platform zones) | same |
| Gateway infra | VAP: no `LoadBalancer`/`NodePort` Services, no Gateways/Ingress/ListenerSets | same |
| Scheduling | VAP: no `nodeName`, no wildcard tolerations, no tolerating other tenants' or system taints | same |
| Hosting spaces (S8, `hosting: true`) | Kyverno `crms-hosting-space-guard` (namespaces labelled `crms.io/hosting-space=true` only): own image `tenants/<ns>@sha256` + the platform's pinned oauth2-proxy native sidecar, required unless `crms.io/sso-mode=none`, settings only from the platform ConfigMap `sso-proxy`; NetworkPolicy: ALB → sidecar port only. The Hosting controller's RoleBinding exists only in these namespaces. Tests: `scripts/tests/kyverno-hosting-space` | n/a (Linux only) |
| Delivery | Argo CD AppProject: own namespace only, no cluster-scoped objects, cannot change quota/NetPol/RBAC/SecretStore | same |
| Human access | EKS access entry, `AmazonEKSViewPolicy` scoped to the namespace (read-only; changes go through Git) | same |
| Pod security | PSA `restricted` (enforce) | PSA `baseline` enforce, `restricted` audit/warn |
| Resources | ResourceQuota + LimitRange (no LB/NodePort quota) | same |

### Cross-tenant communication
Default is **deny**. There are two supported paths:
1. **East-west (Linux→Linux):** the callee adds the caller to `network.allowIngressFromTenants`, and the caller adds the callee to `network.allowEgressToTenants`. Both changes are reviewed in the same PR.
2. **North-south (any OS):** call the other app's public hostname `https://<other>.<domain>`, which goes through the ALB. This path is auditable (ALB logs), works for Windows, and can later carry auth (ALB JWT validation / OIDC).

A service mesh (mTLS + L7 authz) was deliberately **not** introduced. Istio ambient and Linkerd don't support Windows, and the controls above meet the requirement with far less operational load.

## 6. Routing model

```
https://example.internal/<tenant>/...           -> one-stop shop (app must serve under its base path /<tenant>)
https://<tenant>.example.internal/...           -> direct host (SAN on the platform certificate)
https://argocd.platform.example.internal            -> platform (chart platform-gateway)
https://grafana.platform.example.internal           -> platform (chart platform-gateway)
https://<tenant>.platform.example.internal/...      -> tenants with `domain: platform` (sample-curator)
```
* Zone per tenant: `tenant.yaml` `domain: apps|platform` → namespace label `crms.io/domain` → the route guard allows
  `<host>.example.internal` + `example.internal/<tenant>` (apps) or only `<host>.platform.example.internal` (platform).
* Hosting spaces (S8, `hosting: true`) may also have `customHost: <fqdn>` outside our zones (e.g. `explorer.example.internal`):
  corporate DNS (InfoBlox) holds a CNAME `<fqdn>` → `<space>.example.internal` (our private zone, record by external-dns), a
  corporate CMS certificate is imported into ACM and added to the shared listener (`acm_certificate_arns`,
  terraform/platform; ALB limit 25 per listener). Both by hand; no new zone, no Terraform per host. Same Entra tenant.
  Hosting spaces with `sso.mode: shared|app` are reachable from the ALB only through their sign-in sidecar
  ([tenant-onboarding §2b](tenant-onboarding.md#2b-hosting-spaces-hosting-true-platform-stream-s8)).
* One ALB, one HTTPS:443 listener (TLS policy `ELBSecurityPolicy-TLS13-1-2-2021-06`) and an HTTP:80 listener that redirects to HTTPS.
* The listener only accepts routes from namespaces labelled `crms.io/gateway-access=true` (set by the platform).
* external-dns creates the A/ALIAS records for each route hostname.
* **Certificates:** `example.internal` + one SAN per app (`scripts/generate-csr.sh`, no wildcard - CMS policy). Platform UIs on `platform.example.internal` need their own certificate.

## 7. Auto-recovery matrix

| Failure | Detection | Recovery |
|---|---|---|
| Container crash / hang | liveness/startup probe | kubelet restart |
| Pod not ready | readiness probe | removed from Service and from ALB target group |
| Load spike | metrics-server (CPU/memory); prometheus-adapter (a tenant's own metric, e.g. runs in flight) | HPA scales pods → Karpenter adds nodes in seconds |
| Node unhealthy (kubelet, containerd, network, disk) | eks-node-monitoring-agent conditions | Karpenter **NodeRepair** (Karpenter nodes), MNG **auto-repair** (system nodes) |
| Spot interruption / AWS maintenance / rebalance | EventBridge → SQS | Karpenter cordons, drains, and pre-provisions a replacement |
| New AMI / CVE | `@latest` alias drift | Rolling, PDB-aware replacement inside disruption budgets (no business-hours drift) |
| Long-lived node | `expireAfter: 720h` | Replaced (`terminationGracePeriod` 24h caps blocking PDBs) |
| AZ impairment | topology spread + multi-AZ NodePools | EKS zonal shift enabled; Karpenter provisions in healthy AZs |
| Config drift / manual change | Argo CD | `selfHeal` reverts to Git |
| Control plane | AWS managed | Multi-AZ by EKS |

## 8. Repository layout

```
clusters.yaml                every cluster (stamp): id, region, account, zones, status, roles; docs/regions.md
terraform/
  bootstrap/                 S3 state bucket (one-time per account+region; envs/<cluster>.* for other accounts)
  platform/                  VPC lookups, EKS, add-ons, Karpenter, IAM, SGs, tenant IAM, Argo CD bootstrap
    envs/poc.tfvars          cluster values (account/region/AZs/VPC/subnets/domain); one tfvars+backend per cluster
gitops/
  bootstrap/                 ApplicationSets (root app-of-apps) - one per platform component + tenant factory
  clusters/<cluster>/        the cluster's GitOps settings (values.yaml; empty = the crms-eks-poc defaults)
  platform/<component>/      Helm values for upstream charts
  charts/
    karpenter-nodepools/     Linux + Windows EC2NodeClasses/NodePools
    platform-gateway/        GatewayClass, shared Gateway, ALB config, route guard (VAP)
    platform-config/         StorageClasses, PriorityClasses, tenancy VAPs, Kyverno policies
    tenant/                  everything a tenant namespace gets
  tenants/<tenant>/tenant.yaml   <- ONE file per application (Terraform + Argo CD)
  apps/sample-*/             reference Linux and Windows workloads
docs/                        this document, onboarding, operations
```

## Private DNS (AWS@corporate simple zone forwarding pattern)

```
corpnet client -> InfoBlox (forward zones example.internal + platform.example.internal, availability "corpnet")
   -> Route53 inbound resolver endpoint <resolver-endpoint-id> (10.0.0.53 / 10.0.0.117, SG: TCP/UDP 53 from corporate DNS CIDRs)
   -> VPC resolver -> private hosted zones example.internal (<apps-zone-id>) / platform.example.internal (<platform-zone-id>)
   <- records written by external-dns from HTTPRoute hostnames (TXT ownership, policy sync)
```

Terraform: `terraform/platform/dns.tf` (`private_dns_zone_name`, `dns_inbound_endpoint_ips`); `terraform output private_dns` prints the values for the ServiceNow request.
Inside the VPC, `example.internal` queries go to InfoBlox through the shared outbound rule; the private zones are more specific and win for `example.internal` and `platform.example.internal`.
