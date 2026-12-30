#!/usr/bin/env bash
# Static validation for CI and local use. No AWS or cluster access needed.
#   - terraform fmt -check + validate; terraform test of terraform/tenants and of terraform/platform per cluster stamp
#     (mocked AWS, plan only); Python unit tests (plan guard, quota budget, clusters.yaml, ...)
#   - render gitops/bootstrap for every cluster in clusters.yaml (scripts/render-cluster.py)
#   - helm template of every local chart with representative values
#   - kubeconform -strict against Kubernetes + the pinned CRD schemas
# Requires: terraform, helm, kubeconform, yq, jq, curl (+ promtool, amtool for the alert checks)
set -euo pipefail
# RECONSTRUCTED: lines longer than about 125 characters ran off the right edge of the photos. The text after that column was
# written to fit: mostly error messages and file names, but also the commands that build $svc, $rul and $prb at the end.

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
WORK="$(mktemp -d)"
trap 'rm -rf "$WORK"' EXIT
cd "$ROOT"

echo "==> terraform"
terraform fmt -recursive -check terraform
for d in terraform/bootstrap terraform/platform terraform/tenants terraform/ci/*/ terraform/apps/*/ terraform/data/*/; do
  terraform -chdir="$d" init -backend=false -input=false >/dev/null
  terraform -chdir="$d" validate
done
# Tenant guard rails against the real gitops/tenants + fixtures (WP-17), and the auto-apply plan guard.
terraform -chdir=terraform/tenants test -var-file=envs/poc.guardrails.tfvars.json
# Regional stamp: the platform stack plans from every cluster's tfvars alone (mocked AWS, plan only; docs/regions.md).
for tv in $(yq '.clusters[] | select(.stamp) | .stamp.tfvars' clusters.yaml); do
  out="$(terraform -chdir=terraform/platform test -no-color -var-file="${tv#terraform/platform/}" 2>&1)" || { echo "$out"; exit 1; }
  echo "terraform/platform stamp test ($tv): $(grep -E '^(Success|Failure)' <<<"$out")"
done
python3 -m unittest discover -s scripts/tests -p 'test_*.py'

echo "==> helm template (local charts)"
mkdir -p "$WORK/render"
CL=(
  --set-string cluster.name=crms-eks-poc,cluster.region=us-east-1,cluster.parentDomain=example.internal
  --set-string cluster.tenantRoleArnPrefix=arn:aws:iam::111111111111:role/crms-eks-poc-tenant-
  --set-string 'cluster.loadBalancerSubnetCidrs=10.0.0.0/25\,10.0.0.128/25'
  --set-string 'cluster.nodeSubnetIds=subnet-a\,subnet-b'
  --set-string 'cluster.nodeSubnetCidrs=10.1.0.0/20\,10.1.16.0/20'
  --set-string 'cluster.databaseCidrs=10.0.0.0/26\,10.0.0.64/26'
  --set-string cluster.karpenterNodeRoleLinux=lin,cluster.karpenterNodeRoleWindows=win
)
for t in gitops/tenants/*/tenant.yaml; do
  name="$(basename "$(dirname "$t")")"
  [[ "$(yq '.tenant' "$t")" == "$name" ]] || { echo "tenant key != directory in $t"; exit 1; }
  helm template "t-$name" gitops/charts/tenant -f "$t" "${CL[@]}" > "$WORK/render/tenant-$name.yaml"
  helm template "t-$name-dedicated" gitops/charts/tenant -f "$t" "${CL[@]}" --set isolation.dedicatedNodes=true > "$WORK/render/tenant-$name-dedicated.yaml"
done
# Host labels (<hostLabel or tenant>.<zone>) must be unique per zone, else two tenants could claim one hostname.
dups="$(for t in gitops/tenants/*/tenant.yaml; do echo "$(yq '.hostLabel // .tenant' "$t").$(yq '.domain // "apps"' "$t")"; done | sort | uniq -d)"
[[ -z "$dups" ]] || { echo "duplicate tenant host label(s): $dups"; exit 1; }
# The platform zone (platform.example.internal) is for platform-team tenants only (reviewed via CODEOWNERS).
for t in gitops/tenants/*/tenant.yaml; do
  d="$(yq '.domain // "apps"' "$t")"
  [[ "$d" == apps || "$d" == platform ]] || { echo "$t: domain must be apps or platform"; exit 1; }
  if [[ "$d" == platform && "$(yq '.owners.team' "$t")" != crms-platform ]]; then
    echo "$t: domain: platform is reserved for owners.team crms-platform"; exit 1
  fi
done
# The database carve-out must render: every tenant blocks TCP 5432 to the DB subnets unless it opted in.
for f in "$WORK"/render/tenant-*.yaml; do
  if grep -q "name: allow-external-egress" "$f" && ! grep -q "endPort: 5431" "$f"; then
    echo "$f: external egress without the PostgreSQL carve-out"; exit 1
  fi
done
grep -q "name: allow-database-egress" "$WORK/render/tenant-sample-store.yaml" || { echo "sample-store must get allow-database-egress"; exit 1; }
! grep -q "name: allow-database-egress" "$WORK/render/tenant-onboarding.yaml" || { echo "onboarding must NOT get allow-database-egress"; exit 1; }
# app.pathByEnvironment: an environment without an entry (POC) keeps app.path; test gets its overlay.
app_path() { helm template t-env gitops/charts/tenant -f "$1" "${CL[@]}" --set-string cluster.environment="$2" | yq 'select(.kind=="Application") | .spec.source.path'; }
OT=gitops/tenants/onboarding/tenant.yaml
[[ "$(app_path "$OT" poc)" == "$(yq '.app.path' "$OT")" ]] || { echo "onboarding: POC must keep app.path"; exit 1; }
[[ "$(app_path "$OT" test)" == "$(yq '.app.pathByEnvironment.test' "$OT")" ]] || { echo "onboarding: test must use app.pathByEnvironment.test"; exit 1; }
helm template np gitops/charts/karpenter-nodepools \
  --set-string clusterName=c,environment=poc,linux.nodeRole=lin,windows.nodeRole=win,windows.enabled=true \
  --set-string 'nodeSubnetIds=subnet-a\,subnet-b' > "$WORK/render/nodepools.yaml"
helm template gw gitops/charts/platform-gateway -n platform-gateway \
  --set-string clusterName=c,environment=poc,parentDomain=example.internal,platformDomain=platform.internal,sourceRanges=10.0.0.0/8 \
  --set-string 'certificateArns=arn:aws:acm:us-east-1:1:certificate/a' \
  --set-string 'loadBalancerSubnetIds=subnet-1\,subnet-2' --set signInLayer.enabled=false > "$WORK/render/gateway.yaml"
helm template pc gitops/charts/platform-config > "$WORK/render/platform-config.yaml"

echo "==> WP-25b container guard (Kyverno)"
# Signature rule: default = public key read from KMS (no key in git); PEM = offline alternative; neither = not rendered.
grep -q 'kms: "awskms:///arn:aws:kms:us-east-1:000000000000:alias/sample-eks-store-approve"' "$WORK/render/platform-config.yaml" \
  || { echo "signature rule must render by default with the KMS key"; exit 1; }
openssl ecparam -name prime256v1 -genkey -noout 2>/dev/null | openssl ec -pubout 2>/dev/null > "$WORK/guard.pub"
helm template pc gitops/charts/platform-config --set containerGuard.signature.kms= --set-file containerGuard.signature.publicKey="$WORK/guard.pub" \
  > "$WORK/render/platform-config-signed.yaml"
grep -q "name: crms-container-image-signed" "$WORK/render/platform-config-signed.yaml" || { echo "signature rule must render with a public key"; exit 1; }
! helm template pc gitops/charts/platform-config --set containerGuard.signature.kms= | grep -q "name: crms-container-image-signed" \
  || { echo "signature rule must not render without a key"; exit 1; }
! helm template pc gitops/charts/platform-config --set-file containerGuard.signature.publicKey="$WORK/guard.pub" >/dev/null 2>&1 \
  || { echo "kms + publicKey together must be refused"; exit 1; }
! helm template pc gitops/charts/platform-config --set containerGuard.signature.kms=awskms:///not-an-arn >/dev/null 2>&1 \
  || { echo "a malformed kms reference must be refused"; exit 1; }
# Container requests (source or images.pushFrom) get the guard label; platform tenants never do.
for t in gitops/tenants/*/tenant.yaml; do
  ! grep -q "crms.io/source: container-request" "$WORK/render/tenant-$(basename "$(dirname "$t")").yaml" \
    || [[ "$(yq '.source // ""' "$t")" == container-request || "$(yq '.images // ""' "$t")" != "" ]] \
    || { echo "$t: unexpected crms.io/source label"; exit 1; }
done
FXC=scripts/tests/fixtures/sample-signin-signin/tenant.yaml
helm template t-c gitops/charts/tenant -f "$FXC" "${CL[@]}" --set-string source=container-request | grep -q "crms.io/source: container-request" \
  || { echo "source: container-request must label the namespace"; exit 1; }
! helm template t-c gitops/charts/tenant -f "$FXC" "${CL[@]}" --set-string source=other >/dev/null 2>&1 || { echo "source must be container-request or empty"; exit 1; }
# B3: the tenants' quotas together stay inside what the nodes give (KubeCPUQuotaOvercommit / KubeMemoryQuotaOvercommit).
python3 scripts/quota-budget.py $(ls "$WORK"/render/tenant-*.yaml | grep -v -- '-dedicated.yaml$')
# B3: isolation.sharedNodePods -> one namespace label per pod name, only for dedicated tenants, names validated.
grep -q 'shared-node.crms.io/spawner: "true"' "$WORK/render/tenant-workspaces.yaml" \
  || { echo "workspaces must keep its spawner on the shared nodes (isolation.sharedNodePods)"; exit 1; }
! grep -q 'shared-node.crms.io/' "$WORK/render/tenant-onboarding.yaml" || { echo "only listed pods may leave a dedicated pool"; exit 1; }
! helm template t-s gitops/charts/tenant -f gitops/tenants/workspaces/tenant.yaml "${CL[@]}" --set 'isolation.sharedNodePods={Bad_Name}' >/dev/null 2>&1 \
  || { echo "isolation.sharedNodePods names must be validated"; exit 1; }
! helm template t-s gitops/charts/tenant -f gitops/tenants/onboarding/tenant.yaml "${CL[@]}" --set 'isolation.sharedNodePods={web}' >/dev/null 2>&1 \
  || { echo "sharedNodePods must only apply with dedicatedNodes"; exit 1; }
if command -v kyverno >/dev/null; then
  KT="$WORK/kyverno-guard"; cp -r scripts/tests/kyverno-container-guard "$KT"
  yq 'select(.metadata.name == "crms-container-image-pinned")' "$WORK/render/platform-config.yaml" > "$KT/policy.yaml"
  KO="$(kyverno test "$KT" 2>&1)" && grep -q "passed and 0 tests failed" <<<"$KO" || { echo "$KO"; exit 1; }
  echo "kyverno test (image rule): OK"
  KD="$WORK/kyverno-dedicated"; cp -r scripts/tests/kyverno-dedicated-nodes "$KD"
  yq 'select(.metadata.name == "crms-dedicated-nodes")' "$WORK/render/platform-config.yaml" > "$KD/policy.yaml"
  KO="$(kyverno test "$KD" 2>&1)" && grep -q "passed and 0 tests failed" <<<"$KO" || { echo "$KO"; exit 1; }
  echo "kyverno test (dedicated nodes, shared-node pods): OK"
  KH="$WORK/kyverno-hosting"; cp -r scripts/tests/kyverno-hosting-space "$KH"
  yq 'select(.metadata.name == "crms-hosting-space-guard" or .metadata.name == "crms-container-image-pinned")' "$WORK/render/platform-config.yaml" > "$KH/policy.yaml"
  KO="$(kyverno test "$KH" 2>&1)" && grep -q "passed and 0 tests failed" <<<"$KO" || { echo "$KO"; exit 1; }
  echo "kyverno test (S8 hosting-space guard, container guard leaves hosting spaces to it): OK"
  if command -v crane >/dev/null && command -v cosign >/dev/null; then scripts/tests/kyverno-container-guard/signature-proof.sh
  else echo "WARNING: crane/cosign not found - signature proof NOT run (scripts/tests/kyverno-container-guard/signature-proof.sh)"; fi
else
  echo "WARNING: kyverno CLI not found - container guard NOT tested (kyverno test scripts/tests/kyverno-container-guard)"
fi
# S8: the sign-in sidecar image is pinned in two charts (tenant: what the docs/generator use; platform-config: what Kyverno
# admits) and in the guard's test fixtures; all must be the same digest, or every shared/app space is refused.
sso_img="$(yq .ssoProxy.image gitops/charts/tenant/values.yaml)"
[[ "$sso_img" == "$(yq .hostingSpaceGuard.ssoProxyImage gitops/charts/platform-config/values.yaml)" ]] \
  || { echo "tenant ssoProxy.image != platform-config hostingSpaceGuard.ssoProxyImage"; exit 1; }
[[ "$(yq .ssoProxy.port gitops/charts/tenant/values.yaml)" == "$(yq .hostingSpaceGuard.ssoProxyPort gitops/charts/platform-config/values.yaml)" ]] \
  || { echo "tenant ssoProxy.port != platform-config hostingSpaceGuard.ssoProxyPort"; exit 1; }
grep -qF "image: $sso_img" scripts/tests/kyverno-hosting-space/resources.yaml && grep -qF "image: $sso_img" docs/tenant-onboarding.md \
  || { echo "the sso-proxy image in scripts/tests/kyverno-hosting-space and docs/tenant-onboarding.md §2b must be $sso_img"; exit 1; }
helm template ps gitops/charts/platform-secrets \
  --set-string clusterName=c,region=us-east-1,roleArn=arn:aws:iam::1:role/c-platform-secrets > "$WORK/render/platform-secrets.yaml"
! grep "key: " "$WORK/render/platform-secrets.yaml" | grep -v "key: c/platform/" | grep -q "key: c/" || { echo "platform-secrets may only read c/platform/*"; exit 1; }

echo "==> WP-27 corporate sign-in on the shared host (sample-signin)"
# gitops/apps may be empty (no container apps, e.g. after the 3 Dec clean start): an empty glob is no files.
shopt -s nullglob; APP_FILES=(gitops/apps/*/*.yaml); shopt -u nullglob
# One switch, two charts: both values must agree (switch-on = one PR that flips both, after U19).
gw_on="$(yq '.signInLayer.enabled' gitops/charts/platform-gateway/values.yaml)"
t_on="$(yq '.signInLayer.enabled' gitops/charts/tenant/values.yaml)"
[[ "$gw_on" == "$t_on" ]] || { echo "signInLayer.enabled differs: platform-gateway=$gw_on tenant=$t_on (flip both)"; exit 1; }
# While on, no app may publish its own route on the shared host (the route guard refuses it too).
if [[ "$gw_on" == true ]]; then
  own=""
  if ((${#APP_FILES[@]})); then own="$(grep -l -E '^[[:space:]]*-[[:space:]]*"?sample-signin\.' "${APP_FILES[@]}" || true)"; fi
  [[ -z "$own" ]] || { echo "sample-signin sign-in is on, but these apps publish their own route on sample-signin: $own"; exit 1; }
fi
for t in gitops/tenants/*/tenant.yaml; do
  [[ "$(yq '.access.signIn // "none"' "$t")" =~ ^(shell|none)$ ]] || { echo "$t: access.signIn must be shell or none"; exit 1; }
done
GWS=(--set-string clusterName=c,environment=poc,parentDomain=example.internal,platformDomain=platform.internal,sourceRanges=10.0.0.0/8
  --set-string 'certificateArns=arn:aws:acm:us-east-1:1:certificate/a' --set-string 'loadBalancerSubnetIds=subnet-1\,subnet-2'
  --set-string pathHostLabel=sample-signin --set signInLayer.enabled=true
  --set-string signInLayer.region=us-east-1,signInLayer.secretsRoleArn=arn:aws:iam::1:role/c-platform-secrets
  --set-string 'signInLayer.loadBalancerSubnetCidrs=10.0.0.0/25\,10.0.0.128/25' --set-string 'signInLayer.nodeSubnetCidrs=10.1.0.0/20\,10.1.16.0/20')
helm template gw gitops/charts/platform-gateway -n platform-gateway "${GWS[@]}" > "$WORK/render/gateway-signin-on.yaml"
on="$WORK/render/gateway-signin-on.yaml"
# Rule 2: the client secret only in sample-signin-signin, only from <cluster>/platform/entra-app.
[[ "$(yq 'select(.kind=="ExternalSecret" and .spec.data) | .metadata.namespace' "$on" | sort -u)" == sample-signin-signin ]] || { echo "the Entra client secret must only be in sample-signin-signin"; exit 1; }
[[ "$(yq 'select(.kind=="ExternalSecret") | .spec.data[]?.remoteRef.key' "$on" | sort -u)" == c/platform/entra-app ]] || { echo "the client secret must come from <cluster>/platform/entra-app"; exit 1; }
# Rule 1 + 3: one fixed callback; never tokens to the apps; browsers only.
args="$(yq 'select(.kind=="Deployment" and .metadata.name=="sample-signin-signin") | .spec.template.spec.containers[] | select(.name=="oauth2-proxy") | .args[]' "$on")"
for a in --redirect-url=https://sample-signin.example.internal/oauth2/callback --pass-access-token=false --pass-authorization-header=false \
         --set-authorization-header=false --set-xauthrequest=false --skip-jwt-bearer-tokens=false --pass-user-headers=true \
         --skip-auth-strip-headers=true --skip-provider-button=true --trusted-proxy-ip=10.0.0.0/25 --trusted-proxy-ip=10.0.0.128/25; do
  grep -qxF -- "$a" <<<"$args" || { echo "sample-signin-signin oauth2-proxy must have $a"; exit 1; }
done
! grep -qE -- '^--(skip-auth-route|skip-auth-regex|skip-auth-preflight=true|trusted-ip)' <<<"$args" || { echo "sample-signin-signin must not skip sign-in for any path or IP"; exit 1; }
# Rule 5: the sign-in route owns the whole shared host; rule 6: health check without sign-in.
[[ "$(yq 'select(.kind=="HTTPRoute" and .metadata.namespace=="sample-signin-signin") | .spec.hostnames[]' "$on")" == sample-signin.example.internal ]] || { echo "the sign-in route must own sample-signin.example.internal"; exit 1; }
[[ "$(yq 'select(.kind=="TargetGroupConfiguration" and .metadata.namespace=="sample-signin-signin") | .spec.defaultConfiguration.healthCheckConfig.healthCheckPath' "$on")" == /oauth2/ping ]] || { echo "the sign-in health check must be /oauth2/ping"; exit 1; }
[[ "$(yq 'select(.kind=="ValidatingAdmissionPolicy") | .spec.variables[] | select(.name=="signInOn") | .expression' "$on")" == true ]] || { echo "route guard: signInOn must be true when on"; exit 1; }
[[ "$(yq 'select(.kind=="ValidatingAdmissionPolicy") | .spec.variables[] | select(.name=="signInOn") | .expression' "$WORK/render/gateway.yaml")" == false ]] || { echo "route guard: signInOn must be false when off"; exit 1; }
! grep -q "sample-signin-signin" <(yq 'select(.kind!="ValidatingAdmissionPolicy")' "$WORK/render/gateway.yaml") || { echo "sign-in layer renders while switched off"; exit 1; }
# Tenant side: on -> ingress only from the sign-in pods (no ALB); off -> unchanged (ALB).
FX=scripts/tests/fixtures/sample-signin-signin/tenant.yaml
helm template t-fx gitops/charts/tenant -f "$FX" "${CL[@]}" --set signInLayer.enabled=true > "$WORK/render/tenant-signin-on.yaml"
helm template t-fx gitops/charts/tenant -f "$FX" "${CL[@]}" --set signInLayer.enabled=false > "$WORK/render/tenant-signin-off.yaml"
pol() { yq 'select(.kind=="NetworkPolicy") | .metadata.name' "$1" | sort | paste -sd, -; }
grep -q "name: allow-from-sign-in" "$WORK/render/tenant-signin-on.yaml" && ! grep -q "name: allow-from-gateway" "$WORK/render/tenant-signin-on.yaml" \
  || { echo "signIn: shell (on) must allow ingress only from the sign-in layer: $(pol "$WORK/render/tenant-signin-on.yaml")"; exit 1; }
grep -q "name: allow-from-gateway" "$WORK/render/tenant-signin-off.yaml" && ! grep -q "name: allow-from-sign-in" "$WORK/render/tenant-signin-off.yaml" \
  || { echo "signIn: shell (off) must keep the ALB ingress: $(pol "$WORK/render/tenant-signin-off.yaml")"; exit 1; }
[[ "$(yq 'select(.kind=="Namespace") | .metadata.labels["crms.io/sign-in"]' "$WORK/render/tenant-signin-on.yaml")" == shell ]] || { echo "signIn: shell must label the namespace crms.io/sign-in"; exit 1; }
# Platform tenants and everyone without access.signIn: identical with the switch on or off.
for t in gitops/tenants/*/tenant.yaml; do
  name="$(basename "$(dirname "$t")")"
  [[ "$(yq '.access.signIn // "none"' "$t")" == shell ]] && continue
  diff -q "$WORK/render/tenant-$name.yaml" <(helm template "t-$name" gitops/charts/tenant -f "$t" "${CL[@]}" --set signInLayer.enabled=true) >/dev/null \
    || { echo "tenant $name changes when the sample-signin sign-in is switched on (must not)"; exit 1; }
done
# Refused combinations.
must_fail() { local why="$1"; shift; if helm template t-bad gitops/charts/tenant -f "$FX" "${CL[@]}" "$@" >/dev/null 2>&1; then echo "must be refused: $why"; exit 1; fi; }
must_fail "signIn: shell on a platform tenant" --set domain=platform --set-string owners.team=crms-platform
must_fail "signIn: shell on windows" --set os=windows
must_fail "signIn: shell + allowIngressFromTenants" --set 'network.allowIngressFromTenants[0]=other'
must_fail "access.signIn: maybe" --set access.signIn=maybe
must_fail "tenant name oauth2" --set tenant=oauth2

echo "==> regional stamp (clusters.yaml: every cluster renders gitops/bootstrap from its own files)"
# What Argo CD generates on each cluster, offline: tfvars + gitops/clusters/<id>/values.yaml -> cluster annotations ->
# ApplicationSets -> Applications (+ helm template of this repo's charts). kubeconform checks them below.
for c in $(yq '.clusters[] | select(.stamp) | .id' clusters.yaml); do
  python3 scripts/render-cluster.py --cluster "$c" --out "$WORK/stamp/$c" --charts
done
STAMP_FILES=("$WORK"/stamp/*/applications/*.json "$WORK"/stamp/*/manifests/*.yaml)

echo "==> S8 hosting spaces (tenant chart: hosting, sso.mode, customHost)"
# Fixtures = the Hosting controller's own generator output (sample-users tests/golden/hosting): wells-api (shared),
# wells-app (app), wells-m2m (none, east-west caller). Rendered into $WORK/render (kubeconform) but not as tenant-*
# (they are not cluster tenants, so not in the quota budget).
HF=scripts/tests/fixtures/hosting
for f in "$HF"/*/tenant.yaml; do
  helm template "t-$(basename "$(dirname "$f")")" gitops/charts/tenant -f "$f" "${CL[@]}" > "$WORK/render/hosting-$(basename "$(dirname "$f")").yaml"
done
helm template t-wells-app gitops/charts/tenant -f "$HF/wells-app/tenant.yaml" "${CL[@]}" --set-string customHost=wells.subsurface.example.internal \
  > "$WORK/render/hosting-wells-app-custom.yaml"
hq() { yq "$2" "$WORK/render/hosting-$1.yaml" | sed '/^$/d'; }
for s in wells-api wells-app wells-m2m; do
  [[ "$(hq $s 'select(.kind=="Namespace") | .metadata.labels["crms.io/hosting-space"]')" == true ]] || { echo "$s: label crms.io/hosting-space missing"; exit 1; }
  [[ "$(hq $s 'select(.kind=="Namespace") | .metadata.labels["crms.io/source"]')" == container-request ]] || { echo "$s: hosting space must keep the container guard label"; exit 1; }
  [[ "$(hq $s 'select(.kind=="RoleBinding" and .metadata.name=="platform-hosting-controller") | [.subjects[0].kind, .subjects[0].namespace, .subjects[0].name, .roleRef.kind, .roleRef.name] | join("/")')" \
     == ServiceAccount/hosting/workload/ClusterRole/platform-hosting-space ]] || { echo "$s: controller RoleBinding must bind hosting/workload to platform-hosting-space"; exit 1; }
  [[ "$(hq $s 'select(.kind=="RoleBinding" or .kind=="Role" or .kind=="ClusterRoleBinding" or .kind=="ClusterRole") | .kind' | wc -l | tr -d ' ')" == 1 ]] || { echo "$s: only the controller RoleBinding may render"; exit 1; }
done
[[ "$(hq wells-api 'select(.kind=="Namespace") | .metadata.labels["crms.io/sso-mode"]')" == shared ]] || { echo "wells-api: crms.io/sso-mode must be shared"; exit 1; }
[[ "$(hq wells-m2m 'select(.kind=="Namespace") | .metadata.labels["crms.io/sso-mode"]')" == none ]] || { echo "wells-m2m: crms.io/sso-mode must be none"; exit 1; }
# shared/app: the ALB reaches ONLY the sidecar port; monitoring only Prometheus; sign-in config + secrets from the space's path.
for s in wells-api wells-app; do
  [[ "$(hq $s 'select(.metadata.name=="allow-from-gateway") | .spec.ingress[0].ports | map(.port) | join(",")')" == "$(yq .ssoProxy.port gitops/charts/tenant/values.yaml)" ]] \
    || { echo "$s: allow-from-gateway must admit only the sidecar port"; exit 1; }
  [[ "$(hq $s 'select(.metadata.name=="allow-from-monitoring") | .spec.ingress[0].from[0].podSelector.matchLabels["app.kubernetes.io/name"]')" == prometheus ]] \
    || { echo "$s: only Prometheus from monitoring (no forged identity headers)"; exit 1; }
  hq $s 'select(.kind=="ConfigMap" and .metadata.name=="sso-proxy") | .data["oauth2-proxy.cfg"]' | grep -qxF "redirect_url = \"https://$s.example.internal/oauth2/callback\"" \
    || { echo "$s: redirect URI must be https://<host>/oauth2/callback"; exit 1; }
  [[ "$(hq $s 'select(.kind=="ExternalSecret") | .spec.data[]?.remoteRef.key' | sort -u)" == "crms-eks-poc/$s/oauth2" ]] \
    || { echo "$s: sign-in secret must come from crms-eks-poc/$s/oauth2 only"; exit 1; }
  cfg="$(hq $s 'select(.kind=="ConfigMap" and .metadata.name=="sso-proxy") | .data["oauth2-proxy.cfg"]')"
  for k in 'pass_access_token = false' 'pass_authorization_header = false' 'set_authorization_header = false' 'skip_jwt_bearer_tokens = false' \
           'skip_auth_strip_headers = true' 'cookie_secure = true' 'trusted_proxy_ips = ["10.0.0.0/25", "10.0.0.128/25"]'; do
    grep -qxF -- "$k" <<<"$cfg" || { echo "$s: sso-proxy config must have: $k"; exit 1; }
  done
  ! grep -qE '^(skip_auth_route|skip_auth_regex|skip_auth_preflight|trusted_ip|upstreams|client_secret|cookie_secret)' <<<"$cfg" || { echo "$s: sso-proxy config has a forbidden key"; exit 1; }
done
[[ "$(hq wells-app 'select(.kind=="ExternalSecret" and .metadata.name=="sso-proxy-oauth2") | [.spec.data[].remoteRef.property] | join(",")')" == client-id,client-secret ]] || { echo "wells-app: own client id and client secret"; exit 1; }
[[ "$(hq wells-api 'select(.kind=="ExternalSecret" and .metadata.name=="sso-proxy-oauth2") | .spec.target.template.data["client-id"]')" == "$(yq .ssoProxy.sharedClientId gitops/charts/tenant/values.yaml)" ]] || { echo "wells-api: shared client id"; exit 1; }
# none: no sidecar config, the ALB keeps every port (no ports list), east-west caller allowed.
[[ -z "$(hq wells-m2m 'select(.metadata.name | test("^sso-proxy")) | .kind')" ]] || { echo "wells-m2m: sso.mode none renders no sign-in objects"; exit 1; }
[[ "$(hq wells-m2m 'select(.metadata.name=="allow-from-gateway") | .spec.ingress[0].ports')" == null ]] || { echo "wells-m2m: none keeps every port"; exit 1; }
# customHost: namespace label for the route guard + the redirect URI on the custom host.
[[ "$(hq wells-app-custom 'select(.kind=="Namespace") | .metadata.labels["crms.io/custom-host"]')" == wells.subsurface.example.internal ]] || { echo "customHost must label the namespace"; exit 1; }
hq wells-app-custom 'select(.kind=="ConfigMap") | .data["oauth2-proxy.cfg"]' | grep -qxF 'redirect_url = "https://wells.subsurface.example.internal/oauth2/callback"' || { echo "customHost must set the redirect URI"; exit 1; }
# Every existing tenant: no hosting key, no platform hosting setting, nothing hosting-related rendered.
for t in gitops/tenants/*/tenant.yaml; do
  name="$(basename "$(dirname "$t")")"
  for k in hostingController ssoProxy; do [[ "$(yq "has(\"$k\")" "$t")" == false ]] || { echo "$t: $k is a platform setting (tenant chart values.yaml)"; exit 1; }; done
  [[ "$(yq '.hosting // false' "$t")" == true ]] && continue
  ! grep -qE 'crms.io/hosting-space|crms.io/sso-mode|crms.io/custom-host|name: sso-proxy|name: platform-hosting-controller' "$WORK/render/tenant-$name.yaml" \
    || { echo "tenant $name is not a hosting space but renders hosting objects"; exit 1; }
done
# Refused combinations (each one is a way to widen a space by hand-editing its tenant.yaml).
HA="$HF/wells-api/tenant.yaml"
hosting_must_fail() { local why="$1" f="$2"; shift 2; if helm template t-bad gitops/charts/tenant -f "$f" "${CL[@]}" "$@" >/dev/null 2>&1; then echo "must be refused: $why"; exit 1; fi; }
hosting_must_fail "sso.mode on a non-hosting tenant" gitops/tenants/sample-store/tenant.yaml --set sso.mode=shared
hosting_must_fail "customHost on a non-hosting tenant" gitops/tenants/sample-store/tenant.yaml --set customHost=a.example.com
hosting_must_fail "hosting without sso.mode" "$HA" --set sso.mode=
hosting_must_fail "sso.mode: maybe" "$HA" --set sso.mode=maybe
hosting_must_fail "hosting on the controller's own tenant" "$HA" --set tenant=hosting
hosting_must_fail "hosting + domain: platform" "$HA" --set domain=platform --set-string owners.team=crms-platform
hosting_must_fail "hosting + windows" "$HA" --set os=windows
hosting_must_fail "hosting without the container guard" "$HA" --set source=platform --set images=null
hosting_must_fail "hosting + access.signIn: shell" "$HA" --set access.signIn=shell
hosting_must_fail "hosting + aws.managedPolicyArns" "$HA" --set 'aws.managedPolicyArns[0]=arn:aws:iam::aws:policy/AmazonS3ReadOnlyAccess'
hosting_must_fail "hosting + aws.writableSecretPrefixes" "$HA" --set 'aws.writableSecretPrefixes[0]=x/'
hosting_must_fail "hosting + workloads.canManagePods" "$HA" --set workloads.canManagePods=true
hosting_must_fail "hosting: yes" "$HA" --set-string hosting=yes
hosting_must_fail "sso.mode shared + allowIngressFromTenants" "$HA" --set 'network.allowIngressFromTenants[0]=wells-app'
hosting_must_fail "sso.mode app without allowedGroups" "$HF/wells-app/tenant.yaml" --set 'sso.allowedGroups=null'
hosting_must_fail "bad group name" "$HA" --set 'sso.allowedGroups[0]=a\"b'
hosting_must_fail "customHost not a DNS name" "$HA" --set-string 'customHost=Wells_API.example.internal'
hosting_must_fail "customHost longer than a label value" "$HA" --set-string "customHost=$(printf 'a%.0s' {1..60}).example.internal"
hosting_must_fail "customHost = the parent domain" "$HA" --set-string customHost=example.internal
hosting_must_fail "customHost on the sample-signin host" "$HA" --set-string customHost=sample-signin.example.internal
hosting_must_fail "customHost = another tenant's host" "$HA" --set-string customHost=sample-store.example.internal
# One custom host belongs to one tenant (else two spaces could route the same hostname).
dups="$(for t in gitops/tenants/*/tenant.yaml; do yq '.customHost // ""' "$t"; done | grep . | sort | uniq -d || true)"
[[ -z "$dups" ]] || { echo "duplicate customHost: $dups"; exit 1; }

echo "==> CRD schemas"
mkdir -p "$WORK/crds" "$WORK/schemas"
fetch() { curl -fsSL "$1" -o "$WORK/crds/$(basename "$1")"; }
GW=https://raw.githubusercontent.com/kubernetes-sigs/gateway-api/v1.6.3/config/crd/standard
for k in gatewayclasses gateways httproutes grpcroutes referencegrants listenersets; do fetch "$GW/gateway.networking.k8s.io_$k.yaml"; done
LBC=https://raw.githubusercontent.com/kubernetes-sigs/aws-load-balancer-controller/v3.6.2/config/crd/gateway
for k in loadbalancerconfigurations targetgroupconfigurations listenerruleconfigurations; do fetch "$LBC/gateway.k8s.aws_$k.yaml"; done
KP=https://raw.githubusercontent.com/aws/karpenter-provider-aws/v1.15.1/pkg/apis/crds
for k in karpenter.sh_nodepools karpenter.k8s.aws_ec2nodeclasses; do fetch "$KP/$k.yaml"; done
AR=https://raw.githubusercontent.com/argoproj/argo-cd/v3.5.6/manifests/crds
for k in application-crd applicationset-crd appproject-crd; do fetch "$AR/$k.yaml"; done
KY=https://raw.githubusercontent.com/kyverno/kyverno/v1.19.2/config/crds/policies.kyverno.io
for k in mutatingpolicies validatingpolicies imagevalidatingpolicies; do fetch "$KY/policies.kyverno.io_$k.yaml" || true; done
ESO=https://raw.githubusercontent.com/external-secrets/external-secrets/v2.14.0/config/crds/bases
fetch "$ESO/external-secrets.io_externalsecrets.yaml" # SecretStore stays skipped: kubeconform 0.8 cannot load its schema
fetch "$ESO/generators.external-secrets.io_passwords.yaml" # WP-27 sample-signin-signin cookie key

for f in "$WORK"/crds/*.yaml; do
  yq -o=json 'select(.kind=="CustomResourceDefinition")' "$f" | jq -c '. as $c | .spec.versions[] |
    {g:$c.spec.group,k:($c.spec.names.kind|ascii_downcase),v:.name,s:.schema.openAPIV3Schema}' |
  while read -r line; do
    g=$(jq -r .g <<<"$line"); k=$(jq -r .k <<<"$line"); v=$(jq -r .v <<<"$line")
    mkdir -p "$WORK/schemas/$g"
    jq '.s | walk(if type=="object" and has("properties") and (has("additionalProperties")|not)
          and ((.["x-kubernetes-preserve-unknown-fields"]//false)|not) then .additionalProperties=false else . end)' \
      <<<"$line" > "$WORK/schemas/$g/${k}_$v.json"
  done
done

echo "==> kubeconform"
kubeconform -strict -summary -kubernetes-version 1.36.0 \
  -schema-location default \
  -schema-location "$WORK/schemas/{{.Group}}/{{.ResourceKind}}_{{.ResourceAPIVersion}}.json" \
  -skip SecretStore \
  "$WORK"/render/*.yaml gitops/bootstrap/*.yaml ${APP_FILES[@]+"${APP_FILES[@]}"} gitops/platform/monitoring/*.yaml \
  "${STAMP_FILES[@]}"

echo "==> S8 route guard: custom hosts (Kyverno CLI on the VAP)"
RG=scripts/tests/route-guard-custom-host
if command -v kyverno >/dev/null; then
  # kyverno test cannot load CRDs (HTTPRoute), so: kyverno apply --crd-paths, then compare with kyverno-test.yaml results.
  helm template gw gitops/charts/platform-gateway -n platform-gateway \
    --set-string clusterName=c,environment=poc,parentDomain=example.internal,platformDomain=platform.internal,sourceRanges=10.0.0.0/8 \
    --set-string 'certificateArns=arn:aws:acm:us-east-1:1:certificate/a' --set-string 'loadBalancerSubnetIds=subnet-1\,subnet-2' \
    --set-string pathHostLabel=sample-signin,apexOwner=sample-users --set signInLayer.enabled=false \
    | yq 'select(.kind=="ValidatingAdmissionPolicy" or .kind=="ValidatingAdmissionPolicyBinding")' > "$WORK/route-guard.yaml"
  # (kyverno apply exits 1 when a resource fails, which half of the cases must)
  kyverno apply "$WORK/route-guard.yaml" --resource "$RG/resources.yaml" --values-file "$RG/values.yaml" \
    --crd-paths "$WORK/crds/gateway.networking.k8s.io_httproutes.yaml" --policy-report > "$WORK/route-guard-report.yaml" 2>/dev/null || true
  got="$(yq '.results[] | .resources[0].name + "=" + .result' "$WORK/route-guard-report.yaml" | sort)"
  want="$(yq '.results[] | .resources[] + "=" + .result' "$RG/kyverno-test.yaml" | sort)"
  [[ "$got" == "$want" ]] || { echo "route guard (custom hosts): got"; echo "$got"; echo "want"; echo "$want"; exit 1; }
  echo "kyverno apply (route guard, custom hosts): $(wc -l <<<"$want" | tr -d ' ') cases OK"
else
  echo "WARNING: kyverno CLI not found - route guard custom-host cases NOT tested ($RG)"
fi

echo "==> alerts (promtool + amtool; skipped with a warning when not installed)"
KPS=gitops/platform/kube-prometheus-stack/values.yaml
yq '{"groups": .additionalPrometheusRulesMap["crms-platform"].groups}' "$KPS" > "$WORK/crms-rules.yaml"
# Platform alerts (platform-ops): own rule file and tests (rules-test-platform.yaml).
yq '{"groups": .additionalPrometheusRulesMap["platform-ops"].groups}' "$KPS" > "$WORK/platform-rules.yaml"
yq '.alertmanager.config' "$KPS" > "$WORK/alertmanager.yaml"
if command -v promtool >/dev/null; then
  promtool check rules "$WORK/crms-rules.yaml"
  cp gitops/platform/kube-prometheus-stack/rules-test.yaml "$WORK/"
  promtool test rules "$WORK/rules-test.yaml"
  promtool check rules "$WORK/platform-rules.yaml"
  cp gitops/platform/kube-prometheus-stack/rules-test-platform.yaml "$WORK/"
  promtool test rules "$WORK/rules-test-platform.yaml"
else
  echo "WARNING: promtool not found - alert rules NOT checked"
fi
if command -v amtool >/dev/null; then
  amtool check-config "$WORK/alertmanager.yaml"
else
  echo "WARNING: amtool not found - Alertmanager config NOT checked"
fi
for f in gitops/platform/monitoring/dashboard-*.yaml; do
  yq '.data[]' "$f" | jq -e .uid >/dev/null || { echo "$f: dashboard JSON invalid"; exit 1; }
done
# Generated dashboards must match scripts/gen-dashboards.py; uids must be unique.
python3 scripts/gen-dashboards.py --check
dupuid="$(for f in gitops/platform/monitoring/dashboard-*.yaml; do yq '.data[]' "$f" | jq -r .uid; done | sort | uniq -d)"
[[ -z "$dupuid" ]] || { echo "duplicate dashboard uid: $dupuid"; exit 1; }
# Status page: every app in services.json must have status signals (namespace regex of the rules), and vice versa.
svc="$(yq 'select(.metadata.name=="status-page-site").data["services.json"]' gitops/platform/monitoring/status-page.yaml | jq -r '[.. | .namespace? // empty] | unique | join("|")')"
rul="$(yq '.additionalPrometheusRulesMap["crms-platform"].groups[] | select(.name=="crms-platform.status") | .rules[0].expr' "$KPS" | grep -oE 'namespace=~"[^"]+"' | head -1 | cut -d'"' -f2)"
# BUG-53: since BUG-22 part 2 (#50) two rows come from the portal's checks instead of a namespace
# (crms_platform_signal{service=~"sample-studio|vdi-pipeline"} → label_replace namespace); count those too.
prb="$(yq '.additionalPrometheusRulesMap["crms-platform"].groups[] | select(.name=="crms-platform.status") | .rules[].expr' "$KPS" | { grep -oE 'service=~"[^"]+"' || true; } | head -1 | cut -d'"' -f2)"
rul="$(printf '%s|%s' "$rul" "$prb" | tr '|' '\n' | grep . | sort -u | paste -sd'|' -)"
[[ "$svc" == "$rul" ]] || { echo "status page services ($svc) != status rule namespaces + portal checks ($rul)"; exit 1; }

echo "==> OK"
